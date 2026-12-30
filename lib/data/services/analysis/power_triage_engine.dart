import 'package:intl/intl.dart';

import '../../../core/standards/electrical_standard.dart';
import '../../../domain/models/power_models.dart';
import '../../database/pscout_database.dart';

/// Translates raw Fluke power quality metrics and events into plain-English
/// troubleshooting findings tailored for commercial/building/event spaces.
class PowerTriageEngine {
  static final DateFormat _timeFmt = DateFormat('HH:mm:ss');

  /// Automatically infers the best matching [ElectricalStandard] (US 120/208V 60Hz,
  /// US 277/480V 60Hz, or UK/EU/AU 230/400V 50Hz) from the imported trend data.
  static ElectricalStandard? detectBestStandard(StudySummaryStats stats) {
    final liveVoltages = <double>[
      if (stats.vL1Avg != null && stats.vL1Avg! > 50) stats.vL1Avg!,
      if (stats.vL2Avg != null && stats.vL2Avg! > 50) stats.vL2Avg!,
      if (stats.vL3Avg != null && stats.vL3Avg! > 50) stats.vL3Avg!,
    ];
    if (liveVoltages.isEmpty) return null;
    final avgV = liveVoltages.reduce((a, b) => a + b) / liveVoltages.length;
    final is60Hz = stats.freqMax != null && stats.freqMax! > 55.0;

    if (is60Hz) {
      if (avgV >= 245 && avgV <= 310) return ElectricalStandard.ansi277;
      if (avgV >= 95 && avgV <= 145) return ElectricalStandard.ansi120;
    } else if (stats.freqMin != null && stats.freqMin! < 55.0) {
      if (avgV >= 190 && avgV <= 265) return ElectricalStandard.en50160;
    }

    // Fallback by voltage alone if frequency wasn't logged
    if (avgV >= 95 && avgV <= 145) return ElectricalStandard.ansi120;
    if (avgV >= 255 && avgV <= 310) return ElectricalStandard.ansi277;
    if (avgV >= 195 && avgV <= 255) return ElectricalStandard.en50160;
    return null;
  }

  /// Evaluates the database against [standard], stores findings in SQLite,
  /// and returns the sorted list.
  static List<PowerFinding> analyzeAndStore(
    PscoutDatabase db,
    ElectricalStandard standard,
  ) {
    final findings = <PowerFinding>[];
    final stats = db.getSummaryStats();
    final events = db.queryEvents();

    // 1. Smart Grouped PQ Event Triage (prevents flooding Overview with 1,000+ cards)
    final realEvents = events.where((e) => !e.isCanceled).toList();
    final waveshapeEvents = <PqEvent>[];
    final rvcEvents = <PqEvent>[];
    final transientEvents = <PqEvent>[];
    final rmsDisturbances = <PqEvent>[];

    for (final e in realEvents) {
      switch (e.eventType.toUpperCase()) {
        case 'WAVESHAPE':
          waveshapeEvents.add(e);
          break;
        case 'RVC':
          rvcEvents.add(e);
          break;
        case 'TRANSIENT':
          transientEvents.add(e);
          break;
        case 'INTERRUPTION':
        case 'DIP':
        case 'SWELL':
          rmsDisturbances.add(e);
          break;
      }
    }

    // 1a. Individual cards for top critical RMS disturbances (up to 8 worst)
    rmsDisturbances.sort(
      (a, b) => (b.depth ?? 0).abs().compareTo((a.depth ?? 0).abs()),
    );
    for (final e in rmsDisturbances.take(8)) {
      final tsStr = _timeFmt.format(
        DateTime.fromMillisecondsSinceEpoch(e.startMs, isUtc: true),
      );
      final durStr = e.durationMs >= 1000
          ? '${(e.durationMs / 1000).toStringAsFixed(2)} s'
          : '${e.durationMs.toStringAsFixed(1)} ms';
      final t = e.eventType.toUpperCase();
      if (t == 'INTERRUPTION') {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: e.startMs,
            endTimeMs: e.stopMs,
            category: 'event',
            severity: FindingSeverity.critical,
            headline:
                'Power Interruption on ${e.phasesLabel} ($durStr at $tsStr)',
            whatHappened:
                'Voltage dropped to ${e.absoluteValue?.toStringAsFixed(2) ?? "?"} V '
                '(depth ${e.depth?.toStringAsFixed(1) ?? "?"} V) for $durStr on ${e.phasesLabel}.',
            equipmentImpact:
                'Complete loss of supply on this phase — any non-UPS equipment will power off or reboot immediately.',
            whatToCheck:
                'Verify if a breaker tripped, an upstream changeover/UPS switched, or a test lead was disconnected at $tsStr.',
          ),
        );
      } else if (t == 'DIP') {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: e.startMs,
            endTimeMs: e.stopMs,
            category: 'voltage',
            severity: FindingSeverity.critical,
            headline:
                'Voltage Dip on ${e.phasesLabel} to ${e.absoluteValue?.toStringAsFixed(1) ?? "?"} V ($durStr at $tsStr)',
            whatHappened:
                'Voltage dipped by ${e.depth?.toStringAsFixed(1) ?? "?"} V '
                '(down to ${e.absoluteValue?.toStringAsFixed(1) ?? "?"} V) for $durStr.',
            equipmentImpact:
                'Dips below 90% nominal can reboot audio/lighting consoles, servers, or network switches, and cause contactors to drop out.',
            whatToCheck:
                'Check if a heavy load (HVAC chiller, motor, amplifier bank, dimmer rack) switched on at $tsStr; inspect feeder connections.',
          ),
        );
      } else if (t == 'SWELL') {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: e.startMs,
            endTimeMs: e.stopMs,
            category: 'voltage',
            severity: FindingSeverity.critical,
            headline:
                'Voltage Swell on ${e.phasesLabel} to ${e.absoluteValue?.toStringAsFixed(1) ?? "?"} V ($durStr at $tsStr)',
            whatHappened:
                'Voltage surged above 110% nominal to ${e.absoluteValue?.toStringAsFixed(1) ?? "?"} V for $durStr.',
            equipmentImpact:
                'Over-voltage can trigger PSU protection shutoffs, trip surge arrestors, or damage LED drivers and power supplies.',
            whatToCheck:
                'Check for sudden disconnection of a large load or a loose/high-resistance neutral conductor on a 3-phase supply.',
          ),
        );
      }
    }

    // 1b. Grouped WaveShape Deviations (e.g. Lumen 1/2 periodic drops & Wood 1/2 notches)
    if (waveshapeEvents.isNotEmpty) {
      waveshapeEvents.sort(
        (a, b) => (b.absoluteValue ?? 0).abs().compareTo((a.absoluteValue ?? 0).abs()),
      );
      final worst = waveshapeEvents.first;
      final phases = waveshapeEvents.map((e) => e.phasesLabel).toSet().join(', ');
      final worstTs = _timeFmt.format(
        DateTime.fromMillisecondsSinceEpoch(worst.startMs, isUtc: true),
      );
      final peakV = (worst.absoluteValue ?? 0).abs();
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: worst.startMs,
          endTimeMs: worst.stopMs,
          category: 'harmonics',
          severity: waveshapeEvents.length >= 20 || peakV >= 12.0
              ? FindingSeverity.critical
              : FindingSeverity.warning,
          headline:
              '${waveshapeEvents.length} WaveShape Deviation(s) — Peak ${worst.absoluteValue?.toStringAsFixed(1) ?? "?"} V on ${worst.phasesLabel} (at $worstTs)',
          whatHappened:
              'Fluke logged ${waveshapeEvents.length} instantaneous sine-wave shape deviations across [$phases], peaking at ${worst.absoluteValue?.toStringAsFixed(1) ?? "?"} V away from an ideal ${standard.nominalFrequencyHz.round()} Hz sine wave. '
              'Note: RMS voltage can appear completely normal while periodic notches or cycle-by-cycle drops occur on the waveform.',
          equipmentImpact:
              'Periodic waveform notches/drops (e.g. 12 V drops every few cycles) cause LED/dimmer flicker, audio hum/clicks, UPS transfers, and erratic digital controller or PSU lockups.',
          whatToCheck:
              'Click "Waveform" on this card and switch to "WaveShape Deviation (Actual − Ideal Sine)" to see the exact voltage drop/notch pattern. Check phase-angle dimmers, VFDs, SCR heaters, or upstream capacitor switching.',
        ),
      );
    }

    // 1c. Grouped High-Speed Transients
    if (transientEvents.isNotEmpty) {
      transientEvents.sort(
        (a, b) => (b.absoluteValue ?? 0).abs().compareTo((a.absoluteValue ?? 0).abs()),
      );
      final worst = transientEvents.first;
      final phases = transientEvents.map((e) => e.phasesLabel).toSet().join(', ');
      final worstTs = _timeFmt.format(
        DateTime.fromMillisecondsSinceEpoch(worst.startMs, isUtc: true),
      );
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: worst.startMs,
          endTimeMs: worst.stopMs,
          category: 'event',
          severity: FindingSeverity.critical,
          headline:
              '${transientEvents.length} High-Speed Voltage Transient(s) — Peak ${worst.absoluteValue?.toStringAsFixed(1) ?? "?"} V on ${worst.phasesLabel} (at $worstTs)',
          whatHappened:
              'Captured ${transientEvents.length} sub-millisecond transient spike(s) across [$phases] peaking at ${worst.absoluteValue?.toStringAsFixed(1) ?? "?"} V.',
          equipmentImpact:
              'Fast transients bypass normal RMS monitoring and can crash processors, corrupt DMX/network comms, or degrade power supply input stages.',
          whatToCheck:
              'Click "Waveform" and select the "1 MHz Transient" tab to inspect the spike shape. Check contactor coils, elevator/HVAC switching, or missing surge suppression.',
        ),
      );
    }

    // 1d. Grouped Rapid Voltage Changes (RVC)
    if (rvcEvents.isNotEmpty) {
      final first = rvcEvents.first;
      final phases = rvcEvents.map((e) => e.phasesLabel).toSet().join(', ');
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: first.startMs,
          endTimeMs: first.stopMs,
          category: 'voltage',
          severity: FindingSeverity.warning,
          headline:
              '${rvcEvents.length} Rapid Voltage Change(s) (RVC) across [$phases]',
          whatHappened:
              'Fluke logged ${rvcEvents.length} sudden RMS voltage step changes during the recording.',
          equipmentImpact:
              'Frequent RVCs cause visible light flicker and can trigger sensitive line-interactive UPS transfers.',
          whatToCheck:
              'Look for large intermittent loads cycling on/off (compressors, heaters, elevators, dimmer banks) on a high-impedance feeder.',
        ),
      );
    }

    // 2. Evaluate Trend Aggregate Health (skipping de-energized phases < 15V avg)
    final startMs = stats.minTimeMs ?? 0;
    void checkPhaseVoltage(String phase, double? minV, double? avgV, double? maxV) {
      if (avgV == null) return;
      if (avgV < 15.0) {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: startMs,
            category: 'voltage',
            severity: FindingSeverity.info,
            headline: 'Phase $phase Appears De-energized / Unconnected (Avg ${avgV.toStringAsFixed(2)} V)',
            whatHappened:
                'Average voltage on $phase across the study is ${avgV.toStringAsFixed(2)} V (max ${maxV?.toStringAsFixed(2) ?? "?"} V).',
            equipmentImpact:
                'If this circuit was intentionally off or unused on a 1-phase/2-phase measurement, this is normal.',
            whatToCheck:
                'Confirm whether $phase was supposed to be live during the recording.',
          ),
        );
        return;
      }
      if (maxV != null && maxV > standard.vCritMax) {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: startMs,
            category: 'voltage',
            severity: FindingSeverity.critical,
            headline:
                'Over-Voltage on $phase: Peak ${maxV.toStringAsFixed(1)} V (Limit ${standard.vCritMax.toStringAsFixed(0)} V)',
            whatHappened:
                '$phase reached ${maxV.toStringAsFixed(1)} V, exceeding the ${standard.shortLabel} upper limit of ${standard.vCritMax.toStringAsFixed(1)} V.',
            equipmentImpact:
                'Sustained over-voltage overheats power supplies, shortens lamp/driver life, and may trip over-voltage protection.',
            whatToCheck:
                'Check transformer tap settings, generator AVR setpoint, or loose neutral on 3-phase distro.',
          ),
        );
      } else if (maxV != null && maxV > standard.vWarnMax) {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: startMs,
            category: 'voltage',
            severity: FindingSeverity.warning,
            headline:
                'High Voltage on $phase: Peak ${maxV.toStringAsFixed(1)} V (Nominal ${standard.nominalVoltageLn.toStringAsFixed(0)} V)',
            whatHappened:
                '$phase ran near the upper tolerance band (avg ${avgV.toStringAsFixed(1)} V, peak ${maxV.toStringAsFixed(1)} V).',
            equipmentImpact:
                'Usually tolerated by modern PSUs, but leaves very little headroom for swells.',
            whatToCheck:
                'Verify supply tap voltage during low-load periods.',
          ),
        );
      }

      if (minV != null && minV < standard.vCritMin && minV > 15.0) {
        findings.add(
          PowerFinding(
            id: 0,
            timestampMs: startMs,
            category: 'voltage',
            severity: FindingSeverity.critical,
            headline:
                'Under-Voltage on $phase: Low ${minV.toStringAsFixed(1)} V (Limit ${standard.vCritMin.toStringAsFixed(0)} V)',
            whatHappened:
                '$phase dropped to ${minV.toStringAsFixed(1)} V, below the ${standard.shortLabel} lower limit of ${standard.vCritMin.toStringAsFixed(1)} V.',
            equipmentImpact:
                'Low mains voltage causes brownout resets, dimming, and higher current draw on motors and amplifiers.',
            whatToCheck:
                'Check cable voltage drop under load, overloaded sub-panel, or weak feeder.',
          ),
        );
      }
    }

    checkPhaseVoltage('L1', stats.vL1Min, stats.vL1Avg, stats.vL1Max);
    checkPhaseVoltage('L2', stats.vL2Min, stats.vL2Avg, stats.vL2Max);
    checkPhaseVoltage('L3', stats.vL3Min, stats.vL3Avg, stats.vL3Max);

    // 3. Neutral-to-Earth Voltage (V_N)
    if (stats.vNMax != null && stats.vNMax! > standard.neutralVoltageCritV) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'neutral',
          severity: FindingSeverity.critical,
          headline:
              'Elevated Neutral-to-Earth Voltage: Peak ${stats.vNMax!.toStringAsFixed(2)} V',
          whatHappened:
              'Neutral-to-Earth (V_N) peaked at ${stats.vNMax!.toStringAsFixed(2)} V (safe limit < ${standard.neutralVoltageCritV.toStringAsFixed(0)} V).',
          equipmentImpact:
              'High N-PE voltage causes audio hum/buzz, digital comms errors, and erratic console/PLC resets.',
          whatToCheck:
              'Inspect neutral-earth bond, tighten neutral lugs in the distribution board, and check for overloaded neutral conductors.',
        ),
      );
    } else if (stats.vNMax != null &&
        stats.vNMax! > standard.neutralVoltageWarnV) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'neutral',
          severity: FindingSeverity.warning,
          headline:
              'Moderate Neutral-to-Earth Voltage: Peak ${stats.vNMax!.toStringAsFixed(2)} V',
          whatHappened:
              'V_N rose above ${standard.neutralVoltageWarnV.toStringAsFixed(0)} V (peak ${stats.vNMax!.toStringAsFixed(2)} V).',
          equipmentImpact:
              'Can introduce subtle ground-loop noise on sensitive audio/video systems.',
          whatToCheck:
              'Check neutral load balance and neutral connection resistance.',
        ),
      );
    }

    // 4. Harmonics (THD-V)
    if (stats.maxVthd != null && stats.maxVthd! > standard.thdVCritPct) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'harmonics',
          severity: FindingSeverity.warning,
          headline:
              'High Voltage Harmonic Distortion: Peak THD-V ${stats.maxVthd!.toStringAsFixed(1)}%',
          whatHappened:
              'Voltage THD exceeded the ${standard.shortLabel} threshold of ${standard.thdVCritPct.toStringAsFixed(0)}%.',
          equipmentImpact:
              'Distorted mains voltage causes transformer/UPS overheating, buzzing gear, and nuisance breaker trips.',
          whatToCheck:
              'Identify heavy non-linear loads (LED walls, dimmers, VFDs, large SMPS racks) sharing this feeder or generator.',
        ),
      );
    }

    // 5. Frequency Drift
    if (stats.freqMin != null &&
        stats.freqMax != null &&
        (stats.freqMin! < standard.freqCritMin ||
            stats.freqMax! > standard.freqCritMax)) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'frequency',
          severity: FindingSeverity.warning,
          headline:
              'Frequency Outside Limits (${stats.freqMin!.toStringAsFixed(2)} – ${stats.freqMax!.toStringAsFixed(2)} Hz)',
          whatHappened:
              'Mains frequency drifted outside ${standard.freqCritMin.toStringAsFixed(1)}–${standard.freqCritMax.toStringAsFixed(1)} Hz.',
          equipmentImpact:
              'Online/line-interactive UPS units may reject mains and switch to battery.',
          whatToCheck:
              'If running on a generator, inspect governor response and fuel delivery.',
        ),
      );
    }

    // 6. Low Power Factor
    if (stats.minPf != null && stats.minPf! < standard.minPowerFactorWarn) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'power_factor',
          severity: FindingSeverity.warning,
          headline: 'Low Power Factor Observed (Min ${stats.minPf!.toStringAsFixed(2)} PF)',
          whatHappened:
              'Power factor dipped below ${standard.minPowerFactorWarn.toStringAsFixed(2)} during the recording.',
          equipmentImpact:
              'Wastes generator/breaker kVA capacity and increases current draw relative to real kW load.',
          whatToCheck:
              'Compare true PF vs. DPF in the timeline to distinguish inductive motor loads from SMPS harmonic distortion.',
        ),
      );
    }

    // 7. Flat-Topped Voltage / Low Crest Factor (pure sine = 1.414)
    if (stats.minVCrestFactor != null && stats.minVCrestFactor! < 1.38) {
      findings.add(
        PowerFinding(
          id: 0,
          timestampMs: startMs,
          category: 'harmonics',
          severity: FindingSeverity.warning,
          headline:
              'Flat-Topped Mains Voltage — Crest Factor ${stats.minVCrestFactor!.toStringAsFixed(2)} (Ideal 1.41)',
          whatHappened:
              'Voltage Crest Factor dipped to ${stats.minVCrestFactor!.toStringAsFixed(2)}, meaning the peaks of the AC sine wave are being clipped/flattened by heavy non-linear loads.',
          equipmentImpact:
              'Switch-mode power supplies charge their internal DC bus from the sine-wave peak; flat-topped peaks reduce hold-up margin and can cause random resets even when Vrms looks normal.',
          whatToCheck:
              'Check for heavy SMPS/LED/UPS loads sharing this transformer or feeder, and inspect the WaveShape Deviation view in the Oscilloscope.',
        ),
      );
    }

    // Sort: critical first, then warning, then info, then chronological
    findings.sort((a, b) {
      final sevCmp = _sevRank(a.severity).compareTo(_sevRank(b.severity));
      if (sevCmp != 0) return sevCmp;
      return a.timestampMs.compareTo(b.timestampMs);
    });

    db.replaceFindings(findings);
    return db.getFindings();
  }

  static int _sevRank(FindingSeverity s) {
    switch (s) {
      case FindingSeverity.critical:
        return 0;
      case FindingSeverity.warning:
        return 1;
      case FindingSeverity.info:
        return 2;
    }
  }

  /// Correlates all PQ events and findings within ±[windowMinutes] of [targetTimeMs].
  static IncidentWindowResult correlateIncidentWindow({
    required PscoutDatabase db,
    required int targetTimeMs,
    int windowMinutes = 5,
  }) {
    final halfWindowMs = windowMinutes * 60 * 1000;
    final startMs = targetTimeMs - halfWindowMs;
    final endMs = targetTimeMs + halfWindowMs;

    final nearbyEvents = db
        .queryEvents(startMs: startMs, endMs: endMs)
        .where((e) => !e.isCanceled)
        .toList();
    final nearbyFindings = db.getFindings().where((f) {
      return f.timestampMs >= startMs && f.timestampMs <= endMs;
    }).toList();

    return IncidentWindowResult(
      targetTimeMs: targetTimeMs,
      windowMinutes: windowMinutes,
      nearbyEvents: nearbyEvents,
      nearbyFindings: nearbyFindings,
    );
  }
}

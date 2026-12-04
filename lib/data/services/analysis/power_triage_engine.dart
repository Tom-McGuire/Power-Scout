import 'package:intl/intl.dart';

import '../../../core/standards/electrical_standard.dart';
import '../../../domain/models/power_models.dart';
import '../../database/pscout_database.dart';

/// Translates raw Fluke power quality metrics and events into plain-English
/// troubleshooting findings tailored for commercial/building/event spaces.
class PowerTriageEngine {
  static final DateFormat _timeFmt = DateFormat('HH:mm:ss');

  /// Evaluates the database against [standard], stores findings in SQLite,
  /// and returns the sorted list.
  static List<PowerFinding> analyzeAndStore(
    PscoutDatabase db,
    ElectricalStandard standard,
  ) {
    final findings = <PowerFinding>[];
    final stats = db.getSummaryStats();
    final events = db.queryEvents();

    // 1. Evaluate PQ Events (ignoring CANCELED duplicates)
    final realEvents = events.where((e) => !e.isCanceled).toList();
    for (final e in realEvents) {
      final tsStr = _timeFmt.format(
        DateTime.fromMillisecondsSinceEpoch(e.startMs),
      );
      final durStr = e.durationMs >= 1000
          ? '${(e.durationMs / 1000).toStringAsFixed(2)} s'
          : '${e.durationMs.toStringAsFixed(1)} ms';

      switch (e.eventType.toUpperCase()) {
        case 'INTERRUPTION':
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
          break;
        case 'DIP':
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
          break;
        case 'SWELL':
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
          break;
        case 'WAVESHAPE':
          findings.add(
            PowerFinding(
              id: 0,
              timestampMs: e.startMs,
              endTimeMs: e.stopMs,
              category: 'harmonics',
              severity: FindingSeverity.warning,
              headline:
                  'Waveform Distortion / Notch on ${e.phasesLabel} ($durStr at $tsStr)',
              whatHappened:
                  'Fluke detected a sudden sine-wave shape distortion (peak ${e.absoluteValue?.toStringAsFixed(1) ?? "?"} V) for $durStr.',
              equipmentImpact:
                  'Switching transients or notches can cause audio pops, dimmer flicker, or erratic digital controller resets.',
              whatToCheck:
                  'Click this event to inspect the 80 kHz oscilloscope waveform; check VFDs, dimmers, capacitor banks, or switching relays.',
            ),
          );
          break;
        case 'RVC':
          findings.add(
            PowerFinding(
              id: 0,
              timestampMs: e.startMs,
              endTimeMs: e.stopMs,
              category: 'voltage',
              severity: FindingSeverity.warning,
              headline:
                  'Rapid Voltage Change (RVC) on ${e.phasesLabel} at $tsStr',
              whatHappened:
                  'A sudden voltage step change occurred over $durStr on ${e.phasesLabel}.',
              equipmentImpact:
                  'Can cause visible light flicker or trigger sensitive UPS line-interactive transfers.',
              whatToCheck:
                  'Check for large single-phase loads cycling on/off or high feeder impedance.',
            ),
          );
          break;
      }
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

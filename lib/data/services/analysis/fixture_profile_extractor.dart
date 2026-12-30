import 'dart:math' as math;

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../../../domain/models/power_models.dart';
import '../../database/pscout_database.dart';

/// Identifies which operating state a detected steady-state plateau represents.
enum FixtureStateSlot {
  standby('Standby'),
  midLoad('50% Mid Load'),
  fullLoad('100% Full Load');

  const FixtureStateSlot(this.label);
  final String label;
}

/// A contiguous time range in `trend_samples` where active power remained stable.
class DetectedPlateau {
  final FixtureStateSlot slot;
  final int startMs;
  final int endMs;
  final double durationSec;
  final double meanPowerW;
  final double stdDevPct;
  final int sampleCount;

  const DetectedPlateau({
    required this.slot,
    required this.startMs,
    required this.endMs,
    required this.durationSec,
    required this.meanPowerW,
    required this.stdDevPct,
    required this.sampleCount,
  });
}

/// Time window override for a single steady-state slot.
class PlateauWindow {
  final int startMs;
  final int endMs;

  const PlateauWindow({required this.startMs, required this.endMs});
}

/// Output of Workflow A (Steady-State Load & Harmonics extraction).
class SteadyStateExtractionResult {
  final VoltageBand? voltageBand;
  final double? measuredVoltageV;
  final double? measuredFrequencyHz;
  final double? backgroundThdVPercent;
  final FixtureStateTelemetry telemetry;
  final List<DetectedPlateau> plateaus;
  final List<String> warnings;

  const SteadyStateExtractionResult({
    required this.voltageBand,
    required this.measuredVoltageV,
    required this.measuredFrequencyHz,
    required this.backgroundThdVPercent,
    required this.telemetry,
    required this.plateaus,
    this.warnings = const [],
  });
}

/// Output of Workflow B (Cold-Start Inrush & Breaker Curve extraction).
class InrushExtractionResult {
  final VoltageBand? voltageBand;
  final double? measuredVoltageV;
  final double? measuredFrequencyHz;
  final FixtureInrushTelemetry telemetry;
  final String sourceDescription;
  final List<String> warnings;

  const InrushExtractionResult({
    required this.voltageBand,
    required this.measuredVoltageV,
    required this.measuredFrequencyHz,
    required this.telemetry,
    required this.sourceDescription,
    this.warnings = const [],
  });
}

/// Pure-Dart extraction engine for `FIXTURE_POWER_EXTRACTOR_SPEC.md`.
///
/// Converts imported Fluke 173x/174x/177x study telemetry in [PscoutDatabase]
/// into normalized single-fixture [FixtureStateTelemetry] (Workflow A) and
/// [FixtureInrushTelemetry] (Workflow B) blocks ready for `fixture_power.db`.
class FixtureProfileExtractor {
  /// Auto-detects steady-state operating plateaus in `trend_samples` where
  /// active power `p_total_w` stays within [maxStdDevPct]% (or `< 2.0 W` for
  /// standby loads) for at least [minWindowSec] seconds.
  static List<DetectedPlateau> detectPlateaus(
    PscoutDatabase db, {
    int minWindowSec = 15,
    double maxStdDevPct = 3.0,
  }) {
    final rows = db.rawDb.select('''
      SELECT timestamp_ms, p_total_w, v_l1_avg, i_l1_avg
      FROM trend_samples
      ORDER BY timestamp_ms ASC
    ''');
    if (rows.length < 3) return const [];

    final times = <int>[];
    final powers = <double>[];
    for (final r in rows) {
      final ts = r['timestamp_ms'] as int?;
      double? p = (r['p_total_w'] as num?)?.toDouble();
      if (p == null) {
        final v = (r['v_l1_avg'] as num?)?.toDouble();
        final i = (r['i_l1_avg'] as num?)?.toDouble();
        if (v != null && i != null) p = v * i;
      }
      if (ts != null && p != null && p.isFinite && p >= 0) {
        times.add(ts);
        powers.add(p);
      }
    }
    if (times.length < 3) return const [];

    // Estimate median sample step (ms)
    final diffs = <int>[];
    for (var i = 1; i < math.min(times.length, 50); i++) {
      final d = times[i] - times[i - 1];
      if (d > 0) diffs.add(d);
    }
    diffs.sort();
    final stepMs = diffs.isEmpty ? 1000 : diffs[diffs.length ~/ 2];
    final minSamples = math.max(3, ((minWindowSec * 1000) / stepMs).ceil());
    if (times.length < minSamples) {
      // Short capture: treat entire recording as a single plateau
      final mean = _mean(powers);
      final std = _stdDev(powers, mean);
      final pct = mean > 1.0 ? (std / mean) * 100.0 : 0.0;
      return [
        DetectedPlateau(
          slot: FixtureStateSlot.fullLoad,
          startMs: times.first,
          endMs: times.last,
          durationSec: (times.last - times.first) / 1000.0,
          meanPowerW: mean,
          stdDevPct: pct,
          sampleCount: times.length,
        ),
      ];
    }

    // Sliding window stability mask
    final stable = List<bool>.filled(times.length, false);
    final winSize = math.min(minSamples, times.length);
    for (var i = 0; i <= times.length - winSize; i++) {
      final slice = powers.sublist(i, i + winSize);
      final mean = _mean(slice);
      final std = _stdDev(slice, mean);
      final relPct = mean > 10.0 ? (std / mean) * 100.0 : 0.0;
      final isStable = (mean <= 10.0 && std <= 2.0) || relPct <= maxStdDevPct;
      if (isStable) {
        for (var j = i; j < i + winSize; j++) {
          stable[j] = true;
        }
      }
    }

    // Extract contiguous stable runs (splitting on step changes between plateaus)
    final rawRuns = <DetectedPlateau>[];
    int? runStart;
    void flushRun(int start, int end) {
      final durSec = (times[end] - times[start]) / 1000.0;
      if (durSec >= minWindowSec || (end - start + 1) >= minSamples) {
        final slice = powers.sublist(start, end + 1);
        final mean = _mean(slice);
        final std = _stdDev(slice, mean);
        final pct = mean > 1.0 ? (std / mean) * 100.0 : 0.0;
        rawRuns.add(
          DetectedPlateau(
            slot: FixtureStateSlot.fullLoad,
            startMs: times[start],
            endMs: times[end],
            durationSec: durSec,
            meanPowerW: mean,
            stdDevPct: pct,
            sampleCount: slice.length,
          ),
        );
      }
    }

    for (var i = 0; i <= times.length; i++) {
      final isOn = i < times.length && stable[i];
      if (isOn && runStart != null) {
        // Break if there is a sudden step jump between adjacent stable plateaus
        final prevP = powers[i - 1];
        final curP = powers[i];
        final stepTol = math.max(15.0, math.max(prevP, curP) * 0.12);
        if ((curP - prevP).abs() > stepTol) {
          flushRun(runStart, i - 1);
          runStart = i;
          continue;
        }
      }
      if (isOn && runStart == null) {
        runStart = i;
      } else if (!isOn && runStart != null) {
        flushRun(runStart, i - 1);
        runStart = null;
      }
    }

    if (rawRuns.isEmpty) {
      // Fallback: pick the most stable window in the recording
      double bestStdPct = double.infinity;
      int bestIdx = 0;
      for (var i = 0; i <= times.length - winSize; i++) {
        final slice = powers.sublist(i, i + winSize);
        final mean = _mean(slice);
        final std = _stdDev(slice, mean);
        final pct = mean > 1.0 ? (std / mean) * 100.0 : std;
        if (pct < bestStdPct) {
          bestStdPct = pct;
          bestIdx = i;
        }
      }
      final slice = powers.sublist(bestIdx, bestIdx + winSize);
      final mean = _mean(slice);
      return [
        DetectedPlateau(
          slot: FixtureStateSlot.fullLoad,
          startMs: times[bestIdx],
          endMs: times[bestIdx + winSize - 1],
          durationSec: (times[bestIdx + winSize - 1] - times[bestIdx]) / 1000.0,
          meanPowerW: mean,
          stdDevPct: bestStdPct,
          sampleCount: slice.length,
        ),
      ];
    }

    // Group runs by similar power level (within 10% or 15W) and keep longest per cluster
    rawRuns.sort((a, b) => a.meanPowerW.compareTo(b.meanPowerW));
    final clusters = <List<DetectedPlateau>>[];
    for (final run in rawRuns) {
      if (clusters.isEmpty) {
        clusters.add([run]);
      } else {
        final prevMean = clusters.last.first.meanPowerW;
        final tol = math.max(15.0, prevMean * 0.12);
        if ((run.meanPowerW - prevMean).abs() <= tol) {
          clusters.last.add(run);
        } else {
          clusters.add([run]);
        }
      }
    }

    final reps = clusters.map((c) {
      c.sort((a, b) => b.durationSec.compareTo(a.durationSec));
      return c.first;
    }).toList()
      ..sort((a, b) => a.meanPowerW.compareTo(b.meanPowerW));

    if (reps.length == 1) {
      final only = reps.first;
      return [
        DetectedPlateau(
          slot: FixtureStateSlot.fullLoad,
          startMs: only.startMs,
          endMs: only.endMs,
          durationSec: only.durationSec,
          meanPowerW: only.meanPowerW,
          stdDevPct: only.stdDevPct,
          sampleCount: only.sampleCount,
        ),
      ];
    }

    if (reps.length == 2) {
      return [
        DetectedPlateau(
          slot: FixtureStateSlot.standby,
          startMs: reps[0].startMs,
          endMs: reps[0].endMs,
          durationSec: reps[0].durationSec,
          meanPowerW: reps[0].meanPowerW,
          stdDevPct: reps[0].stdDevPct,
          sampleCount: reps[0].sampleCount,
        ),
        DetectedPlateau(
          slot: FixtureStateSlot.fullLoad,
          startMs: reps[1].startMs,
          endMs: reps[1].endMs,
          durationSec: reps[1].durationSec,
          meanPowerW: reps[1].meanPowerW,
          stdDevPct: reps[1].stdDevPct,
          sampleCount: reps[1].sampleCount,
        ),
      ];
    }

    // 3 or more distinct power levels: lowest = Standby, middle = 50% Mid, highest = 100% Full
    final lowest = reps.first;
    final highest = reps.last;
    final targetMid = (lowest.meanPowerW + highest.meanPowerW) / 2.0;
    final midCandidates = reps.sublist(1, reps.length - 1);
    midCandidates.sort(
      (a, b) => (a.meanPowerW - targetMid).abs().compareTo(
        (b.meanPowerW - targetMid).abs(),
      ),
    );
    final mid = midCandidates.first;

    return [
      DetectedPlateau(
        slot: FixtureStateSlot.standby,
        startMs: lowest.startMs,
        endMs: lowest.endMs,
        durationSec: lowest.durationSec,
        meanPowerW: lowest.meanPowerW,
        stdDevPct: lowest.stdDevPct,
        sampleCount: lowest.sampleCount,
      ),
      DetectedPlateau(
        slot: FixtureStateSlot.midLoad,
        startMs: mid.startMs,
        endMs: mid.endMs,
        durationSec: mid.durationSec,
        meanPowerW: mid.meanPowerW,
        stdDevPct: mid.stdDevPct,
        sampleCount: mid.sampleCount,
      ),
      DetectedPlateau(
        slot: FixtureStateSlot.fullLoad,
        startMs: highest.startMs,
        endMs: highest.endMs,
        durationSec: highest.durationSec,
        meanPowerW: highest.meanPowerW,
        stdDevPct: highest.stdDevPct,
        sampleCount: highest.sampleCount,
      ),
    ];
  }

  /// Extracts normalized steady-state telemetry (Workflow A) for one or more
  /// operating state windows (`fullLoad` is required).
  ///
  /// Extensive metrics (`W`, `VA`, `var`, `I_RMS`) are divided by [fixtureQuantity]
  /// (`N = 1..64`); intensive metrics (`V`, `PF`, `DPF`, `CF`, `THD%`, `H%`, `k_N`)
  /// are preserved unchanged.
  static SteadyStateExtractionResult extractSteadyState({
    required PscoutDatabase db,
    Map<FixtureStateSlot, PlateauWindow>? customRanges,
    int fixtureQuantity = 1,
    String phase = 'L1',
    String? location,
    String? logger,
    String? notes,
  }) {
    final qty = fixtureQuantity.clamp(1, 64);
    final warnings = <String>[];
    final detected = detectPlateaus(db);

    final effectiveRanges = <FixtureStateSlot, PlateauWindow>{};
    if (customRanges != null && customRanges.isNotEmpty) {
      effectiveRanges.addAll(customRanges);
    } else {
      for (final p in detected) {
        effectiveRanges[p.slot] = PlateauWindow(
          startMs: p.startMs,
          endMs: p.endMs,
        );
      }
    }

    if (!effectiveRanges.containsKey(FixtureStateSlot.fullLoad)) {
      throw StateError(
        'No steady-state Full Load window found in trend_samples.',
      );
    }

    final vSamplesAll = <double>[];
    final fSamplesAll = <double>[];
    final thdVSamplesAll = <double>[];

    FixtureLoadState extractSlot(PlateauWindow win) {
      final colV = _phaseCol('v', phase, 'avg');
      final colI = _phaseCol('i', phase, 'avg');
      final colIthd = _phaseColSimple('ithd', phase);
      final colVthd = _phaseColSimple('vthd', phase);
      final colIcrest = _phaseColSimple('i_crest', phase);

      final rows = db.rawDb.select(
        '''
        SELECT
          timestamp_ms, $colV AS v_avg, $colI AS i_avg,
          freq_avg, p_total_w, s_total_va, q_total_var,
          pf_total, dpf_total, $colVthd AS vthd, $colIthd AS ithd,
          $colIcrest AS icrest
        FROM trend_samples
        WHERE timestamp_ms >= ? AND timestamp_ms <= ?
        ORDER BY timestamp_ms ASC
        ''',
        [win.startMs, win.endMs],
      );

      if (rows.isEmpty) {
        throw StateError(
          'No trend_samples found in window ${win.startMs}..${win.endMs}.',
        );
      }

      final pList = <double>[];
      final sList = <double>[];
      final qList = <double>[];
      final iList = <double>[];
      final pfList = <double>[];
      final dpfList = <double>[];
      final cfList = <double>[];
      final thdIList = <double>[];

      for (final r in rows) {
        final v = (r['v_avg'] as num?)?.toDouble();
        final i = (r['i_avg'] as num?)?.toDouble();
        final f = (r['freq_avg'] as num?)?.toDouble();
        final vthd = (r['vthd'] as num?)?.toDouble();
        final ithd = (r['ithd'] as num?)?.toDouble();
        final icrest = (r['icrest'] as num?)?.toDouble();

        if (v != null && v.isFinite && v > 10) vSamplesAll.add(v);
        if (f != null && f.isFinite && f > 30) fSamplesAll.add(f);
        if (vthd != null && vthd.isFinite && vthd >= 0) {
          thdVSamplesAll.add(vthd);
        }

        double? pVal = (r['p_total_w'] as num?)?.toDouble();
        double? sVal = (r['s_total_va'] as num?)?.toDouble();
        double? qVal = (r['q_total_var'] as num?)?.toDouble();
        double? pfVal = (r['pf_total'] as num?)?.toDouble();
        final dpfVal = (r['dpf_total'] as num?)?.toDouble();

        if (sVal == null && v != null && i != null) sVal = v * i;
        if (pVal == null && sVal != null && pfVal != null) {
          pVal = sVal * pfVal.abs();
        }
        if (pfVal == null && pVal != null && sVal != null && sVal > 0.1) {
          pfVal = (pVal / sVal).clamp(0.0, 1.0);
        }
        if (qVal == null && sVal != null && pVal != null) {
          final diff = sVal * sVal - pVal * pVal;
          qVal = diff > 0 ? math.sqrt(diff) : 0.0;
        }

        if (pVal != null && pVal.isFinite) pList.add(pVal.abs() / qty);
        if (sVal != null && sVal.isFinite) sList.add(sVal.abs() / qty);
        if (qVal != null && qVal.isFinite) qList.add(qVal.abs() / qty);
        if (i != null && i.isFinite) iList.add(i.abs() / qty);
        if (pfVal != null && pfVal.isFinite) {
          pfList.add(pfVal.abs().clamp(0.0, 1.0));
        }
        if (dpfVal != null && dpfVal.isFinite) {
          dpfList.add(dpfVal.abs().clamp(0.0, 1.0));
        }
        if (icrest != null && icrest.isFinite && icrest > 0) {
          cfList.add(icrest);
        }
        if (ithd != null && ithd.isFinite && ithd >= 0) {
          thdIList.add(ithd);
        }
      }

      // Query current harmonics (H3..H15) in this plateau window
      final harmonics = _extractCurrentHarmonicsPct(
        db,
        startMs: win.startMs,
        endMs: win.endMs,
        phase: phase,
      );

      // Triplen Neutral Factor: k_N = 3 * sqrt(I_H3^2 + I_H9^2 + I_H15^2) / I_RMS
      double? kn;
      if (harmonics.isNotEmpty) {
        final h3 = (harmonics['h3'] ?? 0.0) / 100.0;
        final h9 = (harmonics['h9'] ?? 0.0) / 100.0;
        final h15 = (harmonics['h15'] ?? 0.0) / 100.0;
        kn = (3.0 * math.sqrt(h3 * h3 + h9 * h9 + h15 * h15)).clamp(0.0, 3.0);
        kn = _round3(kn);
      }

      final activeW = _round2(_percentile(pList, 95));
      final apparentVa = _round2(
        sList.isNotEmpty ? _percentile(sList, 95) : activeW,
      );
      final reactiveVar =
          qList.isNotEmpty ? _round2(_percentile(qList, 95)) : null;
      final currentA = _round3(_percentile(iList, 95));
      final pf = _round3(
        pfList.isNotEmpty
            ? _percentile(pfList, 50)
            : (apparentVa > 0 ? (activeW / apparentVa).clamp(0.0, 1.0) : 1.0),
      );

      return FixtureLoadState(
        activePowerW: activeW,
        apparentPowerVa: apparentVa,
        reactivePowerVar: reactiveVar,
        currentRmsA: currentA,
        powerFactor: pf,
        displacementPf:
            dpfList.isNotEmpty ? _round3(_percentile(dpfList, 50)) : null,
        crestFactor:
            cfList.isNotEmpty ? _round2(_percentile(cfList, 95)) : null,
        thdIPercent:
            thdIList.isNotEmpty ? _round2(_percentile(thdIList, 95)) : null,
        neutralFactorKn: kn,
        harmonicsIPercent: harmonics,
      );
    }

    final standbyState = effectiveRanges.containsKey(FixtureStateSlot.standby)
        ? extractSlot(effectiveRanges[FixtureStateSlot.standby]!)
        : null;
    final midState = effectiveRanges.containsKey(FixtureStateSlot.midLoad)
        ? extractSlot(effectiveRanges[FixtureStateSlot.midLoad]!)
        : null;
    final fullState = extractSlot(effectiveRanges[FixtureStateSlot.fullLoad]!);

    final meanV = vSamplesAll.isNotEmpty ? _round2(_mean(vSamplesAll)) : null;
    final meanF = fSamplesAll.isNotEmpty ? _round2(_mean(fSamplesAll)) : null;
    final bgThdV =
        thdVSamplesAll.isNotEmpty ? _round2(_mean(thdVSamplesAll)) : null;
    final band = meanV != null ? VoltageBand.fromMeasuredVoltage(meanV) : null;

    if (meanV != null && band == null) {
      warnings.add(
        'Measured voltage (${meanV.toStringAsFixed(1)} V) is outside standard '
        '110-120V, 230-240V, and 277V bands. Select a voltage band manually.',
      );
    }

    final nowUtc = DateTime.now().toUtc();
    final telemetry = FixtureStateTelemetry(
      supplyContext: FixtureStateSupplyContext(
        recordedAt: nowUtc,
        location: location?.trim().isEmpty == true ? null : location?.trim(),
        logger: logger?.trim().isEmpty == true ? null : logger?.trim(),
        measuredVoltageV: meanV,
        backgroundThdVPercent: bgThdV,
        fixtureQuantityAveraged: qty,
        notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
      ),
      standby: standbyState,
      midLoad: midState,
      fullLoad: fullState,
      updatedAt: nowUtc,
    );

    return SteadyStateExtractionResult(
      voltageBand: band,
      measuredVoltageV: meanV,
      measuredFrequencyHz: meanF,
      backgroundThdVPercent: bgThdV,
      telemetry: telemetry,
      plateaus: detected,
      warnings: warnings,
    );
  }

  /// Extracts cold-start inrush telemetry (Workflow B) from `event_waveforms`,
  /// falling back to `event_hcycle` or `trend_samples` peak current.
  static InrushExtractionResult extractInrush({
    required PscoutDatabase db,
    int? startUs,
    int? endUs,
    int fixtureQuantity = 1,
    String phase = 'L1',
    bool coldStartVerified = false,
    double? sourceImpedanceZsOhm,
    String? location,
    String? logger,
    String? notes,
  }) {
    final qty = fixtureQuantity.clamp(1, 64);
    final warnings = <String>[];
    final iCol = _waveCol('i', phase);
    final vCol = _waveCol('v', phase);

    // 1. Prefer high-resolution instantaneous waveform capture (`event_waveforms`)
    final waveSql = (startUs != null && endUs != null)
        ? 'SELECT timestamp_us, $iCol AS i_inst, $vCol AS v_inst FROM event_waveforms WHERE timestamp_us >= ? AND timestamp_us <= ? ORDER BY timestamp_us ASC'
        : 'SELECT timestamp_us, $iCol AS i_inst, $vCol AS v_inst FROM event_waveforms ORDER BY timestamp_us ASC';
    final waveRows = (startUs != null && endUs != null)
        ? db.rawDb.select(waveSql, [startUs, endUs])
        : db.rawDb.select(waveSql);

    final stats = db.getSummaryStats();
    double? measuredV = _pickPhaseVoltage(stats, phase);
    final measuredF = stats.freqMax != null && stats.freqMin != null
        ? (stats.freqMax! + stats.freqMin!) / 2.0
        : null;
    final halfCycleMs = (measuredF != null && measuredF > 55.0) ? 8.333 : 10.0;

    if (waveRows.length >= 10) {
      final tUs = <int>[];
      final iVals = <double>[];
      final vVals = <double>[];
      for (final r in waveRows) {
        final t = r['timestamp_us'] as int?;
        final i = (r['i_inst'] as num?)?.toDouble();
        final v = (r['v_inst'] as num?)?.toDouble();
        if (t != null && i != null && i.isFinite) {
          tUs.add(t);
          iVals.add(i / qty);
        }
        if (v != null && v.isFinite) vVals.add(v);
      }

      if (iVals.length >= 10) {
        // Compute RMS voltage from waveform if trend voltage wasn't present
        if (measuredV == null && vVals.isNotEmpty) {
          final sumSq = vVals.fold<double>(0.0, (a, v) => a + v * v);
          measuredV = _round2(math.sqrt(sumSq / vVals.length));
        }

        // Peak instantaneous current & index
        double iPeak = 0.0;
        int peakIdx = 0;
        for (var idx = 0; idx < iVals.length; idx++) {
          final mag = iVals[idx].abs();
          if (mag > iPeak) {
            iPeak = mag;
            peakIdx = idx;
          }
        }

        // Trigger point: first sample >= 10% of peak before peakIdx
        int trigIdx = 0;
        final trigThresh = iPeak * 0.10;
        for (var idx = 0; idx <= peakIdx; idx++) {
          if (iVals[idx].abs() >= trigThresh) {
            trigIdx = idx;
            break;
          }
        }
        final trigUs = tUs[trigIdx];

        // Pulse width t50 (ms): time where |i| >= 0.5 * iPeak
        final halfThresh = iPeak * 0.5;
        double t50Us = 0.0;
        for (var idx = 1; idx < iVals.length; idx++) {
          final dt = (tUs[idx] - tUs[idx - 1]).clamp(0, 50000);
          if (iVals[idx].abs() >= halfThresh) {
            t50Us += dt;
          }
        }
        final pulseWidthT50Ms = _round3(t50Us / 1000.0);

        // Max half-cycle RMS current
        double maxHalfCycleRms = 0.0;
        final halfWinUs = (halfCycleMs * 1000).round();
        for (var start = 0; start < iVals.length; start++) {
          final endLimit = tUs[start] + halfWinUs;
          double sumSq = 0.0;
          int count = 0;
          for (var j = start; j < iVals.length && tUs[j] <= endLimit; j++) {
            sumSq += iVals[j] * iVals[j];
            count++;
          }
          if (count >= 3) {
            final rms = math.sqrt(sumSq / count);
            if (rms > maxHalfCycleRms) maxHalfCycleRms = rms;
          }
        }

        // Thermal let-through I^2t over first 100ms from trigger
        double i2t = 0.0;
        final limit100msUs = trigUs + 100000;
        for (var idx = math.max(1, trigIdx); idx < iVals.length; idx++) {
          if (tUs[idx] > limit100msUs) break;
          final dtSec = ((tUs[idx] - tUs[idx - 1]).clamp(0, 50000)) / 1e6;
          final iMid = (iVals[idx] + iVals[idx - 1]) / 2.0;
          i2t += iMid * iMid * dtSec;
        }

        // 50-point 1ms envelope array from t = 0..49ms after trigger
        final envelope = List<double>.filled(50, 0.0);
        for (var idx = trigIdx; idx < iVals.length; idx++) {
          final relMs = (tUs[idx] - trigUs) ~/ 1000;
          if (relMs < 0) continue;
          if (relMs >= 50) break;
          final mag = iVals[idx].abs();
          if (mag > envelope[relMs]) {
            envelope[relMs] = _round3(mag);
          }
        }

        final band = measuredV != null
            ? VoltageBand.fromMeasuredVoltage(measuredV)
            : null;
        final nowUtc = DateTime.now().toUtc();
        return InrushExtractionResult(
          voltageBand: band,
          measuredVoltageV: measuredV,
          measuredFrequencyHz: measuredF,
          sourceDescription:
              'High-speed waveform capture (${iVals.length} samples on $phase)',
          warnings: warnings,
          telemetry: FixtureInrushTelemetry(
            supplyContext: FixtureInrushSupplyContext(
              recordedAt: nowUtc,
              location:
                  location?.trim().isEmpty == true ? null : location?.trim(),
              logger: logger?.trim().isEmpty == true ? null : logger?.trim(),
              measuredVoltageV: measuredV,
              sourceImpedanceZsOhm: sourceImpedanceZsOhm,
              coldStartVerified: coldStartVerified,
              fixtureQuantityAveraged: qty,
              notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
            ),
            iPeakA: _round2(iPeak),
            iRmsHalfCycleA: _round2(maxHalfCycleRms),
            pulseWidthT50Ms: pulseWidthT50Ms,
            i2t100msA2s: _round4(i2t),
            envelope50msA: envelope,
            updatedAt: nowUtc,
          ),
        );
      }
    }

    // 2. Fallback: 10ms half-cycle RMS (`event_hcycle`)
    final hcCol = _hcycleCol('i', phase);
    final hcRows = db.rawDb.select(
      'SELECT timestamp_us, $hcCol AS i_rms FROM event_hcycle ORDER BY timestamp_us ASC',
    );
    if (hcRows.isNotEmpty) {
      final tUs = <int>[];
      final rmsVals = <double>[];
      for (final r in hcRows) {
        final t = r['timestamp_us'] as int?;
        final v = (r['i_rms'] as num?)?.toDouble();
        if (t != null && v != null && v.isFinite) {
          tUs.add(t);
          rmsVals.add(v.abs() / qty);
        }
      }
      if (rmsVals.isNotEmpty) {
        final maxRms = rmsVals.reduce(math.max);
        final estPeak = maxRms * math.sqrt2;
        final peakIdx = rmsVals.indexOf(maxRms);
        final trigUs = tUs[peakIdx];
        double i2t = 0.0;
        for (var idx = peakIdx; idx < rmsVals.length; idx++) {
          if (tUs[idx] > trigUs + 100000) break;
          i2t += rmsVals[idx] * rmsVals[idx] * (halfCycleMs / 1000.0);
        }
        warnings.add(
          'Extracted from 10 ms half-cycle RMS (_hcycle); true sub-millisecond '
          'peak current may be higher than the √2 estimate.',
        );
        final band = measuredV != null
            ? VoltageBand.fromMeasuredVoltage(measuredV)
            : null;
        final nowUtc = DateTime.now().toUtc();
        return InrushExtractionResult(
          voltageBand: band,
          measuredVoltageV: measuredV,
          measuredFrequencyHz: measuredF,
          sourceDescription:
              'Half-cycle RMS envelope (${rmsVals.length} points on $phase)',
          warnings: warnings,
          telemetry: FixtureInrushTelemetry(
            supplyContext: FixtureInrushSupplyContext(
              recordedAt: nowUtc,
              location:
                  location?.trim().isEmpty == true ? null : location?.trim(),
              logger: logger?.trim().isEmpty == true ? null : logger?.trim(),
              measuredVoltageV: measuredV,
              sourceImpedanceZsOhm: sourceImpedanceZsOhm,
              coldStartVerified: coldStartVerified,
              fixtureQuantityAveraged: qty,
              notes: notes?.trim().isEmpty == true ? null : notes?.trim(),
            ),
            iPeakA: _round2(estPeak),
            iRmsHalfCycleA: _round2(maxRms),
            pulseWidthT50Ms: _round3(halfCycleMs),
            i2t100msA2s: _round4(i2t),
            envelope50msA: null,
            updatedAt: nowUtc,
          ),
        );
      }
    }

    throw StateError(
      'No waveform (_wave) or half-cycle (_hcycle) current data found in this study. '
      'Import a Fluke _wave or _hcycle capture to extract cold-start inrush.',
    );
  }

  // ==================== INTERNAL HELPERS ====================

  static Map<String, double> _extractCurrentHarmonicsPct(
    PscoutDatabase db, {
    required int startMs,
    required int endMs,
    required String phase,
  }) {
    const orders = [3, 5, 7, 9, 11, 13, 15];
    final result = <String, double>{};
    try {
      final spectrum = db.queryHarmonicSpectrum(
        startMs: startMs,
        endMs: endMs,
      );
      final phaseMap = spectrum.currentHarmonics[phase.toUpperCase()];
      if (phaseMap != null) {
        for (final order in orders) {
          final val = phaseMap[order];
          if (val != null && val.isFinite) {
            result['h$order'] = _round2(val.abs());
          }
        }
      }
    } catch (_) {
      // harmonics_3s may be empty or absent in minimal studies
    }
    return result;
  }

  static String _phaseCol(String prefix, String phase, String stat) {
    final p = phase.toUpperCase();
    final suffix = switch (p) {
      'L2' => 'l2',
      'L3' => 'l3',
      _ => 'l1',
    };
    return '${prefix}_${suffix}_$stat';
  }

  static String _phaseColSimple(String prefix, String phase) {
    final p = phase.toUpperCase();
    final suffix = switch (p) {
      'L2' => 'l2',
      'L3' => 'l3',
      _ => 'l1',
    };
    return '${prefix}_$suffix';
  }

  static String _waveCol(String prefix, String phase) {
    final p = phase.toUpperCase();
    final suffix = switch (p) {
      'L2' => 'l2',
      'L3' => 'l3',
      _ => 'l1',
    };
    return '${prefix}_$suffix';
  }

  static String _hcycleCol(String prefix, String phase) {
    final p = phase.toUpperCase();
    final suffix = switch (p) {
      'L2' => 'l2',
      'L3' => 'l3',
      _ => 'l1',
    };
    return '${prefix}_${suffix}_rms';
  }

  static double? _pickPhaseVoltage(StudySummaryStats stats, String phase) {
    return switch (phase.toUpperCase()) {
      'L2' => stats.vL2Avg ?? stats.vL1Avg,
      'L3' => stats.vL3Avg ?? stats.vL1Avg,
      _ => stats.vL1Avg ?? stats.vL2Avg ?? stats.vL3Avg,
    };
  }

  static double _mean(List<double> values) {
    if (values.isEmpty) return 0.0;
    return values.reduce((a, b) => a + b) / values.length;
  }

  static double _stdDev(List<double> values, double mean) {
    if (values.length < 2) return 0.0;
    double sumSq = 0.0;
    for (final v in values) {
      final d = v - mean;
      sumSq += d * d;
    }
    return math.sqrt(sumSq / values.length);
  }

  static double _percentile(List<double> values, double p) {
    if (values.isEmpty) return 0.0;
    final sorted = List<double>.of(values)..sort();
    final rank = (p / 100.0) * (sorted.length - 1);
    final lo = rank.floor();
    final hi = rank.ceil();
    if (lo == hi) return sorted[lo];
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - lo);
  }

  static double _round2(double v) => (v * 100).round() / 100.0;
  static double _round3(double v) => (v * 1000).round() / 1000.0;
  static double _round4(double v) => (v * 10000).round() / 10000.0;
}

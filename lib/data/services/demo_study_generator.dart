import 'dart:convert';
import 'dart:math' as math;

import '../../../domain/models/power_models.dart';
import '../database/pscout_database.dart';

/// Generates a realistic 4-hour 3-phase commercial/event venue power study
/// (14,400 1-second samples + planted PQ events + real synthetic 80 kHz waveforms
/// and 10 ms half-cycle RMS envelopes) for instant exploration and demos.
class DemoStudyGenerator {
  static void populateDemoStudy(PscoutDatabase db) {
    db.clearAllData();

    final baseStart = DateTime(2026, 5, 12, 12, 0, 0);
    final baseMs = baseStart.millisecondsSinceEpoch;
    const totalSeconds = 4 * 3600; // 4 hours @ 1s = 14,400 samples
    final rng = math.Random(42);

    // Planted incident times (offsets in seconds from 12:00:00)
    const dipSec = 5108; // 13:25:08 — HVAC/Dimmer inrush causing L2 dip to 196V
    const neutralSec = 8400; // 14:20:00 — Loose neutral / N-PE rise to 6.1V
    const harmonicSec = 11700; // 15:15:00 — LED wall / VFD THD-V burst + waveshape notch

    final rawDb = db.rawDb;
    final trendStmt = rawDb.prepare('''
      INSERT OR REPLACE INTO trend_samples (
        timestamp_ms, period_s, flagging_status,
        v_l1_avg, v_l1_min, v_l1_max,
        v_l2_avg, v_l2_min, v_l2_max,
        v_l3_avg, v_l3_min, v_l3_max,
        v_n_avg,  v_n_min,  v_n_max,
        i_l1_avg, i_l1_min, i_l1_max,
        i_l2_avg, i_l2_min, i_l2_max,
        i_l3_avg, i_l3_min, i_l3_max,
        i_n_avg,  i_n_min,  i_n_max,
        freq_avg, freq_min, freq_max,
        p_total_w, s_total_va, q_total_var,
        pf_total, dpf_total,
        vthd_l1, vthd_l2, vthd_l3,
        ithd_l1, ithd_l2, ithd_l3
      ) VALUES (
        ?, 1, '----',
        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?
      )
    ''');

    rawDb.execute('BEGIN');
    try {
      for (var s = 0; s < totalSeconds; s++) {
        final tsMs = baseMs + s * 1000;
        final slowWave = math.sin(s / 900.0) * 1.8;
        final jitter = (rng.nextDouble() - 0.5) * 0.6;

        double v1 = 232.4 + slowWave + jitter;
        double v2 = 231.1 + slowWave * 0.9 - jitter * 0.8;
        double v3 = 233.0 + slowWave * 1.1 + (rng.nextDouble() - 0.5) * 0.5;
        double vN = 0.85 + (rng.nextDouble() * 0.35);

        double i1 = 42.0 + math.sin(s / 300.0) * 8.0 + rng.nextDouble() * 2.0;
        double i2 = 46.5 + math.cos(s / 420.0) * 10.0 + rng.nextDouble() * 2.0;
        double i3 = 39.0 + math.sin(s / 600.0) * 6.0 + rng.nextDouble() * 1.8;
        double iN = 8.5 + rng.nextDouble() * 2.5;

        double freq = 50.00 + math.sin(s / 500.0) * 0.06 + (rng.nextDouble() - 0.5) * 0.03;
        double pf = 0.94 - (rng.nextDouble() * 0.03);
        double dpf = 0.97 - (rng.nextDouble() * 0.01);
        double vthd1 = 2.6 + rng.nextDouble() * 0.5;
        double vthd2 = 2.4 + rng.nextDouble() * 0.5;
        double vthd3 = 2.5 + rng.nextDouble() * 0.4;

        double v2Min = v2 - 0.4;
        double i2Max = i2 + 1.5;

        // Incident 1: Sharp Voltage Dip on L2 + inrush current spike
        if (s >= dipSec - 1 && s <= dipSec + 2) {
          if (s == dipSec) {
            v2Min = 196.4;
            v2 = 212.0;
            i2 = 118.0;
            i2Max = 184.5;
            vN = 2.9;
          } else {
            v2 -= 4.5;
            i2 += 18.0;
          }
        }

        // Incident 2: Elevated Neutral-to-Earth voltage & neutral current
        if (s >= neutralSec && s <= neutralSec + 900) {
          final env = math.sin(((s - neutralSec) / 900.0) * math.pi);
          vN = 1.1 + env * 5.0 + rng.nextDouble() * 0.4;
          iN = 12.0 + env * 44.0 + rng.nextDouble() * 3.0;
          v1 += env * 4.2;
          v3 -= env * 3.8;
        }

        // Incident 3: Harmonic distortion burst on L1 (LED wall / dimmer)
        if (s >= harmonicSec && s <= harmonicSec + 600) {
          final env = math.sin(((s - harmonicSec) / 600.0) * math.pi);
          vthd1 = 2.8 + env * 6.5 + rng.nextDouble() * 0.4;
          pf = 0.93 - env * 0.21; // drops to ~0.72 while DPF stays high!
          i1 += env * 22.0;
          iN += env * 26.0;
        }

        final sTotal = v1 * i1 + v2 * i2 + v3 * i3;
        final pTotal = sTotal * pf;
        final qTotal = math.sqrt((sTotal * sTotal - pTotal * pTotal).clamp(0, double.infinity));

        trendStmt.execute([
          tsMs,
          v1, v1 - 0.4, v1 + 0.4,
          v2, v2Min, v2 + 0.4,
          v3, v3 - 0.4, v3 + 0.4,
          vN, (vN - 0.2).clamp(0, 50), vN + 0.25,
          i1, i1 - 1.0, i1 + 1.2,
          i2, i2 - 1.0, i2Max,
          i3, i3 - 0.9, i3 + 1.1,
          iN, (iN - 0.8).clamp(0, 200), iN + 1.5,
          freq, freq - 0.02, freq + 0.02,
          pTotal, sTotal, qTotal,
          pf, dpf,
          vthd1, vthd2, vthd3,
          vthd1 * 2.4, vthd2 * 2.2, vthd3 * 2.1,
        ]);
      }

      // Insert Planted PQ Events + Synthetic Waveforms & Half-Cycle RMS
      final dipStartUs = (baseMs + dipSec * 1000) * 1000;
      final dipStopUs = dipStartUs + 380000; // 380 ms dip
      final waveStart1 = dipStartUs - 40000; // 40 ms pre-trigger
      final waveEnd1 = dipStartUs + 160000; // 200 ms total capture
      final rmsStart1 = dipStartUs - 500000;
      final rmsEnd1 = dipStopUs + 500000;

      rawDb.execute('''
        INSERT INTO pq_events (
          fluke_id, order_code, start_us, stop_us, duration_ms,
          event_type, channel_code, phases_label,
          absolute_value, depth, severity,
          wave_start_us, wave_end_us, rms_start_us, rms_end_us
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''', [
        1, '1.1', dipStartUs, dipStopUs, 380.0,
        'DIP', '--2--', 'L2',
        196.4, 33.6, 'HIGH',
        waveStart1, waveEnd1, rmsStart1, rmsEnd1,
      ]);

      // Generate synthetic 10ms Half-Cycle RMS for Event 1
      final hcStmt = rawDb.prepare('''
        INSERT INTO event_hcycle (table_index, timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n)
        VALUES (0, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');
      for (var t = rmsStart1; t <= rmsEnd1; t += 10000) {
        final inDip = t >= dipStartUs && t <= dipStopUs;
        final v2Rms = inDip ? 196.4 + (t - dipStartUs) / 380000.0 * 12.0 : 231.2;
        final i2Rms = inDip ? 184.5 - (t - dipStartUs) / 380000.0 * 80.0 : 46.8;
        hcStmt.execute([t, 232.3, v2Rms, 233.1, inDip ? 2.9 : 0.9, 42.1, i2Rms, 39.2, inDip ? 18.4 : 8.6]);
      }
      hcStmt.close();

      // Generate synthetic high-speed AC Sine Wave capture for Event 1 (~10 kHz for crisp demo)
      final wStmt = rawDb.prepare('''
        INSERT INTO event_waveforms (table_index, timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n)
        VALUES (0, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''');
      const omega = 2.0 * math.pi * 50.0; // 50 Hz
      for (var t = waveStart1; t <= waveEnd1; t += 200) {
        final sec = (t - waveStart1) / 1e6;
        final inDip = t >= dipStartUs && t <= dipStopUs;
        final amp1 = 232.3 * math.sqrt2;
        final amp2 = (inDip ? 196.4 : 231.2) * math.sqrt2;
        final amp3 = 233.1 * math.sqrt2;
        final v1Inst = amp1 * math.sin(omega * sec);
        final v2Inst = amp2 * math.sin(omega * sec - 2 * math.pi / 3);
        final v3Inst = amp3 * math.sin(omega * sec + 2 * math.pi / 3);
        final vNInst = (inDip ? 3.5 : 1.1) * math.sin(omega * sec * 3);
        final i2Inst = (inDip ? 184.0 : 46.8) * math.sqrt2 * math.sin(omega * sec - 2 * math.pi / 3 - 0.35);
        wStmt.execute([t, v1Inst, v2Inst, v3Inst, vNInst, 42.0 * math.sqrt2 * math.sin(omega * sec), i2Inst, 39.0 * math.sqrt2 * math.sin(omega * sec + 2 * math.pi / 3), 8.5 * math.sin(omega * sec * 3)]);
      }

      // Event 2: Waveshape notch during Harmonic burst
      final notchStartUs = (baseMs + (harmonicSec + 180) * 1000) * 1000;
      final notchStopUs = notchStartUs + 14000;
      final waveStart2 = notchStartUs - 20000;
      final waveEnd2 = notchStartUs + 60000;
      rawDb.execute('''
        INSERT INTO pq_events (
          fluke_id, order_code, start_us, stop_us, duration_ms,
          event_type, channel_code, phases_label,
          absolute_value, depth, severity,
          wave_start_us, wave_end_us, rms_start_us, rms_end_us
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''', [
        2, '2', notchStartUs, notchStopUs, 14.0,
        'WAVESHAPE', '-1---', 'L1',
        294.2, 36.0, 'MEDIUM',
        waveStart2, waveEnd2, null, null,
      ]);

      for (var t = waveStart2; t <= waveEnd2; t += 100) {
        final sec = (t - waveStart2) / 1e6;
        final inNotch = (t - notchStartUs).abs() < 4000;
        var v1Inst = 232.0 * math.sqrt2 * math.sin(omega * sec) +
            18.0 * math.sin(3 * omega * sec) +
            12.0 * math.sin(5 * omega * sec);
        if (inNotch) {
          v1Inst *= 0.62; // visible commutation notch!
        }
        final v2Inst = 231.0 * math.sqrt2 * math.sin(omega * sec - 2 * math.pi / 3);
        final v3Inst = 233.0 * math.sqrt2 * math.sin(omega * sec + 2 * math.pi / 3);
        wStmt.execute([t, v1Inst, v2Inst, v3Inst, 2.2 * math.sin(3 * omega * sec), 62.0 * math.sqrt2 * math.sin(omega * sec), 46.0 * math.sqrt2 * math.sin(omega * sec - 2 * math.pi / 3), 39.0 * math.sqrt2 * math.sin(omega * sec + 2 * math.pi / 3), 24.0 * math.sin(3 * omega * sec)]);
      }
      wStmt.close();

      // Synthetic Harmonics (H1..H50) & Supraharmonics (2.1-30 kHz) for Demo Mode
      final vSpec = <String, Map<String, double>>{};
      final iSpec = <String, Map<String, double>>{};
      for (final ph in ['L1', 'L2', 'L3']) {
        final boost = ph == 'L1' ? 1.45 : 1.0;
        final vm = <String, double>{'1': 231.5};
        final im = <String, double>{'1': 44.0};
        for (var h = 2; h <= 50; h++) {
          double vVal = 0.08;
          double iVal = 0.12;
          if (h == 3) {
            vVal = 6.8 * boost;
            iVal = 11.4 * boost;
          } else if (h == 5) {
            vVal = 8.9 * boost;
            iVal = 14.2 * boost;
          } else if (h == 7) {
            vVal = 5.2 * boost;
            iVal = 8.1 * boost;
          } else if (h == 9) {
            vVal = 3.1 * boost;
            iVal = 5.4 * boost;
          } else if (h == 11 || h == 13) {
            vVal = 2.4 * boost;
            iVal = 3.8 * boost;
          } else if (h.isOdd && h <= 25) {
            vVal = (12.0 / h) * boost;
            iVal = (18.0 / h) * boost;
          }
          vm['$h'] = vVal;
          im['$h'] = iVal;
        }
        vSpec[ph] = vm;
        iSpec[ph] = im;
      }
      rawDb.execute('''
        INSERT OR REPLACE INTO harmonics_3s
        (timestamp_ms, vthc_l1, vthc_l2, vthc_l3, ithc_l1, ithc_l2, ithc_l3, v_spectrum_json, i_spectrum_json)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''', [
        baseMs + harmonicSec * 1000,
        14.8, 9.6, 9.2,
        24.5, 16.2, 15.1,
        jsonEncode(vSpec),
        jsonEncode(iSpec),
      ]);

      final vSupra = <String, Map<String, double>>{};
      final iSupra = <String, Map<String, double>>{};
      for (final ph in ['L1', 'L2', 'L3']) {
        final vm = <String, double>{};
        final im = <String, double>{};
        for (var hz = 2100; hz <= 10000; hz += 400) {
          // Simulate LED driver / SMPS switching peak around 4.5 kHz & 8.1 kHz
          final peak1 = math.exp(-math.pow((hz - 4500) / 700, 2)) * (ph == 'L1' ? 1.85 : 0.9);
          final peak2 = math.exp(-math.pow((hz - 8100) / 900, 2)) * (ph == 'L1' ? 1.25 : 0.6);
          vm['$hz'] = 0.08 + peak1 + peak2;
          im['$hz'] = 0.05 + (peak1 + peak2) * 0.45;
        }
        for (var hz = 12000; hz <= 30000; hz += 2000) {
          final peak3 = math.exp(-math.pow((hz - 16000) / 2500, 2)) * 1.4;
          vm['$hz'] = 0.06 + peak3;
          im['$hz'] = 0.04 + peak3 * 0.35;
        }
        vSupra[ph] = vm;
        iSupra[ph] = im;
      }
      rawDb.execute('''
        INSERT OR REPLACE INTO supraharmonics (timestamp_ms, v_bands_json, i_bands_json)
        VALUES (?, ?, ?)
      ''', [
        baseMs + harmonicSec * 1000,
        jsonEncode(vSupra),
        jsonEncode(iSupra),
      ]);

      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      trendStmt.close();
    }

    db.saveProjectMeta(
      const ProjectMeta(
        siteName: 'Demo — Main Hall 3-Phase Distro',
        studyName: 'DemoVenue.001',
        serialNumber: 'DEMO-1775',
        standardId: 'en50160_230_50',
        presentPhases: ['L1', 'L2', 'L3', 'N'],
        notes:
            'Simulated 4-hour commercial/event venue recording with 3 planted power issues: '
            '(1) L2 Voltage Dip at 13:25:08 with 80 kHz waveform, (2) Loose Neutral N-PE rise at 14:20, '
            'and (3) Harmonic/Waveshape distortion burst at 15:15.',
      ),
    );
    db.recordImportedFile(
      filename: 'DemoVenue.001_trend.txt (Synthetic)',
      category: FlukeFileCategory.trend,
      startTimeMs: baseMs,
      endTimeMs: baseMs + totalSeconds * 1000,
      rowCount: totalSeconds,
    );
    db.recordImportedFile(
      filename: 'DemoVenue.001_event.txt (Synthetic)',
      category: FlukeFileCategory.event,
      startTimeMs: baseMs,
      endTimeMs: baseMs + totalSeconds * 1000,
      rowCount: 2,
    );
  }
}

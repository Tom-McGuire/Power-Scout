import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../domain/models/power_models.dart';
import '../../database/pscout_database.dart';
import 'fluke_file_classifier.dart';

class ImportResult {
  final FlukeFileCategory category;
  final String filename;
  final int rowsImported;
  final int rowsSkipped;
  final int? startTimeMs;
  final int? endTimeMs;
  final List<String> detectedPhases;

  const ImportResult({
    required this.category,
    required this.filename,
    required this.rowsImported,
    required this.rowsSkipped,
    this.startTimeMs,
    this.endTimeMs,
    this.detectedPhases = const [],
  });
}

/// Resilient streaming importer for Fluke Energy Analyze Plus `.txt`/`.csv` files.
class FlukeCsvParser {
  /// Returns `true` when a Fluke CSV timestamp column header explicitly
  /// denotes UTC (e.g. `Start(UTC)`, `Stop(UTC)`, `Time(UTC)`, `Time_Voltage_L1(UTC)`).
  static bool isUtcHeader(String header) =>
      header.toUpperCase().contains('(UTC)');

  static final RegExp _explicitTzRegex = RegExp(r'(?:[Zz]|[+-]\d{2}:?\d{2})$');

  /// Parses a timestamp like `2026-05-12 13:29:32.004421` or `2026-05-12 13:29:32.004`
  /// into epoch microseconds. Returns null on malformed input.
  ///
  /// When [isUtc] is `true` and [raw] does not already carry an explicit timezone
  /// suffix (`Z` or `±HH:MM`), the timestamp is parsed as UTC regardless of the
  /// host machine's local timezone or DST rules.
  static int? parseTimestampUs(String raw, {bool isUtc = false}) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    try {
      // Replace space between date and time with 'T' for DateTime.parse
      final normalized = s.length > 10 && s[10] == ' '
          ? '${s.substring(0, 10)}T${s.substring(11)}'
          : s;
      final toParse =
          (isUtc && !_explicitTzRegex.hasMatch(normalized))
              ? '${normalized}Z'
              : normalized;
      final dt = DateTime.parse(toParse);
      return dt.microsecondsSinceEpoch;
    } catch (_) {
      return null;
    }
  }

  /// Parses a numeric field, treating `nan`, `inf`, `-inf`, and empty strings as null.
  static double? parseNum(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;
    final lower = s.toLowerCase();
    if (lower == 'nan' || lower == 'inf' || lower == '-inf' || lower == 'null') {
      return null;
    }
    final v = double.tryParse(s);
    if (v == null || !v.isFinite) return null;
    return v;
  }

  /// Imports a classified Fluke file into [db].
  static Future<ImportResult> importFile({
    required PscoutDatabase db,
    required String filePath,
    required FlukeFileCategory category,
    void Function(String status)? onProgress,
  }) async {
    final file = File(filePath);
    final filename = p.basename(filePath);
    if (!file.existsSync()) {
      return ImportResult(
        category: category,
        filename: filename,
        rowsImported: 0,
        rowsSkipped: 0,
      );
    }

    onProgress?.call('Importing $filename...');

    switch (category) {
      case FlukeFileCategory.trend:
        return _importTrend(db, file, filename);
      case FlukeFileCategory.event:
        return _importEvents(db, file, filename);
      case FlukeFileCategory.hcycle:
        return _importHcycle(db, file, filename);
      case FlukeFileCategory.wave:
        return _importWave(db, file, filename);
      case FlukeFileCategory.transient:
        return _importTransients(db, file, filename);
      case FlukeFileCategory.demand:
        return _importDemand(db, file, filename);
      case FlukeFileCategory.pqFreq10s:
        return _importFreq10s(db, file, filename);
      case FlukeFileCategory.pq:
        return _importPqSummary(db, file, filename);
      case FlukeFileCategory.pqHarm3s:
        return _importHarmonics3s(db, file, filename);
      case FlukeFileCategory.pqSupraHarm:
        return _importSupraharmonics(db, file, filename);
      default:
        // Optional interharmonics files
        return ImportResult(
          category: category,
          filename: filename,
          rowsImported: 0,
          rowsSkipped: 0,
        );
    }
  }

  static Future<ImportResult> _importTrend(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    List<String> phases = const [];
    int startIdx = -1;
    bool isUtc = false;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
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
        ithd_l1, ithd_l2, ithd_l3,
        v_crest_l1, v_crest_l2, v_crest_l3,
        i_crest_l1, i_crest_l2, i_crest_l3,
        v_dc_l1, v_dc_l2, v_dc_l3,
        k_factor_l1, k_factor_l2, k_factor_l3
      ) VALUES (
        ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?,
        ?, ?, ?, ?, ?, ?
      )
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (startIdx == -1 &&
                (headers[i] == 'Start' || headers[i].startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
          }
          phases = FlukeFileClassifier.detectPhasesFromHeaders(headers);
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        String? getStr(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parts[idx].trim();
        }

        double? firstOf(List<String> names) {
          for (final n in names) {
            final v = get(n);
            if (v != null) return v;
          }
          return null;
        }

        // Compute total power from Total column or sum of phases if Total is absent
        final pTotal = firstOf(['PowerP_Total_avg', 'PowerP_Sum_avg']) ??
            _sumNonNull([
              get('PowerP_L1_avg'),
              get('PowerP_L2_avg'),
              get('PowerP_L3_avg'),
            ]);
        final sTotal = firstOf(['PowerS_Total_avg', 'PowerS_Sum_avg']) ??
            _sumNonNull([
              get('PowerS_L1_avg'),
              get('PowerS_L2_avg'),
              get('PowerS_L3_avg'),
            ]);
        final qTotal = firstOf(['PowerQfund_Total_avg', 'PowerN_Total_avg']) ??
            _sumNonNull([
              get('PowerQfund_L1_avg'),
              get('PowerQfund_L2_avg'),
              get('PowerQfund_L3_avg'),
            ]);

        final pfTotal = firstOf([
          'PfCapInd_Total_avg',
          'PfFwdRev_Total_avg',
          'PfCapInd_L1_avg',
          'PfCapInd_L2_avg',
        ]);
        final dpfTotal = firstOf([
          'dPfCapInd_Total_avg',
          'dPfFwdRev_Total_avg',
          'dPfCapInd_L1_avg',
          'dPfCapInd_L2_avg',
        ]);

        stmt.execute([
          tsMs,
          int.tryParse(getStr('Trend_Period') ?? ''),
          getStr('FlaggingStatus'),
          get('Vrms_L1N_avg'), get('Vrms_L1N_min'), get('Vrms_L1N_max'),
          get('Vrms_L2N_avg'), get('Vrms_L2N_min'), get('Vrms_L2N_max'),
          get('Vrms_L3N_avg'), get('Vrms_L3N_min'), get('Vrms_L3N_max'),
          get('Vrms_N_avg'), get('Vrms_N_min'), get('Vrms_N_max'),
          get('Irms_L1_avg'), get('Irms_L1_min'), get('Irms_L1_max'),
          get('Irms_L2_avg'), get('Irms_L2_min'), get('Irms_L2_max'),
          get('Irms_L3_avg'), get('Irms_L3_min'), get('Irms_L3_max'),
          get('Irms_N_avg'), get('Irms_N_min'), get('Irms_N_max'),
          get('Frequency_avg'), get('Frequency_min'), get('Frequency_max'),
          pTotal, sTotal, qTotal,
          pfTotal, dpfTotal,
          firstOf(['Vthd_L1N_avg', 'Vthd_L1_avg']),
          firstOf(['Vthd_L2N_avg', 'Vthd_L2_avg']),
          firstOf(['Vthd_L3N_avg', 'Vthd_L3_avg']),
          get('Ithd_L1_avg'), get('Ithd_L2_avg'), get('Ithd_L3_avg'),
          firstOf(['VCrestFactor_L1N_avg', 'VCrestFactor_L1_avg', 'VCrestFactor_L1N']),
          firstOf(['VCrestFactor_L2N_avg', 'VCrestFactor_L2_avg', 'VCrestFactor_L2N']),
          firstOf(['VCrestFactor_L3N_avg', 'VCrestFactor_L3_avg', 'VCrestFactor_L3N']),
          firstOf(['ICrestFactor_L1_avg', 'ICrestFactor_L1']),
          firstOf(['ICrestFactor_L2_avg', 'ICrestFactor_L2']),
          firstOf(['ICrestFactor_L3_avg', 'ICrestFactor_L3']),
          firstOf(['Vdirect_L1N_avg', 'Vdirect_L1_avg']),
          firstOf(['Vdirect_L2N_avg', 'Vdirect_L2_avg']),
          firstOf(['Vdirect_L3N_avg', 'Vdirect_L3_avg']),
          get('K-Factor_L1_avg'), get('K-Factor_L2_avg'), get('K-Factor_L3_avg'),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.trend,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.trend,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      detectedPhases: phases,
    );
  }

  static Future<ImportResult> _importEvents(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int startIdx = -1;
    bool isUtc = false;
    int stopIdx = -1;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT INTO pq_events (
        fluke_id, order_code, start_us, stop_us, duration_ms,
        event_type, channel_code, phases_label,
        absolute_value, depth, severity,
        wave_start_us, wave_end_us, rms_start_us, rms_end_us,
        transient_start_us, transient_end_us
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (startIdx == -1 &&
                (headers[i] == 'Start' || headers[i].startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
            if (stopIdx == -1 &&
                (headers[i] == 'Stop' || headers[i].startsWith('Stop('))) {
              stopIdx = i;
              if (isUtcHeader(headers[i])) isUtc = true;
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final startUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        final stopUs = (stopIdx >= 0 && stopIdx < parts.length)
            ? (parseTimestampUs(parts[stopIdx], isUtc: isUtc) ?? startUs)
            : startUs;
        if (startUs == null || stopUs == null) {
          skipped++;
          continue;
        }

        String getStr(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return '';
          return parts[idx].trim();
        }

        final durationMs = ((stopUs - startUs).abs()) / 1000.0;
        final channelCode = getStr('channel');
        final startMs = startUs ~/ 1000;
        final stopMs = stopUs ~/ 1000;
        minMs = (minMs == null || startMs < minMs) ? startMs : minMs;
        maxMs = (maxMs == null || stopMs > maxMs) ? stopMs : maxMs;

        stmt.execute([
          int.tryParse(getStr('ID')),
          getStr('order'),
          startUs,
          stopUs,
          durationMs,
          getStr('type').isEmpty ? 'UNKNOWN' : getStr('type'),
          channelCode,
          FlukeFileClassifier.decodeChannelCode(channelCode),
          parseNum(getStr('absolute_value')),
          parseNum(getStr('depth')),
          getStr('severity').isEmpty ? 'NOT_SPECIFIED' : getStr('severity'),
          parseTimestampUs(getStr('wave_start'), isUtc: isUtc),
          parseTimestampUs(getStr('wave_end'), isUtc: isUtc),
          parseTimestampUs(getStr('rms_start'), isUtc: isUtc),
          parseTimestampUs(getStr('rms_end'), isUtc: isUtc),
          parseTimestampUs(getStr('transient_start'), isUtc: isUtc),
          parseTimestampUs(getStr('transient_end'), isUtc: isUtc),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.event,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.event,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importHcycle(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    return _importWaveformTable(
      db: db,
      file: file,
      filename: filename,
      tableName: 'event_hcycle',
      category: FlukeFileCategory.hcycle,
    );
  }

  static Future<ImportResult> _importWave(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    return _importWaveformTable(
      db: db,
      file: file,
      filename: filename,
      tableName: 'event_waveforms',
      category: FlukeFileCategory.wave,
    );
  }

  static Future<ImportResult> _importWaveformTable({
    required PscoutDatabase db,
    required File file,
    required String filename,
    required String tableName,
    required FlukeFileCategory category,
  }) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int timeIdx = -1;
    bool isUtc = false;
    int tableIdxCol = -1;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT INTO $tableName
      (table_index, timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');

    // Smart stride decimation for huge >40 MB waveform/hcycle files
    // (e.g., 1.2 GB Lumen 2 wave.txt) so imports stay fast & compact while
    // preserving every event capture's shape.
    final sizeBytes = file.lengthSync();
    final stride = sizeBytes > 40 * 1024 * 1024
        ? (sizeBytes / (25 * 1024 * 1024)).ceil().clamp(2, 64)
        : 1;
    int dataRowIdx = 0;

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (headers[i] == 'TableIndex') tableIdxCol = i;
            if (timeIdx == -1 &&
                (headers[i] == 'Time' ||
                    headers[i].startsWith('Time(') ||
                    headers[i].startsWith('Time_Voltage_'))) {
              timeIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
          }
          continue;
        }

        dataRowIdx++;
        if (stride > 1 && (dataRowIdx % stride) != 1) {
          continue;
        }

        if (timeIdx < 0 || timeIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[timeIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        final tblIdx = (tableIdxCol >= 0 && tableIdxCol < parts.length)
            ? (int.tryParse(parts[tableIdxCol].trim()) ?? 0)
            : 0;

        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        stmt.execute([
          tblIdx,
          tsUs,
          get('Voltage_L1'),
          get('Voltage_L2'),
          get('Voltage_L3'),
          get('Voltage_N'),
          get('Current_L1'),
          get('Current_L2'),
          get('Current_L3'),
          get('Current_N'),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: category,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: category,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importTransients(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int timeIdx = -1;
    bool isUtc = false;
    int tableIdxCol = -1;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    // Smart stride decimation for huge 1MHz transient files (134MB–235MB+)
    final sizeBytes = file.lengthSync();
    final stride = sizeBytes > 25 * 1024 * 1024
        ? (sizeBytes / (18 * 1024 * 1024)).ceil().clamp(2, 64)
        : 1;
    int dataRowIdx = 0;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT INTO event_transients
      (table_index, timestamp_us, v_l1, v_l2, v_l3, v_n)
      VALUES (?, ?, ?, ?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (headers[i] == 'TableIndex') tableIdxCol = i;
            if (timeIdx == -1 &&
                (headers[i] == 'Time' || headers[i].startsWith('Time('))) {
              timeIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
          }
          continue;
        }

        dataRowIdx++;
        if (stride > 1 && (dataRowIdx % stride) != 1) {
          continue;
        }

        if (timeIdx < 0 || timeIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[timeIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        final tblIdx = (tableIdxCol >= 0 && tableIdxCol < parts.length)
            ? (int.tryParse(parts[tableIdxCol].trim()) ?? 0)
            : 0;
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        stmt.execute([
          tblIdx,
          tsUs,
          get('Voltage_L1'),
          get('Voltage_L2'),
          get('Voltage_L3'),
          get('Voltage_N'),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.transient,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.transient,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importDemand(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int startIdx = -1;
    bool isUtc = false;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT OR REPLACE INTO demand_samples
      (timestamp_ms, period_s, v_l1_avg, v_l2_avg, v_l3_avg,
       i_l1_avg, i_l2_avg, i_l3_avg,
       active_energy_total, apparent_energy_total, non_active_energy_total)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (startIdx == -1 &&
                (headers[i] == 'Start' || headers[i].startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        final periodIdx = col['Demand_Period'];
        final periodS = (periodIdx != null && periodIdx < parts.length)
            ? int.tryParse(parts[periodIdx].trim())
            : null;

        stmt.execute([
          tsMs,
          periodS,
          get('Vrms_L1N_avg'),
          get('Vrms_L2N_avg'),
          get('Vrms_L3N_avg'),
          get('Irms_L1_avg'),
          get('Irms_L2_avg'),
          get('Irms_L3_avg'),
          get('ActiveEnergy_Total_avg'),
          get('ApparentEnergy_Total_avg'),
          get('NonActiveEnergy_Total_avg'),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.demand,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.demand,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importFreq10s(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    int startIdx = -1;
    bool isUtc = false;
    int flagIdx = -1;
    int freqIdx = -1;
    bool headerParsed = false;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare(
      'INSERT OR REPLACE INTO freq_10s (timestamp_ms, flagging_status, freq_avg) VALUES (?, ?, ?)',
    );

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (!headerParsed) {
          headerParsed = true;
          for (var i = 0; i < parts.length; i++) {
            final h = parts[i].replaceFirst('\uFEFF', '').trim();
            if (startIdx == -1 && (h == 'Start' || h.startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(h);
            } else if (h == 'FlaggingStatus') {
              flagIdx = i;
            } else if (h == 'Frequency_avg') {
              freqIdx = i;
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        stmt.execute([
          tsMs,
          (flagIdx >= 0 && flagIdx < parts.length) ? parts[flagIdx].trim() : null,
          (freqIdx >= 0 && freqIdx < parts.length) ? parseNum(parts[freqIdx]) : null,
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.pqFreq10s,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.pqFreq10s,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importPqSummary(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int startIdx = -1;
    bool isUtc = false;
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT OR REPLACE INTO pq_summary_10m
      (timestamp_ms, flagging_status, pst_l1, pst_l2, pst_l3, plt_l1, plt_l2, plt_l3,
       over_dev_l1, over_dev_l2, over_dev_l3, under_dev_l1, under_dev_l2, under_dev_l3, harmonics_json)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            col[headers[i]] = i;
            if (startIdx == -1 &&
                (headers[i] == 'Start' || headers[i].startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(headers[i]);
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        String? getStr(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parts[idx].trim();
        }

        stmt.execute([
          tsMs,
          getStr('FlaggingStatus'),
          get('FlickerPst_L1N'), get('FlickerPst_L2N'), get('FlickerPst_L3N'),
          get('FlickerPlt_L1N'), get('FlickerPlt_L2N'), get('FlickerPlt_L3N'),
          get('OverDeviationVoltage_L1N'),
          get('OverDeviationVoltage_L2N'),
          get('OverDeviationVoltage_L3N'),
          get('UnderDeviationVoltage_L1N'),
          get('UnderDeviationVoltage_L2N'),
          get('UnderDeviationVoltage_L3N'),
          null,
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.pq,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.pq,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importHarmonics3s(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    Map<String, int>? col;
    int startIdx = -1;
    bool isUtc = false;
    // Pre-indexed harmonic column lookup: phase -> order -> colIndex
    final vHarmCols = <String, Map<int, int>>{};
    final iHarmCols = <String, Map<int, int>>{};
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final vHarmRe = RegExp(r'^Vharm_H(\d+)_(L[123]|N)N?_avg$');
    final iHarmRe = RegExp(r'^Iharm_H(\d+)_(L[123]|N)_avg$');

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT OR REPLACE INTO harmonics_3s
      (timestamp_ms, vthc_l1, vthc_l2, vthc_l3, ithc_l1, ithc_l2, ithc_l3, v_spectrum_json, i_spectrum_json)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (col == null) {
          final headers = parts
              .map((h) => h.replaceFirst('\uFEFF', '').trim())
              .toList();
          col = <String, int>{};
          for (var i = 0; i < headers.length; i++) {
            final h = headers[i];
            col[h] = i;
            if (startIdx == -1 && (h == 'Start' || h.startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(h);
            }
            final vm = vHarmRe.firstMatch(h);
            if (vm != null) {
              final ord = int.tryParse(vm.group(1)!) ?? 0;
              final ph = vm.group(2)!;
              if (ord >= 1 && ord <= 50) {
                (vHarmCols[ph] ??= <int, int>{})[ord] = i;
              }
            }
            final im = iHarmRe.firstMatch(h);
            if (im != null) {
              final ord = int.tryParse(im.group(1)!) ?? 0;
              final ph = im.group(2)!;
              if (ord >= 1 && ord <= 50) {
                (iHarmCols[ph] ??= <int, int>{})[ord] = i;
              }
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        double? get(String name) {
          final idx = col![name];
          if (idx == null || idx >= parts.length) return null;
          return parseNum(parts[idx]);
        }

        Map<String, Map<String, double>> buildSpec(
          Map<String, Map<int, int>> map,
        ) {
          final out = <String, Map<String, double>>{};
          for (final entry in map.entries) {
            final inner = <String, double>{};
            for (final ordEntry in entry.value.entries) {
              final idx = ordEntry.value;
              if (idx < parts.length) {
                final val = parseNum(parts[idx]);
                if (val != null) inner[ordEntry.key.toString()] = val;
              }
            }
            if (inner.isNotEmpty) out[entry.key] = inner;
          }
          return out;
        }

        stmt.execute([
          tsMs,
          get('Vthc50_L1N_avg'),
          get('Vthc50_L2N_avg'),
          get('Vthc50_L3N_avg'),
          get('Ithc50_L1_avg'),
          get('Ithc50_L2_avg'),
          get('Ithc50_L3_avg'),
          jsonEncode(buildSpec(vHarmCols)),
          jsonEncode(buildSpec(iHarmCols)),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.pqHarm3s,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.pqHarm3s,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static Future<ImportResult> _importSupraharmonics(
    PscoutDatabase db,
    File file,
    String filename,
  ) async {
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    bool headerParsed = false;
    int startIdx = -1;
    bool isUtc = false;
    final vCols = <String, Map<int, int>>{};
    final iCols = <String, Map<int, int>>{};
    int imported = 0;
    int skipped = 0;
    int? minMs;
    int? maxMs;

    final vRe = RegExp(r'^V(?:low|high)Supraharm_(\d+)Hz_(L[123]|N)_avg$');
    final iRe = RegExp(r'^I(?:low|high)Supraharm_(\d+)Hz_(L[123]|N)_avg$');

    final rawDb = db.rawDb;
    final stmt = rawDb.prepare('''
      INSERT OR REPLACE INTO supraharmonics (timestamp_ms, v_bands_json, i_bands_json)
      VALUES (?, ?, ?)
    ''');

    rawDb.execute('BEGIN');
    try {
      await for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final parts = line.split(',');

        if (!headerParsed) {
          headerParsed = true;
          for (var i = 0; i < parts.length; i++) {
            final h = parts[i].replaceFirst('\uFEFF', '').trim();
            if (startIdx == -1 && (h == 'Start' || h.startsWith('Start('))) {
              startIdx = i;
              isUtc = isUtcHeader(h);
            }
            final vm = vRe.firstMatch(h);
            if (vm != null) {
              final hz = int.tryParse(vm.group(1)!) ?? 0;
              final ph = vm.group(2)!;
              if (hz > 0) (vCols[ph] ??= <int, int>{})[hz] = i;
            }
            final im = iRe.firstMatch(h);
            if (im != null) {
              final hz = int.tryParse(im.group(1)!) ?? 0;
              final ph = im.group(2)!;
              if (hz > 0) (iCols[ph] ??= <int, int>{})[hz] = i;
            }
          }
          continue;
        }

        if (startIdx < 0 || startIdx >= parts.length) {
          skipped++;
          continue;
        }
        final tsUs = parseTimestampUs(parts[startIdx], isUtc: isUtc);
        if (tsUs == null) {
          skipped++;
          continue;
        }
        final tsMs = tsUs ~/ 1000;
        minMs = (minMs == null || tsMs < minMs) ? tsMs : minMs;
        maxMs = (maxMs == null || tsMs > maxMs) ? tsMs : maxMs;

        Map<String, Map<String, double>> buildBands(
          Map<String, Map<int, int>> map,
        ) {
          final out = <String, Map<String, double>>{};
          for (final entry in map.entries) {
            final inner = <String, double>{};
            for (final hzEntry in entry.value.entries) {
              final idx = hzEntry.value;
              if (idx < parts.length) {
                final val = parseNum(parts[idx]);
                if (val != null) inner[hzEntry.key.toString()] = val;
              }
            }
            if (inner.isNotEmpty) out[entry.key] = inner;
          }
          return out;
        }

        stmt.execute([
          tsMs,
          jsonEncode(buildBands(vCols)),
          jsonEncode(buildBands(iCols)),
        ]);
        imported++;
      }
      rawDb.execute('COMMIT');
    } catch (_) {
      rawDb.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }

    db.recordImportedFile(
      filename: filename,
      category: FlukeFileCategory.pqSupraHarm,
      startTimeMs: minMs,
      endTimeMs: maxMs,
      rowCount: imported,
    );

    return ImportResult(
      category: FlukeFileCategory.pqSupraHarm,
      filename: filename,
      rowsImported: imported,
      rowsSkipped: skipped,
      startTimeMs: minMs,
      endTimeMs: maxMs,
    );
  }

  static double? _sumNonNull(List<double?> values) {
    double sum = 0;
    bool any = false;
    for (final v in values) {
      if (v != null) {
        sum += v;
        any = true;
      }
    }
    return any ? sum : null;
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../domain/models/power_models.dart';

/// Self-contained SQLite 3 database engine backing every `.pscout` project file.
class PscoutDatabase {
  Database? _db;
  String? _activePath;
  bool _isTempWorkingCopy = false;

  bool get isOpen => _db != null;
  String? get activePath => _activePath;
  bool get isTempWorkingCopy => _isTempWorkingCopy;

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw StateError('PscoutDatabase is not open.');
    }
    return db;
  }

  /// Resolves the canonical Power Scout data directory via [SuitePaths]
  /// (honoring `--data-dir` and `SCOUT_DATA_DIR`).
  static String defaultStudiesDirectory() {
    final dir = Directory(p.join(SuitePaths.rootDataDir(), 'power_scout'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  /// Opens a fresh temporary working database for a new unsaved study.
  void openNewWorkingSession() {
    close();
    final workDir = SuitePaths.isSandboxed()
        ? Directory(p.join(defaultStudiesDirectory(), 'working'))
        : Directory.systemTemp;
    if (!workDir.existsSync()) {
      workDir.createSync(recursive: true);
    }
    final tempPath = p.join(
      workDir.path,
      'power_scout_work_${DateTime.now().microsecondsSinceEpoch}.pscout',
    );
    _openInternal(tempPath, isTemp: true);
  }

  /// Opens an in-memory database (ideal for unit/fuzz tests).
  void openInMemory() {
    close();
    _db = sqlite3.openInMemory();
    _activePath = ':memory:';
    _isTempWorkingCopy = true;
    _initSchema(_requireDb);
  }

  /// Opens an existing `.pscout` file directly.
  void openFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) {
      throw FileSystemException('Project file does not exist', filePath);
    }
    close();
    try {
      _openInternal(filePath, isTemp: false);
      // Quick integrity check for expected Power Scout schema
      final check = _requireDb.select(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='project_meta'",
      );
      if (check.isEmpty) {
        close();
        throw const FormatException(
          'File is not a valid Power Scout (.pscout) database.',
        );
      }
    } catch (e) {
      close();
      rethrow;
    }
  }

  void _openInternal(String filePath, {required bool isTemp}) {
    final db = sqlite3.open(filePath);
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('PRAGMA temp_store = MEMORY;');
    db.execute('PRAGMA busy_timeout = 5000;');
    _initSchema(db);
    _db = db;
    _activePath = filePath;
    _isTempWorkingCopy = isTemp;
  }

  void _initSchema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS project_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS imported_files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        filename TEXT NOT NULL,
        dataset_type TEXT NOT NULL,
        imported_at_ms INTEGER NOT NULL,
        start_time_ms INTEGER,
        end_time_ms INTEGER,
        row_count INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS trend_samples (
        timestamp_ms INTEGER PRIMARY KEY,
        period_s INTEGER,
        flagging_status TEXT,
        v_l1_avg REAL, v_l1_min REAL, v_l1_max REAL,
        v_l2_avg REAL, v_l2_min REAL, v_l2_max REAL,
        v_l3_avg REAL, v_l3_min REAL, v_l3_max REAL,
        v_n_avg REAL,  v_n_min REAL,  v_n_max REAL,
        i_l1_avg REAL, i_l1_min REAL, i_l1_max REAL,
        i_l2_avg REAL, i_l2_min REAL, i_l2_max REAL,
        i_l3_avg REAL, i_l3_min REAL, i_l3_max REAL,
        i_n_avg REAL,  i_n_min REAL,  i_n_max REAL,
        freq_avg REAL, freq_min REAL, freq_max REAL,
        p_total_w REAL, s_total_va REAL, q_total_var REAL,
        pf_total REAL, dpf_total REAL,
        vthd_l1 REAL, vthd_l2 REAL, vthd_l3 REAL,
        ithd_l1 REAL, ithd_l2 REAL, ithd_l3 REAL,
        v_crest_l1 REAL, v_crest_l2 REAL, v_crest_l3 REAL,
        i_crest_l1 REAL, i_crest_l2 REAL, i_crest_l3 REAL,
        v_dc_l1 REAL, v_dc_l2 REAL, v_dc_l3 REAL,
        k_factor_l1 REAL, k_factor_l2 REAL, k_factor_l3 REAL
      );

      CREATE TABLE IF NOT EXISTS pq_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        fluke_id INTEGER,
        order_code TEXT,
        start_us INTEGER NOT NULL,
        stop_us INTEGER NOT NULL,
        duration_ms REAL NOT NULL,
        event_type TEXT NOT NULL,
        channel_code TEXT NOT NULL,
        phases_label TEXT NOT NULL,
        absolute_value REAL,
        depth REAL,
        severity TEXT NOT NULL,
        wave_start_us INTEGER,
        wave_end_us INTEGER,
        rms_start_us INTEGER,
        rms_end_us INTEGER,
        transient_start_us INTEGER,
        transient_end_us INTEGER
      );
      CREATE INDEX IF NOT EXISTS idx_pq_events_start ON pq_events(start_us);

      CREATE TABLE IF NOT EXISTS event_hcycle (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_index INTEGER NOT NULL,
        timestamp_us INTEGER NOT NULL,
        v_l1 REAL, v_l2 REAL, v_l3 REAL, v_n REAL,
        i_l1 REAL, i_l2 REAL, i_l3 REAL, i_n REAL
      );
      CREATE INDEX IF NOT EXISTS idx_event_hcycle_time ON event_hcycle(timestamp_us);

      CREATE TABLE IF NOT EXISTS event_waveforms (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_index INTEGER NOT NULL,
        timestamp_us INTEGER NOT NULL,
        v_l1 REAL, v_l2 REAL, v_l3 REAL, v_n REAL,
        i_l1 REAL, i_l2 REAL, i_l3 REAL, i_n REAL
      );
      CREATE INDEX IF NOT EXISTS idx_event_waveforms_time ON event_waveforms(timestamp_us);

      CREATE TABLE IF NOT EXISTS event_transients (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_index INTEGER NOT NULL,
        timestamp_us INTEGER NOT NULL,
        v_l1 REAL, v_l2 REAL, v_l3 REAL, v_n REAL
      );
      CREATE INDEX IF NOT EXISTS idx_event_transients_time ON event_transients(timestamp_us);

      CREATE TABLE IF NOT EXISTS demand_samples (
        timestamp_ms INTEGER PRIMARY KEY,
        period_s INTEGER,
        v_l1_avg REAL, v_l2_avg REAL, v_l3_avg REAL,
        i_l1_avg REAL, i_l2_avg REAL, i_l3_avg REAL,
        active_energy_total REAL,
        apparent_energy_total REAL,
        non_active_energy_total REAL
      );

      CREATE TABLE IF NOT EXISTS freq_10s (
        timestamp_ms INTEGER PRIMARY KEY,
        flagging_status TEXT,
        freq_avg REAL
      );

      CREATE TABLE IF NOT EXISTS pq_summary_10m (
        timestamp_ms INTEGER PRIMARY KEY,
        flagging_status TEXT,
        pst_l1 REAL, pst_l2 REAL, pst_l3 REAL,
        plt_l1 REAL, plt_l2 REAL, plt_l3 REAL,
        over_dev_l1 REAL, over_dev_l2 REAL, over_dev_l3 REAL,
        under_dev_l1 REAL, under_dev_l2 REAL, under_dev_l3 REAL,
        harmonics_json TEXT
      );

      CREATE TABLE IF NOT EXISTS harmonics_3s (
        timestamp_ms INTEGER PRIMARY KEY,
        vthc_l1 REAL, vthc_l2 REAL, vthc_l3 REAL,
        ithc_l1 REAL, ithc_l2 REAL, ithc_l3 REAL,
        v_spectrum_json TEXT,
        i_spectrum_json TEXT
      );

      CREATE TABLE IF NOT EXISTS supraharmonics (
        timestamp_ms INTEGER PRIMARY KEY,
        v_bands_json TEXT,
        i_bands_json TEXT
      );

      CREATE TABLE IF NOT EXISTS findings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        timestamp_ms INTEGER NOT NULL,
        end_time_ms INTEGER,
        category TEXT NOT NULL,
        severity TEXT NOT NULL,
        headline TEXT NOT NULL,
        what_happened TEXT NOT NULL,
        equipment_impact TEXT NOT NULL,
        what_to_check TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS annotations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        timestamp_ms INTEGER NOT NULL,
        title TEXT NOT NULL,
        notes TEXT,
        color_hex TEXT
      );
    ''');

    // Backward-compatible schema migration for older .pscout files
    for (final col in ['transient_start_us', 'transient_end_us']) {
      try {
        db.execute('ALTER TABLE pq_events ADD COLUMN $col INTEGER;');
      } catch (_) {
        // Column already exists
      }
    }
  }

  /// Writes a clean, self-contained `.pscout` SQLite file to [targetPath]
  /// and switches the active session to it if desired.
  void saveToFile(String targetPath, {bool switchToSavedFile = true}) {
    final db = _requireDb;
    final normalizedTarget = targetPath.endsWith('.pscout')
        ? targetPath
        : '$targetPath.pscout';

    // If saving in-place onto the currently open non-temp file, just checkpoint WAL
    if (!_isTempWorkingCopy &&
        _activePath != null &&
        p.canonicalize(_activePath!) == p.canonicalize(normalizedTarget)) {
      db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
      return;
    }

    // Write via VACUUM INTO to a staging file then atomic rename
    final stagingPath = '$normalizedTarget.tmp';
    final stagingFile = File(stagingPath);
    if (stagingFile.existsSync()) stagingFile.deleteSync();

    final escaped = stagingPath.replaceAll("'", "''");
    db.execute("VACUUM INTO '$escaped';");

    final targetFile = File(normalizedTarget);
    if (targetFile.existsSync()) {
      targetFile.deleteSync();
    }
    stagingFile.renameSync(normalizedTarget);

    if (switchToSavedFile) {
      final oldTempPath = _isTempWorkingCopy ? _activePath : null;
      openFile(normalizedTarget);
      if (oldTempPath != null && oldTempPath != ':memory:') {
        _deleteFileAndWal(oldTempPath);
      }
    }
  }

  void clearAllData() {
    final db = _requireDb;
    db.execute('''
      DELETE FROM imported_files;
      DELETE FROM trend_samples;
      DELETE FROM pq_events;
      DELETE FROM event_hcycle;
      DELETE FROM event_waveforms;
      DELETE FROM event_transients;
      DELETE FROM demand_samples;
      DELETE FROM freq_10s;
      DELETE FROM pq_summary_10m;
      DELETE FROM harmonics_3s;
      DELETE FROM supraharmonics;
      DELETE FROM findings;
      DELETE FROM annotations;
    ''');
  }

  // ==================== METADATA ====================

  ProjectMeta getProjectMeta() {
    final rows = _requireDb.select('SELECT key, value FROM project_meta');
    final map = <String, String>{};
    for (final r in rows) {
      map[r['key'] as String] = r['value'] as String;
    }
    List<String> phases = const ['L1', 'L2', 'L3', 'N'];
    if (map['present_phases_json'] != null) {
      try {
        final decoded = jsonDecode(map['present_phases_json']!) as List<dynamic>;
        phases = decoded.map((e) => e.toString()).toList();
      } catch (_) {}
    }
    return ProjectMeta(
      siteName: map['site_name'] ?? 'Untitled Power Study',
      studyName: map['study_name'] ?? '',
      serialNumber: map['serial_number'] ?? '',
      standardId: map['standard_id'] ?? 'en50160_230_50',
      presentPhases: phases,
      notes: map['notes'] ?? '',
      schemaVersion: int.tryParse(map['schema_version'] ?? '1') ?? 1,
    );
  }

  void saveProjectMeta(ProjectMeta meta) {
    final db = _requireDb;
    final stmt = db.prepare(
      'INSERT OR REPLACE INTO project_meta (key, value) VALUES (?, ?)',
    );
    try {
      db.execute('BEGIN');
      stmt.execute(['site_name', meta.siteName]);
      stmt.execute(['study_name', meta.studyName]);
      stmt.execute(['serial_number', meta.serialNumber]);
      stmt.execute(['standard_id', meta.standardId]);
      stmt.execute(['present_phases_json', jsonEncode(meta.presentPhases)]);
      stmt.execute(['notes', meta.notes]);
      stmt.execute(['schema_version', meta.schemaVersion.toString()]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }
  }

  void recordImportedFile({
    required String filename,
    required FlukeFileCategory category,
    int? startTimeMs,
    int? endTimeMs,
    required int rowCount,
  }) {
    _requireDb.execute(
      '''INSERT INTO imported_files
         (filename, dataset_type, imported_at_ms, start_time_ms, end_time_ms, row_count)
         VALUES (?, ?, ?, ?, ?, ?)''',
      [
        filename,
        category.key,
        DateTime.now().millisecondsSinceEpoch,
        startTimeMs,
        endTimeMs,
        rowCount,
      ],
    );
  }

  List<ImportedFileRecord> getImportedFiles() {
    final rows = _requireDb.select(
      'SELECT * FROM imported_files ORDER BY imported_at_ms DESC',
    );
    return rows
        .map(
          (r) => ImportedFileRecord(
            id: r['id'] as int,
            filename: r['filename'] as String,
            category: FlukeFileCategory.fromKey(r['dataset_type'] as String),
            importedAtMs: r['imported_at_ms'] as int,
            startTimeMs: r['start_time_ms'] as int?,
            endTimeMs: r['end_time_ms'] as int?,
            rowCount: r['row_count'] as int,
          ),
        )
        .toList();
  }

  // ==================== SUMMARY & QUERIES ====================

  StudySummaryStats getSummaryStats() {
    final db = _requireDb;
    final trendRow = db.select('''
      SELECT
        COUNT(*) AS cnt,
        MIN(timestamp_ms) AS min_t,
        MAX(timestamp_ms) AS max_t,
        MIN(v_l1_min) AS v1_min, AVG(v_l1_avg) AS v1_avg, MAX(v_l1_max) AS v1_max,
        MIN(v_l2_min) AS v2_min, AVG(v_l2_avg) AS v2_avg, MAX(v_l2_max) AS v2_max,
        MIN(v_l3_min) AS v3_min, AVG(v_l3_avg) AS v3_avg, MAX(v_l3_max) AS v3_max,
        MAX(v_n_max) AS vn_max,
        MAX(i_l1_max) AS i1_max, MAX(i_l2_max) AS i2_max, MAX(i_l3_max) AS i3_max, MAX(i_n_max) AS in_max,
        MIN(freq_min) AS f_min, MAX(freq_max) AS f_max,
        MAX(MAX(COALESCE(vthd_l1, 0), COALESCE(vthd_l2, 0), COALESCE(vthd_l3, 0))) AS max_vthd,
        MIN(CASE WHEN pf_total IS NOT NULL AND ABS(pf_total) > 0.05 THEN ABS(pf_total) END) AS min_pf,
        MIN(MIN(
          CASE WHEN v_crest_l1 IS NOT NULL AND v_crest_l1 > 0.5 THEN v_crest_l1 ELSE 99 END,
          CASE WHEN v_crest_l2 IS NOT NULL AND v_crest_l2 > 0.5 THEN v_crest_l2 ELSE 99 END,
          CASE WHEN v_crest_l3 IS NOT NULL AND v_crest_l3 > 0.5 THEN v_crest_l3 ELSE 99 END
        )) AS min_v_crest
      FROM trend_samples
    ''').first;

    final evtCount =
        (db.select('SELECT COUNT(*) AS c FROM pq_events').first['c'] as int?) ??
        0;
    final waveCount =
        (db.select('SELECT COUNT(*) AS c FROM event_waveforms').first['c']
            as int?) ??
        0;
    final hcCount =
        (db.select('SELECT COUNT(*) AS c FROM event_hcycle').first['c']
            as int?) ??
        0;
    final transCount =
        (db.select('SELECT COUNT(*) AS c FROM event_transients').first['c']
            as int?) ??
        0;

    int? minT = trendRow['min_t'] as int?;
    int? maxT = trendRow['max_t'] as int?;
    if (minT == null && evtCount > 0) {
      final er = db.select(
        'SELECT MIN(start_us)/1000 AS a, MAX(stop_us)/1000 AS b FROM pq_events',
      ).first;
      minT = er['a'] as int?;
      maxT = er['b'] as int?;
    }

    final maxVthdRaw = (trendRow['max_vthd'] as num?)?.toDouble();
    final minCrestRaw = (trendRow['min_v_crest'] as num?)?.toDouble();

    return StudySummaryStats(
      trendCount: (trendRow['cnt'] as int?) ?? 0,
      eventCount: evtCount,
      waveformCount: waveCount,
      hcycleCount: hcCount,
      transientCount: transCount,
      minTimeMs: minT,
      maxTimeMs: maxT,
      vL1Min: _asDouble(trendRow['v1_min']),
      vL1Avg: _asDouble(trendRow['v1_avg']),
      vL1Max: _asDouble(trendRow['v1_max']),
      vL2Min: _asDouble(trendRow['v2_min']),
      vL2Avg: _asDouble(trendRow['v2_avg']),
      vL2Max: _asDouble(trendRow['v2_max']),
      vL3Min: _asDouble(trendRow['v3_min']),
      vL3Avg: _asDouble(trendRow['v3_avg']),
      vL3Max: _asDouble(trendRow['v3_max']),
      vNMax: _asDouble(trendRow['vn_max']),
      iL1Max: _asDouble(trendRow['i1_max']),
      iL2Max: _asDouble(trendRow['i2_max']),
      iL3Max: _asDouble(trendRow['i3_max']),
      iNMax: _asDouble(trendRow['in_max']),
      freqMin: _asDouble(trendRow['f_min']),
      freqMax: _asDouble(trendRow['f_max']),
      maxVthd: (maxVthdRaw != null && maxVthdRaw > 0) ? maxVthdRaw : null,
      minPf: _asDouble(trendRow['min_pf']),
      minVCrestFactor:
          (minCrestRaw != null && minCrestRaw < 10.0) ? minCrestRaw : null,
    );
  }

  /// Fast SQLite min/avg/max bucket downsampling for smooth 60fps zoom/scrub.
  List<TrendBucket> queryTrendBuckets({
    required int startMs,
    required int endMs,
    int maxBuckets = 900,
  }) {
    final db = _requireDb;
    final spanMs = (endMs - startMs).clamp(1, 1 << 50);
    final bucketMs = (spanMs / maxBuckets).ceil().clamp(1, 1 << 50);

    final rows = db.select(
      '''
      SELECT
        (timestamp_ms / ?) * ? AS b_ts,
        AVG(v_l1_avg) AS v1_avg, MIN(COALESCE(v_l1_min, v_l1_avg)) AS v1_min, MAX(COALESCE(v_l1_max, v_l1_avg)) AS v1_max,
        AVG(v_l2_avg) AS v2_avg, MIN(COALESCE(v_l2_min, v_l2_avg)) AS v2_min, MAX(COALESCE(v_l2_max, v_l2_avg)) AS v2_max,
        AVG(v_l3_avg) AS v3_avg, MIN(COALESCE(v_l3_min, v_l3_avg)) AS v3_min, MAX(COALESCE(v_l3_max, v_l3_avg)) AS v3_max,
        AVG(v_n_avg)  AS vn_avg, MIN(COALESCE(v_n_min, v_n_avg))   AS vn_min, MAX(COALESCE(v_n_max, v_n_avg))   AS vn_max,
        AVG(i_l1_avg) AS i1_avg, MIN(COALESCE(i_l1_min, i_l1_avg)) AS i1_min, MAX(COALESCE(i_l1_max, i_l1_avg)) AS i1_max,
        AVG(i_l2_avg) AS i2_avg, MIN(COALESCE(i_l2_min, i_l2_avg)) AS i2_min, MAX(COALESCE(i_l2_max, i_l2_avg)) AS i2_max,
        AVG(i_l3_avg) AS i3_avg, MIN(COALESCE(i_l3_min, i_l3_avg)) AS i3_min, MAX(COALESCE(i_l3_max, i_l3_avg)) AS i3_max,
        AVG(i_n_avg)  AS in_avg, MIN(COALESCE(i_n_min, i_n_avg))   AS in_min, MAX(COALESCE(i_n_max, i_n_avg))   AS in_max,
        AVG(freq_avg) AS f_avg,  MIN(COALESCE(freq_min, freq_avg)) AS f_min,  MAX(COALESCE(freq_max, freq_avg)) AS f_max,
        AVG(p_total_w) AS p_w, AVG(s_total_va) AS s_va, AVG(pf_total) AS pf, AVG(dpf_total) AS dpf,
        MAX(vthd_l1) AS vt1, MAX(vthd_l2) AS vt2, MAX(vthd_l3) AS vt3,
        MAX(ithd_l1) AS it1, MAX(ithd_l2) AS it2, MAX(ithd_l3) AS it3
      FROM trend_samples
      WHERE timestamp_ms >= ? AND timestamp_ms <= ?
      GROUP BY timestamp_ms / ?
      ORDER BY b_ts ASC
      ''',
      [bucketMs, bucketMs, startMs, endMs, bucketMs],
    );

    return rows.map(_rowToBucket).toList();
  }

  /// Paginated raw trend rows for the high-density virtualized Data Table.
  List<TrendBucket> queryTrendPage({
    required int limit,
    required int offset,
    int? startMs,
    int? endMs,
  }) {
    final db = _requireDb;
    final where = (startMs != null && endMs != null)
        ? 'WHERE timestamp_ms >= ? AND timestamp_ms <= ?'
        : '';
    final params = (startMs != null && endMs != null)
        ? [startMs, endMs, limit, offset]
        : [limit, offset];
    final rows = db.select(
      '''
      SELECT
        timestamp_ms AS b_ts,
        v_l1_avg AS v1_avg, v_l1_min AS v1_min, v_l1_max AS v1_max,
        v_l2_avg AS v2_avg, v_l2_min AS v2_min, v_l2_max AS v2_max,
        v_l3_avg AS v3_avg, v_l3_min AS v3_min, v_l3_max AS v3_max,
        v_n_avg  AS vn_avg, v_n_min  AS vn_min, v_n_max  AS vn_max,
        i_l1_avg AS i1_avg, i_l1_min AS i1_min, i_l1_max AS i1_max,
        i_l2_avg AS i2_avg, i_l2_min AS i2_min, i_l2_max AS i2_max,
        i_l3_avg AS i3_avg, i_l3_min AS i3_min, i_l3_max AS i3_max,
        i_n_avg  AS in_avg, i_n_min  AS in_min, i_n_max  AS in_max,
        freq_avg AS f_avg,  freq_min AS f_min,  freq_max AS f_max,
        p_total_w AS p_w, s_total_va AS s_va, pf_total AS pf, dpf_total AS dpf,
        vthd_l1 AS vt1, vthd_l2 AS vt2, vthd_l3 AS vt3,
        ithd_l1 AS it1, ithd_l2 AS it2, ithd_l3 AS it3
      FROM trend_samples
      $where
      ORDER BY timestamp_ms ASC
      LIMIT ? OFFSET ?
      ''',
      params,
    );
    return rows.map(_rowToBucket).toList();
  }

  TrendBucket _rowToBucket(Row r) {
    return TrendBucket(
      timestampMs: r['b_ts'] as int,
      vL1Avg: _asDouble(r['v1_avg']),
      vL1Min: _asDouble(r['v1_min']),
      vL1Max: _asDouble(r['v1_max']),
      vL2Avg: _asDouble(r['v2_avg']),
      vL2Min: _asDouble(r['v2_min']),
      vL2Max: _asDouble(r['v2_max']),
      vL3Avg: _asDouble(r['v3_avg']),
      vL3Min: _asDouble(r['v3_min']),
      vL3Max: _asDouble(r['v3_max']),
      vNAvg: _asDouble(r['vn_avg']),
      vNMin: _asDouble(r['vn_min']),
      vNMax: _asDouble(r['vn_max']),
      iL1Avg: _asDouble(r['i1_avg']),
      iL1Min: _asDouble(r['i1_min']),
      iL1Max: _asDouble(r['i1_max']),
      iL2Avg: _asDouble(r['i2_avg']),
      iL2Min: _asDouble(r['i2_min']),
      iL2Max: _asDouble(r['i2_max']),
      iL3Avg: _asDouble(r['i3_avg']),
      iL3Min: _asDouble(r['i3_min']),
      iL3Max: _asDouble(r['i3_max']),
      iNAvg: _asDouble(r['in_avg']),
      iNMin: _asDouble(r['in_min']),
      iNMax: _asDouble(r['in_max']),
      freqAvg: _asDouble(r['f_avg']),
      freqMin: _asDouble(r['f_min']),
      freqMax: _asDouble(r['f_max']),
      pTotalW: _asDouble(r['p_w']),
      sTotalVa: _asDouble(r['s_va']),
      pfTotal: _asDouble(r['pf']),
      dpfTotal: _asDouble(r['dpf']),
      vThdL1: _asDouble(r['vt1']),
      vThdL2: _asDouble(r['vt2']),
      vThdL3: _asDouble(r['vt3']),
      iThdL1: _asDouble(r['it1']),
      iThdL2: _asDouble(r['it2']),
      iThdL3: _asDouble(r['it3']),
    );
  }

  List<PqEvent> queryEvents({int? startMs, int? endMs}) {
    final db = _requireDb;
    final rows = (startMs != null && endMs != null)
        ? db.select(
            'SELECT * FROM pq_events WHERE start_us <= ? AND stop_us >= ? ORDER BY start_us ASC',
            [endMs * 1000, startMs * 1000],
          )
        : db.select('SELECT * FROM pq_events ORDER BY start_us ASC');

    return rows
        .map(
          (r) => PqEvent(
            id: r['id'] as int,
            flukeId: r['fluke_id'] as int?,
            orderCode: (r['order_code'] as String?) ?? '',
            startUs: r['start_us'] as int,
            stopUs: r['stop_us'] as int,
            durationMs: (r['duration_ms'] as num).toDouble(),
            eventType: r['event_type'] as String,
            channelCode: (r['channel_code'] as String?) ?? '',
            phasesLabel: (r['phases_label'] as String?) ?? '',
            absoluteValue: _asDouble(r['absolute_value']),
            depth: _asDouble(r['depth']),
            severity: (r['severity'] as String?) ?? 'NOT_SPECIFIED',
            waveStartUs: r['wave_start_us'] as int?,
            waveEndUs: r['wave_end_us'] as int?,
            rmsStartUs: r['rms_start_us'] as int?,
            rmsEndUs: r['rms_end_us'] as int?,
            transientStartUs: r['transient_start_us'] as int?,
            transientEndUs: r['transient_end_us'] as int?,
          ),
        )
        .toList();
  }

  /// Queries 1 MHz voltage transient samples for an event window.
  List<WaveformPoint> queryEventTransient({
    required int startUs,
    required int endUs,
    int maxPoints = 2500,
  }) {
    final db = _requireDb;
    final count =
        (db.select(
              'SELECT COUNT(*) AS c FROM event_transients WHERE timestamp_us >= ? AND timestamp_us <= ?',
              [startUs, endUs],
            ).first['c']
            as int?) ??
        0;
    if (count == 0) return const [];

    final stride = (count / maxPoints).ceil().clamp(1, 10000);
    final rows = stride <= 1
        ? db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n
               FROM event_transients
               WHERE timestamp_us >= ? AND timestamp_us <= ?
               ORDER BY timestamp_us ASC''',
            [startUs, endUs],
          )
        : db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n
               FROM event_transients
               WHERE timestamp_us >= ? AND timestamp_us <= ? AND (id % ?) = 0
               ORDER BY timestamp_us ASC''',
            [startUs, endUs, stride],
          );

    return rows
        .map(
          (r) => WaveformPoint(
            timestampUs: r['timestamp_us'] as int,
            vL1: _asDouble(r['v_l1']),
            vL2: _asDouble(r['v_l2']),
            vL3: _asDouble(r['v_l3']),
            vN: _asDouble(r['v_n']),
          ),
        )
        .toList();
  }

  /// Queries raw oscilloscope waveform samples for an event window (downsampled if > maxPoints).
  List<WaveformPoint> queryEventWaveform({
    required int startUs,
    required int endUs,
    int maxPoints = 2000,
  }) {
    final db = _requireDb;
    final count =
        (db.select(
              'SELECT COUNT(*) AS c FROM event_waveforms WHERE timestamp_us >= ? AND timestamp_us <= ?',
              [startUs, endUs],
            ).first['c']
            as int?) ??
        0;
    if (count == 0) return const [];

    final stride = (count / maxPoints).ceil().clamp(1, 10000);
    final rows = stride <= 1
        ? db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n
               FROM event_waveforms
               WHERE timestamp_us >= ? AND timestamp_us <= ?
               ORDER BY timestamp_us ASC''',
            [startUs, endUs],
          )
        : db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n
               FROM event_waveforms
               WHERE timestamp_us >= ? AND timestamp_us <= ? AND (id % ?) = 0
               ORDER BY timestamp_us ASC''',
            [startUs, endUs, stride],
          );

    return rows
        .map(
          (r) => WaveformPoint(
            timestampUs: r['timestamp_us'] as int,
            vL1: _asDouble(r['v_l1']),
            vL2: _asDouble(r['v_l2']),
            vL3: _asDouble(r['v_l3']),
            vN: _asDouble(r['v_n']),
            iL1: _asDouble(r['i_l1']),
            iL2: _asDouble(r['i_l2']),
            iL3: _asDouble(r['i_l3']),
            iN: _asDouble(r['i_n']),
          ),
        )
        .toList();
  }

  /// Queries 10ms half-cycle RMS envelope samples for an event window.
  List<WaveformPoint> queryEventHcycle({
    required int startUs,
    required int endUs,
    int maxPoints = 1500,
  }) {
    final db = _requireDb;
    final count =
        (db.select(
              'SELECT COUNT(*) AS c FROM event_hcycle WHERE timestamp_us >= ? AND timestamp_us <= ?',
              [startUs, endUs],
            ).first['c']
            as int?) ??
        0;
    if (count == 0) return const [];

    final stride = (count / maxPoints).ceil().clamp(1, 10000);
    final rows = stride <= 1
        ? db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n
               FROM event_hcycle
               WHERE timestamp_us >= ? AND timestamp_us <= ?
               ORDER BY timestamp_us ASC''',
            [startUs, endUs],
          )
        : db.select(
            '''SELECT timestamp_us, v_l1, v_l2, v_l3, v_n, i_l1, i_l2, i_l3, i_n
               FROM event_hcycle
               WHERE timestamp_us >= ? AND timestamp_us <= ? AND (id % ?) = 0
               ORDER BY timestamp_us ASC''',
            [startUs, endUs, stride],
          );

    return rows
        .map(
          (r) => WaveformPoint(
            timestampUs: r['timestamp_us'] as int,
            vL1: _asDouble(r['v_l1']),
            vL2: _asDouble(r['v_l2']),
            vL3: _asDouble(r['v_l3']),
            vN: _asDouble(r['v_n']),
            iL1: _asDouble(r['i_l1']),
            iL2: _asDouble(r['i_l2']),
            iL3: _asDouble(r['i_l3']),
            iN: _asDouble(r['i_n']),
          ),
        )
        .toList();
  }

  // ==================== FINDINGS & ANNOTATIONS ====================

  void replaceFindings(List<PowerFinding> findings) {
    final db = _requireDb;
    final stmt = db.prepare('''
      INSERT INTO findings
      (timestamp_ms, end_time_ms, category, severity, headline, what_happened, equipment_impact, what_to_check)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      db.execute('BEGIN');
      db.execute('DELETE FROM findings');
      for (final f in findings) {
        stmt.execute([
          f.timestampMs,
          f.endTimeMs,
          f.category,
          f.severity.name,
          f.headline,
          f.whatHappened,
          f.equipmentImpact,
          f.whatToCheck,
        ]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }
  }

  List<PowerFinding> getFindings() {
    final rows = _requireDb.select(
      "SELECT * FROM findings ORDER BY CASE severity WHEN 'critical' THEN 0 WHEN 'warning' THEN 1 ELSE 2 END, timestamp_ms ASC",
    );
    return rows
        .map(
          (r) => PowerFinding(
            id: r['id'] as int,
            timestampMs: r['timestamp_ms'] as int,
            endTimeMs: r['end_time_ms'] as int?,
            category: r['category'] as String,
            severity: FindingSeverity.values.firstWhere(
              (s) => s.name == r['severity'],
              orElse: () => FindingSeverity.warning,
            ),
            headline: r['headline'] as String,
            whatHappened: r['what_happened'] as String,
            equipmentImpact: r['equipment_impact'] as String,
            whatToCheck: r['what_to_check'] as String,
          ),
        )
        .toList();
  }

  void addAnnotation(TimelineAnnotation annotation) {
    _requireDb.execute(
      'INSERT INTO annotations (timestamp_ms, title, notes, color_hex) VALUES (?, ?, ?, ?)',
      [
        annotation.timestampMs,
        annotation.title,
        annotation.notes,
        annotation.colorHex,
      ],
    );
  }

  void deleteAnnotation(int id) {
    _requireDb.execute('DELETE FROM annotations WHERE id = ?', [id]);
  }

  List<TimelineAnnotation> getAnnotations() {
    final rows = _requireDb.select(
      'SELECT * FROM annotations ORDER BY timestamp_ms ASC',
    );
    return rows
        .map(
          (r) => TimelineAnnotation(
            id: r['id'] as int,
            timestampMs: r['timestamp_ms'] as int,
            title: r['title'] as String,
            notes: (r['notes'] as String?) ?? '',
            colorHex: (r['color_hex'] as String?) ?? '#007ACC',
          ),
        )
        .toList();
  }

  /// Aggregates H1..H50 harmonics (from `harmonics_3s`) and 2.1–30 kHz
  /// supraharmonics (from `supraharmonics`) across an optional time window.
  HarmonicSpectrumData queryHarmonicSpectrum({int? startMs, int? endMs}) {
    final db = _requireDb;
    final where = (startMs != null && endMs != null)
        ? 'WHERE timestamp_ms >= ? AND timestamp_ms <= ?'
        : '';
    final params = (startMs != null && endMs != null) ? [startMs, endMs] : [];

    final hRows = db.select(
      'SELECT v_spectrum_json, i_spectrum_json FROM harmonics_3s $where',
      params,
    );
    final sRows = db.select(
      'SELECT v_bands_json, i_bands_json FROM supraharmonics $where',
      params,
    );

    Map<String, Map<int, double>> averageJsonColumn(
      List<Row> rows,
      String colName,
    ) {
      final sums = <String, Map<int, double>>{};
      final counts = <String, Map<int, int>>{};
      for (final r in rows) {
        final raw = r[colName] as String?;
        if (raw == null || raw.isEmpty) continue;
        try {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          for (final phaseEntry in decoded.entries) {
            final ph = phaseEntry.key;
            final inner = phaseEntry.value;
            if (inner is! Map<String, dynamic>) continue;
            final sumMap = sums[ph] ??= <int, double>{};
            final cntMap = counts[ph] ??= <int, int>{};
            for (final kv in inner.entries) {
              final k = int.tryParse(kv.key);
              final v = (kv.value as num?)?.toDouble();
              if (k != null && v != null && v.isFinite) {
                sumMap[k] = (sumMap[k] ?? 0.0) + v;
                cntMap[k] = (cntMap[k] ?? 0) + 1;
              }
            }
          }
        } catch (_) {}
      }
      final result = <String, Map<int, double>>{};
      for (final ph in sums.keys) {
        final out = <int, double>{};
        for (final k in sums[ph]!.keys) {
          out[k] = sums[ph]![k]! / counts[ph]![k]!;
        }
        result[ph] = out;
      }
      return result;
    }

    return HarmonicSpectrumData(
      voltageHarmonics: averageJsonColumn(hRows, 'v_spectrum_json'),
      currentHarmonics: averageJsonColumn(hRows, 'i_spectrum_json'),
      voltageSupraharmonics: averageJsonColumn(sRows, 'v_bands_json'),
      currentSupraharmonics: averageJsonColumn(sRows, 'i_bands_json'),
      sampleCount: hRows.length,
      supraSampleCount: sRows.length,
    );
  }

  /// Exposes underlying Database for high-speed streaming batch inserts in parsers.
  Database get rawDb => _requireDb;

  double? _asDouble(Object? v) {
    if (v == null) return null;
    if (v is num) {
      final d = v.toDouble();
      return d.isFinite ? d : null;
    }
    return null;
  }

  void close() {
    final oldPath = _isTempWorkingCopy ? _activePath : null;
    _db?.close();
    _db = null;
    _activePath = null;
    _isTempWorkingCopy = false;
    if (oldPath != null && oldPath != ':memory:') {
      _deleteFileAndWal(oldPath);
    }
  }

  void _deleteFileAndWal(String basePath) {
    for (final suffix in ['', '-wal', '-shm']) {
      try {
        final f = File('$basePath$suffix');
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }
}

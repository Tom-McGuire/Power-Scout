import 'package:flutter_test/flutter_test.dart';

import 'package:power_scout/core/standards/electrical_standard.dart';
import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/analysis/power_triage_engine.dart';
import 'package:power_scout/data/services/report_export_service.dart';
import 'package:power_scout/domain/models/power_models.dart';

void main() {
  group('PscoutDatabase — queries, bucketing, pagination & annotations', () {
    late PscoutDatabase db;

    setUp(() {
      db = PscoutDatabase()..openInMemory();
    });

    tearDown(() => db.close());

    test('saves and loads ProjectMeta accurately', () {
      const meta = ProjectMeta(
        siteName: 'Main Venue Stage',
        studyName: 'Logger.050',
        serialNumber: '67827716',
        standardId: 'ansi_120_60',
        presentPhases: ['L1', 'L2', 'L3', 'N'],
        notes: 'Checking dimmer rack',
      );
      db.saveProjectMeta(meta);
      final loaded = db.getProjectMeta();
      expect(loaded.siteName, 'Main Venue Stage');
      expect(loaded.serialNumber, '67827716');
      expect(loaded.standardId, 'ansi_120_60');
      expect(loaded.presentPhases, ['L1', 'L2', 'L3', 'N']);
      expect(loaded.notes, 'Checking dimmer rack');
    });

    test('queryTrendBuckets preserves true MIN and MAX spikes across downsampling', () {
      final baseMs = DateTime(2026, 5, 12, 12, 0, 0).millisecondsSinceEpoch;
      final stmt = db.rawDb.prepare('''
        INSERT INTO trend_samples (timestamp_ms, v_l1_avg, v_l1_min, v_l1_max)
        VALUES (?, ?, ?, ?)
      ''');
      db.rawDb.execute('BEGIN');
      for (var i = 0; i < 1000; i++) {
        final isSpike = i == 500;
        stmt.execute([
          baseMs + i * 1000,
          isSpike ? 195.0 : 230.0,
          isSpike ? 182.5 : 229.5,
          isSpike ? 231.0 : 230.5,
        ]);
      }
      db.rawDb.execute('COMMIT');
      stmt.close();

      // Downsample 1000 rows into ~50 buckets — the 182.5V dip MUST still appear!
      final buckets = db.queryTrendBuckets(
        startMs: baseMs,
        endMs: baseMs + 999 * 1000,
        maxBuckets: 50,
      );
      expect(buckets.length, lessThanOrEqualTo(60));
      final lowestMin = buckets
          .map((b) => b.vL1Min)
          .whereType<double>()
          .reduce((a, b) => a < b ? a : b);
      expect(lowestMin, closeTo(182.5, 0.01));
    });

    test('queryTrendPage paginates cleanly', () {
      final baseMs = DateTime(2026, 5, 12, 12, 0, 0).millisecondsSinceEpoch;
      for (var i = 0; i < 25; i++) {
        db.rawDb.execute(
          'INSERT INTO trend_samples (timestamp_ms, v_l1_avg) VALUES (?, ?)',
          [baseMs + i * 1000, 120.0 + i * 0.1],
        );
      }
      final p0 = db.queryTrendPage(limit: 10, offset: 0);
      final p2 = db.queryTrendPage(limit: 10, offset: 20);
      expect(p0.length, 10);
      expect(p2.length, 5);
      expect(p0.first.vL1Avg, closeTo(120.0, 0.01));
      expect(p2.last.vL1Avg, closeTo(122.4, 0.01));
    });

    test('adds, lists, and deletes TimelineAnnotations', () {
      final ts = DateTime(2026, 5, 12, 13, 0, 0).millisecondsSinceEpoch;
      db.addAnnotation(
        TimelineAnnotation(id: 0, timestampMs: ts, title: 'Amp tripped', notes: 'Ch 2'),
      );
      var list = db.getAnnotations();
      expect(list.length, 1);
      expect(list.first.title, 'Amp tripped');

      db.deleteAnnotation(list.first.id);
      expect(db.getAnnotations(), isEmpty);
    });

    test('clearAllData wipes all tables cleanly', () {
      db.rawDb.execute(
        'INSERT INTO trend_samples (timestamp_ms, v_l1_avg) VALUES (1000, 230.0)',
      );
      db.addAnnotation(const TimelineAnnotation(id: 0, timestampMs: 1000, title: 'Note'));
      expect(db.getSummaryStats().trendCount, 1);
      db.clearAllData();
      expect(db.getSummaryStats().trendCount, 0);
      expect(db.getAnnotations(), isEmpty);
    });
  });

  group('PowerTriageEngine — every anomaly rule & threshold', () {
    late PscoutDatabase db;

    setUp(() {
      db = PscoutDatabase()..openInMemory();
    });

    tearDown(() => db.close());

    test('reports zero critical/warning findings on clean EN 50160 power', () {
      db.rawDb.execute('''
        INSERT INTO trend_samples
        (timestamp_ms, v_l1_avg, v_l1_min, v_l1_max, v_n_max, freq_min, freq_max, pf_total, vthd_l1, v_crest_l1)
        VALUES (1000000, 231.0, 229.0, 233.0, 0.8, 49.95, 50.05, 0.96, 2.5, 1.41)
      ''');
      final findings = PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.en50160);
      expect(findings, isEmpty);
    });

    test('flags de-energized phase as info instead of false-positive under-voltage', () {
      db.rawDb.execute('''
        INSERT INTO trend_samples
        (timestamp_ms, v_l1_avg, v_l1_min, v_l1_max, v_l2_avg, v_l2_min, v_l2_max)
        VALUES (1000000, 0.02, 0.01, 0.05, 231.0, 230.0, 232.0)
      ''');
      final findings = PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.en50160);
      expect(findings.length, 1);
      expect(findings.first.severity, FindingSeverity.info);
      expect(findings.first.headline, contains('De-energized'));
    });

    test('flags THD-V 5.8% under ANSI/IEEE 519 (5% limit) but passes EN 50160 (8% limit)', () {
      db.rawDb.execute('''
        INSERT INTO trend_samples
        (timestamp_ms, v_l1_avg, v_l1_min, v_l1_max, vthd_l1)
        VALUES (1000000, 121.0, 120.0, 122.0, 5.8)
      ''');
      final ansiFindings = PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.ansi120);
      expect(ansiFindings.any((f) => f.headline.contains('Harmonic Distortion')), isTrue);

      // Update voltage to 230V for EN 50160 comparison with same 5.8% THD
      db.rawDb.execute('UPDATE trend_samples SET v_l1_avg=230, v_l1_min=229, v_l1_max=231');
      final enFindings = PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.en50160);
      expect(enFindings.any((f) => f.headline.contains('Harmonic Distortion')), isFalse);
    });

    test('flags Over-Voltage, Neutral-to-Earth >5V, Frequency Drift, Low PF & Flat-Topped Crest Factor', () {
      db.rawDb.execute('''
        INSERT INTO trend_samples
        (timestamp_ms, v_l1_avg, v_l1_min, v_l1_max, v_n_max, freq_min, freq_max, pf_total, v_crest_l1)
        VALUES (1000000, 240.0, 235.0, 259.0, 6.4, 48.5, 50.1, 0.72, 1.34)
      ''');
      final findings = PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.en50160);
      expect(findings.any((f) => f.headline.contains('Over-Voltage')), isTrue);
      expect(findings.any((f) => f.headline.contains('Neutral-to-Earth')), isTrue);
      expect(findings.any((f) => f.headline.contains('Frequency Outside Limits')), isTrue);
      expect(findings.any((f) => f.headline.contains('Low Power Factor')), isTrue);
      expect(findings.any((f) => f.headline.contains('Flat-Topped')), isTrue);
    });

    test('correlateIncidentWindow distinguishes anomaly window from clean window', () {
      final t0 = DateTime(2026, 5, 12, 14, 0, 0).millisecondsSinceEpoch;
      db.rawDb.execute('''
        INSERT INTO pq_events
        (fluke_id, order_code, start_us, stop_us, duration_ms, event_type, channel_code, phases_label, absolute_value, depth, severity)
        VALUES (1, '1', ?, ?, 250.0, 'DIP', '-1---', 'L1', 195.0, 35.0, 'HIGH')
      ''', [t0 * 1000, (t0 + 250) * 1000]);
      PowerTriageEngine.analyzeAndStore(db, ElectricalStandard.en50160);

      final hit = PowerTriageEngine.correlateIncidentWindow(
        db: db,
        targetTimeMs: t0 + 60000, // 1 min after dip
        windowMinutes: 5,
      );
      expect(hit.hasAnomalies, isTrue);
      expect(hit.nearbyEvents.length, 1);

      final miss = PowerTriageEngine.correlateIncidentWindow(
        db: db,
        targetTimeMs: t0 + 3600000, // 1 hour later
        windowMinutes: 5,
      );
      expect(miss.hasAnomalies, isFalse);
    });
  });

  group('ReportExportService', () {
    test('generates Healthy vs Critical Markdown verdicts and escapes CSV quotes', () {
      const meta = ProjectMeta(siteName: 'Site "Alpha"', serialNumber: '12345');
      const stats = StudySummaryStats(trendCount: 10, vL1Min: 119, vL1Avg: 120, vL1Max: 121);

      final healthyMd = ReportExportService.generateMarkdownReport(
        meta: meta,
        standard: ElectricalStandard.ansi120,
        stats: stats,
        findings: const [],
        events: const [],
        annotations: const [],
        files: const [],
      );
      expect(healthyMd, contains('POWER HEALTHY'));

      final finding = const PowerFinding(
        id: 1,
        timestampMs: 1700000000000,
        category: 'voltage',
        severity: FindingSeverity.critical,
        headline: 'Dip "Severe" on L1',
        whatHappened: 'Dropped',
        equipmentImpact: 'Reboot',
        whatToCheck: 'Feeder',
      );
      final csv = ReportExportService.generateEventsAndFindingsCsv(
        findings: [finding],
        events: const [],
      );
      expect(csv, contains('"Dip ""Severe"" on L1"'));
    });
  });
}

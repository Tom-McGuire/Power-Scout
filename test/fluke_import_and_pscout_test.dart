import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:power_scout/core/standards/electrical_standard.dart';
import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/analysis/power_triage_engine.dart';
import 'package:power_scout/data/services/demo_study_generator.dart';
import 'package:power_scout/data/services/import/fluke_csv_parser.dart';
import 'package:power_scout/data/services/import/fluke_file_classifier.dart';
import 'package:power_scout/data/services/report_export_service.dart';
import 'package:power_scout/domain/models/power_models.dart';

void main() {
  group('FlukeFileClassifier', () {
    test('classifies all standard Fluke Energy Analyze Plus suffixes', () {
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_trend.txt'),
        FlukeFileCategory.trend,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_event.txt'),
        FlukeFileCategory.event,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_hcycle.txt'),
        FlukeFileCategory.hcycle,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_wave.txt'),
        FlukeFileCategory.wave,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_pq.txt'),
        FlukeFileCategory.pq,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_pqfreq10s.txt'),
        FlukeFileCategory.pqFreq10s,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_pqharm3s.txt'),
        FlukeFileCategory.pqHarm3s,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_260512_pqsupraharm.txt'),
        FlukeFileCategory.pqSupraHarm,
      );
    });

    test('decodes Fluke channel codes cleanly', () {
      expect(FlukeFileClassifier.decodeChannelCode('-1---'), 'L1');
      expect(FlukeFileClassifier.decodeChannelCode('--2--'), 'L2');
      expect(FlukeFileClassifier.decodeChannelCode('P12--'), 'L1 + L2 (Polyphase)');
      expect(FlukeFileClassifier.decodeChannelCode('P123-'), 'L1 + L2 + L3 (Polyphase)');
    });
  });

  group('Demo Study, .pscout Save/Load & Triage', () {
    test('populates demo study, saves to .pscout, and reopens cleanly', () {
      final db = PscoutDatabase()..openNewWorkingSession();
      final tempOut = p.join(
        Directory.systemTemp.path,
        'test_power_scout_${DateTime.now().microsecondsSinceEpoch}.pscout',
      );
      addTearDown(() {
        db.close();
        for (final s in ['', '-wal', '-shm']) {
          final f = File('$tempOut$s');
          if (f.existsSync()) f.deleteSync();
        }
      });

      DemoStudyGenerator.populateDemoStudy(db);
      final findingsEn = PowerTriageEngine.analyzeAndStore(
        db,
        ElectricalStandard.en50160,
      );
      expect(findingsEn, isNotEmpty);

      // Save to portable .pscout file
      db.saveToFile(tempOut, switchToSavedFile: true);
      expect(File(tempOut).existsSync(), isTrue);

      // Reopen in a fresh PscoutDatabase instance
      final db2 = PscoutDatabase()..openFile(tempOut);
      addTearDown(db2.close);

      final stats = db2.getSummaryStats();
      expect(stats.trendCount, 14400);
      expect(stats.eventCount, 2);
      expect(stats.waveformCount, greaterThan(500));

      final events = db2.queryEvents();
      final dipEvent = events.firstWhere((e) => e.eventType == 'DIP');
      final wavePts = db2.queryEventWaveform(
        startUs: dipEvent.waveStartUs!,
        endUs: dipEvent.waveEndUs!,
      );
      expect(wavePts, isNotEmpty);

      // Incident Time Correlation around dip event
      final inc = PowerTriageEngine.correlateIncidentWindow(
        db: db2,
        targetTimeMs: dipEvent.startMs,
        windowMinutes: 5,
      );
      expect(inc.hasAnomalies, isTrue);
      expect(inc.nearbyEvents, isNotEmpty);

      // Annotations & Report Export
      db2.addAnnotation(
        TimelineAnnotation(
          id: 0,
          timestampMs: dipEvent.startMs,
          title: 'FOH Console Rebooted',
          notes: 'Matched dip on L2',
        ),
      );
      final notes = db2.getAnnotations();
      expect(notes.length, 1);
      expect(notes.first.title, 'FOH Console Rebooted');

      final md = ReportExportService.generateMarkdownReport(
        meta: db2.getProjectMeta(),
        standard: ElectricalStandard.en50160,
        stats: stats,
        findings: db2.getFindings(),
        events: events,
        annotations: notes,
        files: db2.getImportedFiles(),
      );
      expect(md, contains('Power Scout — Power Quality Troubleshooting Report'));
      expect(md, contains('FOH Console Rebooted'));

      final csv = ReportExportService.generateEventsAndFindingsCsv(
        findings: db2.getFindings(),
        events: events,
      );
      expect(csv, contains('RecordType,Timestamp,Severity'));
      expect(csv, contains('PQ_EVENT'));
    });
  });

  group('Real Fluke Samples Integration (local samples/ folder)', () {
    test('imports real Fluke Energy Analyze Plus files when present', () async {
      final samplesDir = Directory('samples');
      if (!samplesDir.existsSync()) return;

      final files = samplesDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt'))
          .toList();
      if (files.isEmpty) return;

      final db = PscoutDatabase()..openInMemory();
      addTearDown(db.close);

      for (final file in files) {
        final preview = FlukeFileClassifier.inspectFile(file.path);
        if (preview.selected) {
          await FlukeCsvParser.importFile(
            db: db,
            filePath: file.path,
            category: preview.category,
          );
        }
      }

      final stats = db.getSummaryStats();
      expect(stats.trendCount, 2877);
      expect(stats.eventCount, 48);
      expect(stats.hcycleCount, 8900);
      expect(stats.waveformCount, 171520);

      // Verify downsampled buckets & linked event waveform query
      final buckets = db.queryTrendBuckets(
        startMs: stats.minTimeMs!,
        endMs: stats.maxTimeMs!,
        maxBuckets: 500,
      );
      expect(buckets.length, inInclusiveRange(100, 600));

      final events = db.queryEvents();
      final firstWithWave = events.firstWhere((e) => e.waveStartUs != null);
      final wave = db.queryEventWaveform(
        startUs: firstWithWave.waveStartUs!,
        endUs: firstWithWave.waveEndUs!,
        maxPoints: 1500,
      );
      expect(wave, isNotEmpty);

      final findings = PowerTriageEngine.analyzeAndStore(
        db,
        ElectricalStandard.en50160,
      );
      expect(findings, isNotEmpty);

      // Verify Harmonics (3s) & Supraharmonics imported cleanly
      final spectrum = db.queryHarmonicSpectrum();
      expect(spectrum.sampleCount, 959);
      expect(spectrum.supraSampleCount, 4);
      expect(spectrum.hasHarmonics, isTrue);
      expect(spectrum.hasSupraharmonics, isTrue);
    });

    test('imports US 120/208V 60Hz Lumen_1, Lumen_2 & Wood_1 captures with auto-standard & grouped triage',
        () async {
      final lumen1Dir = Directory('samples/Lumen_1');
      if (!lumen1Dir.existsSync()) return;

      // 1. Lumen 1 (12V periodic WaveShape drops on US 120/208V 60Hz)
      final db1 = PscoutDatabase()..openInMemory();
      addTearDown(db1.close);
      for (final f in lumen1Dir.listSync().whereType<File>()) {
        final preview = FlukeFileClassifier.inspectFile(f.path);
        if (preview.selected) {
          await FlukeCsvParser.importFile(
            db: db1,
            filePath: f.path,
            category: preview.category,
          );
        }
      }
      final s1 = db1.getSummaryStats();
      final std1 = PowerTriageEngine.detectBestStandard(s1);
      expect(std1?.id, ElectricalStandard.ansi120.id);
      final f1 = PowerTriageEngine.analyzeAndStore(db1, std1!);
      expect(f1.any((x) => x.headline.contains('WaveShape')), isTrue);

      // 2. Lumen 2 (2,640 events grouped cleanly instead of flooding Overview)
      final lumen2Dir = Directory('samples/Lumen_2');
      if (lumen2Dir.existsSync()) {
        final db2 = PscoutDatabase()..openInMemory();
        addTearDown(db2.close);
        for (final f in lumen2Dir.listSync().whereType<File>()) {
          if (f.path.endsWith('_trend.txt') || f.path.endsWith('_event.txt')) {
            final preview = FlukeFileClassifier.inspectFile(f.path);
            await FlukeCsvParser.importFile(
              db: db2,
              filePath: f.path,
              category: preview.category,
            );
          }
        }
        final s2 = db2.getSummaryStats();
        final std2 = PowerTriageEngine.detectBestStandard(s2);
        expect(std2?.id, ElectricalStandard.ansi120.id);
        final f2 = PowerTriageEngine.analyzeAndStore(db2, std2!);
        expect(f2.length, lessThan(15)); // Grouped cleanly!
        expect(f2.any((x) => x.headline.contains('1960 WaveShape')), isTrue);
      }

      // 3. Wood 1 (WaveShape + 1MHz Transients + IEEE 519 THD-V + Crest Factor 1.36)
      final wood1Dir = Directory('samples/Wood_1');
      if (wood1Dir.existsSync()) {
        final db3 = PscoutDatabase()..openInMemory();
        addTearDown(db3.close);
        for (final f in wood1Dir.listSync().whereType<File>()) {
          if (f.path.endsWith('_trend.txt') ||
              f.path.endsWith('_event.txt') ||
              f.path.endsWith('_demand.txt')) {
            final preview = FlukeFileClassifier.inspectFile(f.path);
            await FlukeCsvParser.importFile(
              db: db3,
              filePath: f.path,
              category: preview.category,
            );
          }
        }
        final s3 = db3.getSummaryStats();
        final std3 = PowerTriageEngine.detectBestStandard(s3);
        expect(std3?.id, ElectricalStandard.ansi120.id);
        final f3 = PowerTriageEngine.analyzeAndStore(db3, std3!);
        expect(f3.any((x) => x.headline.contains('WaveShape')), isTrue);
        expect(f3.any((x) => x.headline.contains('Transient')), isTrue);
        expect(f3.any((x) => x.headline.contains('Flat-Topped')), isTrue);
        expect(f3.any((x) => x.headline.contains('Harmonic Distortion')), isTrue);
      }
    });
  });
}

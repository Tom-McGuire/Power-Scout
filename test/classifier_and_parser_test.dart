import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/import/fluke_csv_parser.dart';
import 'package:power_scout/data/services/import/fluke_file_classifier.dart';
import 'package:power_scout/domain/models/power_models.dart';

void main() {
  group('FlukeFileClassifier — filename, header, metadata & phases', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('pscout_cls_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('classifies every Fluke suffix including demand, transient & interharm', () {
      expect(
        FlukeFileClassifier.classifyByFilename('Logger.029 (SN 67827716)_260420_1804_demand.txt'),
        FlukeFileCategory.demand,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Logger.050 (SN 67827716)_261028_1146_transient.txt'),
        FlukeFileCategory.transient,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_pqinterharm.txt'),
        FlukeFileCategory.pqInterHarm,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('Meter.018_pqinterharm3s.txt'),
        FlukeFileCategory.pqInterHarm3s,
      );
      expect(
        FlukeFileClassifier.classifyByFilename('random_notes.txt'),
        FlukeFileCategory.unknown,
      );
    });

    test('identifies renamed files by CSV header signature alone', () {
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'Trend_Period', 'Vrms_L1N_avg']),
        FlukeFileCategory.trend,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start', 'Stop', 'type', 'depth', 'channel']),
        FlukeFileCategory.event,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['TableIndex', 'Time_Voltage_L1(GMT)', 'Voltage_L1']),
        FlukeFileCategory.hcycle,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['TableIndex', 'Time(GMT)', 'nanos', 'Voltage_L1']),
        FlukeFileCategory.transient,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'Stop(GMT)', 'Demand_Period', 'Vrms_L1N_avg']),
        FlukeFileCategory.demand,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['TableIndex', 'Time(GMT)', 'Voltage_L1', 'Current_L1']),
        FlukeFileCategory.wave,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'PQ_Period', 'FlickerPst_L1N']),
        FlukeFileCategory.pq,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'Stop(GMT)', 'FlaggingStatus', 'Frequency_avg']),
        FlukeFileCategory.pqFreq10s,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'VlowSupraharm_2100Hz_L1_avg']),
        FlukeFileCategory.pqSupraHarm,
      );
      expect(
        FlukeFileClassifier.classifyByHeader(['Start(GMT)', 'Vharm_H03_L1N_avg']),
        FlukeFileCategory.pqHarm3s,
      );
    });

    test('extracts study name, serial number, and phases from disk files', () {
      final f = File(p.join(tempDir.path, 'Logger.029 (SN 67827716)_260420_1804_trend.txt'))
        ..writeAsStringSync(
          '\uFEFFStart(GMT),Stop(GMT),Trend_Period,Vrms_L1N_avg,Vrms_L2N_avg,Vrms_L3N_avg,Vrms_N_avg\n'
          '2026-04-20 18:04:04.035,2026-04-20 18:04:14.035,10,121.5,121.4,122.1,0.18\n',
        );
      final preview = FlukeFileClassifier.inspectFile(f.path);
      expect(preview.category, FlukeFileCategory.trend);
      expect(preview.selected, isTrue);
      expect(preview.detectedStudyName, 'Logger.029');
      expect(preview.detectedSerial, '67827716');
      expect(preview.detectedPhases, ['L1', 'L2', 'L3', 'N']);
      expect(preview.estimatedRows, 1);
    });

    test('handles missing file gracefully in inspectFile', () {
      final preview = FlukeFileClassifier.inspectFile(p.join(tempDir.path, 'does_not_exist.txt'));
      expect(preview.category, FlukeFileCategory.unknown);
      expect(preview.selected, isFalse);
      expect(preview.errorMessage, isNotNull);
    });

    test('decodes all channel code variants', () {
      expect(FlukeFileClassifier.decodeChannelCode('-1---'), 'L1');
      expect(FlukeFileClassifier.decodeChannelCode('--2--'), 'L2');
      expect(FlukeFileClassifier.decodeChannelCode('---3-'), 'L3');
      expect(FlukeFileClassifier.decodeChannelCode('----N'), 'N');
      expect(FlukeFileClassifier.decodeChannelCode('P1---'), 'L1 (Polyphase)');
      expect(FlukeFileClassifier.decodeChannelCode('P123-'), 'L1 + L2 + L3 (Polyphase)');
      expect(FlukeFileClassifier.decodeChannelCode(''), 'Unknown');
    });
  });

  group('FlukeCsvParser — primitive parsing & all file types', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('pscout_parse_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('parseTimestampUs handles microseconds, milliseconds, ISO T, and invalid strings', () {
      expect(FlukeCsvParser.parseTimestampUs('2026-04-20 18:04:04.039403'), isNotNull);
      expect(FlukeCsvParser.parseTimestampUs('2026-04-20 18:04:04.035'), isNotNull);
      expect(FlukeCsvParser.parseTimestampUs('2026-04-20T18:04:04.035'), isNotNull);
      expect(FlukeCsvParser.parseTimestampUs(''), isNull);
      expect(FlukeCsvParser.parseTimestampUs('not-a-timestamp'), isNull);
    });

    test('parseNum handles floats, scientific notation, nan, inf, and blanks', () {
      expect(FlukeCsvParser.parseNum('121.711'), closeTo(121.711, 1e-6));
      expect(FlukeCsvParser.parseNum('-2.0683e-06'), closeTo(-2.0683e-6, 1e-9));
      expect(FlukeCsvParser.parseNum('nan'), isNull);
      expect(FlukeCsvParser.parseNum('NaN'), isNull);
      expect(FlukeCsvParser.parseNum('inf'), isNull);
      expect(FlukeCsvParser.parseNum('-inf'), isNull);
      expect(FlukeCsvParser.parseNum(''), isNull);
      expect(FlukeCsvParser.parseNum(null), isNull);
    });

    test('imports synthetic demand, transient, harmonics3s, supraharm, freq10s & pq files', () async {
      final db = PscoutDatabase()..openInMemory();
      addTearDown(db.close);

      // Demand
      final demandFile = File(p.join(tempDir.path, 's_demand.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),Demand_Period,Vrms_L1N_avg,Vrms_L2N_avg,Vrms_L3N_avg,Irms_L1_avg,Irms_L2_avg,Irms_L3_avg,ActiveEnergy_Total_avg,ApparentEnergy_Total_avg,NonActiveEnergy_Total_avg\n'
          '2026-04-20 18:05:00.000,2026-04-20 18:10:00.000,300,122.1,121.5,122.5,16.9,21.1,19.7,560.9,587.4,174.3\n',
        );
      final dRes = await FlukeCsvParser.importFile(
        db: db,
        filePath: demandFile.path,
        category: FlukeFileCategory.demand,
      );
      expect(dRes.rowsImported, 1);

      // Transient (1 MHz)
      final transFile = File(p.join(tempDir.path, 's_transient.txt'))
        ..writeAsStringSync(
          'TableIndex,Time(GMT),nanos,Voltage_L1,Voltage_L2,Voltage_L3,Voltage_N\n'
          '0,2026-10-29 09:04:41.027017,000,110.28,51.61,-162.21,0.19\n'
          '0,2026-10-29 09:04:41.027018,000,248.50,51.61,-162.21,0.22\n',
        );
      final tRes = await FlukeCsvParser.importFile(
        db: db,
        filePath: transFile.path,
        category: FlukeFileCategory.transient,
      );
      expect(tRes.rowsImported, 2);
      expect(db.getSummaryStats().transientCount, 2);

      // Harmonics 3s
      final hFile = File(p.join(tempDir.path, 's_pqharm3s.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),Vthc50_L1N_avg,Ithc50_L1_avg,Vharm_H01_L1N_avg,Vharm_H03_L1N_avg,Iharm_H03_L1_avg\n'
          '2026-04-20 18:05:00.000,2026-04-20 18:05:03.000,4.5,8.2,121.5,3.2,6.4\n',
        );
      final hRes = await FlukeCsvParser.importFile(
        db: db,
        filePath: hFile.path,
        category: FlukeFileCategory.pqHarm3s,
      );
      expect(hRes.rowsImported, 1);

      // Supraharmonics
      final sFile = File(p.join(tempDir.path, 's_pqsupraharm.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),VlowSupraharm_2100Hz_L1_avg,VhighSupraharm_16000Hz_L1_avg,IlowSupraharm_2100Hz_L1_avg\n'
          '2026-04-20 18:05:00.000,2026-04-20 18:15:00.000,0.42,1.15,0.28\n',
        );
      final sRes = await FlukeCsvParser.importFile(
        db: db,
        filePath: sFile.path,
        category: FlukeFileCategory.pqSupraHarm,
      );
      expect(sRes.rowsImported, 1);

      final spec = db.queryHarmonicSpectrum();
      expect(spec.hasHarmonics, isTrue);
      expect(spec.voltageHarmonics['L1']?[3], closeTo(3.2, 0.01));
      expect(spec.hasSupraharmonics, isTrue);
      expect(spec.voltageSupraharmonics['L1']?[16000], closeTo(1.15, 0.01));

      // Freq 10s + PQ summary
      final fFile = File(p.join(tempDir.path, 's_pqfreq10s.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),FlaggingStatus,Frequency_avg\n'
          '2026-04-20 18:05:00.000,2026-04-20 18:05:10.000,----,60.01\n',
        );
      expect(
        (await FlukeCsvParser.importFile(
          db: db,
          filePath: fFile.path,
          category: FlukeFileCategory.pqFreq10s,
        )).rowsImported,
        1,
      );

      final pqFile = File(p.join(tempDir.path, 's_pq.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),PQ_Period,FlaggingStatus,FlickerPst_L1N,FlickerPlt_L1N\n'
          '2026-04-20 18:00:00.000,2026-04-20 18:10:00.000,600,----,0.45,0.38\n',
        );
      expect(
        (await FlukeCsvParser.importFile(
          db: db,
          filePath: pqFile.path,
          category: FlukeFileCategory.pq,
        )).rowsImported,
        1,
      );
    });
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/import/fluke_csv_parser.dart';
import 'package:power_scout/data/services/import/fluke_file_classifier.dart';
import 'package:power_scout/domain/models/power_models.dart';

/// Mandatory defensive parsing & fuzzing tests per UI_AND_DESIGN_PRINCIPLES.md.
void main() {
  group('Security & Fuzz Tests — Defensive CSV & .pscout Handling', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('pscout_fuzz_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('handles empty, truncated, NaN/Inf, and binary-garbage CSVs without throwing',
        () async {
      final db = PscoutDatabase()..openInMemory();
      addTearDown(db.close);

      // 1. Empty file
      final emptyFile = File(p.join(tempDir.path, 'empty_trend.txt'))
        ..writeAsStringSync('');
      final r1 = await FlukeCsvParser.importFile(
        db: db,
        filePath: emptyFile.path,
        category: FlukeFileCategory.trend,
      );
      expect(r1.rowsImported, 0);

      // 2. Malformed rows, NaN, Infinity, truncated columns
      final badTrend = File(p.join(tempDir.path, 'bad_trend.txt'))
        ..writeAsStringSync(
          'Start(GMT),Stop(GMT),Trend_Period,Vrms_L1N_avg,Vrms_L2N_avg\n'
          'NOT-A-DATE,2026-05-12 13:00:00,1,230.0,231.0\n'
          '2026-05-12 13:00:01.000,2026-05-12 13:00:02.000,1,nan,inf\n'
          '2026-05-12 13:00:02.000\n'
          ',,,,\n',
        );
      final r2 = await FlukeCsvParser.importFile(
        db: db,
        filePath: badTrend.path,
        category: FlukeFileCategory.trend,
      );
      expect(r2.rowsImported, 2);
      expect(r2.rowsSkipped, 2);

      // 3. Random binary garbage bytes
      final binFile = File(p.join(tempDir.path, 'garbage_event.txt'))
        ..writeAsBytesSync(List<int>.generate(1024, (i) => (i * 37) % 256));
      final preview = FlukeFileClassifier.inspectFile(binFile.path);
      expect(preview.filename, 'garbage_event.txt');
      final r3 = await FlukeCsvParser.importFile(
        db: db,
        filePath: binFile.path,
        category: FlukeFileCategory.event,
      );
      expect(r3.rowsImported, 0);
    });

    test('rejects corrupted or non-pscout SQLite files gracefully', () {
      final bogus = File(p.join(tempDir.path, 'corrupt.pscout'))
        ..writeAsStringSync('this is definitely not a sqlite database');
      final db = PscoutDatabase();
      expect(() => db.openFile(bogus.path), throwsException);
      expect(db.isOpen, isFalse);
    });
  });
}

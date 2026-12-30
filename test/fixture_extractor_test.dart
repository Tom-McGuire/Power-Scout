import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:power_scout/data/database/pscout_database.dart';
import 'package:power_scout/data/services/analysis/fixture_profile_extractor.dart';
import 'package:power_scout/ui/views/widgets/fixture_extractor_dialog.dart';
import 'package:power_scout/ui/views/widgets/fixture_library_dialog.dart';

void main() {
  PscoutDatabase createThreePlateauDb({
    double voltageV = 232.0,
    double freqHz = 50.0,
    int fixtureCount = 4,
  }) {
    final db = PscoutDatabase()..openInMemory();
    final raw = db.rawDb;
    final stmt = raw.prepare('''
      INSERT INTO trend_samples (
        timestamp_ms, period_s, v_l1_avg, i_l1_avg, freq_avg,
        p_total_w, s_total_va, q_total_var, pf_total, dpf_total,
        vthd_l1, ithd_l1, i_crest_l1
      ) VALUES (?, 1, ?, ?, ?, ?, ?, ?, ?, ?, 2.1, 18.0, 2.2)
    ''');

    final baseMs = DateTime.utc(2026, 5, 12, 10, 0, 0).millisecondsSinceEpoch;
    // Plateau 1: Standby (20s) -> 10 W per fixture
    for (var s = 0; s < 25; s++) {
      final p = 10.0 * fixtureCount;
      final va = 25.0 * fixtureCount;
      final i = va / voltageV;
      stmt.execute([
        baseMs + s * 1000,
        voltageV,
        i,
        freqHz,
        p,
        va,
        math.sqrt(va * va - p * p),
        p / va,
        0.75,
      ]);
    }
    // Plateau 2: 50% Mid Load (25s) -> 120 W per fixture
    for (var s = 30; s < 55; s++) {
      final p = 120.0 * fixtureCount;
      final va = 130.0 * fixtureCount;
      final i = va / voltageV;
      stmt.execute([
        baseMs + s * 1000,
        voltageV,
        i,
        freqHz,
        p,
        va,
        math.sqrt(va * va - p * p),
        p / va,
        0.95,
      ]);
    }
    // Plateau 3: 100% Full Load (25s) -> 240 W per fixture
    for (var s = 60; s < 85; s++) {
      final p = 240.0 * fixtureCount;
      final va = 250.0 * fixtureCount;
      final i = va / voltageV;
      stmt.execute([
        baseMs + s * 1000,
        voltageV,
        i,
        freqHz,
        p,
        va,
        math.sqrt(va * va - p * p),
        p / va,
        0.98,
      ]);
    }
    stmt.close();

    // Add current harmonics H3=20%, H9=10%, H15=5% during Full Load
    final hStmt = raw.prepare('''
      INSERT INTO harmonics_3s (timestamp_ms, i_spectrum_json)
      VALUES (?, ?)
    ''');
    const iSpecJson = '{"L1":{"3":20.0,"5":12.0,"9":10.0,"15":5.0}}';
    for (var s = 60; s < 85; s += 3) {
      hStmt.execute([baseMs + s * 1000, iSpecJson]);
    }
    hStmt.close();

    return db;
  }

  void insertSyntheticInrushWave(
    PscoutDatabase db, {
    double peakAmpsTotal = 60.0,
    double voltageRms = 230.0,
  }) {
    final raw = db.rawDb;
    final stmt = raw.prepare('''
      INSERT INTO event_waveforms (table_index, timestamp_us, v_l1, i_l1)
      VALUES (0, ?, ?, ?)
    ''');
    final baseUs = DateTime.utc(2026, 5, 12, 10, 5, 0).microsecondsSinceEpoch;
    // 60 ms @ 4 samples/ms = 240 samples (250 us step)
    for (var k = 0; k < 240; k++) {
      final tMs = k * 0.25;
      final vInst = voltageRms * math.sqrt2 * math.sin(2 * math.pi * 50 * tMs / 1000);
      // Exponential inrush pulse peaking around t = 2 ms, decaying with tau = 3 ms
      double iInst = 0.0;
      if (tMs >= 1.0) {
        final dt = tMs - 1.0;
        iInst = peakAmpsTotal * (dt / 1.5) * math.exp(1.0 - dt / 1.5);
      }
      stmt.execute([baseUs + k * 250, vInst, iInst]);
    }
    stmt.close();
  }

  group('FixtureProfileExtractor — Workflow A & B', () {
    test('detects 3 plateaus, normalizes by N=4, computes k_N and 230-240V band', () {
      final db = createThreePlateauDb(voltageV: 232.0, freqHz: 50.0, fixtureCount: 4);
      addTearDown(db.close);

      final plateaus = FixtureProfileExtractor.detectPlateaus(db);
      expect(plateaus.length, 3);
      expect(plateaus[0].slot, FixtureStateSlot.standby);
      expect(plateaus[1].slot, FixtureStateSlot.midLoad);
      expect(plateaus[2].slot, FixtureStateSlot.fullLoad);

      final res = FixtureProfileExtractor.extractSteadyState(
        db: db,
        fixtureQuantity: 4,
        phase: 'L1',
        location: 'Stage A',
      );

      expect(res.voltageBand, VoltageBand.v230To240);
      expect(res.measuredVoltageV, closeTo(232.0, 0.5));
      expect(res.telemetry.supplyContext.fixtureQuantityAveraged, 4);
      expect(res.telemetry.standby?.activePowerW, closeTo(10.0, 0.5));
      expect(res.telemetry.midLoad?.activePowerW, closeTo(120.0, 1.0));
      expect(res.telemetry.fullLoad.activePowerW, closeTo(240.0, 1.0));
      // Intensive PF is preserved (not divided by 4)
      expect(res.telemetry.fullLoad.powerFactor, closeTo(0.96, 0.02));
      // Triplen neutral factor k_N = 3 * sqrt(0.20^2 + 0.10^2 + 0.05^2) = 0.687
      expect(res.telemetry.fullLoad.neutralFactorKn, closeTo(0.687, 0.01));
    });

    test('Workflow B extracts normalized inrush peak, half-cycle RMS, t50, I2t, and 50ms envelope', () {
      final db = createThreePlateauDb(voltageV: 120.5, freqHz: 60.0, fixtureCount: 2);
      addTearDown(db.close);
      insertSyntheticInrushWave(db, peakAmpsTotal: 60.0, voltageRms: 120.5);

      final res = FixtureProfileExtractor.extractInrush(
        db: db,
        fixtureQuantity: 2,
        phase: 'L1',
        coldStartVerified: true,
      );

      expect(res.voltageBand, VoltageBand.v110To120);
      expect(res.telemetry.iPeakA, closeTo(30.0, 1.0));
      expect(res.telemetry.iRmsHalfCycleA, greaterThan(5.0));
      expect(res.telemetry.pulseWidthT50Ms, greaterThan(1.0));
      expect(res.telemetry.i2t100msA2s, greaterThan(0.5));
      expect(res.telemetry.envelope50msA, isNotNull);
      expect(res.telemetry.envelope50msA!.length, 50);
      expect(res.telemetry.supplyContext.coldStartVerified, isTrue);
    });

    test('Cross-voltage merge guard blocks 110-120V inrush into 230-240V fixture', () async {
      final fixtureDb = SharedFixturePowerDatabase();
      await fixtureDb.init(dbPath: ':memory:');
      addTearDown(fixtureDb.close);

      final ukDb = createThreePlateauDb(voltageV: 234.0, freqHz: 50.0, fixtureCount: 1);
      addTearDown(ukDb.close);
      final ukSteady = FixtureProfileExtractor.extractSteadyState(db: ukDb);

      final now = DateTime.now().toUtc();
      final fixtureId = VoltageBand.buildFixtureId(
        manufacturer: 'ETC',
        model: 'ColorSource Spot V',
        mode: 'RGBIL',
        voltageBand: VoltageBand.v230To240,
      );
      fixtureDb.upsertFixture(
        FixturePowerRecord(
          id: fixtureId,
          manufacturer: 'ETC',
          model: 'ColorSource Spot V',
          mode: 'RGBIL',
          category: 'LED Ellipsoidal',
          voltageBand: VoltageBand.v230To240,
          nominalVoltageV: 230.0,
          createdAt: now,
          updatedAt: now,
          states: ukSteady.telemetry,
        ),
      );

      // Same-band 230V inrush merge succeeds without disturbing states
      insertSyntheticInrushWave(ukDb, peakAmpsTotal: 40.0, voltageRms: 234.0);
      final ukInrush = FixtureProfileExtractor.extractInrush(db: ukDb);
      fixtureDb.mergeInrushBlock(
        fixtureId,
        ukInrush.telemetry,
        captureVoltageBand: ukInrush.voltageBand,
      );
      final merged = fixtureDb.getFixtureById(fixtureId)!;
      expect(merged.isComplete, isTrue);
      expect(merged.states?.fullLoad.activePowerW, closeTo(240.0, 1.0));
      expect(merged.inrush?.iPeakA, closeTo(40.0, 1.0));

      // Cross-voltage 120V inrush merge MUST throw ArgumentError
      final usDb = createThreePlateauDb(voltageV: 120.0, freqHz: 60.0, fixtureCount: 1);
      addTearDown(usDb.close);
      insertSyntheticInrushWave(usDb, peakAmpsTotal: 25.0, voltageRms: 120.0);
      final usInrush = FixtureProfileExtractor.extractInrush(db: usDb);

      expect(
        () => fixtureDb.mergeInrushBlock(
          fixtureId,
          usInrush.telemetry,
          captureVoltageBand: usInrush.voltageBand,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Fixture Extractor & Library Dialog Widgets', () {
    testWidgets('FixtureExtractorDialog renders Workflow A & B without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final studyDb = createThreePlateauDb(voltageV: 232.0, fixtureCount: 2);
      insertSyntheticInrushWave(studyDb, peakAmpsTotal: 50.0, voltageRms: 232.0);
      addTearDown(studyDb.close);

      final fixtureDb = SharedFixturePowerDatabase();
      await fixtureDb.init(dbPath: ':memory:');
      addTearDown(fixtureDb.close);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FixtureExtractorDialog(
              studyDb: studyDb,
              fixtureDb: fixtureDb,
              defaultSiteName: 'Main Hall',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fixture Profile Extractor'), findsOneWidget);
      expect(find.text('100% Full Load'), findsOneWidget);

      // Switch to Workflow B
      await tester.tap(find.text('Workflow B: Inrush'));
      await tester.pumpAndSettle();
      expect(find.text('Peak Current (I_peak)'), findsOneWidget);
    });

    testWidgets('FixtureLibraryDialog renders saved fixture and filters cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final fixtureDb = SharedFixturePowerDatabase();
      await fixtureDb.init(dbPath: ':memory:');
      addTearDown(fixtureDb.close);

      final now = DateTime.now().toUtc();
      fixtureDb.upsertFixture(
        FixturePowerRecord(
          id: 'robe-esprite-standard-230v',
          manufacturer: 'Robe',
          model: 'ESPRITE',
          mode: 'Standard',
          category: 'Moving Head',
          voltageBand: VoltageBand.v230To240,
          nominalVoltageV: 230.0,
          createdAt: now,
          updatedAt: now,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FixtureLibraryDialog(fixtureDb: fixtureDb),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Robe ESPRITE'), findsOneWidget);
      expect(find.text('230-240V'), findsOneWidget);
    });
  });
}

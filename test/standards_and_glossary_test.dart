import 'package:flutter_test/flutter_test.dart';

import 'package:power_scout/core/standards/electrical_standard.dart';
import 'package:power_scout/core/standards/metric_glossary.dart';
import 'package:power_scout/data/services/analysis/power_triage_engine.dart';
import 'package:power_scout/domain/models/power_models.dart';

void main() {
  group('ElectricalStandard presets & tolerance calculations', () {
    test('EN 50160 computes exact 230V ±6%/±10% and 50Hz limits', () {
      const s = ElectricalStandard.en50160;
      expect(s.nominalVoltageLn, 230.0);
      expect(s.nominalVoltageLl, 400.0);
      expect(s.nominalFrequencyHz, 50.0);
      expect(s.vCritMin, closeTo(207.0, 0.01));
      expect(s.vCritMax, closeTo(253.0, 0.01));
      expect(s.vWarnMin, closeTo(216.2, 0.01));
      expect(s.vWarnMax, closeTo(243.8, 0.01));
      expect(s.freqCritMin, 49.0);
      expect(s.freqCritMax, 51.0);
      expect(s.thdVCritPct, 8.0);
    });

    test('ANSI 120/208V computes Range A/B and IEEE 519 5% THD limits', () {
      const s = ElectricalStandard.ansi120;
      expect(s.nominalVoltageLn, 120.0);
      expect(s.nominalFrequencyHz, 60.0);
      expect(s.vWarnMin, closeTo(114.0, 0.01));
      expect(s.vWarnMax, closeTo(126.0, 0.01));
      expect(s.vCritMin, closeTo(110.04, 0.05));
      expect(s.vCritMax, closeTo(126.96, 0.05));
      expect(s.freqCritMin, 59.5);
      expect(s.freqCritMax, 60.5);
      expect(s.thdVCritPct, 5.0);
    });

    test('ANSI 277/480V and Split-Phase presets resolve by ID with fallback', () {
      expect(ElectricalStandard.byId('ansi_277_60'), ElectricalStandard.ansi277);
      expect(
        ElectricalStandard.byId('ansi_split_120_240'),
        ElectricalStandard.ansiSplit,
      );
      expect(ElectricalStandard.byId('unknown_id'), ElectricalStandard.en50160);
      expect(ElectricalStandard.byId(null), ElectricalStandard.en50160);
    });
  });

  group('PowerTriageEngine.detectBestStandard', () {
    test('detects US 120/208V 60Hz from voltage and frequency', () {
      const stats = StudySummaryStats(
        vL1Avg: 121.8,
        vL2Avg: 121.5,
        vL3Avg: 122.4,
        freqMin: 59.97,
        freqMax: 60.03,
      );
      expect(
        PowerTriageEngine.detectBestStandard(stats)?.id,
        ElectricalStandard.ansi120.id,
      );
    });

    test('detects US 277/480V 60Hz from voltage and frequency', () {
      const stats = StudySummaryStats(
        vL1Avg: 278.0,
        vL2Avg: 277.2,
        freqMin: 59.95,
        freqMax: 60.04,
      );
      expect(
        PowerTriageEngine.detectBestStandard(stats)?.id,
        ElectricalStandard.ansi277.id,
      );
    });

    test('detects UK/EU 230/400V 50Hz even when L1 is disconnected', () {
      const stats = StudySummaryStats(
        vL1Avg: 0.02, // unplugged
        vL2Avg: 244.5,
        freqMin: 49.95,
        freqMax: 50.05,
      );
      expect(
        PowerTriageEngine.detectBestStandard(stats)?.id,
        ElectricalStandard.en50160.id,
      );
    });

    test('falls back to voltage-only detection when frequency is missing', () {
      const usStats = StudySummaryStats(vL1Avg: 120.5);
      const ukStats = StudySummaryStats(vL2Avg: 232.0);
      expect(
        PowerTriageEngine.detectBestStandard(usStats)?.id,
        ElectricalStandard.ansi120.id,
      );
      expect(
        PowerTriageEngine.detectBestStandard(ukStats)?.id,
        ElectricalStandard.en50160.id,
      );
    });

    test('returns null when no energized phases exist', () {
      const empty = StudySummaryStats(vL1Avg: 0.1, vL2Avg: 0.2);
      expect(PowerTriageEngine.detectBestStandard(empty), isNull);
    });
  });

  group('MetricGlossary', () {
    test('all entries have complete technician explanations and lookup works', () {
      expect(MetricGlossary.entries.length, greaterThanOrEqualTo(8));
      for (final e in MetricGlossary.entries) {
        expect(e.key, isNotEmpty);
        expect(e.title, isNotEmpty);
        expect(e.plainEnglish, isNotEmpty);
        expect(e.normalRange, isNotEmpty);
        expect(e.whenBad, isNotEmpty);
        expect(MetricGlossary.byKey(e.key), same(e));
      }
      expect(MetricGlossary.byKey('nonexistent'), isNull);
    });
  });
}

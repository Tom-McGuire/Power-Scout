/// Electrical standards supported by Power Scout for evaluating
/// "normal" vs. "watch out" thresholds in commercial/building/event spaces.
class ElectricalStandard {
  final String id;
  final String name;
  final String shortLabel;
  final String region;
  final String governingSpec;
  final double nominalVoltageLn;
  final double nominalVoltageLl;
  final double nominalFrequencyHz;

  /// Normal operating voltage tolerance (percentage of nominal L-N)
  final double voltageWarnLowerPct;
  final double voltageWarnUpperPct;
  final double voltageCritLowerPct;
  final double voltageCritUpperPct;

  /// Frequency tolerance (Hz +/-)
  final double freqWarnDeltaHz;
  final double freqCritDeltaHz;

  /// Neutral-to-Earth voltage thresholds (V)
  final double neutralVoltageWarnV;
  final double neutralVoltageCritV;

  /// Total Harmonic Distortion Voltage (%)
  final double thdVWarnPct;
  final double thdVCritPct;

  /// Voltage Unbalance (%)
  final double unbalanceWarnPct;
  final double unbalanceCritPct;

  /// Power Factor minimum under load
  final double minPowerFactorWarn;

  const ElectricalStandard({
    required this.id,
    required this.name,
    required this.shortLabel,
    required this.region,
    required this.governingSpec,
    required this.nominalVoltageLn,
    required this.nominalVoltageLl,
    required this.nominalFrequencyHz,
    required this.voltageWarnLowerPct,
    required this.voltageWarnUpperPct,
    required this.voltageCritLowerPct,
    required this.voltageCritUpperPct,
    required this.freqWarnDeltaHz,
    required this.freqCritDeltaHz,
    this.neutralVoltageWarnV = 3.0,
    this.neutralVoltageCritV = 5.0,
    required this.thdVWarnPct,
    required this.thdVCritPct,
    this.unbalanceWarnPct = 2.0,
    this.unbalanceCritPct = 3.0,
    this.minPowerFactorWarn = 0.85,
  });

  double get vWarnMin => nominalVoltageLn * (1.0 - voltageWarnLowerPct / 100.0);
  double get vWarnMax => nominalVoltageLn * (1.0 + voltageWarnUpperPct / 100.0);
  double get vCritMin => nominalVoltageLn * (1.0 - voltageCritLowerPct / 100.0);
  double get vCritMax => nominalVoltageLn * (1.0 + voltageCritUpperPct / 100.0);

  double get freqWarnMin => nominalFrequencyHz - freqWarnDeltaHz;
  double get freqWarnMax => nominalFrequencyHz + freqWarnDeltaHz;
  double get freqCritMin => nominalFrequencyHz - freqCritDeltaHz;
  double get freqCritMax => nominalFrequencyHz + freqCritDeltaHz;

  static const en50160 = ElectricalStandard(
    id: 'en50160_230_50',
    name: 'EN 50160 — 230V / 400V 50Hz (UK / EU / AU)',
    shortLabel: 'EN 50160 (230V 50Hz)',
    region: 'UK / Europe / Australia',
    governingSpec: 'EN 50160 / IEC 61000-4-30',
    nominalVoltageLn: 230.0,
    nominalVoltageLl: 400.0,
    nominalFrequencyHz: 50.0,
    voltageWarnLowerPct: 6.0,
    voltageWarnUpperPct: 6.0,
    voltageCritLowerPct: 10.0,
    voltageCritUpperPct: 10.0,
    freqWarnDeltaHz: 0.5,
    freqCritDeltaHz: 1.0,
    thdVWarnPct: 6.0,
    thdVCritPct: 8.0,
  );

  static const ansi120 = ElectricalStandard(
    id: 'ansi_120_60',
    name: 'ANSI C84.1 / IEEE 519 — 120V / 208V 60Hz (NA)',
    shortLabel: 'ANSI 120/208V 60Hz',
    region: 'North America',
    governingSpec: 'ANSI C84.1 / IEEE 519',
    nominalVoltageLn: 120.0,
    nominalVoltageLl: 208.0,
    nominalFrequencyHz: 60.0,
    voltageWarnLowerPct: 5.0,
    voltageWarnUpperPct: 5.0,
    voltageCritLowerPct: 8.3,
    voltageCritUpperPct: 5.8,
    freqWarnDeltaHz: 0.3,
    freqCritDeltaHz: 0.5,
    thdVWarnPct: 4.0,
    thdVCritPct: 5.0,
  );

  static const ansi277 = ElectricalStandard(
    id: 'ansi_277_60',
    name: 'ANSI C84.1 / IEEE 519 — 277V / 480V 60Hz (NA)',
    shortLabel: 'ANSI 277/480V 60Hz',
    region: 'North America (Commercial)',
    governingSpec: 'ANSI C84.1 / IEEE 519',
    nominalVoltageLn: 277.0,
    nominalVoltageLl: 480.0,
    nominalFrequencyHz: 60.0,
    voltageWarnLowerPct: 5.0,
    voltageWarnUpperPct: 5.0,
    voltageCritLowerPct: 8.3,
    voltageCritUpperPct: 5.8,
    freqWarnDeltaHz: 0.3,
    freqCritDeltaHz: 0.5,
    thdVWarnPct: 4.0,
    thdVCritPct: 5.0,
  );

  static const ansiSplit = ElectricalStandard(
    id: 'ansi_split_120_240',
    name: 'ANSI C84.1 — 120V / 240V Split-Phase 60Hz (NA)',
    shortLabel: 'ANSI 120/240V Split',
    region: 'North America (Split-Phase)',
    governingSpec: 'ANSI C84.1 / IEEE 519',
    nominalVoltageLn: 120.0,
    nominalVoltageLl: 240.0,
    nominalFrequencyHz: 60.0,
    voltageWarnLowerPct: 5.0,
    voltageWarnUpperPct: 5.0,
    voltageCritLowerPct: 8.3,
    voltageCritUpperPct: 5.8,
    freqWarnDeltaHz: 0.3,
    freqCritDeltaHz: 0.5,
    thdVWarnPct: 4.0,
    thdVCritPct: 5.0,
  );

  static const List<ElectricalStandard> presets = [
    en50160,
    ansi120,
    ansi277,
    ansiSplit,
  ];

  static ElectricalStandard byId(String? id) {
    for (final s in presets) {
      if (s.id == id) return s;
    }
    return en50160;
  }
}

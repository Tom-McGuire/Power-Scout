/// Categories for Fluke Energy Analyze Plus exported `.txt`/`.csv` files.
enum FlukeFileCategory {
  trend('trend', 'Trend Logging (1s V/I/Power/THD)', true),
  event('event', 'PQ Events (Dips/Swells/Transients)', true),
  hcycle('hcycle', 'Half-Cycle RMS Event Envelopes (10ms)', true),
  wave('wave', 'Raw Oscilloscope Waveforms (~80kHz)', true),
  transient('transient', 'High-Speed Voltage Transients (1MHz)', true),
  demand('demand', 'Power & Energy Demand Intervals', true),
  pq('pq', '10-Min PQ Compliance (Flicker & H0-H50)', true),
  pqFreq10s('pqfreq10s', '10-Sec Frequency (EN 50160)', true),
  pqHarm3s('pqharm3s', '3-Sec Harmonics (H0-H50)', true),
  pqSupraHarm('pqsupraharm', 'Supraharmonics (2.1-30 kHz)', true),
  pqInterHarm('pqinterharm', 'Interharmonics (10-Min)', false),
  pqInterHarm3s('pqinterharm3s', 'Interharmonics (3-Sec)', false),
  unknown('unknown', 'Unrecognized / Skip', false);

  final String key;
  final String label;
  final bool defaultEnabled;
  const FlukeFileCategory(this.key, this.label, this.defaultEnabled);

  static FlukeFileCategory fromKey(String key) {
    for (final c in values) {
      if (c.key == key) return c;
    }
    return FlukeFileCategory.unknown;
  }
}

class ProjectMeta {
  final String siteName;
  final String studyName;
  final String serialNumber;
  final String standardId;
  final List<String> presentPhases;
  final String notes;
  final int schemaVersion;

  const ProjectMeta({
    this.siteName = 'Untitled Power Study',
    this.studyName = '',
    this.serialNumber = '',
    this.standardId = 'en50160_230_50',
    this.presentPhases = const ['L1', 'L2', 'L3', 'N'],
    this.notes = '',
    this.schemaVersion = 1,
  });

  ProjectMeta copyWith({
    String? siteName,
    String? studyName,
    String? serialNumber,
    String? standardId,
    List<String>? presentPhases,
    String? notes,
  }) {
    return ProjectMeta(
      siteName: siteName ?? this.siteName,
      studyName: studyName ?? this.studyName,
      serialNumber: serialNumber ?? this.serialNumber,
      standardId: standardId ?? this.standardId,
      presentPhases: presentPhases ?? this.presentPhases,
      notes: notes ?? this.notes,
      schemaVersion: schemaVersion,
    );
  }
}

class ImportedFileRecord {
  final int id;
  final String filename;
  final FlukeFileCategory category;
  final int importedAtMs;
  final int? startTimeMs;
  final int? endTimeMs;
  final int rowCount;

  const ImportedFileRecord({
    required this.id,
    required this.filename,
    required this.category,
    required this.importedAtMs,
    this.startTimeMs,
    this.endTimeMs,
    required this.rowCount,
  });
}

/// Downsampled (or exact) time bucket for high-speed timeline rendering.
class TrendBucket {
  final int timestampMs;
  final double? vL1Avg, vL1Min, vL1Max;
  final double? vL2Avg, vL2Min, vL2Max;
  final double? vL3Avg, vL3Min, vL3Max;
  final double? vNAvg, vNMin, vNMax;
  final double? iL1Avg, iL1Min, iL1Max;
  final double? iL2Avg, iL2Min, iL2Max;
  final double? iL3Avg, iL3Min, iL3Max;
  final double? iNAvg, iNMin, iNMax;
  final double? freqAvg, freqMin, freqMax;
  final double? pTotalW, sTotalVa, pfTotal, dpfTotal;
  final double? vThdL1, vThdL2, vThdL3;
  final double? iThdL1, iThdL2, iThdL3;

  const TrendBucket({
    required this.timestampMs,
    this.vL1Avg,
    this.vL1Min,
    this.vL1Max,
    this.vL2Avg,
    this.vL2Min,
    this.vL2Max,
    this.vL3Avg,
    this.vL3Min,
    this.vL3Max,
    this.vNAvg,
    this.vNMin,
    this.vNMax,
    this.iL1Avg,
    this.iL1Min,
    this.iL1Max,
    this.iL2Avg,
    this.iL2Min,
    this.iL2Max,
    this.iL3Avg,
    this.iL3Min,
    this.iL3Max,
    this.iNAvg,
    this.iNMin,
    this.iNMax,
    this.freqAvg,
    this.freqMin,
    this.freqMax,
    this.pTotalW,
    this.sTotalVa,
    this.pfTotal,
    this.dpfTotal,
    this.vThdL1,
    this.vThdL2,
    this.vThdL3,
    this.iThdL1,
    this.iThdL2,
    this.iThdL3,
  });
}

class PqEvent {
  final int id;
  final int? flukeId;
  final String orderCode;
  final int startUs;
  final int stopUs;
  final double durationMs;
  final String eventType; // DIP, SWELL, INTERRUPTION, WAVESHAPE, RVC, etc.
  final String channelCode;
  final String phasesLabel;
  final double? absoluteValue;
  final double? depth;
  final String severity;
  final int? waveStartUs;
  final int? waveEndUs;
  final int? rmsStartUs;
  final int? rmsEndUs;
  final int? transientStartUs;
  final int? transientEndUs;

  const PqEvent({
    required this.id,
    this.flukeId,
    required this.orderCode,
    required this.startUs,
    required this.stopUs,
    required this.durationMs,
    required this.eventType,
    required this.channelCode,
    required this.phasesLabel,
    this.absoluteValue,
    this.depth,
    required this.severity,
    this.waveStartUs,
    this.waveEndUs,
    this.rmsStartUs,
    this.rmsEndUs,
    this.transientStartUs,
    this.transientEndUs,
  });

  int get startMs => startUs ~/ 1000;
  int get stopMs => stopUs ~/ 1000;

  bool get isCritical =>
      eventType == 'INTERRUPTION' ||
      eventType == 'DIP' ||
      eventType == 'SWELL' ||
      eventType == 'TRANSIENT' ||
      severity.toUpperCase() == 'HIGH';

  bool get isCanceled => eventType.contains('CANCELED');
}

class WaveformPoint {
  final int timestampUs;
  final double? vL1, vL2, vL3, vN;
  final double? iL1, iL2, iL3, iN;

  const WaveformPoint({
    required this.timestampUs,
    this.vL1,
    this.vL2,
    this.vL3,
    this.vN,
    this.iL1,
    this.iL2,
    this.iL3,
    this.iN,
  });
}

enum FindingSeverity { info, warning, critical }

class PowerFinding {
  final int id;
  final int timestampMs;
  final int? endTimeMs;
  final String category;
  final FindingSeverity severity;
  final String headline;
  final String whatHappened;
  final String equipmentImpact;
  final String whatToCheck;

  const PowerFinding({
    required this.id,
    required this.timestampMs,
    this.endTimeMs,
    required this.category,
    required this.severity,
    required this.headline,
    required this.whatHappened,
    required this.equipmentImpact,
    required this.whatToCheck,
  });
}

class TimelineAnnotation {
  final int id;
  final int timestampMs;
  final String title;
  final String notes;
  final String colorHex;

  const TimelineAnnotation({
    required this.id,
    required this.timestampMs,
    required this.title,
    this.notes = '',
    this.colorHex = '#007ACC',
  });
}

class ImportFilePreview {
  final String filePath;
  final String filename;
  final int sizeBytes;
  FlukeFileCategory category;
  bool selected;
  final String? detectedStudyName;
  final String? detectedSerial;
  final List<String> detectedPhases;
  final int estimatedRows;
  final String? errorMessage;

  ImportFilePreview({
    required this.filePath,
    required this.filename,
    required this.sizeBytes,
    required this.category,
    required this.selected,
    this.detectedStudyName,
    this.detectedSerial,
    this.detectedPhases = const [],
    this.estimatedRows = 0,
    this.errorMessage,
  });
}

class StudySummaryStats {
  final int trendCount;
  final int eventCount;
  final int waveformCount;
  final int hcycleCount;
  final int transientCount;
  final int? minTimeMs;
  final int? maxTimeMs;
  final double? vL1Min, vL1Avg, vL1Max;
  final double? vL2Min, vL2Avg, vL2Max;
  final double? vL3Min, vL3Avg, vL3Max;
  final double? vNMax;
  final double? iL1Max, iL2Max, iL3Max, iNMax;
  final double? freqMin, freqMax;
  final double? maxVthd;
  final double? minPf;
  final double? minVCrestFactor;

  const StudySummaryStats({
    this.trendCount = 0,
    this.eventCount = 0,
    this.waveformCount = 0,
    this.hcycleCount = 0,
    this.transientCount = 0,
    this.minTimeMs,
    this.maxTimeMs,
    this.vL1Min,
    this.vL1Avg,
    this.vL1Max,
    this.vL2Min,
    this.vL2Avg,
    this.vL2Max,
    this.vL3Min,
    this.vL3Avg,
    this.vL3Max,
    this.vNMax,
    this.iL1Max,
    this.iL2Max,
    this.iL3Max,
    this.iNMax,
    this.freqMin,
    this.freqMax,
    this.maxVthd,
    this.minPf,
    this.minVCrestFactor,
  });

  bool get hasData => trendCount > 0 || eventCount > 0;
}

class IncidentWindowResult {
  final int targetTimeMs;
  final int windowMinutes;
  final List<PqEvent> nearbyEvents;
  final List<PowerFinding> nearbyFindings;

  const IncidentWindowResult({
    required this.targetTimeMs,
    required this.windowMinutes,
    required this.nearbyEvents,
    required this.nearbyFindings,
  });

  bool get hasAnomalies => nearbyEvents.isNotEmpty || nearbyFindings.isNotEmpty;
}

/// Aggregated H1..H50 harmonic spectrum per phase (from `_pqharm3s.txt` or `_pq.txt`).
class HarmonicSpectrumData {
  /// Map of phase ('L1', 'L2', 'L3', 'N') -> Map of harmonic order (1..50) -> value
  final Map<String, Map<int, double>> voltageHarmonics;
  final Map<String, Map<int, double>> currentHarmonics;

  /// Map of phase -> Map of frequency in Hz (e.g. 2100..30000) -> value
  final Map<String, Map<int, double>> voltageSupraharmonics;
  final Map<String, Map<int, double>> currentSupraharmonics;

  final int sampleCount;
  final int supraSampleCount;

  const HarmonicSpectrumData({
    this.voltageHarmonics = const {},
    this.currentHarmonics = const {},
    this.voltageSupraharmonics = const {},
    this.currentSupraharmonics = const {},
    this.sampleCount = 0,
    this.supraSampleCount = 0,
  });

  bool get hasHarmonics =>
      voltageHarmonics.values.any((m) => m.isNotEmpty) ||
      currentHarmonics.values.any((m) => m.isNotEmpty);

  bool get hasSupraharmonics =>
      voltageSupraharmonics.values.any((m) => m.isNotEmpty) ||
      currentSupraharmonics.values.any((m) => m.isNotEmpty);
}

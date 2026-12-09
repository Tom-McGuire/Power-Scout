import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../domain/models/power_models.dart';

/// Two-stage classifier for Fluke Energy Analyze Plus `.txt`/`.csv` files:
/// Stage 1: Exact filename suffix matching (`*_trend.txt`, `*_event.txt`, etc.)
/// Stage 2: Header signature verification & dynamic phase detection.
class FlukeFileClassifier {
  static final RegExp _serialRegex = RegExp(r'\(SN\s+([^)]+)\)', caseSensitive: false);
  static final RegExp _studyPrefixRegex = RegExp(r'^([^_\s(]+)');

  /// Classifies a file from disk and builds an [ImportFilePreview].
  static ImportFilePreview inspectFile(String filePath) {
    final file = File(filePath);
    final filename = p.basename(filePath);
    if (!file.existsSync()) {
      return ImportFilePreview(
        filePath: filePath,
        filename: filename,
        sizeBytes: 0,
        category: FlukeFileCategory.unknown,
        selected: false,
        errorMessage: 'File not found',
      );
    }

    final sizeBytes = file.lengthSync();
    final studyMatch = _studyPrefixRegex.firstMatch(filename);
    final serialMatch = _serialRegex.firstMatch(filename);

    String headerLine = '';
    int sampleLineCount = 0;
    try {
      final raf = file.openSync();
      try {
        final bytes = raf.readSync(sizeBytes.clamp(0, 65536));
        final text = String.fromCharCodes(bytes);
        final lines = text.split(RegExp(r'\r?\n'));
        if (lines.isNotEmpty) {
          headerLine = lines.first.replaceFirst('\uFEFF', '').trim();
        }
        // Estimate total rows from average bytes per line in first 64 KB
        final nonEmpty = lines.where((l) => l.trim().isNotEmpty).length;
        if (nonEmpty > 1 && bytes.length < sizeBytes) {
          final avgBytesPerLine = bytes.length / nonEmpty;
          sampleLineCount = ((sizeBytes / avgBytesPerLine) - 1).round().clamp(0, 10000000);
        } else {
          sampleLineCount = (nonEmpty - 1).clamp(0, 10000000);
        }
      } finally {
        raf.closeSync();
      }
    } catch (e) {
      return ImportFilePreview(
        filePath: filePath,
        filename: filename,
        sizeBytes: sizeBytes,
        category: FlukeFileCategory.unknown,
        selected: false,
        errorMessage: 'Unable to read header: $e',
      );
    }

    final byName = classifyByFilename(filename);
    final headers = headerLine.split(',').map((h) => h.trim()).toList();
    final byHeader = classifyByHeader(headers);

    // Header verification takes precedence if filename didn't match or was renamed
    final resolved = byHeader != FlukeFileCategory.unknown ? byHeader : byName;
    final phases = detectPhasesFromHeaders(headers);

    return ImportFilePreview(
      filePath: filePath,
      filename: filename,
      sizeBytes: sizeBytes,
      category: resolved,
      selected: resolved.defaultEnabled,
      detectedStudyName: studyMatch?.group(1),
      detectedSerial: serialMatch?.group(1)?.trim(),
      detectedPhases: phases,
      estimatedRows: sampleLineCount,
    );
  }

  /// Stage 1: Filename pattern matching.
  static FlukeFileCategory classifyByFilename(String filename) {
    final lower = filename.toLowerCase();
    final base = p.basenameWithoutExtension(lower);

    if (base.endsWith('_trend') || base.contains('_trend_')) {
      return FlukeFileCategory.trend;
    }
    if (base.endsWith('_event') || base.endsWith('_events')) {
      return FlukeFileCategory.event;
    }
    if (base.endsWith('_hcycle')) {
      return FlukeFileCategory.hcycle;
    }
    if (base.endsWith('_wave') || base.endsWith('_waveform')) {
      return FlukeFileCategory.wave;
    }
    if (base.endsWith('_transient') || base.endsWith('_transients')) {
      return FlukeFileCategory.transient;
    }
    if (base.endsWith('_demand')) {
      return FlukeFileCategory.demand;
    }
    if (base.endsWith('_pqfreq10s')) {
      return FlukeFileCategory.pqFreq10s;
    }
    if (base.endsWith('_pqharm3s')) {
      return FlukeFileCategory.pqHarm3s;
    }
    if (base.endsWith('_pqsupraharm')) {
      return FlukeFileCategory.pqSupraHarm;
    }
    if (base.endsWith('_pqinterharm3s')) {
      return FlukeFileCategory.pqInterHarm3s;
    }
    if (base.endsWith('_pqinterharm')) {
      return FlukeFileCategory.pqInterHarm;
    }
    if (base.endsWith('_pq')) {
      return FlukeFileCategory.pq;
    }
    return FlukeFileCategory.unknown;
  }

  /// Stage 2: Header signature verification.
  static FlukeFileCategory classifyByHeader(List<String> headers) {
    if (headers.isEmpty) return FlukeFileCategory.unknown;
    final set = headers.map((h) => h.toLowerCase()).toSet();

    if (set.contains('trend_period') ||
        headers.any((h) => h.startsWith('Vrms_L1N_avg') && set.contains('trend_period'))) {
      return FlukeFileCategory.trend;
    }
    if (set.contains('type') && set.contains('depth') && set.contains('channel')) {
      return FlukeFileCategory.event;
    }
    if (set.contains('tableindex') &&
        headers.any((h) => h.startsWith('Time_Voltage_'))) {
      return FlukeFileCategory.hcycle;
    }
    if (set.contains('tableindex') && set.contains('nanos') &&
        headers.any((h) => h.startsWith('Voltage_'))) {
      return FlukeFileCategory.transient;
    }
    if (set.contains('demand_period')) {
      return FlukeFileCategory.demand;
    }
    if (set.contains('tableindex') &&
        headers.any((h) => h.startsWith('Time(') || h == 'Time') &&
        headers.any((h) => h.startsWith('Voltage_'))) {
      return FlukeFileCategory.wave;
    }
    if (set.contains('pq_period') || headers.any((h) => h.startsWith('FlickerPst'))) {
      return FlukeFileCategory.pq;
    }
    if (headers.length <= 6 && set.contains('frequency_avg')) {
      return FlukeFileCategory.pqFreq10s;
    }
    if (headers.any((h) => h.startsWith('VlowSupraharm_'))) {
      return FlukeFileCategory.pqSupraHarm;
    }
    if (headers.any((h) => h.startsWith('Viharm_'))) {
      return FlukeFileCategory.pqInterHarm;
    }
    if (headers.any((h) => h.startsWith('Vharm_'))) {
      return FlukeFileCategory.pqHarm3s;
    }
    return FlukeFileCategory.unknown;
  }

  /// Dynamically detects present electrical phases from CSV headers.
  static List<String> detectPhasesFromHeaders(List<String> headers) {
    final phases = <String>{};
    for (final h in headers) {
      if (h.contains('L1N') || h.contains('_L1_') || h.endsWith('_L1')) {
        phases.add('L1');
      }
      if (h.contains('L2N') || h.contains('_L2_') || h.endsWith('_L2')) {
        phases.add('L2');
      }
      if (h.contains('L3N') || h.contains('_L3_') || h.endsWith('_L3')) {
        phases.add('L3');
      }
      if (h.contains('_N_') || h.endsWith('_N')) {
        phases.add('N');
      }
    }
    final ordered = <String>[];
    for (final p in ['L1', 'L2', 'L3', 'N']) {
      if (phases.contains(p)) ordered.add(p);
    }
    return ordered;
  }

  /// Decodes Fluke's 5-character event channel codes (e.g. `-1---`, `--2--`, `P12--`, `P123-`).
  static String decodeChannelCode(String code) {
    final c = code.trim();
    if (c.isEmpty) return 'Unknown';
    final isPoly = c.startsWith('P');
    final phases = <String>[];
    if (c.contains('1')) phases.add('L1');
    if (c.contains('2')) phases.add('L2');
    if (c.contains('3')) phases.add('L3');
    if (c.contains('N') || c.contains('4')) phases.add('N');
    if (phases.isEmpty) return c;
    final joined = phases.join(' + ');
    return isPoly ? '$joined (Polyphase)' : joined;
  }
}

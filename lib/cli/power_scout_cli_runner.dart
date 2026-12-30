import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;

import '../core/standards/electrical_standard.dart';
import '../data/database/pscout_database.dart';
import '../data/services/analysis/power_triage_engine.dart';
import '../data/services/import/fluke_csv_parser.dart';
import '../data/services/import/fluke_file_classifier.dart';
import '../data/services/report_export_service.dart';
import '../domain/models/power_models.dart';

const String powerScoutAppVersion = '0.6.0-beta+1';

/// Headless CLI worker for Power Scout (`power_scout_cli`).
///
/// Subcommands:
/// - `classify`  : Classify Fluke Energy Analyze Plus CSV/TXT files.
/// - `analyze`   : Import Fluke exports, run power quality triage, and optionally save `.pscout`.
/// - `events`    : List PQ events from a `.pscout` study file.
/// - `correlate` : Correlate events & findings around an incident timestamp.
/// - `export`    : Export a `.pscout` study to Markdown or CSV.
/// - `gui`       : Inspect or shut down a running Power Scout GUI via SuiteControlServer (44116).
/// - `version` / `capabilities` (built into [SuiteCliRunner]).
class PowerScoutCliRunner extends SuiteCliRunner {
  PowerScoutCliRunner({
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
  }) : super(
         appId: 'power-scout',
         appName: 'Power Scout',
         executableName: 'power_scout_cli',
         version: powerScoutAppVersion,
         description:
             'Power Scout CLI — headless Fluke 173x/174x/177x power quality analyzer & troubleshooting worker.',
         defaultControlPort: SuiteControlPorts.powerScout,
         supportedModes: const ['headless', 'connect'],
       ) {
    addCommand(_ClassifyCommand());
    addCommand(_AnalyzeCommand());
    addCommand(_EventsCommand());
    addCommand(_CorrelateCommand());
    addCommand(_ExportCommand());
    addCommand(_GuiCommand());
  }
}

// =============================================================================
// Shared Helpers
// =============================================================================

List<String> _collectFlukeFiles(String inputPath) {
  final type = FileSystemEntity.typeSync(inputPath);
  if (type == FileSystemEntityType.file) {
    return [inputPath];
  }
  if (type == FileSystemEntityType.directory) {
    final dir = Directory(inputPath);
    final files = dir
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((fp) {
          final lower = fp.toLowerCase();
          return lower.endsWith('.txt') || lower.endsWith('.csv');
        })
        .toList()
      ..sort();
    return files;
  }
  return const [];
}

ElectricalStandard? _resolveStandardArg(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final key = raw.trim().toLowerCase();
  switch (key) {
    case 'auto':
      return null;
    case 'iec':
    case 'en50160':
    case 'en50160_230_50':
    case 'uk':
    case 'eu':
    case '230v':
      return ElectricalStandard.en50160;
    case 'ansi':
    case 'ansi120':
    case 'ansi_120_60':
    case 'us':
    case '120v':
      return ElectricalStandard.ansi120;
    case 'ansi277':
    case 'ansi_277_60':
    case '277v':
    case '480v':
      return ElectricalStandard.ansi277;
    case 'ansi_split':
    case 'ansi_split_120_240':
    case 'split':
    case '240v':
      return ElectricalStandard.ansiSplit;
    default:
      return ElectricalStandard.byId(raw);
  }
}

int? _parseTimestampMs(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final asInt = int.tryParse(trimmed);
  if (asInt != null) {
    // Support seconds (10 digits) or milliseconds (13 digits)
    return asInt.abs() < 100000000000 ? asInt * 1000 : asInt;
  }
  final parsedUs = FlukeCsvParser.parseTimestampUs(trimmed);
  if (parsedUs != null) return parsedUs ~/ 1000;
  try {
    return DateTime.parse(trimmed).millisecondsSinceEpoch;
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> _eventToJson(PqEvent e) => {
  'id': e.id,
  'event_type': e.eventType,
  'start_ms': e.startMs,
  'start_iso': DateTime.fromMillisecondsSinceEpoch(e.startMs, isUtc: true)
      .toIso8601String(),
  'stop_ms': e.stopMs,
  'duration_ms': e.durationMs,
  'phases': e.phasesLabel,
  'absolute_value': e.absoluteValue,
  'depth': e.depth,
  'severity': e.severity,
  'is_canceled': e.isCanceled,
};

Map<String, dynamic> _findingToJson(PowerFinding f) => {
  'id': f.id,
  'timestamp_ms': f.timestampMs,
  'timestamp_iso':
      DateTime.fromMillisecondsSinceEpoch(f.timestampMs, isUtc: true)
          .toIso8601String(),
  if (f.endTimeMs != null) 'end_time_ms': f.endTimeMs,
  'category': f.category,
  'severity': f.severity.name,
  'headline': f.headline,
  'what_happened': f.whatHappened,
  'equipment_impact': f.equipmentImpact,
  'what_to_check': f.whatToCheck,
};

Map<String, dynamic> _statsToJson(StudySummaryStats s) => {
  'trend_count': s.trendCount,
  'event_count': s.eventCount,
  'min_time_ms': s.minTimeMs,
  'max_time_ms': s.maxTimeMs,
  'v_l1': {'min': s.vL1Min, 'avg': s.vL1Avg, 'max': s.vL1Max},
  'v_l2': {'min': s.vL2Min, 'avg': s.vL2Avg, 'max': s.vL2Max},
  'v_l3': {'min': s.vL3Min, 'avg': s.vL3Avg, 'max': s.vL3Max},
  'v_n_max': s.vNMax,
  'i_l1_max': s.iL1Max,
  'i_l2_max': s.iL2Max,
  'i_l3_max': s.iL3Max,
  'i_n_max': s.iNMax,
  'freq_min': s.freqMin,
  'freq_max': s.freqMax,
  'max_vthd': s.maxVthd,
  'min_pf': s.minPf,
  'min_v_crest_factor': s.minVCrestFactor,
};

// =============================================================================
// classify
// =============================================================================

class _ClassifyCommand extends SuiteCliCommand {
  _ClassifyCommand() {
    argParser.addOption(
      'path',
      abbr: 'p',
      help: 'Path to a Fluke CSV/TXT file or a directory of Fluke exports.',
      valueHelp: 'FILE_OR_DIR',
    );
  }

  @override
  String get name => 'classify';

  @override
  String get description =>
      'Classify Fluke Energy Analyze Plus CSV/TXT files by filename and header signature.';

  @override
  Future<int> run() async {
    final targetPath =
        (argResults?['path'] as String?) ??
        (argResults?.rest.isNotEmpty == true ? argResults!.rest.first : null);
    if (targetPath == null || targetPath.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_PATH',
        message: 'Provide --path <file-or-dir> to classify.',
      );
    }

    final files = _collectFlukeFiles(targetPath);
    if (files.isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'NO_FILES_FOUND',
        message: 'No .csv or .txt files found at: $targetPath',
      );
    }

    final previews = files.map(FlukeFileClassifier.inspectFile).toList();
    final rows = previews
        .map(
          (item) => {
            'file_path': item.filePath,
            'filename': item.filename,
            'category': item.category.key,
            'label': item.category.label,
            'size_bytes': item.sizeBytes,
            'estimated_rows': item.estimatedRows,
            'detected_study_name': item.detectedStudyName,
            'detected_serial': item.detectedSerial,
            'detected_phases': item.detectedPhases,
            'default_selected': item.selected,
            if (item.errorMessage != null) 'error': item.errorMessage,
          },
        )
        .toList();

    return emitSuccess(
      {
        'path': p.absolute(targetPath),
        'count': rows.length,
        'files': rows,
      },
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln(
          '${'CATEGORY'.padRight(16)} ${'ROWS'.padLeft(8)}  ${'PHASES'.padRight(12)} FILENAME',
        );
        buf.writeln('-' * 76);
        for (final item in previews) {
          final phases = item.detectedPhases.isEmpty
              ? '-'
              : item.detectedPhases.join(',');
          buf.writeln(
            '${item.category.key.padRight(16)} ${item.estimatedRows.toString().padLeft(8)}  ${phases.padRight(12)} ${item.filename}',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

// =============================================================================
// analyze
// =============================================================================

class _AnalyzeCommand extends SuiteCliCommand {
  _AnalyzeCommand() {
    argParser
      ..addOption(
        'input',
        abbr: 'i',
        help: 'Path to a Fluke CSV/TXT file or a directory of Fluke exports.',
        valueHelp: 'FILE_OR_DIR',
      )
      ..addOption(
        'standard',
        abbr: 's',
        defaultsTo: 'auto',
        help:
            'Electrical standard: auto, iec (en50160), ansi (ansi120), ansi277, ansi_split.',
      )
      ..addOption(
        'save-study',
        help: 'Optional path to save the imported study as a .pscout file.',
        valueHelp: 'OUT.pscout',
      )
      ..addFlag(
        'include-all',
        help: 'Import all classified files including optional interharmonics.',
        defaultsTo: false,
      );
  }

  @override
  String get name => 'analyze';

  @override
  String get description =>
      'Import Fluke CSV/TXT files, run plain-English power quality triage, and optionally save a .pscout study.';

  @override
  Future<int> run() async {
    final inputPath =
        (argResults?['input'] as String?) ??
        (argResults?.rest.isNotEmpty == true ? argResults!.rest.first : null);
    if (inputPath == null || inputPath.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_INPUT',
        message: 'Provide --input <file-or-dir> to analyze.',
      );
    }

    final files = _collectFlukeFiles(inputPath);
    if (files.isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'NO_FILES_FOUND',
        message: 'No .csv or .txt files found at: $inputPath',
      );
    }

    final includeAll = argResults?['include-all'] as bool? ?? false;
    final standardArg = argResults?['standard'] as String? ?? 'auto';
    final saveStudyPath = argResults?['save-study'] as String?;

    final previews = files.map(FlukeFileClassifier.inspectFile).toList();
    final toImport = previews
        .where(
          (item) =>
              item.category != FlukeFileCategory.unknown &&
              (includeAll || item.selected),
        )
        .toList();

    if (toImport.isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'NO_SUPPORTED_FILES',
        message: 'None of the files at $inputPath matched a known Fluke export format.',
      );
    }

    final db = PscoutDatabase();
    try {
      db.openNewWorkingSession();

      String? studyName;
      String? serial;
      final detectedPhases = <String>{};
      final importedSummary = <Map<String, dynamic>>[];

      for (final item in toImport) {
        final res = await FlukeCsvParser.importFile(
          db: db,
          filePath: item.filePath,
          category: item.category,
        );
        studyName ??= item.detectedStudyName;
        serial ??= item.detectedSerial;
        detectedPhases.addAll(res.detectedPhases);
        detectedPhases.addAll(item.detectedPhases);
        importedSummary.add({
          'filename': res.filename,
          'category': res.category.key,
          'rows_imported': res.rowsImported,
          'rows_skipped': res.rowsSkipped,
        });
      }

      final stats = db.getSummaryStats();
      final explicitStd = _resolveStandardArg(standardArg);
      final resolvedStd =
          explicitStd ??
          PowerTriageEngine.detectBestStandard(stats) ??
          ElectricalStandard.en50160;

      final currentMeta = db.getProjectMeta();
      final updatedPhases = detectedPhases.isNotEmpty
          ? ['L1', 'L2', 'L3', 'N'].where(detectedPhases.contains).toList()
          : currentMeta.presentPhases;

      db.saveProjectMeta(
        currentMeta.copyWith(
          siteName: studyName ?? currentMeta.siteName,
          studyName: studyName ?? currentMeta.studyName,
          serialNumber: serial ?? currentMeta.serialNumber,
          standardId: resolvedStd.id,
          presentPhases: updatedPhases,
        ),
      );

      final findings = PowerTriageEngine.analyzeAndStore(db, resolvedStd);
      final events = db.queryEvents();
      final realEvents = events.where((e) => !e.isCanceled).toList();
      final finalStats = db.getSummaryStats();

      String? savedPath;
      if (saveStudyPath != null && saveStudyPath.trim().isNotEmpty) {
        db.saveToFile(saveStudyPath, switchToSavedFile: true);
        savedPath = db.activePath;
      }

      final critCount =
          findings.where((f) => f.severity == FindingSeverity.critical).length;
      final warnCount =
          findings.where((f) => f.severity == FindingSeverity.warning).length;
      final verdict = critCount > 0
          ? 'CRITICAL'
          : (warnCount > 0 ? 'WARNING' : 'HEALTHY');

      return emitSuccess(
        {
          'verdict': verdict,
          'standard': {
            'id': resolvedStd.id,
            'name': resolvedStd.name,
            'short_label': resolvedStd.shortLabel,
            'auto_detected': explicitStd == null,
          },
          'study_name': studyName ?? currentMeta.siteName,
          'serial_number': serial ?? '',
          'phases': updatedPhases,
          'saved_study_path': ?savedPath,
          'imported_files': importedSummary,
          'summary': _statsToJson(finalStats),
          'counts': {
            'critical': critCount,
            'warning': warnCount,
            'info': findings.length - critCount - warnCount,
            'events_total': events.length,
            'events_active': realEvents.length,
          },
          'findings': findings.map(_findingToJson).toList(),
        },
        tableRenderer: (_) {
          final buf = StringBuffer();
          buf.writeln(
            'Power Scout Analysis — Verdict: $verdict (${resolvedStd.shortLabel})',
          );
          buf.writeln(
            'Trend samples: ${finalStats.trendCount} | Active PQ events: ${realEvents.length} | Findings: ${findings.length} ($critCount critical, $warnCount warning)',
          );
          if (savedPath != null) {
            buf.writeln('Saved study: $savedPath');
          }
          if (findings.isNotEmpty) {
            buf.writeln('');
            for (final f in findings) {
              buf.writeln(
                '[${f.severity.name.toUpperCase().padRight(8)}] ${f.headline}',
              );
            }
          }
          return buf.toString().trimRight();
        },
      );
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'ANALYZE_FAILED',
        message: 'Analysis failed: $e',
      );
    } finally {
      db.close();
    }
  }
}

// =============================================================================
// events
// =============================================================================

class _EventsCommand extends SuiteCliCommand {
  _EventsCommand() {
    argParser
      ..addOption(
        'study',
        abbr: 's',
        help: 'Path to an existing .pscout study file.',
        valueHelp: 'STUDY.pscout',
      )
      ..addOption(
        'start-ms',
        help: 'Filter events ending on or after this epoch ms or ISO-8601 timestamp.',
      )
      ..addOption(
        'end-ms',
        help: 'Filter events starting on or before this epoch ms or ISO-8601 timestamp.',
      )
      ..addOption(
        'type',
        abbr: 't',
        help: 'Filter by event type (e.g., DIP, SWELL, INTERRUPTION, WAVESHAPE, TRANSIENT, RVC).',
      )
      ..addFlag(
        'include-canceled',
        help: 'Include canceled/flagged-out PQ events.',
        defaultsTo: false,
      );
  }

  @override
  String get name => 'events';

  @override
  String get description => 'List power quality events stored in a .pscout study.';

  @override
  Future<int> run() async {
    final studyPath =
        (argResults?['study'] as String?) ??
        (argResults?.rest.isNotEmpty == true ? argResults!.rest.first : null);
    if (studyPath == null || studyPath.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_STUDY',
        message: 'Provide --study <file.pscout>.',
      );
    }
    if (!File(studyPath).existsSync()) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'STUDY_NOT_FOUND',
        message: 'Study file not found: $studyPath',
      );
    }

    final startArg = argResults?['start-ms'] as String?;
    final endArg = argResults?['end-ms'] as String?;
    final typeArg = argResults?['type'] as String?;
    final includeCanceled = argResults?['include-canceled'] as bool? ?? false;

    final startMs = startArg != null ? _parseTimestampMs(startArg) : null;
    final endMs = endArg != null ? _parseTimestampMs(endArg) : null;

    final db = PscoutDatabase();
    try {
      db.openFile(studyPath);
      var events = db.queryEvents(
        startMs: startMs,
        endMs: endMs,
      );
      if (typeArg != null && typeArg.trim().isNotEmpty) {
        final targetType = typeArg.trim().toUpperCase();
        events = events
            .where((e) => e.eventType.toUpperCase() == targetType)
            .toList();
      }
      if (!includeCanceled) {
        events = events.where((e) => !e.isCanceled).toList();
      }

      return emitSuccess(
        {
          'study': p.absolute(studyPath),
          'count': events.length,
          'events': events.map(_eventToJson).toList(),
        },
        tableRenderer: (_) {
          if (events.isEmpty) return 'No matching PQ events.';
          final buf = StringBuffer();
          buf.writeln(
            '${'TIME (UTC)'.padRight(24)} ${'TYPE'.padRight(13)} ${'PHASE'.padRight(8)} ${'DUR(ms)'.padLeft(9)} ${'VALUE'.padLeft(9)} ${'DEPTH'.padLeft(9)} SEVERITY',
          );
          buf.writeln('-' * 86);
          for (final e in events) {
            final ts = DateTime.fromMillisecondsSinceEpoch(e.startMs, isUtc: true)
                .toIso8601String();
            buf.writeln(
              '${ts.padRight(24)} ${e.eventType.padRight(13)} ${e.phasesLabel.padRight(8)} ${e.durationMs.toStringAsFixed(1).padLeft(9)} ${(e.absoluteValue?.toStringAsFixed(2) ?? '-').padLeft(9)} ${(e.depth?.toStringAsFixed(2) ?? '-').padLeft(9)} ${e.severity}',
            );
          }
          return buf.toString().trimRight();
        },
      );
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'EVENTS_QUERY_FAILED',
        message: 'Failed to read events from $studyPath: $e',
      );
    } finally {
      db.close();
    }
  }
}

// =============================================================================
// correlate
// =============================================================================

class _CorrelateCommand extends SuiteCliCommand {
  _CorrelateCommand() {
    argParser
      ..addOption(
        'study',
        abbr: 's',
        help: 'Path to an existing .pscout study file.',
        valueHelp: 'STUDY.pscout',
      )
      ..addOption(
        'at',
        help: 'Incident timestamp (ISO-8601 or epoch milliseconds).',
        valueHelp: 'TIMESTAMP',
      )
      ..addOption(
        'window-sec',
        abbr: 'w',
        defaultsTo: '300',
        help: 'Half-window around --at in seconds (default 300 = ±5 minutes).',
      );
  }

  @override
  String get name => 'correlate';

  @override
  String get description =>
      'Check for power disturbances and findings within a time window around an equipment incident.';

  @override
  Future<int> run() async {
    final studyPath = argResults?['study'] as String?;
    final atRaw = argResults?['at'] as String?;
    final windowSecRaw = argResults?['window-sec'] as String? ?? '300';

    if (studyPath == null || studyPath.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_STUDY',
        message: 'Provide --study <file.pscout>.',
      );
    }
    if (atRaw == null || atRaw.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_TIMESTAMP',
        message: 'Provide --at <iso8601-or-epoch-ms>.',
      );
    }
    if (!File(studyPath).existsSync()) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'STUDY_NOT_FOUND',
        message: 'Study file not found: $studyPath',
      );
    }

    final targetMs = _parseTimestampMs(atRaw);
    if (targetMs == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_TIMESTAMP',
        message: 'Could not parse --at timestamp: $atRaw',
      );
    }

    final windowSec = int.tryParse(windowSecRaw);
    if (windowSec == null || windowSec <= 0) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_WINDOW',
        message: '--window-sec must be a positive integer.',
      );
    }

    final db = PscoutDatabase();
    try {
      db.openFile(studyPath);
      final halfMs = windowSec * 1000;
      final startMs = targetMs - halfMs;
      final endMs = targetMs + halfMs;

      final nearbyEvents = db
          .queryEvents(startMs: startMs, endMs: endMs)
          .where((e) => !e.isCanceled)
          .toList();
      final nearbyFindings = db.getFindings().where((f) {
        return f.timestampMs >= startMs && f.timestampMs <= endMs;
      }).toList();

      final correlated = nearbyEvents.isNotEmpty || nearbyFindings.isNotEmpty;

      return emitSuccess(
        {
          'study': p.absolute(studyPath),
          'target_ms': targetMs,
          'target_iso': DateTime.fromMillisecondsSinceEpoch(
            targetMs,
            isUtc: true,
          ).toIso8601String(),
          'window_sec': windowSec,
          'window_start_ms': startMs,
          'window_end_ms': endMs,
          'correlated': correlated,
          'verdict': correlated
              ? 'POWER_DISTURBANCE_CORRELATED'
              : 'NO_POWER_DISTURBANCE_IN_WINDOW',
          'nearby_events': nearbyEvents.map(_eventToJson).toList(),
          'nearby_findings': nearbyFindings.map(_findingToJson).toList(),
        },
        tableRenderer: (_) {
          final buf = StringBuffer();
          buf.writeln(
            correlated
                ? 'CORRELATED: ${nearbyEvents.length} PQ event(s), ${nearbyFindings.length} finding(s) within ±${windowSec}s.'
                : 'CLEAR: No PQ events or findings within ±${windowSec}s of $atRaw.',
          );
          for (final e in nearbyEvents) {
            buf.writeln(
              '  EVENT   ${e.eventType} on ${e.phasesLabel} (${e.durationMs.toStringAsFixed(1)} ms, severity=${e.severity})',
            );
          }
          for (final f in nearbyFindings) {
            buf.writeln(
              '  FINDING [${f.severity.name.toUpperCase()}] ${f.headline}',
            );
          }
          return buf.toString().trimRight();
        },
      );
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'CORRELATE_FAILED',
        message: 'Correlation failed: $e',
      );
    } finally {
      db.close();
    }
  }
}

// =============================================================================
// export
// =============================================================================

class _ExportCommand extends SuiteCliCommand {
  _ExportCommand() {
    argParser
      ..addOption(
        'study',
        abbr: 's',
        help: 'Path to an existing .pscout study file.',
        valueHelp: 'STUDY.pscout',
      )
      ..addOption(
        'format',
        abbr: 'f',
        defaultsTo: 'markdown',
        allowed: const ['markdown', 'csv'],
        help: 'Report format: markdown or csv.',
      )
      ..addOption(
        'out',
        abbr: 'o',
        help: 'Optional output file path. If omitted, content is returned in envelope.',
        valueHelp: 'OUT_FILE',
      );
  }

  @override
  String get name => 'export';

  @override
  String get description =>
      'Export a .pscout study to a client-ready Markdown report or CSV log.';

  @override
  Future<int> run() async {
    final studyPath =
        (argResults?['study'] as String?) ??
        (argResults?.rest.isNotEmpty == true ? argResults!.rest.first : null);
    if (studyPath == null || studyPath.trim().isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_STUDY',
        message: 'Provide --study <file.pscout>.',
      );
    }
    if (!File(studyPath).existsSync()) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'STUDY_NOT_FOUND',
        message: 'Study file not found: $studyPath',
      );
    }

    final exportFormat = argResults?['format'] as String? ?? 'markdown';
    final outPath = argResults?['out'] as String?;

    final db = PscoutDatabase();
    try {
      db.openFile(studyPath);
      final meta = db.getProjectMeta();
      final standard = ElectricalStandard.byId(meta.standardId);
      final stats = db.getSummaryStats();
      final findings = db.getFindings();
      final events = db.queryEvents();
      final annotations = db.getAnnotations();
      final files = db.getImportedFiles();

      final content = exportFormat == 'csv'
          ? ReportExportService.generateEventsAndFindingsCsv(
              findings: findings,
              events: events,
            )
          : ReportExportService.generateMarkdownReport(
              meta: meta,
              standard: standard,
              stats: stats,
              findings: findings,
              events: events,
              annotations: annotations,
              files: files,
            );

      if (outPath != null && outPath.trim().isNotEmpty) {
        final outFile = File(outPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsStringSync(content);
        return emitSuccess(
          {
            'study': p.absolute(studyPath),
            'format': exportFormat,
            'output_path': p.absolute(outPath),
            'bytes_written': content.length,
          },
          tableRenderer: (_) =>
              'Exported $exportFormat report (${content.length} bytes) to $outPath',
        );
      }

      return emitSuccess(
        {
          'study': p.absolute(studyPath),
          'format': exportFormat,
          'content': content,
        },
        tableRenderer: (_) => content.trimRight(),
      );
    } catch (e) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'EXPORT_FAILED',
        message: 'Export failed: $e',
      );
    } finally {
      db.close();
    }
  }
}

// =============================================================================
// gui status | results | shutdown
// =============================================================================

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(
      _GuiActionSubcommand(
        'status',
        'Query GET /status on a running Power Scout GUI instance.',
      ),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'results',
        'Query GET /results on a running Power Scout GUI instance.',
      ),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'shutdown',
        'Send POST /shutdown to a running Power Scout GUI instance.',
      ),
    );
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Inspect or shut down a running Power Scout GUI instance.';
}

class _GuiActionSubcommand extends SuiteCliCommand {
  _GuiActionSubcommand(this.name, this.description);

  @override
  final String name;

  @override
  final String description;

  @override
  String get executionMode => 'connect';

  @override
  Future<int> run() async {
    final client = SuiteControlClient.resolve(
      appIdOrAlias: 'power-scout',
      hostOverride: suiteRunner.controlHost,
      portOverride: suiteRunner.controlPortOption,
      tokenOverride: suiteRunner.controlToken,
      timeout: suiteRunner.timeoutDuration ?? const Duration(seconds: 5),
    );

    final SuiteCliEnvelope response;
    switch (name) {
      case 'status':
        response = await client.getStatus();
      case 'results':
        response = await client.getResults();
      case 'shutdown':
        response = await client.shutdown();
      default:
        return emitFailure(
          exitCode: SuiteExitCode.usageError,
          code: 'UNKNOWN_SUBCOMMAND',
          message: 'Unknown gui subcommand: $name',
        );
    }

    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }

    return emitSuccess(response.data);
  }
}

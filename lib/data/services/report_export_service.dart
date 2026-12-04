import 'package:intl/intl.dart';

import '../../core/standards/electrical_standard.dart';
import '../../domain/models/power_models.dart';

/// Generates client-ready Markdown troubleshooting reports and CSV exports
/// from an active Power Scout study.
class ReportExportService {
  static final DateFormat _dtFmt = DateFormat('yyyy-MM-dd HH:mm:ss');

  static String generateMarkdownReport({
    required ProjectMeta meta,
    required ElectricalStandard standard,
    required StudySummaryStats stats,
    required List<PowerFinding> findings,
    required List<PqEvent> events,
    required List<TimelineAnnotation> annotations,
    required List<ImportedFileRecord> files,
  }) {
    final buf = StringBuffer();
    final nowStr = _dtFmt.format(DateTime.now());
    final startStr = stats.minTimeMs != null
        ? _dtFmt.format(DateTime.fromMillisecondsSinceEpoch(stats.minTimeMs!))
        : '—';
    final endStr = stats.maxTimeMs != null
        ? _dtFmt.format(DateTime.fromMillisecondsSinceEpoch(stats.maxTimeMs!))
        : '—';

    final critCount =
        findings.where((f) => f.severity == FindingSeverity.critical).length;
    final warnCount =
        findings.where((f) => f.severity == FindingSeverity.warning).length;
    final realEvents = events.where((e) => !e.isCanceled).toList();

    buf.writeln('# Power Scout — Power Quality Troubleshooting Report');
    buf.writeln();
    buf.writeln('- **Site / Study:** ${meta.siteName}');
    if (meta.serialNumber.isNotEmpty) {
      buf.writeln('- **Fluke Serial Number:** `${meta.serialNumber}`');
    }
    buf.writeln('- **Electrical Standard:** ${standard.name}');
    buf.writeln('- **Recording Window:** `$startStr` → `$endStr`');
    buf.writeln('- **Generated:** `$nowStr`');
    buf.writeln();

    buf.writeln('## 1. Executive Verdict');
    if (critCount > 0) {
      buf.writeln(
        '> **CRITICAL ISSUES DETECTED ($critCount critical, $warnCount warning):** '
        'Power disturbances were recorded that can directly explain equipment reboots, trips, or erratic behavior.',
      );
    } else if (warnCount > 0) {
      buf.writeln(
        '> **WARNINGS DETECTED ($warnCount warning):** '
        'Some power metrics approached or exceeded ${standard.shortLabel} thresholds. Review findings below.',
      );
    } else {
      buf.writeln(
        '> **POWER HEALTHY:** All logged voltage, neutral, frequency, harmonic, and PQ event metrics remained within ${standard.shortLabel} limits. Power is unlikely to be the root cause.',
      );
    }
    buf.writeln();

    buf.writeln('## 2. Measurement Summary');
    buf.writeln('| Metric | Observed Value | Standard Limit (${standard.shortLabel}) |');
    buf.writeln('| :--- | :--- | :--- |');
    buf.writeln('| Trend Samples | ${stats.trendCount} | — |');
    buf.writeln('| PQ Events (Non-Canceled) | ${realEvents.length} | 0 unexplained |');
    if (stats.vL1Avg != null) {
      buf.writeln(
        '| Voltage L1 (Min / Avg / Max) | ${stats.vL1Min?.toStringAsFixed(1)} / ${stats.vL1Avg?.toStringAsFixed(1)} / ${stats.vL1Max?.toStringAsFixed(1)} V | ${standard.vCritMin.toStringAsFixed(0)}–${standard.vCritMax.toStringAsFixed(0)} V |',
      );
    }
    if (stats.vL2Avg != null) {
      buf.writeln(
        '| Voltage L2 (Min / Avg / Max) | ${stats.vL2Min?.toStringAsFixed(1)} / ${stats.vL2Avg?.toStringAsFixed(1)} / ${stats.vL2Max?.toStringAsFixed(1)} V | ${standard.vCritMin.toStringAsFixed(0)}–${standard.vCritMax.toStringAsFixed(0)} V |',
      );
    }
    if (stats.vL3Avg != null) {
      buf.writeln(
        '| Voltage L3 (Min / Avg / Max) | ${stats.vL3Min?.toStringAsFixed(1)} / ${stats.vL3Avg?.toStringAsFixed(1)} / ${stats.vL3Max?.toStringAsFixed(1)} V | ${standard.vCritMin.toStringAsFixed(0)}–${standard.vCritMax.toStringAsFixed(0)} V |',
      );
    }
    if (stats.vNMax != null) {
      buf.writeln(
        '| Neutral-to-Earth Peak (V_N) | ${stats.vNMax!.toStringAsFixed(2)} V | < ${standard.neutralVoltageCritV.toStringAsFixed(0)} V |',
      );
    }
    if (stats.maxVthd != null) {
      buf.writeln(
        '| Peak Voltage THD (THD-V) | ${stats.maxVthd!.toStringAsFixed(1)}% | ≤ ${standard.thdVCritPct.toStringAsFixed(0)}% |',
      );
    }
    if (stats.minPf != null) {
      buf.writeln(
        '| Minimum Power Factor | ${stats.minPf!.toStringAsFixed(2)} | ≥ ${standard.minPowerFactorWarn.toStringAsFixed(2)} |',
      );
    }
    buf.writeln();

    buf.writeln('## 3. Plain-English Findings (${findings.length})');
    if (findings.isEmpty) {
      buf.writeln('_No anomalies detected._');
    } else {
      for (final f in findings) {
        final ts = _dtFmt.format(
          DateTime.fromMillisecondsSinceEpoch(f.timestampMs),
        );
        buf.writeln('### [${f.severity.name.toUpperCase()}] ${f.headline}');
        buf.writeln('- **Time:** `$ts`');
        buf.writeln('- **What Happened:** ${f.whatHappened}');
        buf.writeln('- **Equipment Impact:** ${f.equipmentImpact}');
        buf.writeln('- **What to Check:** ${f.whatToCheck}');
        buf.writeln();
      }
    }

    if (annotations.isNotEmpty) {
      buf.writeln('## 4. Technician Timeline Notes (${annotations.length})');
      for (final a in annotations) {
        final ts = _dtFmt.format(
          DateTime.fromMillisecondsSinceEpoch(a.timestampMs),
        );
        buf.writeln('- **`$ts` — ${a.title}**: ${a.notes}');
      }
      buf.writeln();
    }

    if (realEvents.isNotEmpty) {
      buf.writeln('## 5. Power Quality Events Log (${realEvents.length})');
      buf.writeln('| Time | Type | Phase | Duration (ms) | Value | Depth | Severity |');
      buf.writeln('| :--- | :--- | :--- | ---: | ---: | ---: | :--- |');
      for (final e in realEvents) {
        final ts = _dtFmt.format(
          DateTime.fromMillisecondsSinceEpoch(e.startMs),
        );
        buf.writeln(
          '| `$ts` | ${e.eventType} | ${e.phasesLabel} | ${e.durationMs.toStringAsFixed(1)} | ${e.absoluteValue?.toStringAsFixed(2) ?? "-"} | ${e.depth?.toStringAsFixed(2) ?? "-"} | ${e.severity} |',
        );
      }
      buf.writeln();
    }

    if (files.isNotEmpty) {
      buf.writeln('## 6. Imported Source Files');
      for (final f in files) {
        buf.writeln('- `${f.filename}` (${f.category.key}, ${f.rowCount} rows)');
      }
    }

    return buf.toString();
  }

  static String generateEventsAndFindingsCsv({
    required List<PowerFinding> findings,
    required List<PqEvent> events,
  }) {
    final buf = StringBuffer();
    buf.writeln(
      'RecordType,Timestamp,Severity,CategoryOrEvent,Phase,DurationMs,Value,Depth,Headline,Details',
    );

    String esc(String s) => '"${s.replaceAll('"', '""')}"';

    for (final f in findings) {
      final ts = _dtFmt.format(
        DateTime.fromMillisecondsSinceEpoch(f.timestampMs),
      );
      buf.writeln(
        'FINDING,$ts,${f.severity.name.toUpperCase()},${f.category},,,,,${esc(f.headline)},${esc("${f.whatHappened} | Impact: ${f.equipmentImpact} | Check: ${f.whatToCheck}")}',
      );
    }

    for (final e in events.where((e) => !e.isCanceled)) {
      final ts = _dtFmt.format(
        DateTime.fromMillisecondsSinceEpoch(e.startMs),
      );
      buf.writeln(
        'PQ_EVENT,$ts,${e.severity},${e.eventType},${esc(e.phasesLabel)},${e.durationMs.toStringAsFixed(2)},${e.absoluteValue?.toStringAsFixed(3) ?? ""},${e.depth?.toStringAsFixed(3) ?? ""},${esc("${e.eventType} on ${e.phasesLabel}")},',
      );
    }

    return buf.toString();
  }
}

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/power_models.dart';
import '../../view_models/power_scout_view_model.dart';
import 'timeline/minimap_scrubber.dart';
import 'timeline/track_chart_painter.dart';

/// Synchronized multi-track zoomable & scrubbable power timeline.
class SyncedTimelineView extends StatelessWidget {
  final PowerScoutViewModel vm;
  final ValueChanged<PqEvent> onEventTap;
  final VoidCallback onAddNoteTap;

  const SyncedTimelineView({
    super.key,
    required this.vm,
    required this.onEventTap,
    required this.onAddNoteTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!vm.stats.hasData) {
      return Center(
        child: Text(
          'Load Demo Study or Import Fluke Files to inspect the timeline.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    final buckets = vm.visibleBuckets;
    final phases = vm.enabledPhases;
    final std = vm.standard;
    final events = vm.visibleEvents;
    final showEnv = vm.showMinMaxEnvelope;

    // 1. Voltage Track Series
    final voltageSeries = <ChartSeries>[];
    if (phases.contains('L1') && buckets.any((b) => b.vL1Avg != null)) {
      voltageSeries.add(
        ChartSeries(
          label: 'V_L1',
          color: AppTheme.phaseL1,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.vL1Avg,
                  min: b.vL1Min,
                  max: b.vL1Max,
                ),
              )
              .toList(),
        ),
      );
    }
    if (phases.contains('L2') && buckets.any((b) => b.vL2Avg != null)) {
      voltageSeries.add(
        ChartSeries(
          label: 'V_L2',
          color: AppTheme.phaseL2,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.vL2Avg,
                  min: b.vL2Min,
                  max: b.vL2Max,
                ),
              )
              .toList(),
        ),
      );
    }
    if (phases.contains('L3') && buckets.any((b) => b.vL3Avg != null)) {
      voltageSeries.add(
        ChartSeries(
          label: 'V_L3',
          color: AppTheme.phaseL3,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.vL3Avg,
                  min: b.vL3Min,
                  max: b.vL3Max,
                ),
              )
              .toList(),
        ),
      );
    }

    // 2. Current Track Series
    final currentSeries = <ChartSeries>[];
    if (phases.contains('L1') && buckets.any((b) => b.iL1Avg != null)) {
      currentSeries.add(
        ChartSeries(
          label: 'I_L1',
          color: AppTheme.phaseL1,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.iL1Avg,
                  min: b.iL1Min,
                  max: b.iL1Max,
                ),
              )
              .toList(),
        ),
      );
    }
    if (phases.contains('L2') && buckets.any((b) => b.iL2Avg != null)) {
      currentSeries.add(
        ChartSeries(
          label: 'I_L2',
          color: AppTheme.phaseL2,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.iL2Avg,
                  min: b.iL2Min,
                  max: b.iL2Max,
                ),
              )
              .toList(),
        ),
      );
    }
    if (phases.contains('L3') && buckets.any((b) => b.iL3Avg != null)) {
      currentSeries.add(
        ChartSeries(
          label: 'I_L3',
          color: AppTheme.phaseL3,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.iL3Avg,
                  min: b.iL3Min,
                  max: b.iL3Max,
                ),
              )
              .toList(),
        ),
      );
    }
    if (phases.contains('N') && buckets.any((b) => b.iNAvg != null)) {
      currentSeries.add(
        ChartSeries(
          label: 'I_N',
          color: AppTheme.phaseN,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.iNAvg,
                  min: b.iNMin,
                  max: b.iNMax,
                ),
              )
              .toList(),
        ),
      );
    }

    // 3. Neutral-to-Earth Voltage OR THD-V Track
    final qualitySeries = <ChartSeries>[];
    if (phases.contains('N') && buckets.any((b) => b.vNAvg != null)) {
      qualitySeries.add(
        ChartSeries(
          label: 'V_N-PE (V)',
          color: AppTheme.phaseN,
          showEnvelope: showEnv,
          points: buckets
              .map(
                (b) => ChartPoint(
                  timestampMs: b.timestampMs,
                  avg: b.vNAvg,
                  min: b.vNMin,
                  max: b.vNMax,
                ),
              )
              .toList(),
        ),
      );
    }
    if (buckets.any((b) => b.vThdL1 != null)) {
      qualitySeries.add(
        ChartSeries(
          label: 'THD-V L1 (%)',
          color: AppTheme.warning,
          showEnvelope: false,
          points: buckets
              .map(
                (b) => ChartPoint(timestampMs: b.timestampMs, avg: b.vThdL1),
              )
              .toList(),
        ),
      );
    }
    if (buckets.any((b) => b.pfTotal != null)) {
      qualitySeries.add(
        ChartSeries(
          label: 'Power Factor',
          color: AppTheme.powerActive,
          showEnvelope: false,
          points: buckets
              .map(
                (b) => ChartPoint(timestampMs: b.timestampMs, avg: b.pfTotal),
              )
              .toList(),
        ),
      );
    }

    return Column(
      children: [
        // Zoom hint strip
        Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceHigh,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.zoom_in, size: 13, color: AppTheme.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Scroll to zoom • Drag across chart to zoom range • Double-click to reset • Click red/amber event pins for 80 kHz waveform',
                  style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              InkWell(
                onTap: onAddNoteTap,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bookmark_add_outlined,
                        size: 13, color: AppTheme.powerActive),
                    const SizedBox(width: 4),
                    Text(
                      '+ Add Note (${vm.annotations.length})',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.powerActive,
                      ),
                    ),
                  ],
                ),
              ),
              if (vm.viewStartMs != vm.fullStartMs ||
                  vm.viewEndMs != vm.fullEndMs) ...[
                const SizedBox(width: 14),
                InkWell(
                  onTap: vm.resetZoom,
                  child: Text(
                    'Reset Zoom',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.accent,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Stacked synchronized tracks
        Expanded(
          flex: 4,
          child: TrackChartWidget(
            title: 'RMS Voltage (V)',
            unit: 'V',
            series: voltageSeries,
            viewStartMs: vm.viewStartMs,
            viewEndMs: vm.viewEndMs,
            hoverTimeMs: vm.hoverTimeMs,
            incidentTimeMs: vm.incidentResult?.targetTimeMs,
            events: events,
            annotations: vm.annotations,
            toleranceBand: ToleranceBand(
              warnMin: std.vWarnMin,
              warnMax: std.vWarnMax,
              critMin: std.vCritMin,
              critMax: std.vCritMax,
            ),
            showToleranceBands: vm.showToleranceBands,
            onInfoTap: () => vm.selectGlossary('vrms'),
            onHoverTimeChanged: vm.setHoverTime,
            onZoomRange: vm.zoomToRange,
            onResetZoom: vm.resetZoom,
            onEventTap: onEventTap,
          ),
        ),
        Expanded(
          flex: 3,
          child: TrackChartWidget(
            title: 'RMS Current (A)',
            unit: 'A',
            series: currentSeries,
            viewStartMs: vm.viewStartMs,
            viewEndMs: vm.viewEndMs,
            hoverTimeMs: vm.hoverTimeMs,
            incidentTimeMs: vm.incidentResult?.targetTimeMs,
            events: events,
            annotations: vm.annotations,
            showToleranceBands: false,
            onInfoTap: () => vm.selectGlossary('irms'),
            onHoverTimeChanged: vm.setHoverTime,
            onZoomRange: vm.zoomToRange,
            onResetZoom: vm.resetZoom,
            onEventTap: onEventTap,
          ),
        ),
        Expanded(
          flex: 3,
          child: TrackChartWidget(
            title: 'Neutral Voltage (V_N), THD-V (%) & Power Factor',
            unit: '',
            series: qualitySeries,
            viewStartMs: vm.viewStartMs,
            viewEndMs: vm.viewEndMs,
            hoverTimeMs: vm.hoverTimeMs,
            incidentTimeMs: vm.incidentResult?.targetTimeMs,
            events: events,
            annotations: vm.annotations,
            showToleranceBands: false,
            showTimeAxis: true,
            onInfoTap: () => vm.selectGlossary('v_n'),
            onHoverTimeChanged: vm.setHoverTime,
            onZoomRange: vm.zoomToRange,
            onResetZoom: vm.resetZoom,
            onEventTap: onEventTap,
          ),
        ),

        // Overview Minimap Scrubber
        MinimapScrubber(
          overviewBuckets: vm.overviewBuckets,
          allEvents: vm.allEvents,
          fullStartMs: vm.fullStartMs,
          fullEndMs: vm.fullEndMs,
          viewStartMs: vm.viewStartMs,
          viewEndMs: vm.viewEndMs,
          onRangeChanged: vm.zoomToRange,
        ),
      ],
    );
  }
}

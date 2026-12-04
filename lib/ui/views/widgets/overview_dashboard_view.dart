import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/power_models.dart';
import '../../view_models/power_scout_view_model.dart';
import 'itic_curve_widget.dart';

/// Executive Health Scorecard + Plain-English Troubleshooting Findings list.
class OverviewDashboardView extends StatelessWidget {
  final PowerScoutViewModel vm;
  final VoidCallback onImportTap;
  final ValueChanged<PqEvent> onInspectEvent;

  const OverviewDashboardView({
    super.key,
    required this.vm,
    required this.onImportTap,
    required this.onInspectEvent,
  });

  @override
  Widget build(BuildContext context) {
    if (!vm.stats.hasData) {
      return _buildEmptyHero();
    }

    final std = vm.standard;
    final stats = vm.stats;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Scorecard Row
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _scoreCard(
                title: 'Voltage Range',
                value: _voltageRangeSummary(stats),
                subtitle: 'Limit: ${std.vCritMin.toStringAsFixed(0)}–${std.vCritMax.toStringAsFixed(0)} V (${std.shortLabel})',
                statusColor: _voltageStatusColor(vm),
                icon: Icons.bolt,
                onHelp: () => vm.selectGlossary('vrms'),
              ),
              _scoreCard(
                title: 'Neutral-to-Earth (V_N)',
                value: stats.vNMax != null
                    ? 'Peak ${stats.vNMax!.toStringAsFixed(2)} V'
                    : 'Not Logged',
                subtitle: 'Safe < ${std.neutralVoltageWarnV.toStringAsFixed(0)} V • Crit > ${std.neutralVoltageCritV.toStringAsFixed(0)} V',
                statusColor: (stats.vNMax ?? 0) > std.neutralVoltageCritV
                    ? AppTheme.error
                    : ((stats.vNMax ?? 0) > std.neutralVoltageWarnV
                        ? AppTheme.warning
                        : AppTheme.success),
                icon: Icons.electrical_services,
                onHelp: () => vm.selectGlossary('v_n'),
              ),
              _scoreCard(
                title: 'PQ Events',
                value: '${vm.allEvents.where((e) => !e.isCanceled).length} Events',
                subtitle: stats.waveformCount > 0
                    ? '${stats.waveformCount} waveform pts captured'
                    : 'Dips, Swells, Waveshape, RVC',
                statusColor: vm.allEvents.any((e) => !e.isCanceled && e.isCritical)
                    ? AppTheme.error
                    : (vm.allEvents.any((e) => !e.isCanceled)
                        ? AppTheme.warning
                        : AppTheme.success),
                icon: Icons.waves,
                onHelp: () => vm.selectGlossary('events'),
              ),
              _scoreCard(
                title: 'Harmonics (THD-V)',
                value: stats.maxVthd != null
                    ? 'Peak ${stats.maxVthd!.toStringAsFixed(1)}%'
                    : 'Not Logged',
                subtitle: 'Limit ≤ ${std.thdVCritPct.toStringAsFixed(0)}% (${std.governingSpec})',
                statusColor: (stats.maxVthd ?? 0) > std.thdVCritPct
                    ? AppTheme.warning
                    : AppTheme.success,
                icon: Icons.graphic_eq,
                onHelp: () => vm.selectGlossary('thd'),
              ),
              _scoreCard(
                title: 'Power Factor',
                value: stats.minPf != null
                    ? 'Min ${stats.minPf!.toStringAsFixed(2)} PF'
                    : 'Not Logged',
                subtitle: 'Healthy ≥ ${std.minPowerFactorWarn.toStringAsFixed(2)} under load',
                statusColor: (stats.minPf ?? 1.0) < std.minPowerFactorWarn
                    ? AppTheme.warning
                    : AppTheme.success,
                icon: Icons.speed,
                onHelp: () => vm.selectGlossary('pf'),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // CBEMA / ITIC Equipment Survival Curve (when PQ events exist)
          if (vm.allEvents.any((e) => !e.isCanceled)) ...[
            IticCurveWidget(
              events: vm.allEvents,
              standard: std,
              onEventTap: onInspectEvent,
            ),
            const SizedBox(height: 18),
          ],

          // Section Header
          Row(
            children: [
              Text(
                'PLAIN-ENGLISH POWER TROUBLESHOOTING FINDINGS (${vm.findings.length})',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.7,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: () => vm.setActiveTab(PowerScoutTab.timeline),
                icon: const Icon(Icons.timeline, size: 15),
                label: const Text('Open Interactive Timeline',
                    style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (vm.findings.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.success.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppTheme.success.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle, color: AppTheme.success, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'All logged voltage, neutral, frequency, harmonic, and PQ event metrics stayed within ${std.shortLabel} limits. Power is unlikely to be causing equipment issues.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            ...vm.findings.map((f) => _findingCard(f)),
        ],
      ),
    );
  }

  Widget _buildEmptyHero() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 580),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt, size: 48, color: AppTheme.accent),
            const SizedBox(height: 12),
            Text(
              'Welcome to Power Scout',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Import exported Fluke Energy Analyze Plus files (*_trend.txt, *_event.txt, *_wave.txt, *_hcycle.txt, *_pq.txt) or load the built-in 3-phase Demo Study to explore zoomable timelines, 80 kHz event waveforms, and plain-English power quality triage.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onImportTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.success,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.file_upload_outlined, size: 17),
                  label: const Text('Import Fluke Files'),
                ),
                OutlinedButton.icon(
                  onPressed: vm.loadDemoStudy,
                  icon: const Icon(Icons.play_circle_outline, size: 17),
                  label: const Text('Load Demo Study'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _scoreCard({
    required String title,
    required String value,
    required String subtitle,
    required Color statusColor,
    required IconData icon,
    required VoidCallback onHelp,
  }) {
    return Container(
      width: 235,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: statusColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              InkWell(
                onTap: onHelp,
                child: Icon(Icons.help_outline,
                    size: 14, color: AppTheme.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _findingCard(PowerFinding f) {
    final col = f.severity == FindingSeverity.critical
        ? AppTheme.error
        : (f.severity == FindingSeverity.warning
            ? AppTheme.warning
            : AppTheme.accent);
    final tsStr = DateFormat('yyyy-MM-dd HH:mm:ss')
        .format(DateTime.fromMillisecondsSinceEpoch(f.timestampMs));

    // Find matching PQ event if one exists at this timestamp
    PqEvent? linkedEvent;
    for (final e in vm.allEvents) {
      if (!e.isCanceled && (e.startMs - f.timestampMs).abs() < 2000) {
        linkedEvent = e;
        break;
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: col),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: col.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            f.severity.name.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: col,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            f.headline,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          tsStr,
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            color: AppTheme.textMuted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (linkedEvent != null)
                          OutlinedButton.icon(
                            onPressed: () => onInspectEvent(linkedEvent!),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                            ),
                            icon: const Icon(Icons.waves, size: 13),
                            label: const Text(
                              'Waveform',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: () => vm.jumpToTimestamp(f.timestampMs),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new, size: 13),
                          label: const Text(
                            'Jump',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _line('What Happened:', f.whatHappened),
                    const SizedBox(height: 3),
                    _line('Equipment Impact:', f.equipmentImpact),
                    const SizedBox(height: 3),
                    _line('What to Check:', f.whatToCheck),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(String label, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 118,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
          ),
        ),
      ],
    );
  }

  String _voltageRangeSummary(StudySummaryStats s) {
    final mins = <double>[
      if (s.vL1Avg != null && s.vL1Avg! > 15 && s.vL1Min != null) s.vL1Min!,
      if (s.vL2Avg != null && s.vL2Avg! > 15 && s.vL2Min != null) s.vL2Min!,
      if (s.vL3Avg != null && s.vL3Avg! > 15 && s.vL3Min != null) s.vL3Min!,
    ];
    final maxs = <double>[
      if (s.vL1Avg != null && s.vL1Avg! > 15 && s.vL1Max != null) s.vL1Max!,
      if (s.vL2Avg != null && s.vL2Avg! > 15 && s.vL2Max != null) s.vL2Max!,
      if (s.vL3Avg != null && s.vL3Avg! > 15 && s.vL3Max != null) s.vL3Max!,
    ];
    if (mins.isEmpty || maxs.isEmpty) return 'No Live Phase';
    mins.sort();
    maxs.sort();
    return '${mins.first.toStringAsFixed(1)}–${maxs.last.toStringAsFixed(1)} V';
  }

  Color _voltageStatusColor(PowerScoutViewModel vm) {
    if (vm.findings.any(
      (f) => f.category == 'voltage' && f.severity == FindingSeverity.critical,
    )) {
      return AppTheme.error;
    }
    if (vm.findings.any(
      (f) => f.category == 'voltage' && f.severity == FindingSeverity.warning,
    )) {
      return AppTheme.warning;
    }
    return AppTheme.success;
  }
}

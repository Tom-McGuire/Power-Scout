import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/standards/metric_glossary.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/power_models.dart';
import '../../view_models/power_scout_view_model.dart';

/// Tier 5 Collapsible Bottom Inspector (4 tabs matching Scout Suite standard).
class BottomInspectorPanel extends StatefulWidget {
  final PowerScoutViewModel vm;
  final ValueChanged<PqEvent> onInspectEvent;

  const BottomInspectorPanel({
    super.key,
    required this.vm,
    required this.onInspectEvent,
  });

  @override
  State<BottomInspectorPanel> createState() => _BottomInspectorPanelState();
}

class _BottomInspectorPanelState extends State<BottomInspectorPanel> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    return Container(
      height: vm.inspectorExpanded ? 225 : 32,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: Column(
        children: [
          // Tab Bar Header
          Container(
            height: 31,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                _tabBtn(0, 'CURSOR READOUT'),
                _tabBtn(1, 'PLAIN-ENGLISH EXPLAINER'),
                _tabBtn(2, 'NEARBY EVENTS (${vm.visibleEvents.length})'),
                _tabBtn(3, 'PROJECT & FILES (${vm.importedFiles.length})'),
                const Spacer(),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  icon: Icon(
                    vm.inspectorExpanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_up,
                    size: 16,
                    color: AppTheme.textSecondary,
                  ),
                  tooltip: vm.inspectorExpanded ? 'Collapse Inspector' : 'Expand Inspector',
                  onPressed: vm.toggleInspector,
                ),
              ],
            ),
          ),

          if (vm.inspectorExpanded)
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  _buildCursorReadout(vm),
                  _buildGlossary(vm),
                  _buildNearbyEvents(vm),
                  _buildProjectFiles(vm),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _tabBtn(int idx, String label) {
    final active = _tabIndex == idx && widget.vm.inspectorExpanded;
    return InkWell(
      onTap: () {
        setState(() => _tabIndex = idx);
        if (!widget.vm.inspectorExpanded) widget.vm.toggleInspector();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? AppTheme.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
            color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildCursorReadout(PowerScoutViewModel vm) {
    final b = vm.hoveredBucket;
    if (b == null) {
      return Center(
        child: Text(
          'Hover or scrub across the Timeline charts to inspect live L1/L2/L3/N values at any timestamp.',
          style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
      );
    }

    final tsStr = DateFormat('yyyy-MM-dd HH:mm:ss')
        .format(DateTime.fromMillisecondsSinceEpoch(b.timestampMs));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'TIMESTAMP: $tsStr',
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
              color: AppTheme.accent,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              _kv('V L1', _fmt(b.vL1Avg, 'V'), AppTheme.phaseL1),
              _kv('V L2', _fmt(b.vL2Avg, 'V'), AppTheme.phaseL2),
              _kv('V L3', _fmt(b.vL3Avg, 'V'), AppTheme.phaseL3),
              _kv('V N-PE', _fmt(b.vNAvg, 'V', 2), AppTheme.phaseN),
              _kv('I L1', _fmt(b.iL1Avg, 'A'), AppTheme.phaseL1),
              _kv('I L2', _fmt(b.iL2Avg, 'A'), AppTheme.phaseL2),
              _kv('I L3', _fmt(b.iL3Avg, 'A'), AppTheme.phaseL3),
              _kv('I Neutral', _fmt(b.iNAvg, 'A'), AppTheme.phaseN),
              _kv('Active Power', b.pTotalW != null ? '${(b.pTotalW! / 1000).toStringAsFixed(2)} kW' : '—', AppTheme.powerActive),
              _kv('Apparent', b.sTotalVa != null ? '${(b.sTotalVa! / 1000).toStringAsFixed(2)} kVA' : '—', AppTheme.powerApparent),
              _kv('PF / DPF', '${_fmt(b.pfTotal, '', 2)} / ${_fmt(b.dpfTotal, '', 2)}', AppTheme.textPrimary),
              _kv('Frequency', _fmt(b.freqAvg, 'Hz', 2), AppTheme.textPrimary),
              _kv('THD-V L1', _fmt(b.vThdL1, '%', 1), AppTheme.warning),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kv(String label, String value, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 9, color: AppTheme.textMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlossary(PowerScoutViewModel vm) {
    final entry =
        MetricGlossary.byKey(vm.selectedGlossaryKey) ?? MetricGlossary.entries.first;
    return Row(
      children: [
        SizedBox(
          width: 210,
          child: ListView.builder(
            itemCount: MetricGlossary.entries.length,
            itemBuilder: (_, i) {
              final e = MetricGlossary.entries[i];
              final sel = e.key == entry.key;
              return InkWell(
                onTap: () => vm.selectGlossary(e.key),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  color: sel
                      ? AppTheme.accent.withValues(alpha: 0.16)
                      : Colors.transparent,
                  child: Text(
                    e.title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                      color: sel ? AppTheme.textPrimary : AppTheme.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              );
            },
          ),
        ),
        VerticalDivider(width: 1, color: AppTheme.border),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry.title}  (${entry.unit})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  entry.plainEnglish,
                  style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 6),
                Text(
                  'Normal: ${entry.normalRange}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.success,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Watch Out: ${entry.whenBad}',
                  style: TextStyle(fontSize: 11, color: AppTheme.warning),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNearbyEvents(PowerScoutViewModel vm) {
    final evts = vm.visibleEvents;
    if (evts.isEmpty) {
      return Center(
        child: Text(
          'No PQ events inside the currently zoomed timeline window.',
          style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: evts.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.border),
      itemBuilder: (_, i) {
        final e = evts[i];
        final ts = DateFormat('HH:mm:ss.SSS')
            .format(DateTime.fromMillisecondsSinceEpoch(e.startMs));
        return ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: Icon(
            Icons.waves,
            size: 16,
            color: e.isCritical ? AppTheme.error : AppTheme.warning,
          ),
          title: Text(
            '${e.eventType} on ${e.phasesLabel}  •  ${e.durationMs.toStringAsFixed(1)} ms',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.textPrimary,
            ),
          ),
          subtitle: Text(
            '$ts  |  Value: ${e.absoluteValue?.toStringAsFixed(2) ?? "-"}  |  Depth: ${e.depth?.toStringAsFixed(2) ?? "-"}',
            style: TextStyle(
              fontSize: 10,
              fontFamily: 'monospace',
              color: AppTheme.textSecondary,
            ),
          ),
          trailing: OutlinedButton(
            onPressed: () => widget.onInspectEvent(e),
            child: const Text('Inspect Waveform', style: TextStyle(fontSize: 10)),
          ),
        );
      },
    );
  }

  Widget _buildProjectFiles(PowerScoutViewModel vm) {
    final files = vm.importedFiles;
    final notes = vm.annotations;
    final fmt = DateFormat('HH:mm:ss');
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Imported Source Files
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Site: ${vm.meta.siteName}  •  Serial: ${vm.meta.serialNumber.isEmpty ? "—" : vm.meta.serialNumber}  •  DB: ${vm.savedProjectPath ?? "Unsaved temporary DB"}',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: AppTheme.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: files.isEmpty
                      ? Text('No files imported yet.',
                          style: TextStyle(
                              fontSize: 11, color: AppTheme.textMuted))
                      : ListView.builder(
                          itemCount: files.length,
                          itemBuilder: (_, i) {
                            final f = files[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                '• [${f.category.key}] ${f.filename} — ${f.rowCount} rows',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: AppTheme.textPrimary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          VerticalDivider(width: 16, color: AppTheme.border),
          // Right: Saved Timeline Bookmarks / Notes
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'TIMELINE NOTES (${notes.length})',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    color: AppTheme.powerActive,
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: notes.isEmpty
                      ? Text(
                          'No bookmarks yet. Click "+ Add Note" on the Timeline to mark equipment events.',
                          style: TextStyle(
                              fontSize: 11, color: AppTheme.textMuted),
                        )
                      : ListView.builder(
                          itemCount: notes.length,
                          itemBuilder: (_, i) {
                            final n = notes[i];
                            final ts = fmt.format(
                              DateTime.fromMillisecondsSinceEpoch(n.timestampMs),
                            );
                            return Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () => vm.jumpToTimestamp(n.timestampMs),
                                    child: Text(
                                      '[$ts] ${n.title}${n.notes.isNotEmpty ? " — ${n.notes}" : ""}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.textPrimary,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 22,
                                    minHeight: 22,
                                  ),
                                  icon: Icon(Icons.close,
                                      size: 13, color: AppTheme.textMuted),
                                  tooltip: 'Delete Note',
                                  onPressed: () => vm.deleteAnnotation(n.id),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(double? v, String unit, [int decimals = 1]) {
    if (v == null) return '—';
    final s = v.toStringAsFixed(decimals);
    return unit.isEmpty ? s : '$s $unit';
  }
}

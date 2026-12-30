import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../core/standards/electrical_standard.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/power_models.dart';
import '../view_models/power_scout_view_model.dart';
import 'widgets/bottom_inspector_panel.dart';
import 'widgets/fixture_extractor_dialog.dart';
import 'widgets/fixture_library_dialog.dart';
import 'widgets/harmonics_spectrum_view.dart';
import 'widgets/import_preview_dialog.dart';
import 'widgets/overview_dashboard_view.dart';
import 'widgets/synced_timeline_view.dart';
import 'widgets/timeline/oscilloscope_event_dialog.dart';
import 'widgets/user_manual_dialog.dart';

class MainScreen extends StatelessWidget {
  const MainScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<PowerScoutViewModel>();

    return Scaffold(
      backgroundColor: AppTheme.scaffoldBg,
      body: Column(
        children: [
          // TIER 1: 52px Top Control Bar (Scout Suite Standard)
          _buildTopControlBar(context, vm),

          // TIER 2: Global Health / Error / Incident Banner
          _buildStatusBanner(context, vm),

          // TIER 3: 44px View Switcher, Phase Toggles & Incident Time Tool
          _buildToolbar(context, vm),

          // TIER 4: Primary Workspace
          Expanded(
            child: vm.isBusy
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(
                          vm.statusMessage ?? 'Working...',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  )
                : _buildWorkspace(context, vm),
          ),

          // TIER 5: Collapsible Bottom Inspector + Monospace Status Bar
          BottomInspectorPanel(
            vm: vm,
            onInspectEvent: (e) => _openOscilloscope(context, vm, e),
          ),
          _buildFooterStatusBar(vm),
        ],
      ),
    );
  }

  static final RoundedRectangleBorder _btnShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(6),
  );

  Widget _buildTopControlBar(BuildContext context, PowerScoutViewModel vm) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Left Cluster: Branding -> Standard -> Primary Actions
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Zone 1: Branding
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Icon(Icons.bolt, size: 18, color: AppTheme.accent),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'POWER SCOUT',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Fluke Power Quality & Troubleshooting',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 14),

                    // Zone 2: Electrical Standard Selector (uniform 32px height)
                    Container(
                      width: 195,
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceHigh,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: vm.standard.id,
                          isDense: true,
                          isExpanded: true,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textPrimary,
                          ),
                          dropdownColor: AppTheme.surfaceElevated,
                          iconEnabledColor: AppTheme.textSecondary,
                          items: ElectricalStandard.presets
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s.id,
                                  child: Text(
                                    s.shortLabel,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            if (id != null) {
                              vm.setStandard(ElectricalStandard.byId(id));
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),

                    // Zone 3: Primary Actions (Import / Folder / Open / Save — uniform 32px height)
                    FilledButton.icon(
                      onPressed: vm.isBusy
                          ? null
                          : () => _pickAndImportFiles(context, vm),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: _btnShape,
                      ),
                      icon: const Icon(Icons.file_upload_outlined, size: 15),
                      label: const Text(
                        'Import Files',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: vm.isBusy
                          ? null
                          : () => _pickAndImportFolder(context, vm),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: _btnShape,
                      ),
                      icon: const Icon(
                        Icons.drive_folder_upload_outlined,
                        size: 15,
                      ),
                      label: const Text(
                        'Folder',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: vm.isBusy ? null : () => _openPscout(vm),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: _btnShape,
                      ),
                      icon: const Icon(Icons.folder_open, size: 15),
                      label: const Text(
                        'Open',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: (!vm.stats.hasData || vm.isBusy)
                          ? null
                          : () => _savePscout(vm),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: _btnShape,
                      ),
                      icon: Icon(
                        vm.isDirty ? Icons.save_as : Icons.save_outlined,
                        size: 15,
                      ),
                      label: Text(
                        vm.isDirty ? 'Save*' : 'Save',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),

                const SizedBox(width: 16),

                // Right Cluster: Demo -> User Manual (?) -> Clear -> Export (all uniform 32px height)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Zone 4: Demo & User Manual
                    OutlinedButton.icon(
                      onPressed: vm.isBusy ? null : vm.loadDemoStudy,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: _btnShape,
                      ),
                      icon: const Icon(Icons.play_circle_outline, size: 15),
                      label: const Text(
                        'Load Demo',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 32,
                      height: 32,
                      child: Tooltip(
                        message: 'User Manual & Field Guide',
                        child: OutlinedButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => const UserManualDialog(),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(32, 32),
                            maximumSize: const Size(32, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: _btnShape,
                          ),
                          child: Icon(
                            Icons.help_outline,
                            size: 15,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),

                    // Zone 5: Clear & Export Menu
                    OutlinedButton.icon(
                      onPressed: vm.isBusy ? null : vm.clearProject,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        maximumSize: const Size(double.infinity, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: _btnShape,
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 15),
                      label: const Text(
                        'Clear',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PopupMenuButton<String>(
                      enabled: !vm.isBusy,
                      tooltip: 'Fixture Profile Extractor & Shared Library',
                      color: AppTheme.surfaceElevated,
                      onSelected: (choice) {
                        if (choice == 'extract') {
                          showDialog<void>(
                            context: context,
                            builder: (_) => FixtureExtractorDialog(
                              studyDb: vm.database,
                              defaultSiteName: vm.meta.siteName,
                              defaultLogger: vm.meta.serialNumber.isNotEmpty
                                  ? 'Fluke (${vm.meta.serialNumber})'
                                  : 'Fluke 173x/177x',
                            ),
                          );
                        } else if (choice == 'library') {
                          showDialog<void>(
                            context: context,
                            builder: (_) => const FixtureLibraryDialog(),
                          );
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'extract',
                          enabled: vm.stats.hasData,
                          child: const Text(
                            'Extract Fixture Profile...',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'library',
                          child: Text(
                            'Shared Fixture Library (fixture_power.db)...',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.tungsten_outlined,
                              size: 15,
                              color: AppTheme.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Fixtures',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              size: 16,
                              color: AppTheme.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PopupMenuButton<String>(
                      enabled: vm.stats.hasData && !vm.isBusy,
                      tooltip: 'Export Troubleshooting Report',
                      color: AppTheme.surfaceElevated,
                      onSelected: (choice) => _handleExport(context, vm, choice),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'md_file',
                          child: Text('Export Markdown Report (.md)',
                              style: TextStyle(fontSize: 12)),
                        ),
                        PopupMenuItem(
                          value: 'csv_file',
                          child: Text('Export Findings & Events (.csv)',
                              style: TextStyle(fontSize: 12)),
                        ),
                        PopupMenuItem(
                          value: 'copy_md',
                          child: Text('Copy Markdown Summary to Clipboard',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ],
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        decoration: BoxDecoration(
                          border: Border.all(color: AppTheme.border),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.download,
                              size: 15,
                              color: vm.stats.hasData
                                  ? AppTheme.textPrimary
                                  : AppTheme.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Export',
                              style: TextStyle(
                                fontSize: 11,
                                color: vm.stats.hasData
                                    ? AppTheme.textPrimary
                                    : AppTheme.textMuted,
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              size: 16,
                              color: vm.stats.hasData
                                  ? AppTheme.textSecondary
                                  : AppTheme.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(BuildContext context, PowerScoutViewModel vm) {
    if (vm.lastError != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        color: AppTheme.error.withValues(alpha: 0.15),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: AppTheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                vm.lastError!,
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (vm.incidentResult != null) {
      final res = vm.incidentResult!;
      final ts = DateFormat('HH:mm:ss')
          .format(DateTime.fromMillisecondsSinceEpoch(res.targetTimeMs));
      final col = res.hasAnomalies ? AppTheme.error : AppTheme.success;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        color: col.withValues(alpha: 0.14),
        child: Row(
          children: [
            Icon(
              res.hasAnomalies ? Icons.warning_amber_rounded : Icons.check_circle,
              size: 16,
              color: col,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                res.hasAnomalies
                    ? 'INCIDENT CHECK ($ts ±${res.windowMinutes}m): Found ${res.nearbyEvents.length} PQ event(s) and ${res.nearbyFindings.length} finding(s) near this time — power is a likely factor.'
                    : 'INCIDENT CHECK ($ts ±${res.windowMinutes}m): Power was clean and within ${vm.standard.shortLabel} limits during this window.',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: vm.clearIncidentCheck,
              child: const Text('Dismiss', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      );
    }

    if (!vm.stats.hasData) return const SizedBox.shrink();

    final crit = vm.criticalCount;
    final warn = vm.warningCount;
    final col = crit > 0
        ? AppTheme.error
        : (warn > 0 ? AppTheme.warning : AppTheme.success);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: col.withValues(alpha: 0.12),
      child: Row(
        children: [
          Icon(
            crit > 0
                ? Icons.report_problem_outlined
                : (warn > 0 ? Icons.warning_amber : Icons.verified_outlined),
            size: 15,
            color: col,
          ),
          const SizedBox(width: 8),
          Text(
            crit > 0
                ? '$crit CRITICAL • $warn WARNING — Power anomalies detected against ${vm.standard.shortLabel}'
                : (warn > 0
                    ? '$warn WARNING(S) — Review findings against ${vm.standard.shortLabel}'
                    : 'POWER HEALTHY — All logged readings within ${vm.standard.shortLabel} limits'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, PowerScoutViewModel vm) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton<PowerScoutTab>(
                      segments: [
                        const ButtonSegment(
                          value: PowerScoutTab.overview,
                          icon: Icon(Icons.dashboard_outlined, size: 14),
                          label:
                              Text('Overview', style: TextStyle(fontSize: 11)),
                        ),
                        const ButtonSegment(
                          value: PowerScoutTab.timeline,
                          icon: Icon(Icons.show_chart, size: 14),
                          label:
                              Text('Timeline', style: TextStyle(fontSize: 11)),
                        ),
                        ButtonSegment(
                          value: PowerScoutTab.events,
                          icon: const Icon(Icons.waves, size: 14),
                          label: Text(
                            'Events (${vm.allEvents.where((e) => !e.isCanceled).length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        const ButtonSegment(
                          value: PowerScoutTab.harmonics,
                          icon: Icon(Icons.graphic_eq, size: 14),
                          label: Text('Harmonics',
                              style: TextStyle(fontSize: 11)),
                        ),
                        const ButtonSegment(
                          value: PowerScoutTab.table,
                          icon: Icon(Icons.table_rows_outlined, size: 14),
                          label: Text('Data Table',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ],
                      selected: {vm.activeTab},
                      onSelectionChanged: (s) => vm.setActiveTab(s.first),
                    ),
                    const SizedBox(width: 12),

                    // Phase Chips
                    for (final ph in ['L1', 'L2', 'L3', 'N']) ...[
                      FilterChip(
                        label: Text(
                          ph,
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            color: vm.enabledPhases.contains(ph)
                                ? AppTheme.phaseColor(ph)
                                : AppTheme.textMuted,
                          ),
                        ),
                        selected: vm.enabledPhases.contains(ph),
                        onSelected: (_) => vm.togglePhase(ph),
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        showCheckmark: false,
                      ),
                      const SizedBox(width: 4),
                    ],

                    const SizedBox(width: 6),
                    FilterChip(
                      label: Text(
                        'Normal Bands',
                        style: TextStyle(
                          fontSize: 10,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      tooltip:
                          'Show standard voltage tolerance limits (EN 50160 / ANSI)',
                      selected: vm.showToleranceBands,
                      onSelected: (_) => vm.toggleToleranceBands(),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    FilterChip(
                      label: Text(
                        'Min/Max Band',
                        style: TextStyle(
                          fontSize: 10,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      tooltip:
                          'Show shaded Min–Max spike envelope around Avg lines',
                      selected: vm.showMinMaxEnvelope,
                      onSelected: (_) => vm.toggleMinMaxEnvelope(),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),

                const SizedBox(width: 12),

                // Check Incident Time Button
                OutlinedButton.icon(
                  onPressed: vm.stats.hasData
                      ? () => _showIncidentTimeDialog(context, vm)
                      : null,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    shape: _btnShape,
                  ),
                  icon:
                      Icon(Icons.manage_search, size: 15, color: AppTheme.accent),
                  label: const Text(
                    'Check Incident Time',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWorkspace(BuildContext context, PowerScoutViewModel vm) {
    switch (vm.activeTab) {
      case PowerScoutTab.overview:
        return OverviewDashboardView(
          vm: vm,
          onImportTap: () => _pickAndImportFiles(context, vm),
          onInspectEvent: (e) => _openOscilloscope(context, vm, e),
        );
      case PowerScoutTab.timeline:
        return SyncedTimelineView(
          vm: vm,
          onEventTap: (e) => _openOscilloscope(context, vm, e),
          onAddNoteTap: () => _showAddNoteDialog(context, vm),
        );
      case PowerScoutTab.events:
        return _buildEventsTable(context, vm);
      case PowerScoutTab.harmonics:
        return HarmonicsSpectrumView(vm: vm);
      case PowerScoutTab.table:
        return _buildDataTable(vm);
    }
  }

  Widget _buildEventsTable(BuildContext context, PowerScoutViewModel vm) {
    final allNonCanceled = vm.allEvents.where((e) => !e.isCanceled).toList();
    if (allNonCanceled.isEmpty) {
      return Center(
        child: Text(
          'No PQ events in this study.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    // Count by type for filter chips
    final counts = <String, int>{};
    for (final e in allNonCanceled) {
      final t = e.eventType.toUpperCase();
      counts[t] = (counts[t] ?? 0) + 1;
    }

    final filter = vm.eventTypeFilter;
    final evts = filter == 'ALL'
        ? allNonCanceled
        : allNonCanceled
            .where((e) => e.eventType.toUpperCase() == filter)
            .toList();

    return Column(
      children: [
        // Event Type Filter Bar
        Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceHigh,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(
                    'ALL (${allNonCanceled.length})',
                    style: const TextStyle(fontSize: 10),
                  ),
                  selected: filter == 'ALL',
                  onSelected: (_) => vm.setEventTypeFilter('ALL'),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 6),
                for (final entry in counts.entries) ...[
                  ChoiceChip(
                    label: Text(
                      '${entry.key} (${entry.value})',
                      style: const TextStyle(fontSize: 10),
                    ),
                    selected: filter == entry.key,
                    onSelected: (_) => vm.setEventTypeFilter(entry.key),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ),

        // Virtualized Events List
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: evts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final e = evts[i];
              final col = e.isCritical ? AppTheme.error : AppTheme.warning;
              final ts = DateFormat('yyyy-MM-dd HH:mm:ss.SSS')
                  .format(DateTime.fromMillisecondsSinceEpoch(e.startMs));
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 96,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: col.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        e.eventType,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: col,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 175,
                      child: Text(
                        ts,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 110,
                      child: Text(
                        e.phasesLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'Duration: ${e.durationMs.toStringAsFixed(1)} ms  •  Val: ${e.absoluteValue?.toStringAsFixed(2) ?? "-"}  •  Depth: ${e.depth?.toStringAsFixed(2) ?? "-"}  •  Severity: ${e.severity}',
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          color: AppTheme.textSecondary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => vm.jumpToTimestamp(e.startMs),
                      icon: const Icon(Icons.timeline, size: 13),
                      label: const Text(
                        'Timeline',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      onPressed: () => _openOscilloscope(context, vm, e),
                      icon: const Icon(Icons.waves, size: 13),
                      label: const Text(
                        'Oscilloscope',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDataTable(PowerScoutViewModel vm) {
    if (vm.tableRows.isEmpty) {
      return Center(
        child: Text(
          'No trend samples loaded.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }
    final totalPages =
        ((vm.stats.trendCount - 1) ~/ PowerScoutViewModel.tablePageSize) + 1;
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');

    return Column(
      children: [
        // Header Row
        Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          color: AppTheme.surfaceHigh,
          child: Row(
            children: [
              _hdr('TIMESTAMP', 155),
              _hdr('V_L1 (V)', 85),
              _hdr('V_L2 (V)', 85),
              _hdr('V_L3 (V)', 85),
              _hdr('V_N (V)', 75),
              _hdr('I_L1 (A)', 80),
              _hdr('I_L2 (A)', 80),
              _hdr('I_L3 (A)', 80),
              _hdr('I_N (A)', 75),
              _hdr('P (kW)', 80),
              _hdr('PF', 65),
              _hdr('FREQ (Hz)', 80),
            ],
          ),
        ),
        Divider(height: 1, color: AppTheme.border),
        Expanded(
          child: ListView.separated(
            itemCount: vm.tableRows.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.border),
            itemBuilder: (_, i) {
              final r = vm.tableRows[i];
              return InkWell(
                onTap: () => vm.jumpToTimestamp(r.timestampMs),
                child: Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  color: i.isEven ? AppTheme.surface : AppTheme.scaffoldBg,
                  child: Row(
                    children: [
                      _cell(
                        fmt.format(DateTime.fromMillisecondsSinceEpoch(r.timestampMs)),
                        155,
                        AppTheme.textPrimary,
                      ),
                      _cell(_n(r.vL1Avg, 2), 85, AppTheme.phaseL1),
                      _cell(_n(r.vL2Avg, 2), 85, AppTheme.phaseL2),
                      _cell(_n(r.vL3Avg, 2), 85, AppTheme.phaseL3),
                      _cell(_n(r.vNAvg, 2), 75, AppTheme.phaseN),
                      _cell(_n(r.iL1Avg, 2), 80, AppTheme.textSecondary),
                      _cell(_n(r.iL2Avg, 2), 80, AppTheme.textSecondary),
                      _cell(_n(r.iL3Avg, 2), 80, AppTheme.textSecondary),
                      _cell(_n(r.iNAvg, 2), 75, AppTheme.textSecondary),
                      _cell(
                        r.pTotalW != null
                            ? (r.pTotalW! / 1000).toStringAsFixed(2)
                            : '—',
                        80,
                        AppTheme.powerActive,
                      ),
                      _cell(_n(r.pfTotal, 2), 65, AppTheme.textSecondary),
                      _cell(_n(r.freqAvg, 2), 80, AppTheme.textSecondary),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        // Pagination Footer
        Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceHigh,
            border: Border(top: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              Text(
                'Page ${vm.tablePage + 1} of $totalPages  (${vm.stats.trendCount} total rows • Click any row to jump to Timeline)',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.chevron_left, size: 18),
                onPressed: vm.tablePage > 0
                    ? () => vm.loadTablePage(vm.tablePage - 1)
                    : null,
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right, size: 18),
                onPressed: vm.tablePage + 1 < totalPages
                    ? () => vm.loadTablePage(vm.tablePage + 1)
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _hdr(String label, double w) => SizedBox(
        width: w,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            fontFamily: 'monospace',
            color: AppTheme.textSecondary,
          ),
        ),
      );

  Widget _cell(String val, double w, Color col) => SizedBox(
        width: w,
        child: Text(
          val,
          style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: col),
        ),
      );

  String _n(double? v, int d) => v == null ? '—' : v.toStringAsFixed(d);

  Widget _buildFooterStatusBar(PowerScoutViewModel vm) {
    final fileName = vm.savedProjectPath != null
        ? p.basename(vm.savedProjectPath!)
        : 'Unsaved Session';
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppTheme.scaffoldBg,
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$fileName  |  ${vm.stats.trendCount} trend rows  |  ${vm.stats.eventCount} events  |  ${vm.stats.waveformCount} waveform pts  |  ${vm.standard.shortLabel}',
              style: TextStyle(
                fontSize: 10,
                fontFamily: 'monospace',
                color: AppTheme.textMuted,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (vm.statusMessage != null) ...[
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                vm.statusMessage!,
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==================== DIALOGS & FILE PICKERS ====================

  Future<void> _pickAndImportFiles(
    BuildContext context,
    PowerScoutViewModel vm,
  ) async {
    final pickedFiles = await FilePicker.pickFiles(
      dialogTitle: 'Select Fluke Energy Analyze Plus Export Files',
      type: FileType.custom,
      allowedExtensions: const ['txt', 'csv'],
    );
    if (pickedFiles.isEmpty) return;
    final paths = pickedFiles.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty || !context.mounted) return;

    final previews = vm.inspectFilesForImport(paths);
    final confirmed = await showDialog<List<ImportFilePreview>>(
      context: context,
      builder: (_) => ImportPreviewDialog(previews: previews),
    );
    if (confirmed != null) {
      await vm.runImport(confirmed);
    }
  }

  Future<void> _pickAndImportFolder(
    BuildContext context,
    PowerScoutViewModel vm,
  ) async {
    final folderUri = await FilePicker.pickDirectory(
      dialogTitle: 'Select Folder Containing Fluke Energy Analyze Plus Exports',
    );
    if (folderUri == null || !context.mounted) return;
    final folderPath = folderUri.scheme == 'file'
        ? folderUri.toFilePath()
        : folderUri.toString();
    final previews = vm.inspectFolderForImport(folderPath);
    if (previews.isEmpty || !context.mounted) return;

    final confirmed = await showDialog<List<ImportFilePreview>>(
      context: context,
      builder: (_) => ImportPreviewDialog(previews: previews),
    );
    if (confirmed != null) {
      await vm.runImport(confirmed);
    }
  }

  Future<void> _openPscout(PowerScoutViewModel vm) async {
    final pickedFiles = await FilePicker.pickFiles(
      dialogTitle: 'Open Power Scout Project (.pscout)',
      type: FileType.custom,
      allowedExtensions: const ['pscout'],
    );
    if (pickedFiles.isEmpty) return;
    final path = pickedFiles.first.path;
    if (path != null) {
      vm.openProjectFile(path);
    }
  }

  Future<void> _savePscout(PowerScoutViewModel vm) async {
    if (vm.savedProjectPath != null) {
      vm.saveProjectFile(vm.savedProjectPath!);
      return;
    }
    final suggested =
        '${vm.meta.siteName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.pscout';
    final outputUri = await FilePicker.saveFile(
      dialogTitle: 'Save Power Scout Project (.pscout)',
      fileName: suggested,
      bytes: Uint8List(0),
    );
    if (outputUri != null) {
      final path = outputUri.scheme == 'file'
          ? outputUri.toFilePath()
          : outputUri.toString();
      vm.saveProjectFile(path);
    }
  }

  void _openOscilloscope(
    BuildContext context,
    PowerScoutViewModel vm,
    PqEvent event,
  ) {
    final wavePts = vm.loadWaveformForEvent(event);
    final hcPts = vm.loadHcycleForEvent(event);
    final transPts = vm.loadTransientForEvent(event);
    showDialog<void>(
      context: context,
      builder: (_) => OscilloscopeEventDialog(
        event: event,
        waveformPoints: wavePts,
        hcyclePoints: hcPts,
        transientPoints: transPts,
        nominalFrequencyHz: vm.standard.nominalFrequencyHz,
      ),
    );
  }

  Future<void> _showIncidentTimeDialog(
    BuildContext context,
    PowerScoutViewModel vm,
  ) async {
    final defaultTime = DateTime.fromMillisecondsSinceEpoch(
      (vm.fullStartMs + vm.fullEndMs) ~/ 2,
    );
    final ctrl = TextEditingController(
      text: DateFormat('HH:mm:ss').format(defaultTime),
    );
    int windowMin = 5;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          backgroundColor: AppTheme.surfaceElevated,
          title: Text(
            'Check an Equipment Incident Time',
            style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter the time (HH:mm or HH:mm:ss) when equipment glitched, rebooted, or tripped:',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Incident Time (HH:mm:ss)',
                  hintText: '13:25:08',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Window: ',
                      style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  for (final w in [2, 5, 15, 30]) ...[
                    ChoiceChip(
                      label: Text('±${w}m', style: const TextStyle(fontSize: 10)),
                      selected: windowMin == w,
                      onSelected: (_) => setState(() => windowMin = w),
                    ),
                    const SizedBox(width: 4),
                  ],
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Check Power Window'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final parts = ctrl.text.trim().split(':');
    if (parts.length < 2) return;
    final h = int.tryParse(parts[0]) ?? defaultTime.hour;
    final m = int.tryParse(parts[1]) ?? defaultTime.minute;
    final s = parts.length >= 3 ? (int.tryParse(parts[2]) ?? 0) : 0;
    final baseDate = DateTime.fromMillisecondsSinceEpoch(vm.fullStartMs);
    final target = DateTime(baseDate.year, baseDate.month, baseDate.day, h, m, s);
    vm.checkIncidentTime(target.millisecondsSinceEpoch, windowMinutes: windowMin);
  }

  Future<void> _showAddNoteDialog(
    BuildContext context,
    PowerScoutViewModel vm,
  ) async {
    final tsMs =
        vm.hoverTimeMs ?? ((vm.viewStartMs + vm.viewEndMs) ~/ 2);
    final tsStr = DateFormat('yyyy-MM-dd HH:mm:ss')
        .format(DateTime.fromMillisecondsSinceEpoch(tsMs));
    final titleCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: Text(
          'Add Timeline Bookmark',
          style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Timestamp: $tsStr',
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: AppTheme.accent,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: titleCtrl,
                autofocus: true,
                style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Short Title (e.g. FOH Console Rebooted)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 3,
                style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Details / Equipment Notes (Optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save Bookmark'),
          ),
        ],
      ),
    );

    if (ok == true && titleCtrl.text.trim().isNotEmpty) {
      vm.addAnnotation(
        timestampMs: tsMs,
        title: titleCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
      );
    }
  }

  Future<void> _handleExport(
    BuildContext context,
    PowerScoutViewModel vm,
    String choice,
  ) async {
    final safeSite =
        vm.meta.siteName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (choice == 'copy_md') {
      final md = vm.generateMarkdownReport();
      await Clipboard.setData(ClipboardData(text: md));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Copied Markdown troubleshooting report to clipboard.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    if (choice == 'md_file') {
      final md = vm.generateMarkdownReport();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Markdown Troubleshooting Report',
        fileName: '${safeSite}_power_report.md',
        bytes: Uint8List.fromList(utf8.encode(md)),
      );
      if (uri != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported Markdown report to $uri')),
        );
      }
      return;
    }

    if (choice == 'csv_file') {
      final csv = vm.generateCsvReport();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Findings & PQ Events CSV',
        fileName: '${safeSite}_findings_events.csv',
        bytes: Uint8List.fromList(utf8.encode(csv)),
      );
      if (uri != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported CSV to $uri')),
        );
      }
    }
  }
}

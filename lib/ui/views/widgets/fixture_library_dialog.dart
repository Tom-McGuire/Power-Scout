import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../../../core/theme/app_theme.dart';

/// Shared Fixture Library browser & `.fixture.json` / `.fixturepack.json`
/// interchange dialog backed by [SharedFixturePowerDatabase].
class FixtureLibraryDialog extends StatefulWidget {
  final SharedFixturePowerDatabase? fixtureDb;

  const FixtureLibraryDialog({super.key, this.fixtureDb});

  @override
  State<FixtureLibraryDialog> createState() => _FixtureLibraryDialogState();
}

class _FixtureLibraryDialogState extends State<FixtureLibraryDialog> {
  final _searchCtrl = TextEditingController();
  VoltageBand? _bandFilter;
  FixtureCompletenessFilter _completenessFilter = FixtureCompletenessFilter.all;
  List<FixturePowerRecord> _fixtures = const [];
  StreamSubscription<void>? _sub;
  String? _statusMessage;

  SharedFixturePowerDatabase get _db =>
      widget.fixtureDb ?? SharedFixturePowerDatabase.instance;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  Future<void> _initAndLoad() async {
    if (!_db.isInitialized) {
      await _db.init();
    }
    _sub = _db.onFixturesChanged.listen((_) => _refresh());
    _refresh();
  }

  void _refresh() {
    if (!mounted || !_db.isInitialized) return;
    final list = _db.getFixtures(
      query: _searchCtrl.text.trim().isEmpty ? null : _searchCtrl.text.trim(),
      voltageBand: _bandFilter,
      completeness: _completenessFilter,
      sortBy: 'updated_at',
      ascending: false,
    );
    setState(() => _fixtures = list);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportSingle(FixturePowerRecord record) async {
    try {
      final jsonStr = FixturePowerInterchange.encodeSingleFixture(
        record,
        pretty: true,
      );
      final bytes = Uint8List.fromList(utf8.encode(jsonStr));
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Export Fixture Profile (.fixture.json)',
        fileName: '${record.id}.fixture.json',
        bytes: bytes,
      );
      if (saved != null && mounted) {
        setState(() => _statusMessage = 'Exported ${record.id} to $saved');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Export failed: $e');
      }
    }
  }

  Future<void> _exportPack() async {
    if (_fixtures.isEmpty) return;
    try {
      final jsonStr = FixturePowerInterchange.encodeFixturePack(
        _fixtures,
        packName: 'Power Scout Fixture Pack',
        pretty: true,
      );
      final bytes = Uint8List.fromList(utf8.encode(jsonStr));
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Export Fixture Pack (.fixturepack.json)',
        fileName: 'power_scout_fixtures.fixturepack.json',
        bytes: bytes,
      );
      if (saved != null && mounted) {
        setState(
          () => _statusMessage =
              'Exported ${_fixtures.length} fixture(s) to $saved',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Pack export failed: $e');
      }
    }
  }

  Future<void> _importInterchangeFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'Import .fixture.json or .fixturepack.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (picked.isEmpty) return;
      final path = picked.first.path;
      if (path == null) return;

      final raw = await File(path).readAsString();
      final records = FixturePowerInterchange.decodeAny(raw);
      if (records.isEmpty) {
        if (mounted) {
          setState(() => _statusMessage = 'No fixtures found in selected file.');
        }
        return;
      }

      final analysis = _db.analyzeImport(records);
      if (!mounted) return;

      final decisions = await showDialog<Map<String, FixtureImportDecision>>(
        context: context,
        builder: (_) => _SmartMergePreviewDialog(analysis: analysis),
      );
      if (decisions == null) return;

      final summary = _db.importRecords(records, decisions: decisions);
      _refresh();
      if (mounted) {
        setState(() {
          _statusMessage =
              'Imported: ${summary.insertedCount} new, ${summary.mergedCount} merged, '
              '${summary.overwrittenCount} overwritten, ${summary.variantCount} variant(s), '
              '${summary.skippedCount} skipped.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Import failed: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      child: SizedBox(
        width: 860,
        height: 600,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(10),
                ),
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.library_books, color: AppTheme.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Shared Fixture Power Library (fixture_power.db)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Synced live across Power Scout, Circuit Scout & Network Suite Launcher',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _importInterchangeFile,
                    icon: const Icon(Icons.file_upload, size: 15),
                    label: const Text('Import JSON'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _fixtures.isEmpty ? null : _exportPack,
                    icon: const Icon(Icons.file_download, size: 15),
                    label: const Text('Export Pack'),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(Icons.close, size: 18, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Search & Filter Bar
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search, size: 18),
                        hintText: 'Search manufacturer, model, mode, or slug...',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => _refresh(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DropdownButton<VoltageBand?>(
                    value: _bandFilter,
                    dropdownColor: AppTheme.surfaceElevated,
                    style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                    items: [
                      const DropdownMenuItem<VoltageBand?>(
                        value: null,
                        child: Text('All Voltages'),
                      ),
                      ...VoltageBand.values.map(
                        (b) => DropdownMenuItem<VoltageBand?>(
                          value: b,
                          child: Text(b.key),
                        ),
                      ),
                    ],
                    onChanged: (b) {
                      _bandFilter = b;
                      _refresh();
                    },
                  ),
                  const SizedBox(width: 10),
                  DropdownButton<FixtureCompletenessFilter>(
                    value: _completenessFilter,
                    dropdownColor: AppTheme.surfaceElevated,
                    style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                    items: const [
                      DropdownMenuItem(
                        value: FixtureCompletenessFilter.all,
                        child: Text('All Profiles'),
                      ),
                      DropdownMenuItem(
                        value: FixtureCompletenessFilter.complete,
                        child: Text('Complete'),
                      ),
                      DropdownMenuItem(
                        value: FixtureCompletenessFilter.statesOnly,
                        child: Text('States Only'),
                      ),
                      DropdownMenuItem(
                        value: FixtureCompletenessFilter.inrushOnly,
                        child: Text('Inrush Only'),
                      ),
                    ],
                    onChanged: (c) {
                      if (c == null) return;
                      _completenessFilter = c;
                      _refresh();
                    },
                  ),
                ],
              ),
            ),

            if (_statusMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: AppTheme.accent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                  ),
                ),
              ),

            // Fixture List
            Expanded(
              child: _fixtures.isEmpty
                  ? Center(
                      child: Text(
                        'No fixtures in fixture_power.db yet.\nUse "Extract Fixture" from a loaded Fluke study or import a .fixture.json file.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      itemCount: _fixtures.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, idx) {
                        final f = _fixtures[idx];
                        final full = f.states?.fullLoad;
                        final inr = f.inrush;
                        return Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceHigh,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          '${f.manufacturer} ${f.model}',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _pill(f.voltageBand.key, AppTheme.accent),
                                        const SizedBox(width: 6),
                                        if (f.hasStates)
                                          _pill('States', AppTheme.success),
                                        if (f.hasStates) const SizedBox(width: 4),
                                        if (f.hasInrush)
                                          _pill('Inrush', AppTheme.warning),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'ID: ${f.id} • Mode: ${f.mode} • ${f.category}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'monospace',
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 14,
                                      children: [
                                        if (full != null)
                                          Text(
                                            'Full Load: ${full.activePowerW.toStringAsFixed(0)} W / ${full.currentRmsA.toStringAsFixed(2)} A / PF ${full.powerFactor.toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                        if (inr != null)
                                          Text(
                                            'Inrush: ${inr.iPeakA.toStringAsFixed(1)} A peak (${inr.pulseWidthT50Ms.toStringAsFixed(1)} ms t50)',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Export .fixture.json',
                                icon: Icon(
                                  Icons.download,
                                  size: 18,
                                  color: AppTheme.textSecondary,
                                ),
                                onPressed: () => _exportSingle(f),
                              ),
                              IconButton(
                                tooltip: 'Delete fixture',
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: AppTheme.error,
                                ),
                                onPressed: () {
                                  _db.deleteFixture(f.id);
                                  _refresh();
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _SmartMergePreviewDialog extends StatefulWidget {
  final FixtureImportAnalysis analysis;

  const _SmartMergePreviewDialog({required this.analysis});

  @override
  State<_SmartMergePreviewDialog> createState() =>
      _SmartMergePreviewDialogState();
}

class _SmartMergePreviewDialogState extends State<_SmartMergePreviewDialog> {
  final Map<String, FixtureConflictResolution> _resolutions = {};

  @override
  void initState() {
    super.initState();
    for (final item in widget.analysis.items) {
      final id = VoltageBand.normalizeFixtureId(item.incoming.id);
      _resolutions[id] = switch (item.status) {
        FixtureImportStatus.newFixture =>
          FixtureConflictResolution.overwriteWithIncoming,
        FixtureImportStatus.mergeMissingBlock =>
          FixtureConflictResolution.mergeMissingBlocks,
        FixtureImportStatus.voltageBandMismatch =>
          FixtureConflictResolution.importAsVariant,
        FixtureImportStatus.conflict => FixtureConflictResolution.keepLocal,
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text(
        'Smart-Merge Import Preview (${widget.analysis.items.length} fixture(s))',
        style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
      ),
      content: SizedBox(
        width: 640,
        height: 360,
        child: ListView.separated(
          itemCount: widget.analysis.items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) {
            final item = widget.analysis.items[idx];
            final id = VoltageBand.normalizeFixtureId(item.incoming.id);
            final current = _resolutions[id]!;
            return Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item.incoming.manufacturer} ${item.incoming.model} (${item.incoming.voltageBand.key})',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          item.message ?? item.status.name,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  DropdownButton<FixtureConflictResolution>(
                    value: current,
                    dropdownColor: AppTheme.surfaceElevated,
                    style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                    items: const [
                      DropdownMenuItem(
                        value: FixtureConflictResolution.mergeMissingBlocks,
                        child: Text('Merge Missing Blocks'),
                      ),
                      DropdownMenuItem(
                        value: FixtureConflictResolution.overwriteWithIncoming,
                        child: Text('Overwrite'),
                      ),
                      DropdownMenuItem(
                        value: FixtureConflictResolution.keepLocal,
                        child: Text('Keep Local'),
                      ),
                      DropdownMenuItem(
                        value: FixtureConflictResolution.importAsVariant,
                        child: Text('Import as Variant'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _resolutions[id] = v);
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final decisions = <String, FixtureImportDecision>{
              for (final e in _resolutions.entries)
                e.key: FixtureImportDecision(resolution: e.value),
            };
            Navigator.of(context).pop(decisions);
          },
          child: const Text('Commit Import'),
        ),
      ],
    );
  }
}

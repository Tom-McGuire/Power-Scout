import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/standards/electrical_standard.dart';
import '../../data/database/pscout_database.dart';
import '../../data/services/analysis/power_triage_engine.dart';
import '../../data/services/demo_study_generator.dart';
import '../../data/services/import/fluke_csv_parser.dart';
import '../../data/services/import/fluke_file_classifier.dart';
import '../../data/services/report_export_service.dart';
import '../../domain/models/power_models.dart';

enum PowerScoutTab { overview, timeline, events, harmonics, table }

class PowerScoutViewModel extends ChangeNotifier {
  final PscoutDatabase _db = PscoutDatabase();

  ProjectMeta _meta = const ProjectMeta();
  StudySummaryStats _stats = const StudySummaryStats();
  List<ImportedFileRecord> _importedFiles = const [];
  List<TrendBucket> _overviewBuckets = const [];
  List<TrendBucket> _visibleBuckets = const [];
  List<PqEvent> _allEvents = const [];
  List<PowerFinding> _findings = const [];
  List<TimelineAnnotation> _annotations = const [];
  HarmonicSpectrumData _harmonicSpectrum = const HarmonicSpectrumData();

  // Navigation & View State
  PowerScoutTab _activeTab = PowerScoutTab.overview;
  int _fullStartMs = 0;
  int _fullEndMs = 1;
  int _viewStartMs = 0;
  int _viewEndMs = 1;
  int? _hoverTimeMs;
  IncidentWindowResult? _incidentResult;

  // Phase & Chart Toggles
  final Set<String> _enabledPhases = {'L1', 'L2', 'L3', 'N'};
  bool _showToleranceBands = true;
  bool _showMinMaxEnvelope = true;
  bool _inspectorExpanded = true;
  String _selectedGlossaryKey = 'vrms';
  String _eventTypeFilter = 'ALL';

  // Data Table Pagination
  static const int tablePageSize = 500;
  int _tablePage = 0;
  List<TrendBucket> _tableRows = const [];

  // App State
  bool _isBusy = false;
  bool _isDirty = false;
  String? _statusMessage;
  String? _lastError;

  PowerScoutViewModel() {
    _db.openNewWorkingSession();
  }

  // --- Getters ---
  PscoutDatabase get database => _db;
  ProjectMeta get meta => _meta;
  ElectricalStandard get standard => ElectricalStandard.byId(_meta.standardId);
  StudySummaryStats get stats => _stats;
  List<ImportedFileRecord> get importedFiles => _importedFiles;
  List<TrendBucket> get overviewBuckets => _overviewBuckets;
  List<TrendBucket> get visibleBuckets => _visibleBuckets;
  List<PqEvent> get allEvents => _allEvents;
  List<PowerFinding> get findings => _findings;
  List<TimelineAnnotation> get annotations => _annotations;
  HarmonicSpectrumData get harmonicSpectrum => _harmonicSpectrum;
  PowerScoutTab get activeTab => _activeTab;
  int get fullStartMs => _fullStartMs;
  int get fullEndMs => _fullEndMs;
  int get viewStartMs => _viewStartMs;
  int get viewEndMs => _viewEndMs;
  int? get hoverTimeMs => _hoverTimeMs;
  IncidentWindowResult? get incidentResult => _incidentResult;
  Set<String> get enabledPhases => _enabledPhases;
  bool get showToleranceBands => _showToleranceBands;
  bool get showMinMaxEnvelope => _showMinMaxEnvelope;
  bool get inspectorExpanded => _inspectorExpanded;
  String get selectedGlossaryKey => _selectedGlossaryKey;
  String get eventTypeFilter => _eventTypeFilter;
  int get tablePage => _tablePage;
  List<TrendBucket> get tableRows => _tableRows;
  bool get isBusy => _isBusy;
  bool get isDirty => _isDirty;
  String? get statusMessage => _statusMessage;
  String? get lastError => _lastError;
  String? get savedProjectPath => _db.isTempWorkingCopy ? null : _db.activePath;

  int get criticalCount =>
      _findings.where((f) => f.severity == FindingSeverity.critical).length;
  int get warningCount =>
      _findings.where((f) => f.severity == FindingSeverity.warning).length;

  TrendBucket? get hoveredBucket {
    final t = _hoverTimeMs;
    if (t == null || _visibleBuckets.isEmpty) return null;
    TrendBucket? best;
    int bestDist = 1 << 50;
    for (final b in _visibleBuckets) {
      final d = (b.timestampMs - t).abs();
      if (d < bestDist) {
        bestDist = d;
        best = b;
      }
    }
    return best;
  }

  List<PqEvent> get visibleEvents {
    return _allEvents
        .where(
          (e) =>
              !e.isCanceled &&
              e.startMs <= _viewEndMs &&
              e.stopMs >= _viewStartMs,
        )
        .toList();
  }

  // --- Actions ---

  void setActiveTab(PowerScoutTab tab) {
    if (_activeTab == tab) return;
    _activeTab = tab;
    if (tab == PowerScoutTab.table && _tableRows.isEmpty && _stats.trendCount > 0) {
      loadTablePage(0);
    }
    notifyListeners();
  }

  void togglePhase(String phase) {
    if (_enabledPhases.contains(phase)) {
      if (_enabledPhases.length > 1) _enabledPhases.remove(phase);
    } else {
      _enabledPhases.add(phase);
    }
    notifyListeners();
  }

  void toggleToleranceBands() {
    _showToleranceBands = !_showToleranceBands;
    notifyListeners();
  }

  void toggleMinMaxEnvelope() {
    _showMinMaxEnvelope = !_showMinMaxEnvelope;
    notifyListeners();
  }

  void toggleInspector() {
    _inspectorExpanded = !_inspectorExpanded;
    notifyListeners();
  }

  void selectGlossary(String key) {
    _selectedGlossaryKey = key;
    _inspectorExpanded = true;
    notifyListeners();
  }

  void setEventTypeFilter(String filter) {
    if (_eventTypeFilter == filter) return;
    _eventTypeFilter = filter;
    notifyListeners();
  }

  void setHoverTime(int? tsMs) {
    if (_hoverTimeMs == tsMs) return;
    _hoverTimeMs = tsMs;
    notifyListeners();
  }

  void setStandard(ElectricalStandard newStandard) {
    _meta = _meta.copyWith(standardId: newStandard.id);
    _db.saveProjectMeta(_meta);
    _findings = PowerTriageEngine.analyzeAndStore(_db, newStandard);
    _isDirty = true;
    notifyListeners();
  }

  void zoomToRange(int newStartMs, int newEndMs) {
    if (!_stats.hasData) return;
    final clampedStart = newStartMs.clamp(_fullStartMs, _fullEndMs - 2000);
    final clampedEnd = newEndMs.clamp(clampedStart + 2000, _fullEndMs);
    _viewStartMs = clampedStart;
    _viewEndMs = clampedEnd;
    _visibleBuckets = _db.queryTrendBuckets(
      startMs: _viewStartMs,
      endMs: _viewEndMs,
      maxBuckets: 900,
    );
    notifyListeners();
  }

  void resetZoom() {
    if (!_stats.hasData) return;
    _viewStartMs = _fullStartMs;
    _viewEndMs = _fullEndMs;
    _visibleBuckets = _db.queryTrendBuckets(
      startMs: _viewStartMs,
      endMs: _viewEndMs,
      maxBuckets: 900,
    );
    notifyListeners();
  }

  void jumpToTimestamp(int tsMs, {int windowMinutes = 5}) {
    if (!_stats.hasData) return;
    final half = windowMinutes * 60 * 1000;
    _activeTab = PowerScoutTab.timeline;
    zoomToRange(tsMs - half, tsMs + half);
    _hoverTimeMs = tsMs;
    notifyListeners();
  }

  void checkIncidentTime(int targetTimeMs, {int windowMinutes = 5}) {
    _incidentResult = PowerTriageEngine.correlateIncidentWindow(
      db: _db,
      targetTimeMs: targetTimeMs,
      windowMinutes: windowMinutes,
    );
    jumpToTimestamp(targetTimeMs, windowMinutes: windowMinutes);
  }

  void clearIncidentCheck() {
    _incidentResult = null;
    notifyListeners();
  }

  void addAnnotation({
    required int timestampMs,
    required String title,
    String notes = '',
  }) {
    _db.addAnnotation(
      TimelineAnnotation(
        id: 0,
        timestampMs: timestampMs,
        title: title.trim(),
        notes: notes.trim(),
      ),
    );
    _annotations = _db.getAnnotations();
    _isDirty = true;
    _statusMessage = 'Added note "$title"';
    notifyListeners();
  }

  void deleteAnnotation(int id) {
    _db.deleteAnnotation(id);
    _annotations = _db.getAnnotations();
    _isDirty = true;
    notifyListeners();
  }

  String generateMarkdownReport() {
    return ReportExportService.generateMarkdownReport(
      meta: _meta,
      standard: standard,
      stats: _stats,
      findings: _findings,
      events: _allEvents,
      annotations: _annotations,
      files: _importedFiles,
    );
  }

  String generateCsvReport() {
    return ReportExportService.generateEventsAndFindingsCsv(
      findings: _findings,
      events: _allEvents,
    );
  }

  /// Prepares preview records for a list of selected Fluke `.txt`/`.csv` files.
  List<ImportFilePreview> inspectFilesForImport(List<String> paths) {
    return paths.map(FlukeFileClassifier.inspectFile).toList();
  }

  /// Scans an entire folder for Fluke `.txt`/`.csv` exports and auto-classifies each.
  List<ImportFilePreview> inspectFolderForImport(String folderPath) {
    final dir = Directory(folderPath);
    if (!dir.existsSync()) return const [];
    final paths = dir
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where(
          (p) =>
              p.toLowerCase().endsWith('.txt') ||
              p.toLowerCase().endsWith('.csv'),
        )
        .toList()
      ..sort();
    return inspectFilesForImport(paths);
  }

  /// Imports all selected files from [previews] into the active `.pscout` DB.
  Future<void> runImport(List<ImportFilePreview> previews) async {
    final selected = previews.where((p) => p.selected).toList();
    if (selected.isEmpty) return;

    _isBusy = true;
    _lastError = null;
    _statusMessage = 'Importing ${selected.length} Fluke file(s)...';
    notifyListeners();

    try {
      String? studyName;
      String? serial;
      final detectedPhases = <String>{};

      for (final item in selected) {
        _statusMessage = 'Importing ${item.filename}...';
        notifyListeners();
        final res = await FlukeCsvParser.importFile(
          db: _db,
          filePath: item.filePath,
          category: item.category,
        );
        studyName ??= item.detectedStudyName;
        serial ??= item.detectedSerial;
        detectedPhases.addAll(res.detectedPhases);
        detectedPhases.addAll(item.detectedPhases);
      }

      final currentMeta = _db.getProjectMeta();
      final updatedPhases = detectedPhases.isNotEmpty
          ? ['L1', 'L2', 'L3', 'N'].where(detectedPhases.contains).toList()
          : currentMeta.presentPhases;

      // Auto-detect US (ANSI 120/208V or 277/480V 60Hz) vs UK/EU (EN 50160 230V 50Hz)
      final importedStats = _db.getSummaryStats();
      final autoStd = PowerTriageEngine.detectBestStandard(importedStats);

      _db.saveProjectMeta(
        currentMeta.copyWith(
          siteName: (currentMeta.siteName == 'Untitled Power Study' &&
                  studyName != null)
              ? studyName
              : currentMeta.siteName,
          studyName: studyName ?? currentMeta.studyName,
          serialNumber: serial ?? currentMeta.serialNumber,
          standardId: autoStd?.id ?? currentMeta.standardId,
          presentPhases: updatedPhases,
        ),
      );

      _isDirty = true;
      _reloadAllFromDb(resetView: true);
      _statusMessage = autoStd != null
          ? 'Imported ${selected.length} file(s) • Auto-selected ${autoStd.shortLabel}.'
          : 'Imported ${selected.length} file(s) successfully.';
    } catch (e) {
      _lastError = 'Import failed: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void loadDemoStudy() {
    _isBusy = true;
    _lastError = null;
    _statusMessage = 'Generating 4-hour 3-phase venue demo study...';
    notifyListeners();

    try {
      _db.openNewWorkingSession();
      DemoStudyGenerator.populateDemoStudy(_db);
      _isDirty = false;
      _incidentResult = null;
      _reloadAllFromDb(resetView: true);
      _statusMessage = 'Demo study loaded (14,400 samples + 2 waveform captures).';
    } catch (e) {
      _lastError = 'Failed to generate demo study: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void openProjectFile(String path) {
    _isBusy = true;
    _lastError = null;
    notifyListeners();
    try {
      _db.openFile(path);
      _isDirty = false;
      _incidentResult = null;
      _reloadAllFromDb(resetView: true);
      _statusMessage = 'Opened $path';
    } catch (e) {
      _lastError = 'Could not open project: $e';
      if (!_db.isOpen) _db.openNewWorkingSession();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void saveProjectFile(String targetPath) {
    _isBusy = true;
    _lastError = null;
    notifyListeners();
    try {
      _db.saveToFile(targetPath, switchToSavedFile: true);
      _isDirty = false;
      _statusMessage = 'Saved to ${_db.activePath}';
    } catch (e) {
      _lastError = 'Save failed: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void clearProject() {
    _db.openNewWorkingSession();
    _isDirty = false;
    _incidentResult = null;
    _hoverTimeMs = null;
    _reloadAllFromDb(resetView: true);
    _statusMessage = 'Cleared workspace.';
    notifyListeners();
  }

  List<WaveformPoint> loadWaveformForEvent(PqEvent event) {
    final s = event.waveStartUs ?? (event.startUs - 40000);
    final e = event.waveEndUs ?? (event.stopUs + 40000);
    return _db.queryEventWaveform(startUs: s, endUs: e, maxPoints: 2500);
  }

  List<WaveformPoint> loadHcycleForEvent(PqEvent event) {
    final s = event.rmsStartUs ?? (event.startUs - 500000);
    final e = event.rmsEndUs ?? (event.stopUs + 500000);
    return _db.queryEventHcycle(startUs: s, endUs: e, maxPoints: 1500);
  }

  List<WaveformPoint> loadTransientForEvent(PqEvent event) {
    final s = event.transientStartUs ?? (event.startUs - 5000);
    final e = event.transientEndUs ?? (event.stopUs + 5000);
    return _db.queryEventTransient(startUs: s, endUs: e, maxPoints: 2500);
  }

  void loadTablePage(int page) {
    final maxPage = math.max(0, (_stats.trendCount - 1) ~/ tablePageSize);
    _tablePage = page.clamp(0, maxPage);
    _tableRows = _db.queryTrendPage(
      limit: tablePageSize,
      offset: _tablePage * tablePageSize,
    );
    notifyListeners();
  }

  void _reloadAllFromDb({required bool resetView}) {
    _meta = _db.getProjectMeta();
    _stats = _db.getSummaryStats();
    _importedFiles = _db.getImportedFiles();
    _allEvents = _db.queryEvents();
    _findings = PowerTriageEngine.analyzeAndStore(_db, standard);
    _annotations = _db.getAnnotations();
    _harmonicSpectrum = _db.queryHarmonicSpectrum();

    // Sync enabled phases with detected phases
    _enabledPhases
      ..clear()
      ..addAll(_meta.presentPhases.isNotEmpty
          ? _meta.presentPhases
          : const ['L1', 'L2', 'L3', 'N']);

    if (_stats.minTimeMs != null && _stats.maxTimeMs != null) {
      _fullStartMs = _stats.minTimeMs!;
      _fullEndMs = math.max(_fullStartMs + 2000, _stats.maxTimeMs!);
      if (resetView) {
        _viewStartMs = _fullStartMs;
        _viewEndMs = _fullEndMs;
      }
      _overviewBuckets = _db.queryTrendBuckets(
        startMs: _fullStartMs,
        endMs: _fullEndMs,
        maxBuckets: 400,
      );
      _visibleBuckets = _db.queryTrendBuckets(
        startMs: _viewStartMs,
        endMs: _viewEndMs,
        maxBuckets: 900,
      );
    } else {
      _fullStartMs = 0;
      _fullEndMs = 1;
      _viewStartMs = 0;
      _viewEndMs = 1;
      _overviewBuckets = const [];
      _visibleBuckets = const [];
    }

    _tablePage = 0;
    _tableRows = _stats.trendCount > 0
        ? _db.queryTrendPage(limit: tablePageSize, offset: 0)
        : const [];
  }

  void shutdown() {
    _db.close();
  }

  @override
  void dispose() {
    _db.close();
    super.dispose();
  }
}

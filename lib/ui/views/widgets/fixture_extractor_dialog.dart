import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/database/pscout_database.dart';
import '../../../data/services/analysis/fixture_profile_extractor.dart';

/// Two-workflow modal dialog for extracting single-fixture electrical profiles
/// from an active Power Scout study and saving/merging them into the shared
/// `fixture_power.db` database (`FIXTURE_POWER_EXTRACTOR_SPEC.md`).
class FixtureExtractorDialog extends StatefulWidget {
  final PscoutDatabase studyDb;
  final SharedFixturePowerDatabase? fixtureDb;
  final String defaultSiteName;
  final String defaultLogger;

  const FixtureExtractorDialog({
    super.key,
    required this.studyDb,
    this.fixtureDb,
    this.defaultSiteName = '',
    this.defaultLogger = 'Fluke 173x/177x',
  });

  @override
  State<FixtureExtractorDialog> createState() => _FixtureExtractorDialogState();
}

class _FixtureExtractorDialogState extends State<FixtureExtractorDialog> {
  int _workflowIndex = 0; // 0 = Workflow A (Steady-State), 1 = Workflow B (Inrush)
  int _fixtureQuantity = 1;
  String _selectedPhase = 'L1';
  bool _coldStartVerified = true;

  // Save target mode: false = Create New Fixture, true = Merge into Existing
  bool _mergeIntoExisting = false;
  String? _selectedExistingId;
  List<FixturePowerRecord> _existingFixtures = const [];

  // Metadata controllers for creating a new fixture
  final _mfrCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _modeCtrl = TextEditingController(text: 'Standard');
  final _categoryCtrl = TextEditingController(text: 'LED Fixture');
  final _locationCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _zsCtrl = TextEditingController();

  VoltageBand _manualBand = VoltageBand.v230To240;
  SteadyStateExtractionResult? _steadyResult;
  String? _steadyError;
  InrushExtractionResult? _inrushResult;
  String? _inrushError;
  String? _saveFeedback;
  bool _saveError = false;

  SharedFixturePowerDatabase get _fixtureDb =>
      widget.fixtureDb ?? SharedFixturePowerDatabase.instance;

  @override
  void initState() {
    super.initState();
    _locationCtrl.text = widget.defaultSiteName;
    _loadExistingFixtures();
    _recomputeAll();
  }

  @override
  void dispose() {
    _mfrCtrl.dispose();
    _modelCtrl.dispose();
    _modeCtrl.dispose();
    _categoryCtrl.dispose();
    _locationCtrl.dispose();
    _notesCtrl.dispose();
    _zsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExistingFixtures() async {
    try {
      if (!_fixtureDb.isInitialized) {
        await _fixtureDb.init();
      }
      final list = _fixtureDb.getFixtures(sortBy: 'updated_at', ascending: false);
      if (mounted) {
        setState(() {
          _existingFixtures = list;
          if (_selectedExistingId == null && list.isNotEmpty) {
            _selectedExistingId = list.first.id;
          }
        });
      }
    } catch (_) {}
  }

  void _recomputeAll() {
    // Workflow A: Steady-State
    try {
      final res = FixtureProfileExtractor.extractSteadyState(
        db: widget.studyDb,
        fixtureQuantity: _fixtureQuantity,
        phase: _selectedPhase,
        location: _locationCtrl.text,
        logger: widget.defaultLogger,
        notes: _notesCtrl.text,
      );
      _steadyResult = res;
      _steadyError = null;
      if (res.voltageBand != null) {
        _manualBand = res.voltageBand!;
      }
    } catch (e) {
      _steadyResult = null;
      _steadyError = e.toString().replaceFirst('Bad state: ', '');
    }

    // Workflow B: Inrush
    try {
      final zs = double.tryParse(_zsCtrl.text.trim());
      final res = FixtureProfileExtractor.extractInrush(
        db: widget.studyDb,
        fixtureQuantity: _fixtureQuantity,
        phase: _selectedPhase,
        coldStartVerified: _coldStartVerified,
        sourceImpedanceZsOhm: zs,
        location: _locationCtrl.text,
        logger: widget.defaultLogger,
        notes: _notesCtrl.text,
      );
      _inrushResult = res;
      _inrushError = null;
      if (_steadyResult?.voltageBand == null && res.voltageBand != null) {
        _manualBand = res.voltageBand!;
      }
    } catch (e) {
      _inrushResult = null;
      _inrushError = e.toString().replaceFirst('Bad state: ', '');
    }
  }

  VoltageBand get _activeCaptureBand {
    if (_workflowIndex == 0) {
      return _steadyResult?.voltageBand ?? _manualBand;
    }
    return _inrushResult?.voltageBand ?? _manualBand;
  }

  double? get _activeMeasuredVoltage => _workflowIndex == 0
      ? _steadyResult?.measuredVoltageV
      : _inrushResult?.measuredVoltageV;

  FixturePowerRecord? get _selectedTargetFixture {
    if (_selectedExistingId == null) return null;
    for (final f in _existingFixtures) {
      if (f.id == _selectedExistingId) return f;
    }
    return null;
  }

  bool get _hasCrossVoltageConflict {
    if (!_mergeIntoExisting) return false;
    final target = _selectedTargetFixture;
    if (target == null) return false;
    return target.voltageBand != _activeCaptureBand;
  }

  String get _computedSlug => VoltageBand.buildFixtureId(
    manufacturer: _mfrCtrl.text.isEmpty ? 'fixture' : _mfrCtrl.text,
    model: _modelCtrl.text.isEmpty ? 'profile' : _modelCtrl.text,
    mode: _modeCtrl.text,
    voltageBand: _activeCaptureBand,
  );

  Future<void> _saveToLibrary() async {
    setState(() {
      _saveFeedback = null;
      _saveError = false;
    });

    if (!_fixtureDb.isInitialized) {
      await _fixtureDb.init();
    }

    _recomputeAll();
    final isSteady = _workflowIndex == 0;
    if (isSteady && _steadyResult == null) {
      setState(() {
        _saveError = true;
        _saveFeedback = _steadyError ?? 'No steady-state telemetry available.';
      });
      return;
    }
    if (!isSteady && _inrushResult == null) {
      setState(() {
        _saveError = true;
        _saveFeedback = _inrushError ?? 'No inrush telemetry available.';
      });
      return;
    }

    try {
      if (_mergeIntoExisting) {
        final target = _selectedTargetFixture;
        if (target == null) {
          setState(() {
            _saveError = true;
            _saveFeedback = 'Select an existing fixture to merge into.';
          });
          return;
        }
        if (isSteady) {
          _fixtureDb.mergeStatesBlock(
            target.id,
            _steadyResult!.telemetry,
            captureVoltageBand: _activeCaptureBand,
          );
          setState(() {
            _saveFeedback =
                'Merged steady-state telemetry into "${target.id}" (${target.voltageBand.key}) without disturbing inrush.';
          });
        } else {
          _fixtureDb.mergeInrushBlock(
            target.id,
            _inrushResult!.telemetry,
            captureVoltageBand: _activeCaptureBand,
          );
          setState(() {
            _saveFeedback =
                'Merged inrush telemetry into "${target.id}" (${target.voltageBand.key}) without disturbing steady-state states.';
          });
        }
      } else {
        final mfr = _mfrCtrl.text.trim();
        final model = _modelCtrl.text.trim();
        if (mfr.isEmpty || model.isEmpty) {
          setState(() {
            _saveError = true;
            _saveFeedback = 'Enter both Manufacturer and Model to create a new fixture.';
          });
          return;
        }
        final band = _activeCaptureBand;
        final id = _computedSlug;
        final now = DateTime.now().toUtc();
        final freq = isSteady
            ? (_steadyResult!.measuredFrequencyHz ?? 50.0)
            : (_inrushResult!.measuredFrequencyHz ?? 50.0);
        final record = FixturePowerRecord(
          id: id,
          manufacturer: mfr,
          model: model,
          mode: _modeCtrl.text.trim().isEmpty ? 'Standard' : _modeCtrl.text.trim(),
          category: _categoryCtrl.text.trim().isEmpty
              ? 'LED Fixture'
              : _categoryCtrl.text.trim(),
          voltageBand: band,
          nominalVoltageV: band.defaultNominalVoltageV,
          nominalFrequencyHz: freq > 55.0 ? 60.0 : 50.0,
          createdAt: now,
          updatedAt: now,
          states: isSteady ? _steadyResult!.telemetry : null,
          inrush: !isSteady ? _inrushResult!.telemetry : null,
        );
        _fixtureDb.upsertFixture(record);
        setState(() {
          _saveFeedback =
              'Saved "${record.id}" (${band.key}) to shared fixture_power.db.';
        });
      }
      await _loadExistingFixtures();
    } catch (e) {
      setState(() {
        _saveError = true;
        _saveFeedback = e.toString().replaceFirst('Invalid argument(s): ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final band = _activeCaptureBand;
    final measuredV = _activeMeasuredVoltage;

    return Dialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      child: SizedBox(
        width: 820,
        height: 640,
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
                  Icon(Icons.tungsten, color: AppTheme.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Fixture Profile Extractor',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Extract normalized single-fixture power & inrush profiles into shared fixture_power.db',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildVoltageBandBadge(band, measuredV),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(Icons.close, size: 18, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Workflow Switcher + Quantity/Phase Strip
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildTabChip(
                    index: 0,
                    icon: Icons.stacked_line_chart,
                    label: 'Workflow A: Steady-State',
                  ),
                  _buildTabChip(
                    index: 1,
                    icon: Icons.flash_on,
                    label: 'Workflow B: Inrush',
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Phase:',
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      DropdownButton<String>(
                        value: _selectedPhase,
                        isDense: true,
                        dropdownColor: AppTheme.surfaceElevated,
                        style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                        items: const ['L1', 'L2', 'L3']
                            .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _selectedPhase = v;
                            _recomputeAll();
                          });
                        },
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Qty (N):',
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      DropdownButton<int>(
                        value: _fixtureQuantity,
                        isDense: true,
                        dropdownColor: AppTheme.surfaceElevated,
                        style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                        items: const [1, 2, 3, 4, 6, 8, 10, 12, 16, 24, 32, 64]
                            .map(
                              (n) => DropdownMenuItem(
                                value: n,
                                child: Text('$n'),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _fixtureQuantity = v;
                            _recomputeAll();
                          });
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_workflowIndex == 0)
                      _buildSteadyStateSection()
                    else
                      _buildInrushSection(),
                    const SizedBox(height: 16),
                    _buildTargetSection(),
                    if (_saveFeedback != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (_saveError ? AppTheme.error : AppTheme.success)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _saveError ? AppTheme.error : AppTheme.success,
                          ),
                        ),
                        child: Text(
                          _saveFeedback!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _saveError ? AppTheme.error : AppTheme.success,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Footer actions
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(10),
                ),
                border: Border(top: BorderSide(color: AppTheme.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _hasCrossVoltageConflict ? null : _saveToLibrary,
                    icon: const Icon(Icons.save, size: 15),
                    label: Text(
                      _mergeIntoExisting
                          ? 'Merge into Fixture Library'
                          : 'Save to Fixture Library',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoltageBandBadge(VoltageBand band, double? measuredV) {
    final vStr = measuredV != null ? '${measuredV.toStringAsFixed(1)} V' : 'Manual';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.5)),
      ),
      child: Text(
        '${band.key} ($vStr)',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: AppTheme.accent,
        ),
      ),
    );
  }

  Widget _buildTabChip({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final selected = _workflowIndex == index;
    return InkWell(
      onTap: () => setState(() {
        _workflowIndex = index;
        _saveFeedback = null;
      }),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accent.withValues(alpha: 0.18)
              : AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? AppTheme.accent : AppTheme.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                color: selected ? AppTheme.accent : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSteadyStateSection() {
    if (_steadyError != null || _steadyResult == null) {
      return _buildErrorCard(
        _steadyError ?? 'Import a Fluke _trend file to extract steady-state load states.',
      );
    }

    final res = _steadyResult!;
    final t = res.telemetry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Extracted Per-Fixture Steady-State Telemetry (P95, N=$_fixtureQuantity)',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (t.standby != null)
              Expanded(child: _buildStateCard('Standby', t.standby!)),
            if (t.standby != null) const SizedBox(width: 8),
            if (t.midLoad != null)
              Expanded(child: _buildStateCard('50% Mid Load', t.midLoad!)),
            if (t.midLoad != null) const SizedBox(width: 8),
            Expanded(child: _buildStateCard('100% Full Load', t.fullLoad)),
          ],
        ),
        if (res.warnings.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final w in res.warnings)
            Text(
              '⚠ $w',
              style: TextStyle(fontSize: 11, color: AppTheme.warning),
            ),
        ],
      ],
    );
  }

  Widget _buildStateCard(String title, FixtureLoadState s) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.accent,
            ),
          ),
          const SizedBox(height: 6),
          _kv('Active Power', '${s.activePowerW.toStringAsFixed(1)} W'),
          _kv('Apparent Power', '${s.apparentPowerVa.toStringAsFixed(1)} VA'),
          _kv('Current RMS', '${s.currentRmsA.toStringAsFixed(2)} A'),
          _kv('Power Factor', s.powerFactor.toStringAsFixed(3)),
          if (s.thdIPercent != null)
            _kv('THD-I', '${s.thdIPercent!.toStringAsFixed(1)}%'),
          if (s.neutralFactorKn != null)
            _kv('Triplen k_N', s.neutralFactorKn!.toStringAsFixed(3)),
        ],
      ),
    );
  }

  Widget _buildInrushSection() {
    if (_inrushError != null || _inrushResult == null) {
      return _buildErrorCard(
        _inrushError ?? 'Import a Fluke _wave or _hcycle capture to extract inrush.',
      );
    }

    final res = _inrushResult!;
    final inr = res.telemetry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Extracted Cold-Start Inrush Telemetry (N=$_fixtureQuantity) — ${res.sourceDescription}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            Checkbox(
              value: _coldStartVerified,
              onChanged: (v) => setState(() {
                _coldStartVerified = v ?? false;
                _recomputeAll();
              }),
            ),
            Text(
              'Cold-Start Verified',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _metricTile('Peak Current (I_peak)', '${inr.iPeakA.toStringAsFixed(2)} A'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _metricTile(
                'Half-Cycle RMS',
                '${inr.iRmsHalfCycleA.toStringAsFixed(2)} A',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _metricTile(
                'Pulse Width (t50)',
                '${inr.pulseWidthT50Ms.toStringAsFixed(2)} ms',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _metricTile(
                'Thermal Let-Through (I²t)',
                '${inr.i2t100msA2s.toStringAsFixed(4)} A²s',
              ),
            ),
          ],
        ),
        if (inr.hasEnvelope50ms) ...[
          const SizedBox(height: 10),
          Container(
            height: 76,
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTheme.border),
            ),
            child: CustomPaint(
              painter: _InrushEnvelopePainter(
                envelope: inr.envelope50msA!,
                color: AppTheme.accent,
                gridColor: AppTheme.border,
              ),
            ),
          ),
        ],
        if (res.warnings.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final w in res.warnings)
            Text(
              '⚠ $w',
              style: TextStyle(fontSize: 11, color: AppTheme.warning),
            ),
        ],
      ],
    );
  }

  Widget _buildTargetSection() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Save Destination',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
              ChoiceChip(
                label: const Text('Create New Fixture'),
                selected: !_mergeIntoExisting,
                onSelected: (_) => setState(() {
                  _mergeIntoExisting = false;
                  _saveFeedback = null;
                }),
              ),
              ChoiceChip(
                label: Text('Merge into Existing (${_existingFixtures.length})'),
                selected: _mergeIntoExisting,
                onSelected: _existingFixtures.isEmpty
                    ? null
                    : (_) => setState(() {
                        _mergeIntoExisting = true;
                        _saveFeedback = null;
                      }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_mergeIntoExisting) ...[
            DropdownButtonFormField<String>(
              initialValue: _selectedExistingId,
              decoration: const InputDecoration(
                labelText: 'Target Fixture in fixture_power.db',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              dropdownColor: AppTheme.surfaceElevated,
              items: _existingFixtures.map((f) {
                final blocks = [
                  if (f.hasStates) 'States',
                  if (f.hasInrush) 'Inrush',
                ].join('+');
                return DropdownMenuItem(
                  value: f.id,
                  child: Text(
                    '${f.manufacturer} ${f.model} (${f.mode}) • ${f.voltageBand.key} [$blocks]',
                    style: const TextStyle(fontSize: 12),
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() {
                _selectedExistingId = v;
                _saveFeedback = null;
              }),
            ),
            if (_hasCrossVoltageConflict) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.error.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.error),
                ),
                child: Row(
                  children: [
                    Icon(Icons.block, color: AppTheme.error, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Cross-Voltage Merge Blocked: Capture is ${_activeCaptureBand.key} '
                        'but "${_selectedTargetFixture!.id}" is ${_selectedTargetFixture!.voltageBand.key}. '
                        'Save as a separate voltage variant instead.',
                        style: TextStyle(fontSize: 11, color: AppTheme.error),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        final target = _selectedTargetFixture!;
                        setState(() {
                          _mergeIntoExisting = false;
                          _mfrCtrl.text = target.manufacturer;
                          _modelCtrl.text = target.model;
                          _modeCtrl.text = target.mode;
                          _categoryCtrl.text = target.category;
                        });
                      },
                      child: const Text('Save as Variant'),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _mfrCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Manufacturer *',
                      hintText: 'e.g. ETC, Robe, Martin',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _modelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Model *',
                      hintText: 'e.g. ColorSource Spot V',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _modeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Operating Mode',
                      hintText: 'e.g. RGBIL, Full White',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _categoryCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _locationCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Test Location / Venue',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<VoltageBand>(
                    initialValue: _activeCaptureBand,
                    decoration: const InputDecoration(
                      labelText: 'Voltage Band',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    dropdownColor: AppTheme.surfaceElevated,
                    items: VoltageBand.values
                        .map(
                          (b) => DropdownMenuItem(
                            value: b,
                            child: Text(b.key, style: const TextStyle(fontSize: 12)),
                          ),
                        )
                        .toList(),
                    onChanged: (b) {
                      if (b == null) return;
                      setState(() => _manualBand = b);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Fixture ID slug: $_computedSlug',
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorCard(String msg) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: Text(
        msg,
        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      ),
    );
  }

  Widget _metricTile(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              k,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            v,
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _InrushEnvelopePainter extends CustomPainter {
  final List<double> envelope;
  final Color color;
  final Color gridColor;

  _InrushEnvelopePainter({
    required this.envelope,
    required this.color,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (envelope.isEmpty) return;
    final maxVal = math.max(1.0, envelope.reduce(math.max));

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.7;
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      gridPaint,
    );

    final path = Path();
    final stepX = size.width / math.max(1, envelope.length - 1);
    for (var i = 0; i < envelope.length; i++) {
      final x = i * stepX;
      final y = size.height - (envelope[i] / maxVal) * (size.height - 6);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _InrushEnvelopePainter oldDelegate) =>
      oldDelegate.envelope != envelope || oldDelegate.color != color;
}

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../view_models/power_scout_view_model.dart';

/// Interactive H1–H50 Harmonics & 2.1–30 kHz Supraharmonics Spectrum Analyzer.
class HarmonicsSpectrumView extends StatefulWidget {
  final PowerScoutViewModel vm;

  const HarmonicsSpectrumView({super.key, required this.vm});

  @override
  State<HarmonicsSpectrumView> createState() => _HarmonicsSpectrumViewState();
}

class _HarmonicsSpectrumViewState extends State<HarmonicsSpectrumView> {
  bool _showSupraharmonics = false;
  bool _showCurrent = false;
  bool _includeFundamental = false;
  String _selectedPhase = 'L1';
  int? _hoverKey;

  @override
  Widget build(BuildContext context) {
    final data = widget.vm.harmonicSpectrum;

    if (!data.hasHarmonics && !data.hasSupraharmonics) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.graphic_eq, size: 40, color: AppTheme.textMuted),
              const SizedBox(height: 10),
              Text(
                'No Harmonic / Supraharmonic Data Imported',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Import *_pqharm3s.txt (3-second H1–H50 harmonics) or *_pqsupraharm.txt (2.1–30 kHz switching noise), or click Load Demo to inspect a sample harmonic spectrum.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    final mapByPhase = _showSupraharmonics
        ? (_showCurrent
            ? data.currentSupraharmonics
            : data.voltageSupraharmonics)
        : (_showCurrent ? data.currentHarmonics : data.voltageHarmonics);

    final availablePhases = ['L1', 'L2', 'L3', 'N']
        .where((p) => (mapByPhase[p]?.isNotEmpty ?? false))
        .toList();
    if (availablePhases.isNotEmpty && !availablePhases.contains(_selectedPhase)) {
      _selectedPhase = availablePhases.first;
    }

    final rawBars = mapByPhase[_selectedPhase] ?? const <int, double>{};
    final filteredKeys = rawBars.keys.where((k) {
      if (!_showSupraharmonics && !_includeFundamental && k == 1) return false;
      return true;
    }).toList()
      ..sort();

    final unit = _showCurrent ? 'A' : 'V';
    final diagnosis = _buildDiagnosis(rawBars, _showSupraharmonics, unit);

    return Column(
      children: [
        // Controls Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.surfaceHigh,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(
                      'Harmonics H1–H50 (${data.sampleCount})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(
                      'Supraharmonics 2–30 kHz (${data.supraSampleCount})',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
                selected: {_showSupraharmonics},
                onSelectionChanged: (s) => setState(() {
                  _showSupraharmonics = s.first;
                  _hoverKey = null;
                }),
              ),
              const SizedBox(width: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Voltage (V)', style: TextStyle(fontSize: 11)),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Current (A)', style: TextStyle(fontSize: 11)),
                  ),
                ],
                selected: {_showCurrent},
                onSelectionChanged: (s) =>
                    setState(() => _showCurrent = s.first),
              ),
              const SizedBox(width: 12),
              for (final ph in availablePhases) ...[
                ChoiceChip(
                  label: Text(
                    ph,
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      color: _selectedPhase == ph
                          ? AppTheme.phaseColor(ph)
                          : AppTheme.textSecondary,
                    ),
                  ),
                  selected: _selectedPhase == ph,
                  onSelected: (_) => setState(() => _selectedPhase = ph),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
              ],
              if (!_showSupraharmonics) ...[
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Show H1', style: TextStyle(fontSize: 10)),
                  selected: _includeFundamental,
                  onSelected: (v) => setState(() => _includeFundamental = v),
                  visualDensity: VisualDensity.compact,
                ),
              ],
              const Spacer(),
              if (_hoverKey != null && rawBars[_hoverKey!] != null)
                Text(
                  _showSupraharmonics
                      ? '${(_hoverKey! / 1000).toStringAsFixed(1)} kHz: ${rawBars[_hoverKey!]!.toStringAsFixed(3)} $unit'
                      : 'H$_hoverKey (${_hoverKey! * widget.vm.standard.nominalFrequencyHz.round()} Hz): ${rawBars[_hoverKey!]!.toStringAsFixed(2)} $unit${_isTriplen(_hoverKey!) ? "  [TRIPLEN → Neutral]" : ""}',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    color: AppTheme.accent,
                  ),
                ),
            ],
          ),
        ),

        // Plain-English Diagnosis Callout
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.accent.withValues(alpha: 0.08),
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.lightbulb_outline, size: 15, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  diagnosis,
                  style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                ),
              ),
              if (!_showSupraharmonics) ...[
                const SizedBox(width: 12),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: AppTheme.phaseN,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  'Triplen (3rd, 9th, 15th... adds on Neutral)',
                  style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                ),
              ],
            ],
          ),
        ),

        // Interactive Bar Spectrum Canvas
        Expanded(
          child: filteredKeys.isEmpty
              ? Center(
                  child: Text(
                    'No ${_showSupraharmonics ? "supraharmonic" : "harmonic"} readings for phase $_selectedPhase.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.all(14),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const leftPad = 56.0;
                      const rightPad = 14.0;
                      const topPad = 14.0;
                      const bottomPad = 30.0;
                      final plotW = math.max(
                        1.0,
                        constraints.maxWidth - leftPad - rightPad,
                      );

                      return MouseRegion(
                        onHover: (ev) {
                          final frac = ((ev.localPosition.dx - leftPad) / plotW)
                              .clamp(0.0, 0.9999);
                          final idx = (frac * filteredKeys.length).floor();
                          if (idx >= 0 && idx < filteredKeys.length) {
                            setState(() => _hoverKey = filteredKeys[idx]);
                          }
                        },
                        onExit: (_) => setState(() => _hoverKey = null),
                        child: CustomPaint(
                          size: Size(constraints.maxWidth, constraints.maxHeight),
                          painter: _HarmonicBarPainter(
                            keys: filteredKeys,
                            values: rawBars,
                            isSupra: _showSupraharmonics,
                            unit: unit,
                            hoverKey: _hoverKey,
                            baseColor: AppTheme.phaseColor(_selectedPhase),
                            leftPad: leftPad,
                            rightPad: rightPad,
                            topPad: topPad,
                            bottomPad: bottomPad,
                            isDark: AppTheme.isDark,
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  static bool _isTriplen(int h) => h >= 3 && h % 3 == 0 && h.isOdd;

  String _buildDiagnosis(Map<int, double> bars, bool isSupra, String unit) {
    if (bars.isEmpty) return 'No readings available for this phase.';
    if (isSupra) {
      int peakHz = bars.keys.first;
      double peakVal = bars[peakHz]!;
      for (final e in bars.entries) {
        if (e.value > peakVal) {
          peakVal = e.value;
          peakHz = e.key;
        }
      }
      return 'Peak switching noise at ${(peakHz / 1000).toStringAsFixed(1)} kHz (${peakVal.toStringAsFixed(3)} $unit). '
          'Supraharmonics (2–30 kHz) come from LED drivers, SMPS power supplies, VFDs, and inverters — often causing audible whine/buzz in audio gear or LED flicker.';
    }
    // Find top non-fundamental harmonic
    int topH = 0;
    double topV = 0;
    for (final e in bars.entries) {
      if (e.key == 1) continue;
      if (e.value > topV) {
        topV = e.value;
        topH = e.key;
      }
    }
    if (topH == 0) return 'Harmonic spectrum is clean.';
    final triplenNote = _isTriplen(topH)
        ? ' This is a Triplen harmonic — it sums in the Neutral conductor and can overheat neutral wiring.'
        : ' Odd harmonics (3rd/5th/7th) are the classic signature of switch-mode power supplies (SMPS), dimmers, LED walls, or VFDs.';
    return 'Dominant distortion order on $_selectedPhase is H$topH (${topV.toStringAsFixed(2)} $unit).$triplenNote';
  }
}

class _HarmonicBarPainter extends CustomPainter {
  final List<int> keys;
  final Map<int, double> values;
  final bool isSupra;
  final String unit;
  final int? hoverKey;
  final Color baseColor;
  final double leftPad;
  final double rightPad;
  final double topPad;
  final double bottomPad;
  final bool isDark;

  _HarmonicBarPainter({
    required this.keys,
    required this.values,
    required this.isSupra,
    required this.unit,
    required this.hoverKey,
    required this.baseColor,
    required this.leftPad,
    required this.rightPad,
    required this.topPad,
    required this.bottomPad,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(1, size.width - leftPad - rightPad),
      math.max(1, size.height - topPad - bottomPad),
    );

    double maxVal = 0.01;
    for (final k in keys) {
      final v = values[k] ?? 0;
      if (v > maxVal) maxVal = v;
    }
    maxVal *= 1.12;

    // Gridlines & Y labels
    final gridPaint = Paint()
      ..color = AppTheme.border
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 4; i++) {
      final y = rect.top + rect.height * i / 4;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), gridPaint);
      final val = maxVal * (1 - i / 4);
      final tp = TextPainter(
        text: TextSpan(
          text: val >= 10 ? val.toStringAsFixed(1) : val.toStringAsFixed(2),
          style: TextStyle(
            fontSize: 10,
            fontFamily: 'monospace',
            color: AppTheme.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    // Bars
    final step = rect.width / math.max(1, keys.length);
    final barW = math.max(2.0, step * 0.72);
    final labelEvery = math.max(1, (keys.length / 16).ceil());

    for (var i = 0; i < keys.length; i++) {
      final k = keys[i];
      final v = (values[k] ?? 0).clamp(0.0, maxVal);
      final h = (v / maxVal) * rect.height;
      final x = rect.left + i * step + (step - barW) / 2;
      final isTriplen = !isSupra && k >= 3 && k % 3 == 0 && k.isOdd;
      final isHover = k == hoverKey;
      final col = isHover
          ? AppTheme.accent
          : (isTriplen ? AppTheme.phaseN : baseColor);

      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x, rect.bottom - h, barW, h),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        Paint()..color = col.withValues(alpha: isHover ? 1.0 : 0.85),
      );

      if (i % labelEvery == 0) {
        final lbl = isSupra ? '${(k / 1000).toStringAsFixed(1)}k' : 'H$k';
        final tp = TextPainter(
          text: TextSpan(
            text: lbl,
            style: TextStyle(
              fontSize: 9,
              fontFamily: 'monospace',
              color: AppTheme.textSecondary,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(
            (x + barW / 2 - tp.width / 2)
                .clamp(rect.left, rect.right - tp.width),
            rect.bottom + 6,
          ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HarmonicBarPainter old) {
    return old.keys != keys ||
        old.values != values ||
        old.hoverKey != hoverKey ||
        old.baseColor != baseColor ||
        old.isDark != isDark;
  }
}

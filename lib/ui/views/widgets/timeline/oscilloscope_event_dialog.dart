import 'dart:math' as math;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../domain/models/power_models.dart';

enum _ScopeViewMode { rawWave, waveshapeDeviation, hcycleRms, transient1Mhz }

/// Interactive Oscilloscope, WaveShape Deviation (`Actual − Ideal Sine`),
/// 10 ms Half-Cycle RMS, and 1 MHz Transient viewer for Fluke PQ events.
class OscilloscopeEventDialog extends StatefulWidget {
  final PqEvent event;
  final List<WaveformPoint> waveformPoints;
  final List<WaveformPoint> hcyclePoints;
  final List<WaveformPoint> transientPoints;
  final double nominalFrequencyHz;

  const OscilloscopeEventDialog({
    super.key,
    required this.event,
    required this.waveformPoints,
    required this.hcyclePoints,
    this.transientPoints = const [],
    this.nominalFrequencyHz = 50.0,
  });

  @override
  State<OscilloscopeEventDialog> createState() =>
      _OscilloscopeEventDialogState();
}

class _OscilloscopeEventDialogState extends State<OscilloscopeEventDialog> {
  late _ScopeViewMode _mode;
  bool _showCurrent = false;
  bool _showIdealOverlay = true;
  int? _hoverIndex;

  late final List<WaveformPoint> _idealWavePoints;
  late final List<WaveformPoint> _deviationPoints;
  late final String _peakDeviationSummary;

  @override
  void initState() {
    super.initState();
    final fitted = _computeSineFitAndDeviation(
      widget.waveformPoints,
      widget.nominalFrequencyHz,
    );
    _idealWavePoints = fitted.idealPoints;
    _deviationPoints = fitted.deviationPoints;
    _peakDeviationSummary = fitted.summary;

    final typeUpper = widget.event.eventType.toUpperCase();
    if (typeUpper == 'TRANSIENT' && widget.transientPoints.isNotEmpty) {
      _mode = _ScopeViewMode.transient1Mhz;
    } else if (typeUpper == 'WAVESHAPE' && _deviationPoints.isNotEmpty) {
      _mode = _ScopeViewMode.waveshapeDeviation;
    } else if (widget.waveformPoints.isNotEmpty) {
      _mode = _ScopeViewMode.rawWave;
    } else if (widget.hcyclePoints.isNotEmpty) {
      _mode = _ScopeViewMode.hcycleRms;
    } else if (widget.transientPoints.isNotEmpty) {
      _mode = _ScopeViewMode.transient1Mhz;
    } else {
      _mode = _ScopeViewMode.rawWave;
    }
  }

  List<WaveformPoint> get _activePoints {
    switch (_mode) {
      case _ScopeViewMode.rawWave:
        return widget.waveformPoints;
      case _ScopeViewMode.waveshapeDeviation:
        return _deviationPoints;
      case _ScopeViewMode.hcycleRms:
        return widget.hcyclePoints;
      case _ScopeViewMode.transient1Mhz:
        return widget.transientPoints;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pts = _activePoints;
    final startStr = DateFormat('yyyy-MM-dd HH:mm:ss.SSS')
        .format(DateTime.fromMillisecondsSinceEpoch(widget.event.startMs));
    final durStr = widget.event.durationMs >= 1000
        ? '${(widget.event.durationMs / 1000).toStringAsFixed(2)} s'
        : '${widget.event.durationMs.toStringAsFixed(2)} ms';

    final hovered = (_hoverIndex != null &&
            _hoverIndex! >= 0 &&
            _hoverIndex! < pts.length)
        ? pts[_hoverIndex!]
        : null;

    final canShowCurrent = _mode == _ScopeViewMode.rawWave ||
        _mode == _ScopeViewMode.hcycleRms;

    return Dialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      child: SizedBox(
        width: 1020,
        height: 620,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.waves,
                    color: widget.event.isCritical
                        ? AppTheme.error
                        : AppTheme.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.event.eventType} — ${widget.event.phasesLabel}  ($durStr)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Start: $startStr  •  Value: ${widget.event.absoluteValue?.toStringAsFixed(2) ?? "-"}  •  Depth: ${widget.event.depth?.toStringAsFixed(2) ?? "-"}  •  $_peakDeviationSummary',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.textSecondary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Mode Toolbar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    SegmentedButton<_ScopeViewMode>(
                      segments: [
                        ButtonSegment(
                          value: _ScopeViewMode.rawWave,
                          label: Text(
                            'Sine Wave (${widget.waveformPoints.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        const ButtonSegment(
                          value: _ScopeViewMode.waveshapeDeviation,
                          label: Text(
                            'WaveShape ΔV',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: _ScopeViewMode.hcycleRms,
                          label: Text(
                            '10ms RMS (${widget.hcyclePoints.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: _ScopeViewMode.transient1Mhz,
                          label: Text(
                            '1MHz Transient (${widget.transientPoints.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (s) => setState(() {
                        _mode = s.first;
                        _hoverIndex = null;
                        if (!canShowCurrent) _showCurrent = false;
                      }),
                    ),
                    const SizedBox(width: 10),
                    if (canShowCurrent)
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('V', style: TextStyle(fontSize: 11)),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('A', style: TextStyle(fontSize: 11)),
                          ),
                        ],
                        selected: {_showCurrent},
                        onSelectionChanged: (s) =>
                            setState(() => _showCurrent = s.first),
                      ),
                    if (_mode == _ScopeViewMode.rawWave && !_showCurrent) ...[
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text(
                          'Ideal Sine',
                          style: TextStyle(fontSize: 10),
                        ),
                        selected: _showIdealOverlay,
                        onSelected: (v) =>
                            setState(() => _showIdealOverlay = v),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Helpful Explainer Strip for WaveShape Deviation mode
            if (_mode == _ScopeViewMode.waveshapeDeviation)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                color: AppTheme.accent.withValues(alpha: 0.1),
                child: Text(
                  'WaveShape Deviation = Actual Voltage − Ideal ${widget.nominalFrequencyHz.round()} Hz Reference Sine Wave. '
                  'A pure mains wave sits flat at 0.0 V — spikes or drops (e.g. ±12 V every 3 cycles) show the exact distortion invisible on RMS graphs.',
                  style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                ),
              ),

            // Waveform Canvas
            Expanded(
              child: pts.isEmpty
                  ? Center(
                      child: Text(
                        _emptyMessage(),
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        return MouseRegion(
                          onHover: (ev) {
                            const leftPad = 62.0;
                            const rightPad = 16.0;
                            final plotW = math.max(
                              1.0,
                              constraints.maxWidth - leftPad - rightPad,
                            );
                            final frac =
                                ((ev.localPosition.dx - leftPad) / plotW)
                                    .clamp(0.0, 1.0);
                            setState(() {
                              _hoverIndex = (frac * (pts.length - 1)).round();
                            });
                          },
                          onExit: (_) => setState(() => _hoverIndex = null),
                          child: CustomPaint(
                            size: Size(
                              constraints.maxWidth,
                              constraints.maxHeight,
                            ),
                            painter: _ScopePainter(
                              points: pts,
                              idealOverlay: (_mode == _ScopeViewMode.rawWave &&
                                      !_showCurrent &&
                                      _showIdealOverlay)
                                  ? _idealWavePoints
                                  : null,
                              showCurrent: _showCurrent && canShowCurrent,
                              hoverIndex: _hoverIndex,
                              isDark: AppTheme.isDark,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            // Live Monospace Cursor Readout Footer
            Container(
              height: 28,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                border: Border(top: BorderSide(color: AppTheme.border)),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(10)),
              ),
              alignment: Alignment.centerLeft,
              child: Text(
                hovered != null
                    ? _formatReadout(hovered, pts.first.timestampUs)
                    : 'Hover across the waveform to inspect exact microsecond values • $_peakDeviationSummary',
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: hovered != null
                      ? AppTheme.textPrimary
                      : AppTheme.textSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _emptyMessage() {
    switch (_mode) {
      case _ScopeViewMode.rawWave:
      case _ScopeViewMode.waveshapeDeviation:
        return 'No 80 kHz Sine Wave capture linked to this event (import *_wave.txt).';
      case _ScopeViewMode.hcycleRms:
        return 'No 10ms Half-Cycle RMS capture linked to this event (import *_hcycle.txt).';
      case _ScopeViewMode.transient1Mhz:
        return 'No 1 MHz Transient capture linked to this event (import *_transient.txt).';
    }
  }

  String _formatReadout(WaveformPoint pt, int baseUs) {
    final relMs = (pt.timestampUs - baseUs) / 1000.0;
    final useCurrent = _showCurrent &&
        (_mode == _ScopeViewMode.rawWave || _mode == _ScopeViewMode.hcycleRms);
    final unit = useCurrent ? 'A' : (_mode == _ScopeViewMode.waveshapeDeviation ? 'ΔV' : 'V');
    final a = useCurrent ? pt.iL1 : pt.vL1;
    final b = useCurrent ? pt.iL2 : pt.vL2;
    final c = useCurrent ? pt.iL3 : pt.vL3;
    final n = useCurrent ? pt.iN : pt.vN;
    final parts = <String>['+${relMs.toStringAsFixed(2)} ms'];
    if (a != null) parts.add('L1:${a.toStringAsFixed(1)}$unit');
    if (b != null) parts.add('L2:${b.toStringAsFixed(1)}$unit');
    if (c != null) parts.add('L3:${c.toStringAsFixed(1)}$unit');
    if (n != null && _mode != _ScopeViewMode.waveshapeDeviation) {
      parts.add('N:${n.toStringAsFixed(2)}$unit');
    }
    return parts.join('  ');
  }

  /// Fits an ideal fundamental 50/60 Hz sine wave (a*cos(wt) + b*sin(wt) + dc)
  /// to each phase and computes the residual `Actual − Ideal` waveform.
  static _SineFitResult _computeSineFitAndDeviation(
    List<WaveformPoint> pts,
    double freqHz,
  ) {
    if (pts.length < 16) {
      return const _SineFitResult(
        idealPoints: [],
        deviationPoints: [],
        summary: 'WaveShape ΔV: N/A',
      );
    }

    final t0 = pts.first.timestampUs;
    final omega = 2.0 * math.pi * freqHz;

    List<double?> fitPhase(double? Function(WaveformPoint) getVal) {
      double sumC = 0, sumS = 0, sumDc = 0;
      int n = 0;
      for (final p in pts) {
        final v = getVal(p);
        if (v == null) continue;
        final sec = (p.timestampUs - t0) / 1e6;
        sumC += v * math.cos(omega * sec);
        sumS += v * math.sin(omega * sec);
        sumDc += v;
        n++;
      }
      if (n < 16) return List<double?>.filled(pts.length, null);
      final a = (2.0 * sumC) / n;
      final b = (2.0 * sumS) / n;
      final dc = sumDc / n;
      return pts.map((p) {
        if (getVal(p) == null) return null;
        final sec = (p.timestampUs - t0) / 1e6;
        return a * math.cos(omega * sec) + b * math.sin(omega * sec) + dc;
      }).toList();
    }

    final i1 = fitPhase((p) => p.vL1);
    final i2 = fitPhase((p) => p.vL2);
    final i3 = fitPhase((p) => p.vL3);

    final idealPts = <WaveformPoint>[];
    final devPts = <WaveformPoint>[];
    double maxAbsDev = 0;
    String maxPhase = '';

    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      final d1 = (p.vL1 != null && i1[i] != null) ? (p.vL1! - i1[i]!) : null;
      final d2 = (p.vL2 != null && i2[i] != null) ? (p.vL2! - i2[i]!) : null;
      final d3 = (p.vL3 != null && i3[i] != null) ? (p.vL3! - i3[i]!) : null;

      void check(double? d, String ph) {
        if (d != null && d.abs() > maxAbsDev) {
          maxAbsDev = d.abs();
          maxPhase = ph;
        }
      }

      check(d1, 'L1');
      check(d2, 'L2');
      check(d3, 'L3');

      idealPts.add(
        WaveformPoint(
          timestampUs: p.timestampUs,
          vL1: i1[i],
          vL2: i2[i],
          vL3: i3[i],
        ),
      );
      devPts.add(
        WaveformPoint(
          timestampUs: p.timestampUs,
          vL1: d1,
          vL2: d2,
          vL3: d3,
        ),
      );
    }

    final summary = maxAbsDev > 0
        ? 'Peak WaveShape ΔV: ±${maxAbsDev.toStringAsFixed(1)} V ($maxPhase)'
        : 'WaveShape ΔV: Clean';

    return _SineFitResult(
      idealPoints: idealPts,
      deviationPoints: devPts,
      summary: summary,
    );
  }
}

class _SineFitResult {
  final List<WaveformPoint> idealPoints;
  final List<WaveformPoint> deviationPoints;
  final String summary;

  const _SineFitResult({
    required this.idealPoints,
    required this.deviationPoints,
    required this.summary,
  });
}

class _ScopePainter extends CustomPainter {
  final List<WaveformPoint> points;
  final List<WaveformPoint>? idealOverlay;
  final bool showCurrent;
  final int? hoverIndex;
  final bool isDark;

  _ScopePainter({
    required this.points,
    this.idealOverlay,
    required this.showCurrent,
    required this.hoverIndex,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 62.0;
    const rightPad = 16.0;
    const topPad = 16.0;
    const bottomPad = 28.0;

    final rect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(1, size.width - leftPad - rightPad),
      math.max(1, size.height - topPad - bottomPad),
    );

    double? yMin;
    double? yMax;
    for (final pt in points) {
      final vals = showCurrent
          ? [pt.iL1, pt.iL2, pt.iL3, pt.iN]
          : [pt.vL1, pt.vL2, pt.vL3, pt.vN];
      for (final v in vals) {
        if (v != null && v.isFinite) {
          yMin = (yMin == null || v < yMin) ? v : yMin;
          yMax = (yMax == null || v > yMax) ? v : yMax;
        }
      }
    }
    if (yMin == null || yMax == null) return;
    final pad = math.max(1.0, (yMax - yMin) * 0.12);
    yMin -= pad;
    yMax += pad;
    final ySpan = math.max(0.01, yMax - yMin);

    final t0 = points.first.timestampUs;
    final tSpan = math.max(1, points.last.timestampUs - t0);

    double xOf(int tsUs) => rect.left + ((tsUs - t0) / tSpan) * rect.width;
    double yOf(double val) =>
        rect.bottom - ((val - yMin!) / ySpan) * rect.height;

    // Grid
    final gridPaint = Paint()
      ..color = AppTheme.border
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 4; i++) {
      final gy = rect.top + rect.height * i / 4;
      canvas.drawLine(Offset(rect.left, gy), Offset(rect.right, gy), gridPaint);
      final val = yMax - ySpan * i / 4;
      final tp = TextPainter(
        text: TextSpan(
          text: val.toStringAsFixed(val.abs() >= 100 ? 0 : 1),
          style: TextStyle(
            fontSize: 10,
            fontFamily: 'monospace',
            color: AppTheme.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 6, gy - tp.height / 2));
    }

    if (yMin < 0 && yMax > 0) {
      final zy = yOf(0);
      canvas.drawLine(
        Offset(rect.left, zy),
        Offset(rect.right, zy),
        Paint()
          ..color = AppTheme.textMuted.withValues(alpha: 0.6)
          ..strokeWidth = 1.0,
      );
    }

    void drawTrace(
      List<WaveformPoint> src,
      double? Function(WaveformPoint) getter,
      Color color, {
      double strokeWidth = 1.5,
    }) {
      final path = Path();
      bool penDown = false;
      for (final pt in src) {
        final v = getter(pt);
        if (v == null) {
          penDown = false;
          continue;
        }
        final x = xOf(pt.timestampUs);
        final y = yOf(v);
        if (!penDown) {
          path.moveTo(x, y);
          penDown = true;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = strokeWidth
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
    }

    canvas.save();
    canvas.clipRect(rect);

    // Optional Ideal Reference Sine Overlay (subtle translucent reference)
    if (idealOverlay != null && idealOverlay!.isNotEmpty) {
      final refCol = AppTheme.textMuted.withValues(alpha: 0.4);
      drawTrace(idealOverlay!, (p) => p.vL1, refCol, strokeWidth: 1.0);
      drawTrace(idealOverlay!, (p) => p.vL2, refCol, strokeWidth: 1.0);
      drawTrace(idealOverlay!, (p) => p.vL3, refCol, strokeWidth: 1.0);
    }

    if (showCurrent) {
      drawTrace(points, (p) => p.iL1, AppTheme.phaseL1);
      drawTrace(points, (p) => p.iL2, AppTheme.phaseL2);
      drawTrace(points, (p) => p.iL3, AppTheme.phaseL3);
      drawTrace(points, (p) => p.iN, AppTheme.phaseN);
    } else {
      drawTrace(points, (p) => p.vL1, AppTheme.phaseL1);
      drawTrace(points, (p) => p.vL2, AppTheme.phaseL2);
      drawTrace(points, (p) => p.vL3, AppTheme.phaseL3);
      drawTrace(points, (p) => p.vN, AppTheme.phaseN);
    }

    if (hoverIndex != null &&
        hoverIndex! >= 0 &&
        hoverIndex! < points.length) {
      final hx = xOf(points[hoverIndex!].timestampUs);
      canvas.drawLine(
        Offset(hx, rect.top),
        Offset(hx, rect.bottom),
        Paint()
          ..color = AppTheme.textPrimary.withValues(alpha: 0.6)
          ..strokeWidth = 1.0,
      );
    }
    canvas.restore();

    // Bottom relative ms axis
    for (var i = 0; i <= 5; i++) {
      final relMs = (tSpan * i / 5) / 1000.0;
      final tx = rect.left + rect.width * i / 5;
      final tp = TextPainter(
        text: TextSpan(
          text: '+${relMs.toStringAsFixed(relMs < 10 ? 2 : 1)} ms',
          style: TextStyle(
            fontSize: 10,
            fontFamily: 'monospace',
            color: AppTheme.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          (tx - tp.width / 2).clamp(rect.left, rect.right - tp.width),
          rect.bottom + 6,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) {
    return old.points != points ||
        old.idealOverlay != idealOverlay ||
        old.showCurrent != showCurrent ||
        old.hoverIndex != hoverIndex ||
        old.isDark != isDark;
  }
}

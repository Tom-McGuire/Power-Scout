import 'dart:math' as math;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../domain/models/power_models.dart';

/// Interactive Oscilloscope & Half-Cycle RMS viewer for inspecting
/// high-speed Fluke event captures (`_wave.txt` and `_hcycle.txt`).
class OscilloscopeEventDialog extends StatefulWidget {
  final PqEvent event;
  final List<WaveformPoint> waveformPoints;
  final List<WaveformPoint> hcyclePoints;

  const OscilloscopeEventDialog({
    super.key,
    required this.event,
    required this.waveformPoints,
    required this.hcyclePoints,
  });

  @override
  State<OscilloscopeEventDialog> createState() => _OscilloscopeEventDialogState();
}

class _OscilloscopeEventDialogState extends State<OscilloscopeEventDialog> {
  bool _showHcycle = false;
  bool _showCurrent = false;
  int? _hoverIndex;

  @override
  void initState() {
    super.initState();
    if (widget.waveformPoints.isEmpty && widget.hcyclePoints.isNotEmpty) {
      _showHcycle = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pts = _showHcycle ? widget.hcyclePoints : widget.waveformPoints;
    final startStr = DateFormat('yyyy-MM-dd HH:mm:ss.SSS')
        .format(DateTime.fromMillisecondsSinceEpoch(widget.event.startMs));
    final durStr = widget.event.durationMs >= 1000
        ? '${(widget.event.durationMs / 1000).toStringAsFixed(2)} s'
        : '${widget.event.durationMs.toStringAsFixed(1)} ms';

    final hovered = (_hoverIndex != null &&
            _hoverIndex! >= 0 &&
            _hoverIndex! < pts.length)
        ? pts[_hoverIndex!]
        : null;

    return Dialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      child: SizedBox(
        width: 960,
        height: 580,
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
                          'Start: $startStr  •  Value: ${widget.event.absoluteValue?.toStringAsFixed(2) ?? "-"}  •  Depth: ${widget.event.depth?.toStringAsFixed(2) ?? "-"}  •  Severity: ${widget.event.severity}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.textSecondary,
                          ),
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
                          'Raw Sine Wave (${widget.waveformPoints.length} pts)',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(
                          '10ms RMS Envelope (${widget.hcyclePoints.length} pts)',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                    selected: {_showHcycle},
                    onSelectionChanged: (s) => setState(() {
                      _showHcycle = s.first;
                      _hoverIndex = null;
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
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Text(
                          hovered != null
                              ? _formatReadout(hovered, pts.first.timestampUs)
                              : 'Hover waveform for cursor readout',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: hovered != null
                                ? AppTheme.textPrimary
                                : AppTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Waveform Canvas
            Expanded(
              child: pts.isEmpty
                  ? Center(
                      child: Text(
                        _showHcycle
                            ? 'No 10ms Half-Cycle RMS capture linked to this event (import *_hcycle.txt).'
                            : 'No 80 kHz Sine Wave capture linked to this event (import *_wave.txt).',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        return MouseRegion(
                          onHover: (ev) {
                            const leftPad = 60.0;
                            const rightPad = 16.0;
                            final plotW =
                                math.max(1.0, constraints.maxWidth - leftPad - rightPad);
                            final frac = ((ev.localPosition.dx - leftPad) / plotW)
                                .clamp(0.0, 1.0);
                            setState(() {
                              _hoverIndex = (frac * (pts.length - 1)).round();
                            });
                          },
                          onExit: (_) => setState(() => _hoverIndex = null),
                          child: CustomPaint(
                            size: Size(constraints.maxWidth, constraints.maxHeight),
                            painter: _ScopePainter(
                              points: pts,
                              showCurrent: _showCurrent,
                              hoverIndex: _hoverIndex,
                              isDark: AppTheme.isDark,
                            ),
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

  String _formatReadout(WaveformPoint pt, int baseUs) {
    final relMs = (pt.timestampUs - baseUs) / 1000.0;
    final unit = _showCurrent ? 'A' : 'V';
    final a = _showCurrent ? pt.iL1 : pt.vL1;
    final b = _showCurrent ? pt.iL2 : pt.vL2;
    final c = _showCurrent ? pt.iL3 : pt.vL3;
    final n = _showCurrent ? pt.iN : pt.vN;
    final parts = <String>['+${relMs.toStringAsFixed(2)} ms'];
    if (a != null) parts.add('L1:${a.toStringAsFixed(1)}$unit');
    if (b != null) parts.add('L2:${b.toStringAsFixed(1)}$unit');
    if (c != null) parts.add('L3:${c.toStringAsFixed(1)}$unit');
    if (n != null) parts.add('N:${n.toStringAsFixed(2)}$unit');
    return parts.join('  ');
  }
}

class _ScopePainter extends CustomPainter {
  final List<WaveformPoint> points;
  final bool showCurrent;
  final int? hoverIndex;
  final bool isDark;

  _ScopePainter({
    required this.points,
    required this.showCurrent,
    required this.hoverIndex,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 60.0;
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
    final pad = math.max(1.0, (yMax - yMin) * 0.1);
    yMin -= pad;
    yMax += pad;
    final ySpan = math.max(0.01, yMax - yMin);

    final t0 = points.first.timestampUs;
    final tSpan = math.max(1, points.last.timestampUs - t0);

    double xOf(int tsUs) => rect.left + ((tsUs - t0) / tSpan) * rect.width;
    double yOf(double val) => rect.bottom - ((val - yMin!) / ySpan) * rect.height;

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

    // Zero line if visible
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

    // Traces
    void drawTrace(double? Function(WaveformPoint) getter, Color color) {
      final path = Path();
      bool penDown = false;
      for (final pt in points) {
        final v = getter(pt);
        if (v == null) {
          penDown = false;
          continue;
        }
        final x = xOf(pt.timestampMsUs(pt));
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
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
    }

    canvas.save();
    canvas.clipRect(rect);
    if (showCurrent) {
      drawTrace((p) => p.iL1, AppTheme.phaseL1);
      drawTrace((p) => p.iL2, AppTheme.phaseL2);
      drawTrace((p) => p.iL3, AppTheme.phaseL3);
      drawTrace((p) => p.iN, AppTheme.phaseN);
    } else {
      drawTrace((p) => p.vL1, AppTheme.phaseL1);
      drawTrace((p) => p.vL2, AppTheme.phaseL2);
      drawTrace((p) => p.vL3, AppTheme.phaseL3);
      drawTrace((p) => p.vN, AppTheme.phaseN);
    }

    // Hover cursor
    if (hoverIndex != null && hoverIndex! >= 0 && hoverIndex! < points.length) {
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
          text: '+${relMs.toStringAsFixed(1)} ms',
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
        Offset((tx - tp.width / 2).clamp(rect.left, rect.right - tp.width), rect.bottom + 6),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) {
    return old.points != points ||
        old.showCurrent != showCurrent ||
        old.hoverIndex != hoverIndex ||
        old.isDark != isDark;
  }
}

extension on WaveformPoint {
  int timestampMsUs(WaveformPoint p) => p.timestampUs;
}

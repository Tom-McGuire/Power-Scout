import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/standards/electrical_standard.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/power_models.dart';

/// Interactive CBEMA / ITIC Equipment Tolerance Curve.
/// Plots PQ events (Dips, Swells, Interruptions) by Duration (log ms) vs % Nominal Voltage
/// so technicians can immediately see if a disturbance was severe enough to reboot gear.
class IticCurveWidget extends StatefulWidget {
  final List<PqEvent> events;
  final ElectricalStandard standard;
  final ValueChanged<PqEvent> onEventTap;

  const IticCurveWidget({
    super.key,
    required this.events,
    required this.standard,
    required this.onEventTap,
  });

  @override
  State<IticCurveWidget> createState() => _IticCurveWidgetState();
}

class _IticCurveWidgetState extends State<IticCurveWidget> {
  PqEvent? _hoveredEvent;

  List<PqEvent> get _plottableEvents {
    return widget.events.where((e) {
      if (e.isCanceled) return false;
      final t = e.eventType.toUpperCase();
      return (t == 'DIP' || t == 'SWELL' || t == 'INTERRUPTION') &&
          e.absoluteValue != null;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final pts = _plottableEvents;
    return Container(
      height: 270,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(8)),
            ),
            child: Row(
              children: [
                Icon(Icons.analytics_outlined, size: 15, color: AppTheme.accent),
                const SizedBox(width: 8),
                Text(
                  'ITIC / CBEMA EQUIPMENT SURVIVAL CURVE (${pts.length} Dips/Swells/Interruptions)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _hoveredEvent != null
                        ? '${_hoveredEvent!.eventType} ${_hoveredEvent!.phasesLabel}: '
                            '${_hoveredEvent!.absoluteValue!.toStringAsFixed(1)} V '
                            '(${((_hoveredEvent!.absoluteValue! / widget.standard.nominalVoltageLn) * 100).toStringAsFixed(0)}%) '
                            'for ${_hoveredEvent!.durationMs.toStringAsFixed(1)} ms — Click for Waveform'
                        : 'Green = Equipment Rides Through • Amber = Reboot Risk • Red = Damage Risk',
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: _hoveredEvent != null ? 'monospace' : null,
                      color: _hoveredEvent != null
                          ? AppTheme.accent
                          : AppTheme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Plot Canvas
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const leftPad = 52.0;
                const rightPad = 18.0;
                const topPad = 12.0;
                const bottomPad = 26.0;
                final plotRect = Rect.fromLTWH(
                  leftPad,
                  topPad,
                  math.max(1, constraints.maxWidth - leftPad - rightPad),
                  math.max(1, constraints.maxHeight - topPad - bottomPad),
                );

                PqEvent? hitTest(Offset pos) {
                  for (final e in pts) {
                    final ep = _eventOffset(
                      e,
                      plotRect,
                      widget.standard.nominalVoltageLn,
                    );
                    if ((ep - pos).distance <= 10.0) return e;
                  }
                  return null;
                }

                return MouseRegion(
                  onHover: (ev) {
                    final hit = hitTest(ev.localPosition);
                    if (hit != _hoveredEvent) {
                      setState(() => _hoveredEvent = hit);
                    }
                  },
                  onExit: (_) {
                    if (_hoveredEvent != null) {
                      setState(() => _hoveredEvent = null);
                    }
                  },
                  child: GestureDetector(
                    onTapUp: (d) {
                      final hit = hitTest(d.localPosition);
                      if (hit != null) widget.onEventTap(hit);
                    },
                    child: CustomPaint(
                      size: Size(constraints.maxWidth, constraints.maxHeight),
                      painter: _IticPainter(
                        events: pts,
                        nominalV: widget.standard.nominalVoltageLn,
                        hoveredEvent: _hoveredEvent,
                        plotRect: plotRect,
                        isDark: AppTheme.isDark,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static Offset _eventOffset(PqEvent e, Rect plotRect, double nominalV) {
    // Log10 duration from 1ms (0) to 100,000ms (5)
    final durClamped = e.durationMs.clamp(1.0, 100000.0);
    final logX = math.log(durClamped) / math.ln10; // 0..5
    final x = plotRect.left + (logX / 5.0) * plotRect.width;
    final pct = ((e.absoluteValue ?? 0) / nominalV * 100.0).clamp(0.0, 200.0);
    final y = plotRect.bottom - (pct / 200.0) * plotRect.height;
    return Offset(x, y);
  }
}

class _IticPainter extends CustomPainter {
  final List<PqEvent> events;
  final double nominalV;
  final PqEvent? hoveredEvent;
  final Rect plotRect;
  final bool isDark;

  _IticPainter({
    required this.events,
    required this.nominalV,
    required this.hoveredEvent,
    required this.plotRect,
    required this.isDark,
  });

  double _xOfMs(double ms) {
    final logX = (math.log(ms.clamp(1.0, 100000.0)) / math.ln10);
    return plotRect.left + (logX / 5.0) * plotRect.width;
  }

  double _yOfPct(double pct) {
    return plotRect.bottom - (pct.clamp(0.0, 200.0) / 200.0) * plotRect.height;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Official ITIC Curve Envelope
    // Upper Prohibited Boundary: (1ms, 200%) -> (3ms, 140%) -> (500ms, 120%) -> (100s, 110%)
    final upperPts = [
      Offset(_xOfMs(1), _yOfPct(200)),
      Offset(_xOfMs(3), _yOfPct(140)),
      Offset(_xOfMs(500), _yOfPct(120)),
      Offset(_xOfMs(500), _yOfPct(110)),
      Offset(_xOfMs(100000), _yOfPct(110)),
    ];
    // Lower Dropout Boundary: (20ms, 0%) -> (20ms, 70%) -> (500ms, 70%) -> (500ms, 80%) -> (10s, 80%) -> (10s, 90%) -> (100s, 90%)
    final lowerPts = [
      Offset(_xOfMs(1), _yOfPct(0)),
      Offset(_xOfMs(20), _yOfPct(0)),
      Offset(_xOfMs(20), _yOfPct(70)),
      Offset(_xOfMs(500), _yOfPct(70)),
      Offset(_xOfMs(500), _yOfPct(80)),
      Offset(_xOfMs(10000), _yOfPct(80)),
      Offset(_xOfMs(10000), _yOfPct(90)),
      Offset(_xOfMs(100000), _yOfPct(90)),
    ];

    // Fill Safe Zone (Green)
    final safePath = Path()..moveTo(upperPts.first.dx, upperPts.first.dy);
    for (final pt in upperPts.skip(1)) {
      safePath.lineTo(pt.dx, pt.dy);
    }
    for (final pt in lowerPts.reversed) {
      safePath.lineTo(pt.dx, pt.dy);
    }
    safePath.close();
    canvas.drawPath(
      safePath,
      Paint()..color = AppTheme.success.withValues(alpha: isDark ? 0.12 : 0.10),
    );

    // Fill Upper Prohibited Zone (Red)
    final upperZone = Path()
      ..moveTo(plotRect.left, plotRect.top)
      ..lineTo(plotRect.right, plotRect.top);
    for (final pt in upperPts.reversed) {
      upperZone.lineTo(pt.dx, pt.dy);
    }
    upperZone.close();
    canvas.drawPath(
      upperZone,
      Paint()..color = AppTheme.error.withValues(alpha: isDark ? 0.12 : 0.08),
    );

    // Fill Lower Reboot-Risk Zone (Amber)
    final lowerZone = Path()
      ..moveTo(plotRect.left, plotRect.bottom)
      ..lineTo(plotRect.right, plotRect.bottom);
    for (final pt in lowerPts.reversed) {
      lowerZone.lineTo(pt.dx, pt.dy);
    }
    lowerZone.close();
    canvas.drawPath(
      lowerZone,
      Paint()..color = AppTheme.warning.withValues(alpha: isDark ? 0.10 : 0.08),
    );

    // Gridlines
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.7)
      ..strokeWidth = 0.8;
    for (final pct in [0, 50, 100, 150, 200]) {
      final y = _yOfPct(pct.toDouble());
      canvas.drawLine(
        Offset(plotRect.left, y),
        Offset(plotRect.right, y),
        pct == 100
            ? (Paint()
              ..color = AppTheme.textMuted.withValues(alpha: 0.6)
              ..strokeWidth = 1.0)
            : gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '$pct%',
          style: TextStyle(
            fontSize: 10,
            fontFamily: 'monospace',
            color: AppTheme.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plotRect.left - tp.width - 6, y - tp.height / 2));
    }

    final xTicks = [
      (1.0, '1ms'),
      (10.0, '10ms'),
      (100.0, '100ms'),
      (1000.0, '1s'),
      (10000.0, '10s'),
      (100000.0, '100s'),
    ];
    for (final (ms, label) in xTicks) {
      final x = _xOfMs(ms);
      canvas.drawLine(
        Offset(x, plotRect.top),
        Offset(x, plotRect.bottom),
        gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: label,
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
          (x - tp.width / 2).clamp(plotRect.left, plotRect.right - tp.width),
          plotRect.bottom + 5,
        ),
      );
    }

    // Draw ITIC curve border strokes
    void strokePoints(List<Offset> pts, Color col) {
      final p = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final pt in pts.skip(1)) {
        p.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(
        p,
        Paint()
          ..color = col
          ..strokeWidth = 1.6
          ..style = PaintingStyle.stroke,
      );
    }

    strokePoints(upperPts, AppTheme.error.withValues(alpha: 0.8));
    strokePoints(lowerPts, AppTheme.warning.withValues(alpha: 0.85));

    // Plot Events
    for (final e in events) {
      final pos = _IticCurveWidgetState._eventOffset(e, plotRect, nominalV);
      final isHover = e == hoveredEvent;
      final col = e.eventType.toUpperCase() == 'SWELL'
          ? AppTheme.error
          : (e.eventType.toUpperCase() == 'INTERRUPTION'
              ? AppTheme.error
              : AppTheme.warning);
      canvas.drawCircle(
        pos,
        isHover ? 7.0 : 4.8,
        Paint()..color = col,
      );
      canvas.drawCircle(
        pos,
        isHover ? 7.0 : 4.8,
        Paint()
          ..color = isDark ? Colors.white : Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = isHover ? 2.0 : 1.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _IticPainter old) {
    return old.events != events ||
        old.hoveredEvent != hoveredEvent ||
        old.nominalV != nominalV ||
        old.isDark != isDark;
  }
}

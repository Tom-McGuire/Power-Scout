import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../domain/models/power_models.dart';

class ChartPoint {
  final int timestampMs;
  final double? avg;
  final double? min;
  final double? max;

  const ChartPoint({
    required this.timestampMs,
    this.avg,
    this.min,
    this.max,
  });
}

class ChartSeries {
  final String label;
  final Color color;
  final List<ChartPoint> points;
  final bool showEnvelope;

  const ChartSeries({
    required this.label,
    required this.color,
    required this.points,
    this.showEnvelope = true,
  });
}

class ToleranceBand {
  final double warnMin;
  final double warnMax;
  final double critMin;
  final double critMax;

  const ToleranceBand({
    required this.warnMin,
    required this.warnMax,
    required this.critMin,
    required this.critMax,
  });
}

/// Interactive, 60fps CustomPainter time-series track with:
/// - Mouse-wheel cursor-centered zoom
/// - Click-drag range selection zoom
/// - Linked crosshair across stacked tracks
/// - Shaded Normal/Warning/Critical tolerance bands
/// - Event pins & incident time marker
class TrackChartWidget extends StatefulWidget {
  final String title;
  final String unit;
  final List<ChartSeries> series;
  final int viewStartMs;
  final int viewEndMs;
  final int? hoverTimeMs;
  final int? incidentTimeMs;
  final List<PqEvent> events;
  final List<TimelineAnnotation> annotations;
  final ToleranceBand? toleranceBand;
  final bool showToleranceBands;
  final bool showTimeAxis;
  final VoidCallback? onInfoTap;
  final ValueChanged<int?> onHoverTimeChanged;
  final void Function(int newStartMs, int newEndMs) onZoomRange;
  final VoidCallback onResetZoom;
  final ValueChanged<PqEvent>? onEventTap;

  const TrackChartWidget({
    super.key,
    required this.title,
    required this.unit,
    required this.series,
    required this.viewStartMs,
    required this.viewEndMs,
    required this.hoverTimeMs,
    this.incidentTimeMs,
    this.events = const [],
    this.annotations = const [],
    this.toleranceBand,
    this.showToleranceBands = true,
    this.showTimeAxis = false,
    this.onInfoTap,
    required this.onHoverTimeChanged,
    required this.onZoomRange,
    required this.onResetZoom,
    this.onEventTap,
  });

  @override
  State<TrackChartWidget> createState() => _TrackChartWidgetState();
}

class _TrackChartWidgetState extends State<TrackChartWidget> {
  static const double _leftPad = 62.0;
  static const double _rightPad = 14.0;
  static const double _topPad = 24.0;

  double? _dragStartX;
  double? _dragCurrentX;

  double get _bottomPad => widget.showTimeAxis ? 24.0 : 8.0;

  int _xToTimeMs(double localX, double width) {
    final plotW = math.max(1.0, width - _leftPad - _rightPad);
    final t = ((localX - _leftPad) / plotW).clamp(0.0, 1.0);
    return (widget.viewStartMs + t * (widget.viewEndMs - widget.viewStartMs))
        .round();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          return Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                final span = widget.viewEndMs - widget.viewStartMs;
                if (span <= 0) return;
                final zoomFactor = event.scrollDelta.dy > 0 ? 1.25 : 0.78;
                final newSpan = (span * zoomFactor).round().clamp(5000, 1 << 45);
                final plotW = math.max(1.0, w - _leftPad - _rightPad);
                final anchor = ((event.localPosition.dx - _leftPad) / plotW)
                    .clamp(0.0, 1.0);
                final anchorTime = widget.viewStartMs + (span * anchor).round();
                final newStart = anchorTime - (newSpan * anchor).round();
                final newEnd = newStart + newSpan;
                widget.onZoomRange(newStart, newEnd);
              }
            },
            child: MouseRegion(
              onHover: (ev) {
                if (ev.localPosition.dx >= _leftPad &&
                    ev.localPosition.dx <= w - _rightPad) {
                  widget.onHoverTimeChanged(_xToTimeMs(ev.localPosition.dx, w));
                } else {
                  widget.onHoverTimeChanged(null);
                }
              },
              onExit: (_) => widget.onHoverTimeChanged(null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: widget.onResetZoom,
                onTapUp: (details) {
                  if (widget.onEventTap == null || widget.events.isEmpty) return;
                  final clickTime = _xToTimeMs(details.localPosition.dx, w);
                  final span = math.max(1, widget.viewEndMs - widget.viewStartMs);
                  final toleranceMs = (span * 0.018).round();
                  for (final e in widget.events) {
                    if ((e.startMs - clickTime).abs() <= toleranceMs) {
                      widget.onEventTap!(e);
                      return;
                    }
                  }
                },
                onHorizontalDragStart: (d) {
                  setState(() {
                    _dragStartX = d.localPosition.dx.clamp(_leftPad, w - _rightPad);
                    _dragCurrentX = _dragStartX;
                  });
                },
                onHorizontalDragUpdate: (d) {
                  setState(() {
                    _dragCurrentX = d.localPosition.dx.clamp(_leftPad, w - _rightPad);
                  });
                  widget.onHoverTimeChanged(_xToTimeMs(_dragCurrentX!, w));
                },
                onHorizontalDragEnd: (_) {
                  final sx = _dragStartX;
                  final ex = _dragCurrentX;
                  setState(() {
                    _dragStartX = null;
                    _dragCurrentX = null;
                  });
                  if (sx != null && ex != null && (ex - sx).abs() > 10) {
                    final t1 = _xToTimeMs(math.min(sx, ex), w);
                    final t2 = _xToTimeMs(math.max(sx, ex), w);
                    if (t2 - t1 >= 2000) {
                      widget.onZoomRange(t1, t2);
                    }
                  }
                },
                child: Stack(
                  children: [
                    CustomPaint(
                      size: Size(w, h),
                      painter: _TrackChartPainter(
                        series: widget.series,
                        unit: widget.unit,
                        viewStartMs: widget.viewStartMs,
                        viewEndMs: widget.viewEndMs,
                        hoverTimeMs: widget.hoverTimeMs,
                        incidentTimeMs: widget.incidentTimeMs,
                        events: widget.events,
                        annotations: widget.annotations,
                        toleranceBand: widget.showToleranceBands
                            ? widget.toleranceBand
                            : null,
                        showTimeAxis: widget.showTimeAxis,
                        leftPad: _leftPad,
                        rightPad: _rightPad,
                        topPad: _topPad,
                        bottomPad: _bottomPad,
                        dragStartX: _dragStartX,
                        dragCurrentX: _dragCurrentX,
                        isDark: AppTheme.isDark,
                      ),
                    ),
                    // Top-left Track Header & Legend
                    Positioned(
                      left: _leftPad + 6,
                      top: 3,
                      right: _rightPad + 4,
                      child: Row(
                        children: [
                          Text(
                            widget.title,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          if (widget.onInfoTap != null) ...[
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: widget.onInfoTap,
                              child: Icon(
                                Icons.help_outline,
                                size: 13,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                          const SizedBox(width: 12),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final s in widget.series) ...[
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: s.color,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      s.label,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontFamily: 'monospace',
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TrackChartPainter extends CustomPainter {
  final List<ChartSeries> series;
  final String unit;
  final int viewStartMs;
  final int viewEndMs;
  final int? hoverTimeMs;
  final int? incidentTimeMs;
  final List<PqEvent> events;
  final List<TimelineAnnotation> annotations;
  final ToleranceBand? toleranceBand;
  final bool showTimeAxis;
  final double leftPad;
  final double rightPad;
  final double topPad;
  final double bottomPad;
  final double? dragStartX;
  final double? dragCurrentX;
  final bool isDark;

  static final DateFormat _hmsFmt = DateFormat('HH:mm:ss');
  static final DateFormat _hmFmt = DateFormat('HH:mm');

  _TrackChartPainter({
    required this.series,
    required this.unit,
    required this.viewStartMs,
    required this.viewEndMs,
    required this.hoverTimeMs,
    required this.incidentTimeMs,
    required this.events,
    required this.annotations,
    required this.toleranceBand,
    required this.showTimeAxis,
    required this.leftPad,
    required this.rightPad,
    required this.topPad,
    required this.bottomPad,
    required this.dragStartX,
    required this.dragCurrentX,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plotRect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(1, size.width - leftPad - rightPad),
      math.max(1, size.height - topPad - bottomPad),
    );

    // 1. Compute Y bounds across visible series
    double? yMin;
    double? yMax;
    for (final s in series) {
      for (final p in s.points) {
        for (final v in [p.avg, p.min, p.max]) {
          if (v != null && v.isFinite) {
            yMin = (yMin == null || v < yMin) ? v : yMin;
            yMax = (yMax == null || v > yMax) ? v : yMax;
          }
        }
      }
    }

    if (yMin == null || yMax == null) {
      _drawEmptyState(canvas, plotRect);
      return;
    }

    // Add comfortable padding to Y bounds
    final rawSpan = (yMax - yMin).abs();
    final pad = rawSpan < 0.01 ? math.max(1.0, yMax.abs() * 0.1) : rawSpan * 0.12;
    yMin = yMin - pad;
    yMax = yMax + pad;
    final ySpan = math.max(0.0001, yMax - yMin);
    final xSpan = math.max(1, viewEndMs - viewStartMs);

    double xOf(int tsMs) =>
        plotRect.left + ((tsMs - viewStartMs) / xSpan) * plotRect.width;
    double yOf(double val) =>
        plotRect.bottom - ((val - yMin!) / ySpan) * plotRect.height;

    canvas.save();
    canvas.clipRect(plotRect);

    // 2. Tolerance Band Shading (Normal / Warning / Critical zones)
    if (toleranceBand != null) {
      final tb = toleranceBand!;
      // Green normal zone
      final greenTop = yOf(tb.warnMax).clamp(plotRect.top, plotRect.bottom);
      final greenBot = yOf(tb.warnMin).clamp(plotRect.top, plotRect.bottom);
      if (greenBot > greenTop) {
        canvas.drawRect(
          Rect.fromLTRB(plotRect.left, greenTop, plotRect.right, greenBot),
          Paint()..color = AppTheme.success.withValues(alpha: isDark ? 0.08 : 0.07),
        );
      }
      // Dashed limit lines for Crit Min & Crit Max
      final critPaint = Paint()
        ..color = AppTheme.error.withValues(alpha: 0.45)
        ..strokeWidth = 1.0;
      for (final limit in [tb.critMin, tb.critMax]) {
        final ly = yOf(limit);
        if (ly >= plotRect.top && ly <= plotRect.bottom) {
          _drawDashedHLine(canvas, plotRect.left, plotRect.right, ly, critPaint);
        }
      }
    }

    // 3. Horizontal Gridlines
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.7)
      ..strokeWidth = 0.8;
    const gridSteps = 4;
    for (var i = 0; i <= gridSteps; i++) {
      final gy = plotRect.top + (plotRect.height * i / gridSteps);
      canvas.drawLine(Offset(plotRect.left, gy), Offset(plotRect.right, gy), gridPaint);
    }

    // 4. Draw Series (Envelope first, then Avg line)
    for (final s in series) {
      if (s.points.isEmpty) continue;

      if (s.showEnvelope) {
        final envPath = Path();
        bool started = false;
        final validPts = <ChartPoint>[];
        for (final pt in s.points) {
          if (pt.max != null && pt.min != null) {
            validPts.add(pt);
          }
        }
        if (validPts.length >= 2) {
          for (final pt in validPts) {
            final x = xOf(pt.timestampMs);
            final y = yOf(pt.max!);
            if (!started) {
              envPath.moveTo(x, y);
              started = true;
            } else {
              envPath.lineTo(x, y);
            }
          }
          for (var i = validPts.length - 1; i >= 0; i--) {
            final pt = validPts[i];
            envPath.lineTo(xOf(pt.timestampMs), yOf(pt.min!));
          }
          envPath.close();
          canvas.drawPath(
            envPath,
            Paint()
              ..color = s.color.withValues(alpha: isDark ? 0.18 : 0.15)
              ..style = PaintingStyle.fill,
          );
        }
      }

      // Solid average trace
      final linePath = Path();
      bool penDown = false;
      for (final pt in s.points) {
        if (pt.avg == null) {
          penDown = false;
          continue;
        }
        final x = xOf(pt.timestampMs);
        final y = yOf(pt.avg!);
        if (!penDown) {
          linePath.moveTo(x, y);
          penDown = true;
        } else {
          linePath.lineTo(x, y);
        }
      }
      canvas.drawPath(
        linePath,
        Paint()
          ..color = s.color
          ..strokeWidth = 1.6
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
    }

    // 5. PQ Event Pins
    for (final e in events) {
      if (e.isCanceled) continue;
      final ex = xOf(e.startMs);
      if (ex < plotRect.left || ex > plotRect.right) continue;
      final pinCol = e.isCritical ? AppTheme.error : AppTheme.warning;
      canvas.drawLine(
        Offset(ex, plotRect.top),
        Offset(ex, plotRect.bottom),
        Paint()
          ..color = pinCol.withValues(alpha: 0.4)
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(
        Offset(ex, plotRect.top + 5),
        4.0,
        Paint()..color = pinCol,
      );
    }

    // 6. User Timeline Annotations / Bookmarks
    for (final a in annotations) {
      final ax = xOf(a.timestampMs);
      if (ax < plotRect.left || ax > plotRect.right) continue;
      canvas.drawLine(
        Offset(ax, plotRect.top),
        Offset(ax, plotRect.bottom),
        Paint()
          ..color = AppTheme.powerActive.withValues(alpha: 0.7)
          ..strokeWidth = 1.4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(ax - 3, plotRect.top + 2, 6, 8),
          const Radius.circular(1.5),
        ),
        Paint()..color = AppTheme.powerActive,
      );
    }

    // 7. Incident Marker
    if (incidentTimeMs != null) {
      final ix = xOf(incidentTimeMs!);
      if (ix >= plotRect.left && ix <= plotRect.right) {
        canvas.drawLine(
          Offset(ix, plotRect.top),
          Offset(ix, plotRect.bottom),
          Paint()
            ..color = AppTheme.accent
            ..strokeWidth = 2.0,
        );
      }
    }

    // 7. Drag-to-Zoom Selection Box
    if (dragStartX != null && dragCurrentX != null) {
      final left = math.min(dragStartX!, dragCurrentX!);
      final right = math.max(dragStartX!, dragCurrentX!);
      canvas.drawRect(
        Rect.fromLTRB(left, plotRect.top, right, plotRect.bottom),
        Paint()..color = AppTheme.accent.withValues(alpha: 0.18),
      );
      canvas.drawRect(
        Rect.fromLTRB(left, plotRect.top, right, plotRect.bottom),
        Paint()
          ..color = AppTheme.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    // 8. Linked Crosshair
    if (hoverTimeMs != null) {
      final hx = xOf(hoverTimeMs!);
      if (hx >= plotRect.left && hx <= plotRect.right) {
        canvas.drawLine(
          Offset(hx, plotRect.top),
          Offset(hx, plotRect.bottom),
          Paint()
            ..color = AppTheme.textPrimary.withValues(alpha: 0.55)
            ..strokeWidth = 1.0,
        );
      }
    }

    canvas.restore();

    // 9. Y-Axis Labels
    for (var i = 0; i <= gridSteps; i++) {
      final val = yMax - (ySpan * i / gridSteps);
      final gy = plotRect.top + (plotRect.height * i / gridSteps);
      final label = _formatAxisVal(val);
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
      )..layout(maxWidth: leftPad - 8);
      tp.paint(canvas, Offset(leftPad - tp.width - 6, gy - tp.height / 2));
    }

    // 10. Optional Bottom Time Axis
    if (showTimeAxis) {
      final ticks = 6;
      final fmt = xSpan < 1800000 ? _hmsFmt : _hmFmt;
      for (var i = 0; i <= ticks; i++) {
        final ts = viewStartMs + ((xSpan * i) ~/ ticks);
        final tx = plotRect.left + (plotRect.width * i / ticks);
        final label = fmt.format(DateTime.fromMillisecondsSinceEpoch(ts));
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
        final dx = (tx - tp.width / 2).clamp(plotRect.left, plotRect.right - tp.width);
        tp.paint(canvas, Offset(dx, plotRect.bottom + 4));
      }
    }
  }

  void _drawEmptyState(Canvas canvas, Rect rect) {
    final tp = TextPainter(
      text: TextSpan(
        text: 'No data in selected range',
        style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(
        rect.center.dx - tp.width / 2,
        rect.center.dy - tp.height / 2,
      ),
    );
  }

  void _drawDashedHLine(
    Canvas canvas,
    double x1,
    double x2,
    double y,
    Paint paint,
  ) {
    const dash = 5.0;
    const gap = 4.0;
    double x = x1;
    while (x < x2) {
      canvas.drawLine(Offset(x, y), Offset(math.min(x + dash, x2), y), paint);
      x += dash + gap;
    }
  }

  String _formatAxisVal(double v) {
    if (v.abs() >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
    if (v.abs() >= 100) return v.toStringAsFixed(0);
    if (v.abs() >= 10) return v.toStringAsFixed(1);
    return v.toStringAsFixed(2);
  }

  @override
  bool shouldRepaint(covariant _TrackChartPainter old) {
    return old.series != series ||
        old.viewStartMs != viewStartMs ||
        old.viewEndMs != viewEndMs ||
        old.hoverTimeMs != hoverTimeMs ||
        old.incidentTimeMs != incidentTimeMs ||
        old.events != events ||
        old.annotations != annotations ||
        old.toleranceBand != toleranceBand ||
        old.dragStartX != dragStartX ||
        old.dragCurrentX != dragCurrentX ||
        old.isDark != isDark;
  }
}

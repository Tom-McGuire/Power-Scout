import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../domain/models/power_models.dart';

/// DAW-style overview minimap scrubber showing the full recording, event ticks,
/// and a draggable/resizable active zoom viewport window.
class MinimapScrubber extends StatefulWidget {
  final List<TrendBucket> overviewBuckets;
  final List<PqEvent> allEvents;
  final int fullStartMs;
  final int fullEndMs;
  final int viewStartMs;
  final int viewEndMs;
  final void Function(int newStartMs, int newEndMs) onRangeChanged;

  const MinimapScrubber({
    super.key,
    required this.overviewBuckets,
    required this.allEvents,
    required this.fullStartMs,
    required this.fullEndMs,
    required this.viewStartMs,
    required this.viewEndMs,
    required this.onRangeChanged,
  });

  @override
  State<MinimapScrubber> createState() => _MinimapScrubberState();
}

enum _DragMode { none, pan, leftHandle, rightHandle }

class _MinimapScrubberState extends State<MinimapScrubber> {
  _DragMode _mode = _DragMode.none;
  double _dragAnchorX = 0;
  int _origStartMs = 0;
  int _origEndMs = 0;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        border: Border(
          top: BorderSide(color: AppTheme.border),
          bottom: BorderSide(color: AppTheme.border),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = math.max(1.0, constraints.maxWidth);
          final fullSpan = math.max(1, widget.fullEndMs - widget.fullStartMs);
          final leftFrac =
              ((widget.viewStartMs - widget.fullStartMs) / fullSpan).clamp(0.0, 1.0);
          final rightFrac =
              ((widget.viewEndMs - widget.fullStartMs) / fullSpan).clamp(0.0, 1.0);
          final leftX = leftFrac * w;
          final rightX = rightFrac * w;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              final x = d.localPosition.dx;
              _dragAnchorX = x;
              _origStartMs = widget.viewStartMs;
              _origEndMs = widget.viewEndMs;
              if ((x - leftX).abs() <= 10) {
                _mode = _DragMode.leftHandle;
              } else if ((x - rightX).abs() <= 10) {
                _mode = _DragMode.rightHandle;
              } else if (x >= leftX && x <= rightX) {
                _mode = _DragMode.pan;
              } else {
                // Click outside viewport -> recenter viewport there
                final centerMs =
                    widget.fullStartMs + ((x / w) * fullSpan).round();
                final half = (widget.viewEndMs - widget.viewStartMs) ~/ 2;
                final ns = (centerMs - half)
                    .clamp(widget.fullStartMs, widget.fullEndMs - half * 2);
                widget.onRangeChanged(ns, ns + half * 2);
                _mode = _DragMode.pan;
                _origStartMs = ns;
                _origEndMs = ns + half * 2;
              }
            },
            onHorizontalDragUpdate: (d) {
              if (_mode == _DragMode.none) return;
              final deltaMs = (((d.localPosition.dx - _dragAnchorX) / w) * fullSpan)
                  .round();
              const minSpan = 5000;
              if (_mode == _DragMode.pan) {
                final span = _origEndMs - _origStartMs;
                final ns = (_origStartMs + deltaMs)
                    .clamp(widget.fullStartMs, widget.fullEndMs - span);
                widget.onRangeChanged(ns, ns + span);
              } else if (_mode == _DragMode.leftHandle) {
                final ns = (_origStartMs + deltaMs)
                    .clamp(widget.fullStartMs, _origEndMs - minSpan);
                widget.onRangeChanged(ns, _origEndMs);
              } else if (_mode == _DragMode.rightHandle) {
                final ne = (_origEndMs + deltaMs)
                    .clamp(_origStartMs + minSpan, widget.fullEndMs);
                widget.onRangeChanged(_origStartMs, ne);
              }
            },
            onHorizontalDragEnd: (_) => _mode = _DragMode.none,
            child: CustomPaint(
              size: Size(w, constraints.maxHeight),
              painter: _MinimapPainter(
                buckets: widget.overviewBuckets,
                events: widget.allEvents,
                fullStartMs: widget.fullStartMs,
                fullEndMs: widget.fullEndMs,
                leftX: leftX,
                rightX: rightX,
                isDark: AppTheme.isDark,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MinimapPainter extends CustomPainter {
  final List<TrendBucket> buckets;
  final List<PqEvent> events;
  final int fullStartMs;
  final int fullEndMs;
  final double leftX;
  final double rightX;
  final bool isDark;

  _MinimapPainter({
    required this.buckets,
    required this.events,
    required this.fullStartMs,
    required this.fullEndMs,
    required this.leftX,
    required this.rightX,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final span = math.max(1, fullEndMs - fullStartMs);

    // Background track
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, size.height),
        const Radius.circular(4),
      ),
      Paint()..color = AppTheme.surface,
    );

    // Mini overview voltage trace (pick first active voltage series)
    if (buckets.isNotEmpty) {
      double? vMin;
      double? vMax;
      final vals = <double?>[];
      for (final b in buckets) {
        final v = _pickVoltage(b);
        vals.add(v);
        if (v != null) {
          vMin = (vMin == null || v < vMin) ? v : vMin;
          vMax = (vMax == null || v > vMax) ? v : vMax;
        }
      }
      if (vMin != null && vMax != null) {
        final vSpan = math.max(1.0, vMax - vMin);
        final path = Path();
        bool started = false;
        for (var i = 0; i < buckets.length; i++) {
          final v = vals[i];
          if (v == null) continue;
          final x = ((buckets[i].timestampMs - fullStartMs) / span) * size.width;
          final y = size.height - 4 - ((v - vMin) / vSpan) * (size.height - 8);
          if (!started) {
            path.moveTo(x, y);
            started = true;
          } else {
            path.lineTo(x, y);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = AppTheme.textSecondary.withValues(alpha: 0.65)
            ..strokeWidth = 1.0
            ..style = PaintingStyle.stroke,
        );
      }
    }

    // Event ticks
    for (final e in events) {
      if (e.isCanceled) continue;
      final ex = ((e.startMs - fullStartMs) / span) * size.width;
      canvas.drawLine(
        Offset(ex, 2),
        Offset(ex, size.height - 2),
        Paint()
          ..color = (e.isCritical ? AppTheme.error : AppTheme.warning)
              .withValues(alpha: 0.7)
          ..strokeWidth = 1.5,
      );
    }

    // Dimmed regions outside viewport
    final dimPaint = Paint()
      ..color = (isDark ? Colors.black : Colors.grey).withValues(alpha: 0.35);
    if (leftX > 0) {
      canvas.drawRect(Rect.fromLTRB(0, 0, leftX, size.height), dimPaint);
    }
    if (rightX < size.width) {
      canvas.drawRect(
        Rect.fromLTRB(rightX, 0, size.width, size.height),
        dimPaint,
      );
    }

    // Active viewport box + handles
    final vpRect = Rect.fromLTRB(leftX, 0, math.max(leftX + 6, rightX), size.height);
    canvas.drawRect(
      vpRect,
      Paint()..color = AppTheme.accent.withValues(alpha: 0.14),
    );
    canvas.drawRect(
      vpRect,
      Paint()
        ..color = AppTheme.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Left/Right grabber bars
    final handlePaint = Paint()..color = AppTheme.accent;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(leftX, size.height / 2), width: 6, height: 18),
        const Radius.circular(2),
      ),
      handlePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(vpRect.right, size.height / 2), width: 6, height: 18),
        const Radius.circular(2),
      ),
      handlePaint,
    );
  }

  double? _pickVoltage(TrendBucket b) {
    if (b.vL2Avg != null && b.vL2Avg! > 15) return b.vL2Avg;
    if (b.vL1Avg != null && b.vL1Avg! > 15) return b.vL1Avg;
    if (b.vL3Avg != null && b.vL3Avg! > 15) return b.vL3Avg;
    return b.vL1Avg ?? b.vL2Avg ?? b.vL3Avg;
  }

  @override
  bool shouldRepaint(covariant _MinimapPainter old) {
    return old.buckets != buckets ||
        old.events != events ||
        old.leftX != leftX ||
        old.rightX != rightX ||
        old.isDark != isDark;
  }
}

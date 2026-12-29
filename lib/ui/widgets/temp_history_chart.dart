import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/print_history_entry.dart';

/// Compact pure-Dart 15-minute rolling temperature chart for Nozzle or Bed.
class TempHistoryChart extends StatelessWidget {
  final List<TempSample> samples;
  final bool isBed;
  final Color accent;

  const TempHistoryChart({
    super.key,
    required this.samples,
    required this.isBed,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (samples.length < 2) {
      return Container(
        height: 120,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          'Collecting 15-minute temperature history…',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
        ),
      );
    }

    return Container(
      height: 136,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 10, 10, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _TempChartPainter(
            samples: samples,
            isBed: isBed,
            accent: accent,
            gridColor: scheme.outlineVariant.withValues(alpha: 0.35),
            labelColor: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _TempChartPainter extends CustomPainter {
  final List<TempSample> samples;
  final bool isBed;
  final Color accent;
  final Color gridColor;
  final Color labelColor;

  _TempChartPainter({
    required this.samples,
    required this.isBed,
    required this.accent,
    required this.gridColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const bottomPad = 16.0;
    final chartW = (size.width - leftPad).clamp(1.0, double.infinity);
    final chartH = (size.height - bottomPad).clamp(1.0, double.infinity);

    var minT = double.infinity;
    var maxT = double.negativeInfinity;
    for (final s in samples) {
      final cur = isBed ? s.bedTemp : s.nozzleTemp;
      final tgt = isBed ? s.bedTarget : s.nozzleTarget;
      minT = math.min(minT, cur);
      maxT = math.max(maxT, math.max(cur, tgt));
    }
    minT = (minT - 5).clamp(0.0, 400.0);
    maxT = math.max(maxT + 10, minT + 20);
    final rangeT = maxT - minT;

    final now = samples.last.timestamp;
    const windowSec = 15 * 60.0;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;

    final textStyle = TextStyle(color: labelColor, fontSize: 10);

    for (var i = 0; i <= 2; i++) {
      final frac = i / 2.0;
      final y = chartH * (1 - frac);
      canvas.drawLine(Offset(leftPad, y), Offset(size.width, y), gridPaint);
      final val = (minT + rangeT * frac).round();
      final tp = TextPainter(
        text: TextSpan(text: '$val°', style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }

    // Time labels (-15m, now)
    for (final (label, x) in [('-15m', leftPad), ('now', size.width - 22)]) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x, chartH + 3));
    }

    Offset toPoint(DateTime ts, double temp) {
      final ageSec = now.difference(ts).inMilliseconds / 1000.0;
      final xFrac = (1.0 - (ageSec / windowSec)).clamp(0.0, 1.0);
      final yFrac = ((temp - minT) / rangeT).clamp(0.0, 1.0);
      return Offset(leftPad + xFrac * chartW, chartH * (1 - yFrac));
    }

    // Target dashed-style faint line
    final targetPath = Path();
    final actualPath = Path();
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      final ptA = toPoint(s.timestamp, isBed ? s.bedTemp : s.nozzleTemp);
      final ptT = toPoint(s.timestamp, isBed ? s.bedTarget : s.nozzleTarget);
      if (i == 0) {
        actualPath.moveTo(ptA.dx, ptA.dy);
        targetPath.moveTo(ptT.dx, ptT.dy);
      } else {
        actualPath.lineTo(ptA.dx, ptA.dy);
        targetPath.lineTo(ptT.dx, ptT.dy);
      }
    }

    canvas.drawPath(
      targetPath,
      Paint()
        ..color = accent.withValues(alpha: 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    canvas.drawPath(
      actualPath,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _TempChartPainter old) =>
      old.samples.length != samples.length ||
      old.isBed != isBed ||
      old.accent != accent ||
      (samples.isNotEmpty &&
          old.samples.isNotEmpty &&
          old.samples.last.timestamp != samples.last.timestamp);
}

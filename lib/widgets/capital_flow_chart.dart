import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../services/portfolio_analytics.dart';

/// Mobile-friendly Capital Flow timeline: spark + date / netFiatOut / realizedPnl.
/// No chart package deps.
class CapitalFlowChart extends StatelessWidget {
  const CapitalFlowChart({super.key, required this.points});

  final List<TimelinePoint> points;

  static const Color _gold = Color(0xFFF9D854);
  static const Color _blue = Color(0xFF6EC1E4);

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return Text(
        'No transaction timeline yet.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }

    final maxY = points.fold<double>(
      1.0,
      (m, p) => math.max(m, math.max(p.netFiatOut.abs(), p.realizedPnl.abs())),
    );

    // Show newest first for mobile scanning; spark keeps chronological order.
    final listed = points.reversed.take(12).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: const <Widget>[
            _LegendSwatch(color: _gold, label: 'Net Fiat Out'),
            _LegendSwatch(color: _blue, label: 'Realized P/L'),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 56,
          child: CustomPaint(
            painter: _SparkPainter(points: points, maxY: maxY),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 10),
        for (final pt in listed) ...[
          _TimelineRow(point: pt),
          const Divider(height: 12),
        ],
      ],
    );
  }
}

class _LegendSwatch extends StatelessWidget {
  const _LegendSwatch({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 5),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.point});
  final TimelinePoint point;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final events = point.events.take(2).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(point.date, style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            Text(
              '${point.txnCount} txn${point.txnCount == 1 ? '' : 's'}',
              style: style,
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: <Widget>[
            Text(
              'Fiat \$${point.netFiatOut.toStringAsFixed(0)}',
              style: style?.copyWith(
                color: CapitalFlowChart._gold,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Realized \$${point.realizedPnl.toStringAsFixed(0)}',
              style: style?.copyWith(
                color: CapitalFlowChart._blue,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        if (events.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            events,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style?.copyWith(color: style.color?.withValues(alpha: 0.65)),
          ),
        ],
      ],
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({required this.points, required this.maxY});

  final List<TimelinePoint> points;
  final double maxY;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final padY = 4.0;
    final h = size.height - padY * 2;
    final n = points.length;

    double xAt(int i) => n == 1 ? size.width / 2 : i * size.width / (n - 1);
    double yAt(double v) {
      final t = (v.abs() / maxY).clamp(0.0, 1.0);
      return padY + h - t * h;
    }

    final fiatPath = Path();
    final realizedPath = Path();
    for (var i = 0; i < n; i++) {
      final x = xAt(i);
      final yf = yAt(points[i].netFiatOut);
      final yr = yAt(points[i].realizedPnl);
      if (i == 0) {
        fiatPath.moveTo(x, yf);
        realizedPath.moveTo(x, yr);
      } else {
        fiatPath.lineTo(x, yf);
        realizedPath.lineTo(x, yr);
      }
    }

    final track = Paint()
      ..color = Colors.white10
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(0, size.height - padY), Offset(size.width, size.height - padY), track);

    final fiatPaint = Paint()
      ..color = CapitalFlowChart._gold
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final realizedPaint = Paint()
      ..color = CapitalFlowChart._blue
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(fiatPath, fiatPaint);
    canvas.drawPath(realizedPath, realizedPaint);
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) =>
      old.points != points || old.maxY != maxY;
}

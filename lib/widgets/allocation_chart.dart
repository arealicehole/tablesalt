import 'dart:math' as math;

import 'package:flutter/material.dart';

/// One segment of the allocation chart.
class AllocationSlice {
  const AllocationSlice(this.symbol, this.value);
  final String symbol;
  final double value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is AllocationSlice && other.symbol == symbol && other.value == value);

  @override
  int get hashCode => Object.hash(symbol, value);
}

/// Web-parity donut allocation chart with legend. Pure CustomPainter — no deps.
class AllocationChart extends StatelessWidget {
  const AllocationChart({super.key, required this.slices});

  /// Slices sized by live market value when available, else cost basis.
  final List<AllocationSlice> slices;

  /// Stable per-symbol color so an asset keeps its identity across repaints.
  static Color colorFor(String symbol) {
    int h = 0x811c9dc5;
    for (final u in symbol.codeUnits) {
      h ^= u;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return _palette[h % _palette.length];
  }

  static const List<Color> _palette = <Color>[
    Color(0xFFF2B83B), // gold
    Color(0xFF6EA0FF), // blue
    Color(0xFF34D9A5), // green
    Color(0xFFFF9F5A), // orange
    Color(0xFFC792EA), // purple
    Color(0xFFF76876), // red
    Color(0xFF4DD0B1),
    Color(0xFFF48FB1),
  ];

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<double>(0, (s, x) => s + x.value);
    if (total <= 0 || slices.isEmpty) return const SizedBox.shrink();

    final ordered = [...slices]..sort((a, b) => b.value.compareTo(a.value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: 168,
          child: CustomPaint(
            painter: _DonutPainter(slices: ordered, total: total),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '${ordered.length}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text('assets', style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: <Widget>[
            for (final slice in ordered)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: AllocationChart.colorFor(slice.symbol),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${slice.symbol} ${((slice.value / total) * 100).toStringAsFixed(1)}%',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.slices, required this.total});

  final List<AllocationSlice> slices;
  final double total;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    final stroke = radius * 0.34;
    final rect = Rect.fromCircle(center: center, radius: radius - stroke / 2);

    // Track ring.
    final track = Paint()
      ..color = Colors.white12
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, track);

    var start = -math.pi / 2;
    for (final slice in slices) {
      final sweep = (slice.value / total) * math.pi * 2;
      final paint = Paint()
        ..color = AllocationChart.colorFor(slice.symbol)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt;
      // Leave a tiny gap between slices for definition.
      final gap = slices.length > 1 ? 0.03 : 0.0;
      final usable = math.max(0.0, sweep - gap);
      canvas.drawArc(rect, start + gap / 2, usable, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.slices != slices || old.total != total;
}

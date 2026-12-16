import 'package:flutter/material.dart';

/// One segment of the allocation bar.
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

/// Mobile-first portfolio allocation chart: a horizontal stacked bar with a
/// legend underneath. Purely CustomPainter — no chart dependencies.
class AllocationChart extends StatelessWidget {
  const AllocationChart({super.key, required this.slices});

  /// Slices sized by live market value when available, else cost basis.
  final List<AllocationSlice> slices;

  /// Stable per-symbol color so an asset keeps its identity across repaints.
  static Color colorFor(String symbol) {
    // FNV-1a hash -> palette index. Deterministic and stable.
    int h = 0x811c9dc5;
    for (final u in symbol.codeUnits) {
      h ^= u;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return _palette[h % _palette.length];
  }

  static const List<Color> _palette = <Color>[
    Color(0xFFF9D854), // salt gold
    Color(0xFF6EC1E4),
    Color(0xFF9BDE6E),
    Color(0xFFFF9F5A),
    Color(0xFFC792EA),
    Color(0xFFFF6B6B),
    Color(0xFF4DD0B1),
    Color(0xFFF48FB1),
  ];

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<double>(0, (s, x) => s + x.value);
    if (total <= 0 || slices.isEmpty) return const SizedBox.shrink();

    // Sort biggest first for a stable, readable legend.
    final ordered = [...slices]..sort((a, b) => b.value.compareTo(a.value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 26,
            child: CustomPaint(
              painter: _StackedBarPainter(
                slices: ordered,
                total: total,
                palette: _palette,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: <Widget>[
            for (final slice in ordered)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      // Stable color keyed by symbol — matches the bar.
                      color: AllocationChart.colorFor(slice.symbol),
                      borderRadius: BorderRadius.circular(2),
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

class _StackedBarPainter extends CustomPainter {
  const _StackedBarPainter({
    required this.slices,
    required this.total,
    required this.palette,
  });

  final List<AllocationSlice> slices;
  final double total;
  final List<Color> palette;

  @override
  void paint(Canvas canvas, Size size) {
    // Background track (shows through tiny gaps between segments).
    final bg = Paint()..color = Colors.white12;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      bg,
    );

    double x = 0;
    for (var i = 0; i < slices.length; i++) {
      final frac = slices[i].value / total;
      final w = size.width * frac;
      // Stable color keyed by symbol, not rank — an asset keeps its identity.
      final paint = Paint()..color = AllocationChart.colorFor(slices[i].symbol);
      // Tiny gap between segments for definition (skip on the last one so the bar fills fully).
      canvas.drawRect(Rect.fromLTWH(x, 0, i == slices.length - 1 ? w : (w - 1.5).clamp(0.5, w), size.height), paint);
      x += w;
    }
  }

  @override
  bool shouldRepaint(covariant _StackedBarPainter old) => old.slices != slices;
}


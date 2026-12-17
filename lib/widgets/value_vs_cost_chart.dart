import 'package:flutter/material.dart';

import '../services/portfolio_analytics.dart';

/// Per-holding horizontal Value vs Cost bars (web Overview parity).
/// Material 3 dark with salt-gold accents — no chart package deps.
class ValueVsCostChart extends StatelessWidget {
  const ValueVsCostChart({super.key, required this.rows});

  final List<HoldingRow> rows;

  static const Color _gold = Color(0xFFF9D854);
  static const Color _cost = Color(0xFF6EC1E4);
  static const Color _pos = Color(0xFF9BDE6E);
  static const Color _neg = Color(0xFFFF6B6B);

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();

    final maxAmt = rows.fold<double>(
      1.0,
      (m, r) => [m, r.value.abs(), r.costBasis.abs()].reduce((a, b) => a > b ? a : b),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: const <Widget>[
            _LegendSwatch(color: _pos, label: 'Profit'),
            _LegendSwatch(color: _neg, label: 'Underwater'),
            _LegendSwatch(color: _cost, label: 'Cost Basis'),
          ],
        ),
        const SizedBox(height: 10),
        for (final row in rows) ...[
          _HoldingBars(row: row, maxAmt: maxAmt),
          const SizedBox(height: 10),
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

class _HoldingBars extends StatelessWidget {
  const _HoldingBars({required this.row, required this.maxAmt});
  final HoldingRow row;
  final double maxAmt;

  @override
  Widget build(BuildContext context) {
    final isPos = row.unrealizedPnl >= 0;
    final valueFrac = (row.value.abs() / maxAmt).clamp(0.0, 1.0);
    final costFrac = (row.costBasis.abs() / maxAmt).clamp(0.0, 1.0);
    final pnlColor = isPos ? ValueVsCostChart._pos : ValueVsCostChart._neg;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(row.symbol, style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            Text(
              '${isPos ? '+' : ''}\$${row.unrealizedPnl.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: pnlColor),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _BarLine(
          label: 'Value',
          fraction: valueFrac,
          color: isPos ? ValueVsCostChart._gold : ValueVsCostChart._neg,
          amount: row.value,
        ),
        const SizedBox(height: 3),
        _BarLine(
          label: 'Basis',
          fraction: costFrac,
          color: ValueVsCostChart._cost,
          amount: row.costBasis,
          muted: true,
        ),
      ],
    );
  }
}

class _BarLine extends StatelessWidget {
  const _BarLine({
    required this.label,
    required this.fraction,
    required this.color,
    required this.amount,
    this.muted = false,
  });

  final String label;
  final double fraction;
  final Color color;
  final double amount;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Row(
      children: <Widget>[
        SizedBox(
          width: 40,
          child: Text(label, style: style?.copyWith(color: muted ? style.color?.withValues(alpha: 0.6) : null)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 10,
              child: Stack(
                children: <Widget>[
                  Container(color: Colors.white12),
                  FractionallySizedBox(
                    widthFactor: fraction <= 0 ? 0.0 : fraction,
                    child: Container(color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 72,
          child: Text(
            '\$${amount.toStringAsFixed(0)}',
            textAlign: TextAlign.right,
            style: style?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              color: muted ? style.color?.withValues(alpha: 0.6) : null,
            ),
          ),
        ),
      ],
    );
  }
}

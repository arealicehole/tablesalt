import 'package:flutter/material.dart';

import '../services/portfolio_analytics.dart';
import '../services/price_service.dart';
import '../theme/app_theme.dart';
import 'allocation_chart.dart';
import 'ts_chrome.dart';

/// Web-parity slide-up asset detail (`openAssetSheet` / `renderAssetSheet`).
/// Pricing feed controls (asset type + CoinGecko id) live at the bottom.
Future<void> showAssetSheet({
  required BuildContext context,
  required String symbol,
  required HoldingRow row,
  required double portfolioValue,
  PriceQuote? quote,
  required String assetType,
  required TextEditingController cgIdController,
  required Future<void> Function(String mode) onQuickTrade,
  required Future<void> Function() onSavePricing,
  required Future<void> Function(String type) onAssetType,
  required Future<List<Map<String, Object?>>> Function() loadRecentTxs,
  VoidCallback? onRefreshQuote,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121824),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetContext) {
      return _AssetSheetBody(
        symbol: symbol,
        row: row,
        portfolioValue: portfolioValue,
        quote: quote,
        assetType: assetType,
        cgIdController: cgIdController,
        onQuickTrade: onQuickTrade,
        onSavePricing: onSavePricing,
        onAssetType: onAssetType,
        loadRecentTxs: loadRecentTxs,
        onRefreshQuote: onRefreshQuote,
      );
    },
  );
}

class _AssetSheetBody extends StatefulWidget {
  const _AssetSheetBody({
    required this.symbol,
    required this.row,
    required this.portfolioValue,
    required this.quote,
    required this.assetType,
    required this.cgIdController,
    required this.onQuickTrade,
    required this.onSavePricing,
    required this.onAssetType,
    required this.loadRecentTxs,
    this.onRefreshQuote,
  });

  final String symbol;
  final HoldingRow row;
  final double portfolioValue;
  final PriceQuote? quote;
  final String assetType;
  final TextEditingController cgIdController;
  final Future<void> Function(String mode) onQuickTrade;
  final Future<void> Function() onSavePricing;
  final Future<void> Function(String type) onAssetType;
  final Future<List<Map<String, Object?>>> Function() loadRecentTxs;
  final VoidCallback? onRefreshQuote;

  @override
  State<_AssetSheetBody> createState() => _AssetSheetBodyState();
}

class _AssetSheetBodyState extends State<_AssetSheetBody> {
  late String _assetType = widget.assetType;
  late final Future<List<Map<String, Object?>>> _txsFuture = widget.loadRecentTxs();
  bool _saving = false;

  String _fmtUsd(double v, {int digits = 2}) => '\$${v.toStringAsFixed(digits)}';

  String _fmtPrice(double v) {
    if (v >= 1000) return _fmtUsd(v);
    if (v >= 1) return '\$${v.toStringAsFixed(2)}';
    if (v >= 0.01) return '\$${v.toStringAsFixed(4)}';
    return '\$${v.toStringAsFixed(8)}';
  }

  String _fmtQty(double v) {
    if (v == 0) return '0';
    if (v.abs() >= 1000) return v.toStringAsFixed(2);
    if (v.abs() >= 1) return v.toStringAsFixed(v % 1 == 0 ? 0 : 4);
    return v.toStringAsFixed(8);
  }

  String _fmtSignedUsd(double v) {
    final sign = v >= 0 ? '+' : '';
    return '$sign${_fmtUsd(v)}';
  }

  String _fmtSignedPct(double v) {
    final sign = v >= 0 ? '+' : '';
    return '$sign${v.toStringAsFixed(1)}%';
  }

  String _flowFor(Map<String, Object?> t) {
    final type = '${t['txn_type']}';
    final fromAsset = t['from_asset'] == null ? null : '${t['from_asset']}';
    final toAsset = t['to_asset'] == null ? null : '${t['to_asset']}';
    final fromAmt = (t['from_amount'] as num?)?.toDouble() ?? 0.0;
    final toAmt = (t['to_amount'] as num?)?.toDouble() ?? 0.0;

    if (type == 'Buy') {
      return '${_fmtUsd(fromAmt)} → ${_fmtQty(toAmt)} $toAsset';
    }
    if (type == 'Sell') {
      return '${_fmtQty(fromAmt)} $fromAsset → ${_fmtUsd(toAmt)} USD';
    }
    if (type == 'Swap') {
      return '${_fmtQty(fromAmt)} $fromAsset → ${_fmtQty(toAmt)} $toAsset';
    }
    if (type == 'Spend') {
      return '-${_fmtQty(fromAmt)} $fromAsset spent';
    }
    return '+${_fmtQty(toAmt)} ${toAsset ?? fromAsset ?? ''} deposited';
  }

  String _providerFor(String type) => switch (type) {
        'stock' => 'Alpha Vantage',
        'metal' => 'Metals',
        _ => 'CoinGecko',
      };

  Future<void> _trade(String mode) async {
    Navigator.of(context).pop();
    await widget.onQuickTrade(mode);
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final quote = widget.quote;
    final color = AllocationChart.colorFor(row.symbol);
    final pnlColor = row.unrealizedPnl >= 0 ? kTsGreen : kTsRed;
    final unrealizedPct = row.costBasis > 1e-12 ? (row.unrealizedPnl / row.costBasis) * 100.0 : 0.0;
    final sharePct =
        widget.portfolioValue > 1e-12 ? (row.value / widget.portfolioValue) * 100.0 : 0.0;
    final maxBar = [1.0, row.value, row.costBasis].reduce((a, b) => a > b ? a : b);
    final valPct = ((row.value / maxBar) * 100).clamp(0.0, 100.0);
    final costPct = ((row.costBasis / maxBar) * 100).clamp(0.0, 100.0);
    final ch = quote?.change24hPct;
    final media = MediaQuery.of(context);
    final maxH = media.size.height * 0.88;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0x2EFFFFFF), // rgba(255,255,255,0.18)
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(18, 14, 18, 22 + media.viewInsets.bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.22),
                            shape: BoxShape.circle,
                            border: Border.all(color: color.withValues(alpha: 0.55)),
                          ),
                          child: Text(
                            row.symbol.isNotEmpty ? row.symbol[0].toUpperCase() : '?',
                            style: TextStyle(
                              color: color,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                row.symbol,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: kTsText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text.rich(
                                TextSpan(
                                  style: const TextStyle(fontSize: 13, color: kTsMuted),
                                  children: <InlineSpan>[
                                    TextSpan(text: _fmtPrice(row.price)),
                                    const TextSpan(text: ' · '),
                                    if (ch != null)
                                      TextSpan(
                                        text: '${_fmtSignedPct(ch)} (24h)',
                                        style: TextStyle(
                                          color: ch >= 0 ? kTsGreen : kTsRed,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      )
                                    else
                                      const TextSpan(text: 'manual quote'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onRefreshQuote != null &&
                            quote != null &&
                            quote.source != 'manual')
                          TextButton(
                            onPressed: widget.onRefreshQuote,
                            child: const Text('Refresh'),
                          ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, color: kTsMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TsKpiGrid(
                      cells: <TsKpi>[
                        TsKpi(
                          'Market Value',
                          _fmtUsd(row.value),
                          '${sharePct.toStringAsFixed(1)}% of portfolio',
                        ),
                        TsKpi(
                          'Unrealized P/L',
                          _fmtSignedUsd(row.unrealizedPnl),
                          _fmtSignedPct(unrealizedPct),
                          pnlColor,
                        ),
                        TsKpi(
                          'Quantity Held',
                          _fmtQty(row.qty),
                          'Avg cost ${_fmtPrice(row.avgCost)}',
                        ),
                        TsKpi(
                          'Carried Cost Basis',
                          _fmtUsd(row.costBasis),
                          _assetType == 'metal' ? 'Precious metal' : 'Average basis',
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _VvcBar(
                      label: 'Value',
                      fraction: valPct / 100,
                      amount: _fmtUsd(row.value),
                      color: row.unrealizedPnl >= 0 ? kTsGold : kTsRed,
                    ),
                    const SizedBox(height: 6),
                    _VvcBar(
                      label: 'Basis',
                      fraction: costPct / 100,
                      amount: _fmtUsd(row.costBasis),
                      color: kTsBlue,
                      muted: true,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: FilledButton(
                            onPressed: () => _trade('Buy'),
                            style: FilledButton.styleFrom(
                              backgroundColor: kTsGold,
                              foregroundColor: const Color(0xFF0B0D10),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: Text('Buy ${row.symbol}'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => _trade('Swap'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: kTsText,
                              side: const BorderSide(color: kTsBorder),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: const Text('Swap'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => _trade('Sell'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: kTsText,
                              side: const BorderSide(color: kTsBorder),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: const Text('Sell'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Divider(color: kTsBorder, height: 1),
                    const SizedBox(height: 12),
                    Text(
                      'Recent ${row.symbol} Activity',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.08,
                        color: kTsMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FutureBuilder<List<Map<String, Object?>>>(
                      future: _txsFuture,
                      builder: (context, snap) {
                        if (!snap.hasData) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                          );
                        }
                        final txs = snap.data!;
                        if (txs.isEmpty) {
                          return const Text(
                            'No transactions found.',
                            style: TextStyle(color: kTsMuted, fontSize: 13),
                          );
                        }
                        return Column(
                          children: <Widget>[
                            for (final t in txs) ...[
                              _TxRow(
                                type: '${t['txn_type']}',
                                timestamp: '${t['timestamp'] ?? ''}',
                                flow: _flowFor(t),
                              ),
                              const SizedBox(height: 8),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    const Divider(color: kTsBorder, height: 1),
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        initiallyExpanded: false,
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 4),
                        title: const Text(
                          'Pricing feed / CoinGecko id',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: kTsMuted,
                          ),
                        ),
                        children: <Widget>[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Asset type (pricing feed)',
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: kTsMuted),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: <String>['crypto', 'stock', 'metal'].map((t) {
                              final selected = _assetType == t;
                              return ChoiceChip(
                                label: Text(_providerFor(t)),
                                selected: selected,
                                selectedColor: kTsGoldSoft,
                                side: BorderSide(
                                  color: selected ? kTsGold.withValues(alpha: 0.55) : kTsBorder,
                                ),
                                labelStyle: TextStyle(
                                  color: selected ? kTsGold : kTsMuted,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                                onSelected: (_) async {
                                  setState(() => _assetType = t);
                                  await widget.onAssetType(t);
                                },
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: widget.cgIdController,
                            decoration: InputDecoration(
                              labelText: 'CoinGecko id for ${row.symbol}',
                              hintText: 'e.g. iagon, monero, bitcoin',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                            autocorrect: false,
                            enableSuggestions: false,
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonal(
                              onPressed: _saving
                                  ? null
                                  : () async {
                                      setState(() => _saving = true);
                                      try {
                                        await widget.onSavePricing();
                                      } finally {
                                        if (mounted) setState(() => _saving = false);
                                      }
                                    },
                              child: Text(_saving ? 'Saving…' : 'Save'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VvcBar extends StatelessWidget {
  const _VvcBar({
    required this.label,
    required this.fraction,
    required this.amount,
    required this.color,
    this.muted = false,
  });

  final String label;
  final double fraction;
  final String amount;
  final Color color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 42,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: kTsMuted),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: <Widget>[
                  Container(color: kTsSurface2),
                  FractionallySizedBox(
                    widthFactor: fraction.clamp(0.0, 1.0),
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
            amount,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: muted ? kTsMuted : kTsText,
            ),
          ),
        ),
      ],
    );
  }
}

class _TxRow extends StatelessWidget {
  const _TxRow({
    required this.type,
    required this.timestamp,
    required this.flow,
  });

  final String type;
  final String timestamp;
  final String flow;

  @override
  Widget build(BuildContext context) {
    final label = type.startsWith('Deposit') ? 'Deposit' : type;
    final dateStr = timestamp.length >= 16 ? timestamp.substring(0, 16) : timestamp;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x06FFFFFF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kTsBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: kTsGold,
                  ),
                ),
                const Spacer(),
                Text(
                  dateStr,
                  style: const TextStyle(fontSize: 11, color: kTsMuted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              flow,
              style: const TextStyle(fontSize: 13, color: kTsText, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

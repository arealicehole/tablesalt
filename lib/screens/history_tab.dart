import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import 'add_transaction_screen.dart';

/// Activity tab: full transaction ledger with type filters — the native clone
/// of the web app's history view. This is the single source of truth from
/// which holdings (qty + avg cost) are derived elsewhere.
class HistoryTab extends ConsumerStatefulWidget {
  const HistoryTab({super.key});

  @override
  ConsumerState<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends ConsumerState<HistoryTab> {
  String? _filter; // null = show all; otherwise a txn_type.

  static const List<String> _types = <String>[
    'Buy',
    'Sell',
    'Swap',
    'Spend',
    'Deposit / Airdrop / Receive',
  ];

  IconData _iconFor(String type) {
    switch (type) {
      case 'Buy':
        return Icons.add_circle_outline;
      case 'Sell':
        return Icons.remove_circle_outline;
      case 'Swap':
        return Icons.swap_horiz;
      case 'Spend':
        return Icons.shopping_cart_outlined;
      default:
        return Icons.card_giftcard;
    }
  }

  Color _colorFor(String type) {
    switch (type) {
      case 'Buy':
        return Colors.greenAccent;
      case 'Sell':
        return Colors.redAccent;
      case 'Swap':
        return Colors.amberAccent;
      default:
        return Colors.blueGrey;
    }
  }

  String _formatTs(String raw) {
    final dt = DateTime.tryParse(raw.replaceFirst(' ', 'T'));
    if (dt == null) return raw;
    final l = dt.toLocal();
    return '${l.month}/${l.day} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseServiceProvider);
    ref.watch(assetListReloadProvider);

    return Column(
      children: <Widget>[
        // Filter chips mirroring the web app's activity filters.
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: const Text('All'),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
              ),
              ..._types.map((t) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(t == 'Deposit / Airdrop / Receive' ? 'Deposit' : t),
                      selected: _filter == t,
                      onSelected: (_) => setState(() => _filter = t),
                    ),
                  )),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: db.getTransactions(txnType: _filter), // Fix #1: filter by type, NOT symbol!
            builder: (context, snapshot) {
              if (!snapshot.hasData && !snapshot.hasError) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Database error: ${snapshot.error}'));
              }
              final txns = snapshot.data!;
              if (txns.isEmpty) {
                return ListView(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          _filter == null ? 'No transactions yet.' : 'No $_filter transactions.',
                        ),
                      ),
                    ),
                  ],
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: txns.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final t = txns[i];
                  final type = '${t['txn_type']}';
                  final fromAsset = t['from_asset'] == null ? null : '${t['from_asset']}';
                  final toAsset = t['to_asset'] == null ? null : '${t['to_asset']}';
                  final fromAmt = (t['from_amount'] as num?)?.toDouble() ?? 0.0;
                  final toAmt = (t['to_amount'] as num?)?.toDouble() ?? 0.0;
                  final fee = (t['fee_usd'] as num?)?.toDouble() ?? 0.0;

                  // Human-readable one-liner, web-app style.
                  String summary;
                  if (type == 'Buy') {
                    summary = '\$$fromAmt → ${toAmt.toStringAsFixed(6)} $toAsset';
                  } else if (type == 'Sell') {
                    summary = '$fromAmt $fromAsset → \$$toAmt USD';
                  } else if (type == 'Swap') {
                    summary = '${fromAmt.toStringAsFixed(6)} $fromAsset ⇄ ${toAmt.toStringAsFixed(6)} $toAsset';
                  } else if (type == 'Spend') {
                    summary = '-${fromAmt.toStringAsFixed(6)} $fromAsset spent';
                  } else {
                    summary = '+${toAmt.toStringAsFixed(6)} $toAsset deposited';
                  }

                  return Card(
                    child: ListTile(
                      leading: Icon(_iconFor(type), color: _colorFor(type)),
                      title: Text(summary, style: Theme.of(context).textTheme.bodyMedium),
                      subtitle: Text(
                        '${_formatTs('${t['timestamp']}')}'
                        '${fee > 0 ? ' · fee \$$fee' : ''}'
                        '${(t['notes'] == null || '${t['notes']}'.isEmpty) ? '' : ' · ${t['notes']}'}',
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

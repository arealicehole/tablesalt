import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/ledger_filter.dart';

/// Activity tab: ledger with type chips + search + asset filter (web parity).
class HistoryTab extends ConsumerStatefulWidget {
  const HistoryTab({super.key});

  @override
  ConsumerState<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends ConsumerState<HistoryTab> {
  String? _filter; // null = All
  String? _asset; // null = All Assets
  String _query = '';
  final TextEditingController _searchController = TextEditingController();

  static const List<String> _types = <String>[
    'Buy',
    'Sell',
    'Swap',
    'Spend',
    'Deposit / Airdrop / Receive',
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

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
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search type, asset, notes…',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        FutureBuilder<List<String>>(
          future: db.getAssetSymbols(),
          builder: (context, snap) {
            final symbols = snap.data ?? const <String>[];
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: InputDecorator(
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Asset',
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    value: _asset,
                    isExpanded: true,
                    hint: const Text('All Assets'),
                    items: <DropdownMenuItem<String?>>[
                      const DropdownMenuItem<String?>(value: null, child: Text('All Assets')),
                      ...symbols.map(
                        (s) => DropdownMenuItem<String?>(value: s, child: Text(s)),
                      ),
                    ],
                    onChanged: (v) => setState(() => _asset = v),
                  ),
                ),
              ),
            );
          },
        ),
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
              ..._types.map(
                (t) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(t == 'Deposit / Airdrop / Receive' ? 'Deposit' : t),
                    selected: _filter == t,
                    onSelected: (_) => setState(() => _filter = t),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            // Load full ledger; filter client-side like the web app so search
            // and asset compose with type chips without extra SQL paths.
            future: db.getTransactions(),
            builder: (context, snapshot) {
              if (!snapshot.hasData && !snapshot.hasError) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Database error: ${snapshot.error}'));
              }

              final all = snapshot.data!;
              final txns = LedgerFilter.apply(
                all,
                type: _filter,
                asset: _asset,
                query: _query,
              );

              return Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${txns.length} match${txns.length == 1 ? '' : 'es'}'
                        '${all.isEmpty ? '' : ' · ${all.length} total'}',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                  ),
                  Expanded(
                    child: txns.isEmpty
                        ? ListView(
                            children: <Widget>[
                              Padding(
                                padding: const EdgeInsets.all(32),
                                child: Center(
                                  child: Text(
                                    all.isEmpty
                                        ? 'No transactions yet.'
                                        : 'No matching transactions.',
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: txns.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              final t = txns[i];
                              final type = '${t['txn_type']}';
                              final fromAsset =
                                  t['from_asset'] == null ? null : '${t['from_asset']}';
                              final toAsset =
                                  t['to_asset'] == null ? null : '${t['to_asset']}';
                              final fromAmt = (t['from_amount'] as num?)?.toDouble() ?? 0.0;
                              final toAmt = (t['to_amount'] as num?)?.toDouble() ?? 0.0;
                              final fee = (t['fee_usd'] as num?)?.toDouble() ?? 0.0;

                              String summary;
                              if (type == 'Buy') {
                                summary = '\$$fromAmt → ${toAmt.toStringAsFixed(6)} $toAsset';
                              } else if (type == 'Sell') {
                                summary = '$fromAmt $fromAsset → \$$toAmt USD';
                              } else if (type == 'Swap') {
                                summary =
                                    '${fromAmt.toStringAsFixed(6)} $fromAsset ⇄ ${toAmt.toStringAsFixed(6)} $toAsset';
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
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

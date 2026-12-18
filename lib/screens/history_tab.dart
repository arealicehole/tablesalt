import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/backup_service.dart';
import '../services/ledger_filter.dart';
import '../theme/app_theme.dart';
import '../widgets/ts_chrome.dart';

/// Activity / Ledger tab with web chrome (card, filters, export).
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
  bool _exporting = false;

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

  Future<void> _exportCsv() async {
    setState(() => _exporting = true);
    try {
      final db = ref.read(databaseServiceProvider);
      await BackupService(db).exportCsv();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Color _badgeColor(String type) {
    switch (type) {
      case 'Buy':
        return kTsGreen;
      case 'Sell':
        return kTsRed;
      case 'Swap':
        return kTsBlue;
      case 'Spend':
        return const Color(0xFFCBD5E1);
      default:
        return kTsGold;
    }
  }

  Color _badgeBg(String type) {
    switch (type) {
      case 'Buy':
        return const Color(0x2934D9A5);
      case 'Sell':
        return const Color(0x29F76876);
      case 'Swap':
        return const Color(0x2E6EA0FF);
      case 'Spend':
        return const Color(0x2994A3B8);
      default:
        return kTsGoldSoft;
    }
  }

  String _badgeLabel(String type) {
    if (type.startsWith('Deposit')) return 'DEPOSIT';
    return type.toUpperCase();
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: <Widget>[
        FutureBuilder<List<Map<String, Object?>>>(
          future: db.getTransactions(),
          builder: (context, snapshot) {
            if (!snapshot.hasData && !snapshot.hasError) {
              return const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              );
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

            return TsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  TsCardHeader(
                    title: 'Ledger',
                    count: txns.length,
                    trailing: TsGhostBtn(
                      label: _exporting ? 'Exporting…' : 'Export CSV',
                      enabled: !_exporting,
                      onTap: _exportCsv,
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TsFieldInput(
                          controller: _searchController,
                          dense: true,
                          hint: 'Search notes, ticker, amount…',
                          prefix: const Icon(Icons.search, size: 18, color: kTsMuted),
                          suffix: _query.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear, size: 16, color: kTsMuted),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FutureBuilder<List<String>>(
                        future: db.getAssetSymbols(),
                        builder: (context, snap) {
                          final symbols = snap.data ?? const <String>[];
                          return Container(
                            constraints: const BoxConstraints(minWidth: 110),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: kTsBg,
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: const Color(0x24FFFFFF)),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String?>(
                                value: _asset,
                                isDense: true,
                                hint: const Text('All Assets', style: TextStyle(fontSize: 13, color: kTsMuted)),
                                dropdownColor: kTsSurface2,
                                style: const TextStyle(fontSize: 13, color: kTsText),
                                items: <DropdownMenuItem<String?>>[
                                  const DropdownMenuItem<String?>(value: null, child: Text('All Assets')),
                                  ...symbols.map(
                                    (s) => DropdownMenuItem<String?>(value: s, child: Text(s)),
                                  ),
                                ],
                                onChanged: (v) => setState(() => _asset = v),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TsChipRow(
                    items: <(String?, String)>[
                      (null, 'All'),
                      ..._types.map(
                        (t) => (t, t == 'Deposit / Airdrop / Receive' ? 'Deposit' : t),
                      ),
                    ],
                    selected: _filter,
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                  if (txns.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        all.isEmpty ? 'No transactions yet.' : 'No matching transactions.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: kTsMuted, fontSize: 13.5),
                      ),
                    )
                  else
                    ...txns.map((t) {
                      final type = '${t['txn_type']}';
                      final fromAsset =
                          t['from_asset'] == null ? null : '${t['from_asset']}';
                      final toAsset =
                          t['to_asset'] == null ? null : '${t['to_asset']}';
                      final fromAmt = (t['from_amount'] as num?)?.toDouble() ?? 0.0;
                      final toAmt = (t['to_amount'] as num?)?.toDouble() ?? 0.0;
                      final fee = (t['fee_usd'] as num?)?.toDouble() ?? 0.0;
                      final notes = t['notes'] == null ? '' : '${t['notes']}';

                      String summary;
                      if (type == 'Buy') {
                        summary = '\$${fromAmt.toStringAsFixed(2)} → ${toAmt.toStringAsFixed(6)} $toAsset';
                      } else if (type == 'Sell') {
                        summary = '$fromAmt $fromAsset → \$${toAmt.toStringAsFixed(2)} USD';
                      } else if (type == 'Swap') {
                        summary =
                            '${fromAmt.toStringAsFixed(6)} $fromAsset ⇄ ${toAmt.toStringAsFixed(6)} $toAsset';
                      } else if (type == 'Spend') {
                        summary = '-${fromAmt.toStringAsFixed(6)} $fromAsset spent';
                      } else {
                        summary = '+${toAmt.toStringAsFixed(6)} $toAsset deposited';
                      }

                      return Container(
                        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: kTsBorder)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: _badgeBg(type),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    _badgeLabel(type),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.04 * 11,
                                      color: _badgeColor(type),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  _formatTs('${t['timestamp']}'),
                                  style: const TextStyle(fontSize: 11.5, color: kTsMuted),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              summary,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: kTsText,
                              ),
                            ),
                            if (fee > 0 || notes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  [
                                    if (fee > 0) 'fee \$$fee',
                                    if (notes.isNotEmpty) notes,
                                  ].join(' · '),
                                  style: const TextStyle(fontSize: 12, color: kTsMuted),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/price_service.dart';

/// Market & Manual Prices tab — web Market tab parity for APK.
class PricesScreen extends ConsumerStatefulWidget {
  const PricesScreen({super.key});

  @override
  ConsumerState<PricesScreen> createState() => _PricesScreenState();
}

class _PricesScreenState extends ConsumerState<PricesScreen> {
  final Map<String, TextEditingController> _controllers = <String, TextEditingController>{};
  final Map<String, double> _baseline = <String, double>{};
  bool _dirty = false;
  bool _saving = false;
  List<Map<String, Object?>> _rows = const <Map<String, Object?>>[];
  bool _loading = true;
  int _seenReload = -1;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrl(String sym, double value) {
    return _controllers.putIfAbsent(sym, () {
      final c = TextEditingController(text: value == 0 ? '' : '$value');
      c.addListener(_onEdit);
      return c;
    });
  }

  void _onEdit() {
    var dirty = false;
    for (final e in _controllers.entries) {
      final parsed = double.tryParse(e.value.text.trim());
      final base = _baseline[e.key] ?? 0.0;
      if (parsed == null) {
        if (e.value.text.trim().isNotEmpty) dirty = true;
      } else if ((parsed - base).abs() > 1e-12) {
        dirty = true;
      }
    }
    if (dirty != _dirty) setState(() => _dirty = dirty);
  }

  bool _hasLiveFeed(String sym) {
    final t = sym.toLowerCase();
    return kTickerToCoinId.containsKey(t) ||
        t == 'gold' ||
        t == 'silver' ||
        t == 'xau' ||
        t == 'xag';
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final db = ref.read(databaseServiceProvider);
    final rows = await db.getPriceRows();
    if (!mounted) return;
    for (final r in rows) {
      final sym = '${r['symbol']}';
      final px = (r['current_price_usd'] as num?)?.toDouble() ?? 0.0;
      _baseline[sym] = px;
      final c = _ctrl(sym, px);
      final text = px == 0 ? '' : '$px';
      if (c.text != text) c.text = text;
    }
    setState(() {
      _rows = rows;
      _loading = false;
      _dirty = false;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final map = <String, double>{};
      for (final e in _controllers.entries) {
        final parsed = double.tryParse(e.value.text.trim());
        if (parsed == null) continue;
        map[e.key] = parsed;
      }
      await ref.read(databaseServiceProvider).persistPrices(map);
      ref.read(assetListReloadProvider.notifier).state++;
      await _reload();
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Prices saved')));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Could not save prices: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reload = ref.watch(assetListReloadProvider);
    if (reload != _seenReload) {
      _seenReload = reload;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }

    if (_loading && _rows.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Market & Manual Prices',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    FilledButton(
                      onPressed: _dirty && !_saving ? _save : null,
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Save'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Live feeds refresh on Portfolio pull-to-refresh. '
                  'Override below for metals / illiquid tokens — Save writes to local SQLite.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                if (_rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: Text('No holdings yet — add a trade first.')),
                  )
                else
                  ..._rows.map((r) {
                    final sym = '${r['symbol']}';
                    final live = _hasLiveFeed(sym);
                    final rawUpd = r['updated_at'];
                    final upd = rawUpd == null
                        ? 'never'
                        : '${rawUpd}'.replaceFirst('T', ' ').padRight(16).substring(0, 16).trim();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Text(sym, style: Theme.of(context).textTheme.titleSmall),
                                    const SizedBox(width: 8),
                                    Chip(
                                      label: Text(live ? 'live' : 'manual', style: const TextStyle(fontSize: 11)),
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ],
                                ),
                                Text('updated $upd', style: Theme.of(context).textTheme.labelSmall),
                              ],
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              controller: _ctrl(sym, (r['current_price_usd'] as num?)?.toDouble() ?? 0),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                isDense: true,
                                prefixText: '\$ ',
                                border: OutlineInputBorder(),
                                hintText: '0.00',
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _loading ? null : _reload,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Reload'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            title: const Text('How Cost Basis Works'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: <Widget>[
              Text(
                'Average cost basis with swap transfer. Cost enters only on fiat buys '
                '(or acquisition with known USD cost). When you swap Asset A → Asset B, '
                'the proportional cost basis follows into Asset B automatically — no realized P/L on swaps.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              const Text('• Buy: Spend \$500 → 400 ADA (\$1.25/ADA basis).'),
              const Text('• Swap: 200 ADA → 150 IAG transfers \$250 basis + fee to IAG.'),
              const Text('• Sell: Converts back to USD and books realized P/L against average cost.'),
              const Text('• Spend: Removes cost basis proportionally without booking realized P/L.'),
              const SizedBox(height: 12),
              Text(
                'Local-first SQLite ledger. History is strictly append-only.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

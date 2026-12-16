import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/price_service.dart';
import '../widgets/allocation_chart.dart';
import 'add_transaction_screen.dart';

/// Portfolio tab: holdings, live prices, allocation chart, expandable
/// CoinGecko-id verification per ticker.
class PortfolioTab extends ConsumerStatefulWidget {
  const PortfolioTab({super.key});

  @override
  ConsumerState<PortfolioTab> createState() => _PortfolioTabState();
}

class _PortfolioTabState extends ConsumerState<PortfolioTab> {
  Map<String, PriceQuote> _quotes = <String, PriceQuote>{};
  bool _loadingPrices = false;
  final Map<String, TextEditingController> _overrideControllers = <String, TextEditingController>{};

  TextEditingController _controllerFor(String sym, String initial) {
    final key = sym.toLowerCase();
    return _overrideControllers.putIfAbsent(
      key,
      () => TextEditingController(text: initial),
    );
  }

  @override
  void dispose() {
    for (final c in _overrideControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _refreshPrices() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loadingPrices = true);
    try {
      final db = ref.read(databaseServiceProvider);
      final settings = ref.read(settingsServiceProvider);
      final symbols = await db.getAssetSymbols();
      if (symbols.isEmpty) {
        messenger.showSnackBar(const SnackBar(content: Text('No assets to price yet.')));
        return;
      }

      final types = await db.getAssetTypes();
      final overrides = await settings.getCoinGeckoIdOverrides();
      final avKey = await settings.getAlphaVantageApiKey();
      final cgKey = await settings.getCoinGeckoApiKey();

      final stocks = <String>[];
      final metals = <String>[];
      final cryptos = <String>[];
      for (final s in symbols) {
        final t = (types[s.toUpperCase()] ?? 'crypto').toLowerCase();
        if (t == 'stock') {
          stocks.add(s);
        } else if (t == 'metal') {
          metals.add(s);
        } else {
          // crypto / unknown / fiat-skipped — never send crypto to Alpha Vantage
          // (IAG airline stock != Iagon crypto).
          cryptos.add(s);
        }
      }

      final quotes = <String, PriceQuote>{};

      if (stocks.isNotEmpty && avKey != null && avKey.trim().isNotEmpty) {
        try {
          quotes.addAll(await AlphaVantageStockService(apiKey: avKey).fetchQuotes(stocks));
        } catch (_) {}
      }

      if (cryptos.isNotEmpty) {
        try {
          quotes.addAll(await CoinGeckoPriceService(
            apiKey: cgKey,
            idOverrides: overrides,
          ).fetchQuotes(cryptos));
        } catch (_) {}
      }

      if (metals.isNotEmpty) {
        try {
          quotes.addAll(await MetalsPriceService().fetchQuotes(metals));
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() => _quotes = quotes);

      final priced = symbols.where((s) => quotes.containsKey(s.toLowerCase())).length;
      final missing = symbols.where((s) => !quotes.containsKey(s.toLowerCase())).toList();
      final msg = missing.isEmpty
          ? 'Priced $priced/${symbols.length} holdings.'
          : 'Priced $priced/${symbols.length}. Missing: ${missing.join(", ")}. Expand a row to set CoinGecko id.';
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    } on PriceFetchException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _loadingPrices = false);
    }
  }

  Future<void> _saveOverride(String sym) async {
    final messenger = ScaffoldMessenger.of(context);
    final settings = ref.read(settingsServiceProvider);
    final ctrl = _controllerFor(sym, '');
    final id = ctrl.text.trim();
    await settings.setCoinGeckoIdOverride(sym, id);
    messenger.showSnackBar(SnackBar(
      content: Text(id.isEmpty
          ? 'Cleared CoinGecko id override for $sym'
          : 'Saved $sym → $id. Refreshing…'),
    ));
    await _refreshPrices();
  }

  /// TSALT-2 in-app asset-type editor: classify a holding so price routing
  /// sends it to the correct provider (crypto=CoinGecko, stock=Alpha Vantage,
  /// metal=gold-api). Persists to the assets registry via setAssetType.
  Future<void> _saveAssetType(String sym, String type) async {
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(databaseServiceProvider).setAssetType(sym, type);
    // Force a rebuild so the chip reflects the persisted type.
    ref.read(assetListReloadProvider.notifier).state++;
    messenger.showSnackBar(SnackBar(
      content: Text('$sym is now $type — prices will use the ${_providerFor(type)} feed. Refreshing…'),
    ));
    await _refreshPrices();
  }

  static String _providerFor(String type) => switch (type) {
        'stock' => 'Alpha Vantage',
        'metal' => 'gold-api',
        _ => 'CoinGecko',
      };

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseServiceProvider);
    ref.watch(assetListReloadProvider);

    return RefreshIndicator(
      onRefresh: _refreshPrices,
      child: FutureBuilder<({Map<String, Map<String, double>> holdings, Map<String, String> types})>(
        future: () async {
          final results = await Future.wait<Object?>(<Future<Object?>>[
            db.computeHoldings(),
            db.getAssetTypes(),
          ]);
          return (
            holdings: results[0]! as Map<String, Map<String, double>>,
            types: results[1]! as Map<String, String>,
          );
        }(),
        builder: (context, snapshot) {
          if (!snapshot.hasData && !snapshot.hasError) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return ListView(children: <Widget>[
              Center(child: Text('Database error: ${snapshot.error}')),
            ]);
          }

          final snap = snapshot.data!;
          final holdings = snap.holdings;
          final types = snap.types;
          final symbols = holdings.keys.toList();

          double totalValue = 0.0;
          for (final sym in symbols) {
            final q = _quotes[sym.toLowerCase()];
            if (q != null && holdings[sym] != null) {
              totalValue += q.price * holdings[sym]!['qty']!;
            }
          }

          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('Portfolio value', style: Theme.of(context).textTheme.labelMedium),
                      const SizedBox(height: 6),
                      Text('\$${totalValue.toStringAsFixed(2)}',
                          style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 4),
                      Text(
                        _loadingPrices
                            ? 'Fetching live prices…'
                            : '${symbols.length} asset(s) held. Pull down to refresh prices.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  _quickTradeButton(context, 'Buy', 'Buy', Icons.add_circle_outline, Colors.greenAccent),
                  _quickTradeButton(context, 'Sell', 'Sell', Icons.remove_circle_outline, Colors.redAccent),
                  _quickTradeButton(context, 'Swap', 'Swap', Icons.swap_horiz, Colors.amberAccent),
                  _quickTradeButton(context, 'Deposit', 'Deposit / Airdrop / Receive',
                      Icons.card_giftcard_outlined, Colors.blueGrey),
                ],
              ),
              const SizedBox(height: 12),
              if (symbols.isNotEmpty) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text('Allocation', style: Theme.of(context).textTheme.titleSmall),
                            if (_quotes.isNotEmpty && _quotes.length < symbols.length)
                              Tooltip(
                                message:
                                    'Priced assets use live market value; unpriced ones fall back to cost basis.',
                                child: Icon(Icons.info_outline,
                                    size: 16, color: Theme.of(context).colorScheme.outline),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        AllocationChart(
                          slices: symbols.map((sym) {
                            final held = holdings[sym]!;
                            final q = _quotes[sym.toLowerCase()];
                            final value = q != null
                                ? q.price * held['qty']!
                                : (held['cost_basis'] ?? 0.0);
                            return AllocationSlice(sym, value <= 0 ? 0.01 : value);
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: <Widget>[
                  Expanded(child: Text('Holdings', style: Theme.of(context).textTheme.titleMedium)),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const AddTransactionScreen()),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Record transaction'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (symbols.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    'No holdings yet. Record your first buy to start.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              else
                ...symbols.map(
                  (sym) => _holdingCard(context, sym, holdings[sym]!, types[sym.toUpperCase()] ?? 'crypto'),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _holdingCard(BuildContext context, String sym, Map<String, double> held, String assetType) {
    final key = sym.toLowerCase();
    final q = _quotes[key];
    final qty = held['qty'] ?? 0.0;
    final basis = held['cost_basis'] ?? 0.0;
    final avg = qty > 1e-12 ? basis / qty : 0.0;
    final resolvedHint = q?.resolvedId ?? resolveCoinId(sym);

    final ctrl = _controllerFor(sym, resolvedHint);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        title: Text(sym, style: Theme.of(context).textTheme.titleSmall),
        subtitle: Text(
          q != null
              ? 'Qty: ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 8)} · Value: \$${(q.price * qty).toStringAsFixed(2)}'
              : 'Qty: ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 8)} · Value: \$—',
        ),
        trailing: q != null
            ? Text('\$${q.price.toStringAsFixed(4)}')
            : const Icon(Icons.circle_outlined),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: <Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              q != null
                  ? 'Source: ${q.source} · ID: ${q.resolvedId}\nCost basis: \$${basis.toStringAsFixed(2)} · Avg: \$${avg.toStringAsFixed(8)}'
                  : 'No live price. Set the CoinGecko coin id below (e.g. iagon for IAG).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            decoration: InputDecoration(
              labelText: 'CoinGecko id for $sym',
              hintText: 'e.g. iagon, monero, bitcoin',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            autocorrect: false,
            enableSuggestions: false,
          ),
              const SizedBox(height: 8),
              _assetTypeSelector(context, sym, assetType),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: () => _saveOverride(sym),
                  child: const Text('Save id + refresh'),
                ),
              ),
        ],
      ),
    );
  }

  /// TSALT-2 in-app asset-type editor UI: pick the pricing class for a holding.
  Widget _assetTypeSelector(BuildContext context, String sym, String selected) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Asset type (pricing feed)', style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: <String>['crypto', 'stock', 'metal'].map((t) {
            return ChoiceChip(
              label: Text(_providerFor(t)),
              selected: selected == t,
              onSelected: (_) => _saveAssetType(sym, t),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _quickTradeButton(
      BuildContext context, String label, String mode, IconData icon, Color color) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => AddTransactionScreen(initialMode: mode)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, color: color),
            const SizedBox(height: 4),
            Text(label, style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

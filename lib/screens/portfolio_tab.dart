import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/portfolio_analytics.dart';
import '../services/price_service.dart';
import '../widgets/allocation_chart.dart';
import '../widgets/capital_flow_chart.dart';
import '../widgets/value_vs_cost_chart.dart';
import 'add_transaction_screen.dart';

/// Portfolio tab: Fiat/Cypher lens, KPI hero, chart modes, holdings sort.
class PortfolioTab extends ConsumerStatefulWidget {
  const PortfolioTab({super.key});

  @override
  ConsumerState<PortfolioTab> createState() => _PortfolioTabState();
}

class _PortfolioTabState extends ConsumerState<PortfolioTab> {
  Map<String, PriceQuote> _quotes = <String, PriceQuote>{};
  bool _loadingPrices = false;
  final Map<String, TextEditingController> _overrideControllers =
      <String, TextEditingController>{};

  String _lens = 'fiat'; // 'fiat' | 'stack'
  String _chartMode = 'allocation'; // allocation | comparison | timeline
  HoldingsSort _sort = HoldingsSort.value;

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

  Map<String, double> _pricesMap() {
    final prices = <String, double>{};
    for (final e in _quotes.entries) {
      prices[e.key] = e.value.price;
      prices[e.key.toUpperCase()] = e.value.price;
    }
    return prices;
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

      // Web resolve_market_prices: live wins; fill gaps from SQLite prices table.
      final manual = await db.getManualPrices();
      for (final s in symbols) {
        final key = s.toLowerCase();
        if (quotes.containsKey(key)) continue;
        final px = manual[s.toUpperCase()];
        if (px != null && px > 0) {
          quotes[key] = PriceQuote(
            symbol: key,
            price: px,
            source: 'manual',
            resolvedId: 'db:$key',
          );
        }
      }

      // Persist live quotes so Prices tab / next cold start see them.
      final toStore = <String, double>{};
      for (final e in quotes.entries) {
        if (e.value.source != 'manual') {
          toStore[e.key] = e.value.price;
        }
      }
      if (toStore.isNotEmpty) {
        await db.persistPrices(toStore);
      }

      if (!mounted) return;
      setState(() => _quotes = quotes);

      final priced = symbols.where((s) => quotes.containsKey(s.toLowerCase())).length;
      final missing = symbols.where((s) => !quotes.containsKey(s.toLowerCase())).toList();
      final msg = missing.isEmpty
          ? 'Priced $priced/${symbols.length} holdings.'
          : 'Priced $priced/${symbols.length}. Missing: ${missing.join(", ")}. Set Prices tab or CoinGecko id.';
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

  Future<void> _saveAssetType(String sym, String type) async {
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(databaseServiceProvider).setAssetType(sym, type);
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

  String _fmtUsd(double v, {int digits = 2}) => '\$${v.toStringAsFixed(digits)}';

  String _fmtSignedUsd(double v) {
    final sign = v >= 0 ? '+' : '';
    return '$sign${_fmtUsd(v)}';
  }

  String _fmtSignedPct(double v) {
    final sign = v >= 0 ? '+' : '';
    return '$sign${v.toStringAsFixed(1)}%';
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseServiceProvider);
    ref.watch(assetListReloadProvider);
    final prices = _pricesMap();

    return RefreshIndicator(
      onRefresh: _refreshPrices,
      child: FutureBuilder<
          ({
            Map<String, Map<String, double>> holdings,
            Map<String, String> types,
            PortfolioSummary summary,
            List<TimelinePoint> timeline,
          })>(
        future: () async {
          final holdings = await db.computeHoldings();
          final types = await db.getAssetTypes();
          final summary = await PortfolioAnalytics.summarize(db: db, prices: prices);
          final timeline = await PortfolioAnalytics.timeline(db: db);
          return (
            holdings: holdings,
            types: types,
            summary: summary,
            timeline: timeline,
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
          final summary = snap.summary;
          final timeline = snap.timeline;
          final symbols = holdings.keys.toList();

          final holdingRows = PortfolioAnalytics.sortHoldings(
            PortfolioAnalytics.buildHoldingRows(holdings: holdings, prices: prices),
            _sort,
          );

          final changes24h = <String, double>{};
          for (final e in _quotes.entries) {
            final ch = e.value.change24hPct;
            if (ch != null) changes24h[e.key.toUpperCase()] = ch;
          }
          final day = PortfolioAnalytics.dayPnl(
            holdings: holdings,
            prices: prices,
            changes24h: changes24h,
          );

          final isFiat = _lens == 'fiat';

          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              _buildLensSeg(context),
              const SizedBox(height: 12),
              _buildHero(context, summary, isFiat, day.dayUsd, day.dayPct),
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
                        _buildChartSeg(context),
                        const SizedBox(height: 10),
                        if (_chartMode == 'allocation')
                          AllocationChart(
                            slices: holdingRows
                                .map((r) => AllocationSlice(
                                      r.symbol,
                                      r.value > 0
                                          ? r.value
                                          : (r.costBasis > 0 ? r.costBasis : 0.01),
                                    ))
                                .toList(),
                          )
                        else if (_chartMode == 'comparison')
                          ValueVsCostChart(rows: holdingRows)
                        else
                          CapitalFlowChart(points: timeline),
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
              _buildSortChips(context),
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
                ...holdingRows.map(
                  (row) => _holdingCard(
                    context,
                    row.symbol,
                    holdings[row.symbol]!,
                    types[row.symbol.toUpperCase()] ?? 'crypto',
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLensSeg(BuildContext context) {
    return SegmentedButton<String>(
      segments: const <ButtonSegment<String>>[
        ButtonSegment<String>(value: 'fiat', label: Text('Fiat'), icon: Icon(Icons.attach_money)),
        ButtonSegment<String>(value: 'stack', label: Text('Cypher'), icon: Icon(Icons.currency_bitcoin)),
      ],
      selected: <String>{_lens},
      onSelectionChanged: (s) => setState(() => _lens = s.first),
    );
  }

  Widget _buildChartSeg(BuildContext context) {
    return SegmentedButton<String>(
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      segments: const <ButtonSegment<String>>[
        ButtonSegment<String>(value: 'allocation', label: Text('Alloc')),
        ButtonSegment<String>(value: 'comparison', label: Text('Value')),
        ButtonSegment<String>(value: 'timeline', label: Text('Flow')),
      ],
      selected: <String>{_chartMode},
      onSelectionChanged: (s) => setState(() => _chartMode = s.first),
    );
  }

  Widget _buildSortChips(BuildContext context) {
    Widget chip(String label, HoldingsSort sort) {
      return ChoiceChip(
        label: Text(label),
        selected: _sort == sort,
        onSelected: (_) => setState(() => _sort = sort),
      );
    }

    return Wrap(
      spacing: 8,
      children: <Widget>[
        chip('Value', HoldingsSort.value),
        chip('P/L', HoldingsSort.pnl),
        chip('A–Z', HoldingsSort.name),
      ],
    );
  }

  Widget _buildHero(
    BuildContext context,
    PortfolioSummary s,
    bool isFiat,
    double dayUsd,
    double dayPct,
  ) {
    final theme = Theme.of(context);
    final unCls = s.unrealizedPnl >= 0 ? const Color(0xFF9BDE6E) : const Color(0xFFFF6B6B);
    final rlCls = s.realizedPnl >= 0 ? const Color(0xFF9BDE6E) : const Color(0xFFFF6B6B);
    final stackCls = s.stackMultiple >= 1 ? const Color(0xFF9BDE6E) : const Color(0xFFFF6B6B);
    final dayCls = dayUsd >= 0 ? const Color(0xFF9BDE6E) : const Color(0xFFFF6B6B);
    final hasDay = _quotes.values.any((q) => q.change24hPct != null);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              isFiat ? 'Total Portfolio' : 'Real Asset Stack',
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: 6),
            Text(
              _fmtUsd(s.portfolioValue),
              style: theme.textTheme.headlineMedium?.copyWith(color: const Color(0xFFF9D854)),
            ),
            const SizedBox(height: 4),
            Text(
              hasDay
                  ? '≈ ${_fmtSignedUsd(dayUsd)} today (${_fmtSignedPct(dayPct)})'
                  : (_loadingPrices
                      ? 'Fetching live prices…'
                      : 'Pull down to refresh — 24h Δ needs a live quote'),
              style: theme.textTheme.bodyMedium?.copyWith(color: hasDay ? dayCls : null),
            ),
            const SizedBox(height: 4),
            Text(
              '${s.assetCount} asset(s) · Pull down to refresh prices.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (isFiat)
              _kpiGrid(context, <_Kpi>[
                _Kpi('Unrealized P/L', _fmtSignedUsd(s.unrealizedPnl), '${_fmtSignedPct(s.unrealizedPct)} vs basis', unCls),
                _Kpi('Cost Basis', _fmtUsd(s.totalCostBasis), '${s.assetCount} positions', null),
                _Kpi('Realized P/L', _fmtSignedUsd(s.realizedPnl), 'Closed sells', rlCls),
                _Kpi('Net Fiat Out', _fmtUsd(s.netFiatOut), '${s.txnCount} ledger txns', null),
              ])
            else
              _kpiGrid(context, <_Kpi>[
                _Kpi('Active Bags', '${s.assetCount} assets', '${s.txnCount} ledger txns', null),
                _Kpi('Fiat Converted', _fmtUsd(s.netFiatOut), 'Exited USD', null),
                _Kpi('Stack Multiple', '${s.stackMultiple.toStringAsFixed(2)}×', 'Value / net fiat', stackCls),
                _Kpi(
                  'Largest Bag',
                  s.topSymbol ?? '—',
                  s.topSymbol != null ? '${s.topSharePct.toStringAsFixed(1)}% share' : 'None',
                  null,
                ),
              ]),
            const SizedBox(height: 10),
            Text(
              isFiat
                  ? 'Uncle Sam Buu lens — cost basis transfers across swaps; P/L realizes only on USD sells.'
                  : 'Cypherpunk lens — USD is the melting ice cube. Swaps rebalance the hard-asset stack.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kpiGrid(BuildContext context, List<_Kpi> cells) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 420;
        final children = cells
            .map(
              (k) => SizedBox(
                width: wide ? (constraints.maxWidth - 12) / 2 : constraints.maxWidth,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(k.label, style: Theme.of(context).textTheme.labelSmall),
                      const SizedBox(height: 2),
                      Text(
                        k.value,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: k.color),
                      ),
                      Text(k.sub, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: k.color)),
                    ],
                  ),
                ),
              ),
            )
            .toList();
        return Wrap(spacing: 12, children: children);
      },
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

class _Kpi {
  const _Kpi(this.label, this.value, this.sub, this.color);
  final String label;
  final String value;
  final String sub;
  final Color? color;
}

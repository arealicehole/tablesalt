import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/portfolio_analytics.dart';
import '../services/price_service.dart';
import '../theme/app_theme.dart';
import '../widgets/allocation_chart.dart';
import '../widgets/asset_sheet.dart';
import '../widgets/capital_flow_chart.dart';
import '../widgets/ts_chrome.dart';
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
                  (row) => _holdingRow(
                    context,
                    row,
                    summary.portfolioValue,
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
    return TsSegTabs(
      items: const <(String, String)>[
        ('fiat', 'Fiat'),
        ('stack', 'Cypher'),
      ],
      selected: _lens,
      onChanged: (v) => setState(() => _lens = v),
    );
  }

  Widget _buildChartSeg(BuildContext context) {
    return TsSegTabs(
      items: const <(String, String)>[
        ('allocation', 'Alloc'),
        ('comparison', 'Value'),
        ('timeline', 'Flow'),
      ],
      selected: _chartMode,
      onChanged: (v) => setState(() => _chartMode = v),
    );
  }

  Widget _buildSortChips(BuildContext context) {
    Widget chip(String label, HoldingsSort sort) {
      final selected = _sort == sort;
      return ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: kTsGoldSoft,
        side: BorderSide(color: selected ? kTsGold.withValues(alpha: 0.55) : kTsBorder),
        labelStyle: TextStyle(
          color: selected ? kTsGold : kTsMuted,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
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
    final unCls = s.unrealizedPnl >= 0 ? kTsGreen : kTsRed;
    final rlCls = s.realizedPnl >= 0 ? kTsGreen : kTsRed;
    final stackCls = s.stackMultiple >= 1 ? kTsGreen : kTsRed;
    final dayCls = dayUsd >= 0 ? kTsGreen : kTsRed;
    final hasDay = _quotes.values.any((q) => q.change24hPct != null);

    return TsHeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            isFiat ? 'Total Portfolio' : 'Real Asset Stack',
            style: theme.textTheme.labelMedium?.copyWith(
              color: kTsMuted,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _fmtUsd(s.portfolioValue),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 34,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.03,
              height: 1.08,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hasDay
                ? '≈ ${_fmtSignedUsd(dayUsd)} today (${_fmtSignedPct(dayPct)})'
                : (_loadingPrices
                    ? 'Fetching live prices…'
                    : 'Pull down to refresh — 24h Δ needs a live quote'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: hasDay ? dayCls : kTsMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${s.assetCount} asset(s) · Pull down to refresh prices.',
            style: theme.textTheme.bodySmall?.copyWith(color: kTsDim),
          ),
          const SizedBox(height: 16),
          if (isFiat)
            TsKpiGrid(cells: <TsKpi>[
              TsKpi('Unrealized P/L', _fmtSignedUsd(s.unrealizedPnl), '${_fmtSignedPct(s.unrealizedPct)} vs basis', unCls),
              TsKpi('Cost Basis', _fmtUsd(s.totalCostBasis), '${s.assetCount} positions'),
              TsKpi('Realized P/L', _fmtSignedUsd(s.realizedPnl), 'Closed sells', rlCls),
              TsKpi('Net Fiat Out', _fmtUsd(s.netFiatOut), '${s.txnCount} ledger txns'),
            ])
          else
            TsKpiGrid(cells: <TsKpi>[
              TsKpi('Active Bags', '${s.assetCount} assets', '${s.txnCount} ledger txns'),
              TsKpi('Fiat Converted', _fmtUsd(s.netFiatOut), 'Exited USD'),
              TsKpi('Stack Multiple', '${s.stackMultiple.toStringAsFixed(2)}×', 'Value / net fiat', stackCls),
              TsKpi(
                'Largest Bag',
                s.topSymbol ?? '—',
                s.topSymbol != null ? '${s.topSharePct.toStringAsFixed(1)}% share' : 'None',
              ),
            ]),
          const SizedBox(height: 10),
          Text(
            isFiat
                ? 'Uncle Sam Buu lens — cost basis transfers across swaps; P/L realizes only on USD sells.'
                : 'Cypherpunk lens — USD is the melting ice cube. Swaps rebalance the hard-asset stack.',
            style: theme.textTheme.bodySmall?.copyWith(color: kTsDim),
          ),
        ],
      ),
    );
  }

  String _fmtQty(double v) {
    if (v == 0) return '0';
    if (v.abs() >= 1000) return v.toStringAsFixed(2);
    if (v.abs() >= 1) return v.toStringAsFixed(v % 1 == 0 ? 0 : 4);
    return v.toStringAsFixed(8);
  }

  String _fmtPrice(double v) {
    if (v >= 1000) return _fmtUsd(v);
    if (v >= 1) return '\$${v.toStringAsFixed(2)}';
    if (v >= 0.01) return '\$${v.toStringAsFixed(4)}';
    return '\$${v.toStringAsFixed(8)}';
  }

  Widget _holdingRow(
    BuildContext context,
    HoldingRow row,
    double portfolioValue,
    String assetType,
  ) {
    final sym = row.symbol;
    final key = sym.toLowerCase();
    final q = _quotes[key];
    final pnlColor = row.unrealizedPnl >= 0 ? kTsGreen : kTsRed;
    final unrealizedPct = row.costBasis > 1e-12 ? (row.unrealizedPnl / row.costBasis) * 100.0 : 0.0;
    final ch = q?.change24hPct;
    final color = AllocationChart.colorFor(sym);
    final resolvedHint = q?.resolvedId ?? resolveCoinId(sym);
    final ctrl = _controllerFor(sym, resolvedHint);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          showAssetSheet(
            context: context,
            symbol: sym,
            row: row,
            portfolioValue: portfolioValue,
            quote: q,
            assetType: assetType,
            cgIdController: ctrl,
            onQuickTrade: (mode) async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AddTransactionScreen(
                    initialMode: mode,
                    initialSymbol: sym,
                  ),
                ),
              );
            },
            onSavePricing: () => _saveOverride(sym),
            onAssetType: (type) => _saveAssetType(sym, type),
            loadRecentTxs: () async {
              final txs = await ref.read(databaseServiceProvider).getTransactions(symbol: sym);
              return txs.take(10).toList();
            },
            onRefreshQuote: q != null && q.source != 'manual' ? _refreshPrices : null,
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                  border: Border.all(color: color.withValues(alpha: 0.55)),
                ),
                child: Text(
                  sym.isNotEmpty ? sym[0].toUpperCase() : '?',
                  style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 14),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      sym,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: kTsText,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_fmtQty(row.qty)} · avg ${_fmtPrice(row.avgCost)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: kTsMuted),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    _fmtUsd(row.value),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: kTsText,
                        ),
                  ),
                  Text(
                    '${_fmtSignedUsd(row.unrealizedPnl)} (${_fmtSignedPct(unrealizedPct)})',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: pnlColor,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  Text.rich(
                    TextSpan(
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: kTsMuted),
                      children: <InlineSpan>[
                        TextSpan(text: _fmtPrice(row.price)),
                        if (ch != null) ...[
                          const TextSpan(text: ' · '),
                          TextSpan(
                            text: _fmtSignedPct(ch),
                            style: TextStyle(
                              color: ch >= 0 ? kTsGreen : kTsRed,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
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


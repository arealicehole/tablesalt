import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/services_provider.dart';
import '../services/advisor_alert_runner.dart';
import '../services/database_service.dart';
import '../services/portfolio_analytics.dart';
import '../services/price_service.dart';
import '../theme/app_theme.dart';
import '../widgets/allocation_chart.dart';
import '../widgets/asset_icon.dart';
import '../widgets/asset_sheet.dart';
import '../widgets/capital_flow_chart.dart';
import '../widgets/ts_chrome.dart';
import '../widgets/value_vs_cost_chart.dart';
import 'add_transaction_screen.dart';

/// Portfolio / Overview tab — hero + analytics + holdings (web chrome).
///
/// Lens + refresh live in the HUD; this tab receives [lens] / [refreshNonce]
/// from [HomeScreen] and reports live-dot status via [onLiveStatus].
class PortfolioTab extends ConsumerStatefulWidget {
  const PortfolioTab({
    super.key,
    required this.lens,
    required this.onLensChanged,
    required this.refreshNonce,
    required this.onLiveStatus,
  });

  final String lens; // 'fiat' | 'stack'
  final ValueChanged<String> onLensChanged;
  final int refreshNonce;
  final void Function({
    required bool live,
    required bool loading,
    required bool stale,
  }) onLiveStatus;

  @override
  ConsumerState<PortfolioTab> createState() => _PortfolioTabState();
}

class _PortfolioTabState extends ConsumerState<PortfolioTab> {
  Map<String, PriceQuote> _quotes = <String, PriceQuote>{};
  Map<String, double> _previousQuotes = <String, double>{};
  Map<String, double> _previousPositionUsd = <String, double>{};
  bool _loadingPrices = false;
  int _seenRefresh = 0;
  final Map<String, TextEditingController> _overrideControllers =
      <String, TextEditingController>{};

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
  void didUpdateWidget(covariant PortfolioTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshNonce != _seenRefresh) {
      _seenRefresh = widget.refreshNonce;
      if (widget.refreshNonce > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _refreshPrices();
        });
      }
    }
  }

  @override
  void dispose() {
    for (final c in _overrideControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _reportLive() {
    final hasLive = _quotes.values.any((q) => q.source != 'manual');
    widget.onLiveStatus(
      live: hasLive && !_loadingPrices,
      loading: _loadingPrices,
      stale: !hasLive,
    );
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
    _reportLive();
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

      await _runAdvisorAlerts(holdingsDb: db, quotes: quotes, messenger: messenger);
    } on PriceFetchException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) {
        setState(() => _loadingPrices = false);
        _reportLive();
      }
    }
  }

  Future<void> _runAdvisorAlerts({
    required DatabaseService holdingsDb,
    required Map<String, PriceQuote> quotes,
    required ScaffoldMessengerState messenger,
  }) async {
    try {
      final holdings = await holdingsDb.computeHoldings();
      final quotePrices = <String, double>{};
      for (final e in quotes.entries) {
        quotePrices[e.key.toUpperCase()] = e.value.price;
      }
      final positionUsd = <String, double>{};
      for (final e in holdings.entries) {
        final sym = e.key.toUpperCase();
        final qty = e.value['qty'] ?? 0.0;
        final px = quotePrices[sym];
        if (px == null || qty <= 0) continue;
        positionUsd[sym] = qty * px;
      }

      final prevQuotes = Map<String, double>.from(_previousQuotes);
      final prevPos = Map<String, double>.from(_previousPositionUsd);

      final runner = AdvisorAlertRunner(
        settings: ref.read(settingsServiceProvider),
        goals: ref.read(goalsDatabaseServiceProvider),
      );
      await runner.run(
        holdings: holdings,
        quotes: quotePrices,
        previousQuotes: prevQuotes.isEmpty ? null : prevQuotes,
        previousPositionUsd: prevPos.isEmpty ? null : prevPos,
        onPermissionDenied: (msg) async {
          messenger.showSnackBar(SnackBar(content: Text(msg)));
        },
      );

      if (!mounted) return;
      setState(() {
        _previousQuotes = quotePrices;
        _previousPositionUsd = positionUsd;
      });
    } catch (_) {
      // Alerts are advisory — never fail the price refresh path.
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
    final isFiat = widget.lens == 'fiat';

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

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 18),
            children: <Widget>[
              _buildHero(context, summary, isFiat, day.dayUsd, day.dayPct),
              const SizedBox(height: 12),
              TsCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const TsCardHeader(title: 'Analytics'),
                    TsSegTabs(
                      items: const <(String, String)>[
                        ('allocation', 'Allocation'),
                        ('comparison', 'Value vs Cost'),
                        ('timeline', 'Capital Flow'),
                      ],
                      selected: _chartMode,
                      onChanged: (v) => setState(() => _chartMode = v),
                    ),
                    const SizedBox(height: 10),
                    if (symbols.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Text(
                          'No holdings yet. Record a trade to see analytics.',
                          style: TextStyle(color: kTsMuted, fontSize: 13.5),
                          textAlign: TextAlign.center,
                        ),
                      )
                    else if (_chartMode == 'allocation')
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
              const SizedBox(height: 12),
              TsCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TsCardHeader(
                      title: 'Holdings',
                      count: holdingRows.length,
                      trailing: TsSortGroup(
                        items: const <(String, String)>[
                          ('value', 'Value'),
                          ('pnl', 'P/L'),
                          ('name', 'A–Z'),
                        ],
                        selected: switch (_sort) {
                          HoldingsSort.value => 'value',
                          HoldingsSort.pnl => 'pnl',
                          HoldingsSort.name => 'name',
                        },
                        onChanged: (v) => setState(() {
                          _sort = switch (v) {
                            'pnl' => HoldingsSort.pnl,
                            'name' => HoldingsSort.name,
                            _ => HoldingsSort.value,
                          };
                        }),
                      ),
                    ),
                    if (symbols.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Text(
                          'No holdings yet. Record your first buy to start.',
                          style: TextStyle(color: kTsMuted, fontSize: 13.5),
                          textAlign: TextAlign.center,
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
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHero(
    BuildContext context,
    PortfolioSummary s,
    bool isFiat,
    double dayUsd,
    double dayPct,
  ) {
    final unCls = s.unrealizedPnl >= 0 ? kTsGreen : kTsRed;
    final rlCls = s.realizedPnl >= 0 ? kTsGreen : kTsRed;
    final stackCls = s.stackMultiple >= 1 ? kTsGreen : kTsRed;
    final dayCls = dayUsd >= 0 ? kTsGreen : kTsRed;
    final hasDay = _quotes.values.any((q) => q.change24hPct != null);

    return TsCard(
      hero: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: TsEyebrow(isFiat ? 'Total Portfolio' : 'Real Asset Stack'),
              ),
              Text(
                _loadingPrices
                    ? 'Refreshing…'
                    : (hasDay ? 'Live' : (_quotes.isEmpty ? 'Pull to refresh' : 'Partial')),
                style: const TextStyle(fontSize: 11, color: kTsMuted),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TsHeroValue(_fmtUsd(s.portfolioValue)),
          const SizedBox(height: 3),
          Text(
            hasDay
                ? '≈ ${_fmtSignedUsd(dayUsd)} today (${_fmtSignedPct(dayPct)})'
                : (_loadingPrices
                    ? 'Fetching live prices…'
                    : 'Refresh — 24h Δ needs a live quote'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: hasDay ? dayCls : kTsMuted,
            ),
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: kTsBorder),
          const SizedBox(height: 14),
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
            style: const TextStyle(fontSize: 12, color: kTsMuted, height: 1.45),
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
    final resolvedHint = q?.resolvedId ?? resolveCoinId(sym);
    final ctrl = _controllerFor(sym, resolvedHint);

    return InkWell(
      borderRadius: BorderRadius.circular(10),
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
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: kTsBorder)),
        ),
        child: Row(
          children: <Widget>[
            AssetIcon(symbol: sym, size: 34),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    sym,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: kTsText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_fmtQty(row.qty)} · avg ${_fmtPrice(row.avgCost)}',
                    style: const TextStyle(fontSize: 12, color: kTsMuted),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  _fmtUsd(row.value),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: kTsText,
                  ),
                ),
                Text(
                  '${_fmtSignedUsd(row.unrealizedPnl)} (${_fmtSignedPct(unrealizedPct)})',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: pnlColor,
                  ),
                ),
                Text.rich(
                  TextSpan(
                    style: const TextStyle(fontSize: 11, color: kTsDim),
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
    );
  }
}

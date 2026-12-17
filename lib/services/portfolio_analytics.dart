import 'database_service.dart';

/// Sort modes matching the web Overview holdings sort chips.
enum HoldingsSort { value, pnl, name }

/// One holding row enriched with live (or fallback) pricing for UI + sorting.
class HoldingRow {
  const HoldingRow({
    required this.symbol,
    required this.qty,
    required this.costBasis,
    required this.avgCost,
    required this.price,
    required this.value,
    required this.unrealizedPnl,
  });

  final String symbol;
  final double qty;
  final double costBasis;
  final double avgCost;
  final double price;
  final double value;
  final double unrealizedPnl;
}

/// One day in the Capital Flow timeline (mirrors `core.py` compute_timeline).
class TimelinePoint {
  const TimelinePoint({
    required this.date,
    required this.netFiatOut,
    required this.carriedCostBasis,
    required this.realizedPnl,
    required this.events,
    required this.txnCount,
  });

  final String date;
  final double netFiatOut;
  final double carriedCostBasis;
  final double realizedPnl;
  final List<String> events;
  final int txnCount;
}

/// Portfolio-level KPIs (mirrors `core.py` build_portfolio_snapshot summary).
class PortfolioSummary {
  const PortfolioSummary({
    required this.portfolioValue,
    required this.totalCostBasis,
    required this.unrealizedPnl,
    required this.unrealizedPct,
    required this.realizedPnl,
    required this.netFiatOut,
    required this.txnCount,
    required this.assetCount,
    required this.stackMultiple,
    required this.topSymbol,
    required this.topSharePct,
  });

  final double portfolioValue;
  final double totalCostBasis;
  final double unrealizedPnl;
  final double unrealizedPct;
  final double realizedPnl;
  final double netFiatOut;
  final int txnCount;
  final int assetCount;
  final double stackMultiple;
  final String? topSymbol;
  final double topSharePct;
}

/// Pure Dart port of web analytics from `core.py` for APK display parity (TSALT-4).
class PortfolioAnalytics {
  PortfolioAnalytics._();

  static double _num(Object? v) =>
      v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;

  /// Chronological ledger replay: holdings + realized PnL + net fiat out.
  static Future<({Map<String, Map<String, double>> holdings, double realizedPnl, double netFiatOut, int txnCount})>
      _replay(DatabaseService db) async {
    final rows = await db.getLedgerAsc();
    final holdings = <String, Map<String, double>>{};
    var realized = 0.0;
    var netFiat = 0.0;

    void ensure(String? sym) {
      if (sym == null || sym.isEmpty) return;
      holdings.putIfAbsent(sym, () => <String, double>{'qty': 0.0, 'cost_basis': 0.0});
    }

    for (final row in rows) {
      ensure(row['from_asset'] as String?);
      ensure(row['to_asset'] as String?);
    }

    for (final row in rows) {
      final tt = '${row['txn_type']}';
      final fa = row['from_asset'] as String?;
      final ta = row['to_asset'] as String?;
      final faAmt = _num(row['from_amount']);
      final taAmt = _num(row['to_amount']);
      final fee = _num(row['fee_usd']);

      if (tt == 'Buy' || tt == 'Buy with USD') {
        if (ta == null) continue;
        final h = holdings[ta]!;
        h['qty'] = h['qty']! + taAmt;
        h['cost_basis'] = h['cost_basis']! + faAmt + fee;
        if (fa == 'USD') netFiat += faAmt;
      } else if (tt == 'Sell' || tt == 'Sell for USD') {
        if (fa == null) continue;
        final hf = holdings[fa]!;
        final qty = hf['qty'] ?? 0.0;
        if (qty > 1e-12) {
          final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
          final costRemoved = unitCost * faAmt;
          hf['qty'] = qty - faAmt;
          hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - costRemoved;
          realized += (taAmt - costRemoved) - fee;
        }
        if (ta == 'USD') netFiat -= taAmt;
      } else if (tt == 'Swap' || tt == 'Swap between assets') {
        var costTransferred = 0.0;
        if (fa != null) {
          final hf = holdings[fa]!;
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            costTransferred = unitCost * faAmt;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - costTransferred;
          }
        }
        if (ta != null) {
          final ht = holdings[ta]!;
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + costTransferred + fee;
        }
      } else if (tt == 'Spend' || tt == 'Deposit / Airdrop / Receive') {
        if (fa != null && faAmt > 0) {
          final hf = holdings[fa]!;
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - unitCost * faAmt;
          }
        } else if (fa == null && ta != null) {
          final ht = holdings[ta]!;
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + fee;
        }
      }
    }

    holdings.removeWhere((_, h) => (h['qty'] ?? 0.0) <= 1e-9);
    // Drop USD bag if any leaked in.
    holdings.remove('USD');
    return (holdings: holdings, realizedPnl: realized, netFiatOut: netFiat, txnCount: rows.length);
  }

  static Future<PortfolioSummary> summarize({
    required DatabaseService db,
    required Map<String, double> prices,
  }) async {
    final replay = await _replay(db);
    final holdings = replay.holdings;

    var totalValue = 0.0;
    var totalCost = 0.0;
    String? topSym;
    var topVal = -1.0;

    for (final entry in holdings.entries) {
      final sym = entry.key;
      final qty = entry.value['qty'] ?? 0.0;
      final cost = entry.value['cost_basis'] ?? 0.0;
      final px = prices[sym] ?? prices[sym.toLowerCase()] ?? prices[sym.toUpperCase()] ?? 0.0;
      final val = qty * px;
      totalValue += val;
      totalCost += cost;
      if (val > topVal) {
        topVal = val;
        topSym = sym;
      }
    }

    final unrealized = totalValue - totalCost;
    final unrealizedPct = totalCost > 1e-9 ? (unrealized / totalCost) * 100.0 : 0.0;
    final stack = replay.netFiatOut > 1e-9 ? totalValue / replay.netFiatOut : 0.0;
    final topShare = totalValue > 1e-9 && topVal >= 0 ? (topVal / totalValue) * 100.0 : 0.0;

    return PortfolioSummary(
      portfolioValue: totalValue,
      totalCostBasis: totalCost,
      unrealizedPnl: unrealized,
      unrealizedPct: unrealizedPct,
      realizedPnl: replay.realizedPnl,
      netFiatOut: replay.netFiatOut,
      txnCount: replay.txnCount,
      assetCount: holdings.length,
      stackMultiple: stack,
      topSymbol: topSym,
      topSharePct: topShare,
    );
  }

  static Future<List<TimelinePoint>> timeline({required DatabaseService db}) async {
    final rows = await db.getLedgerAsc();
    if (rows.isEmpty) return const <TimelinePoint>[];

    final holdings = <String, Map<String, double>>{};
    var realized = 0.0;
    var netFiat = 0.0;
    final byDay = <String, TimelinePoint>{};

    void ensure(String? sym) {
      if (sym == null || sym.isEmpty) return;
      holdings.putIfAbsent(sym, () => <String, double>{'qty': 0.0, 'cost_basis': 0.0});
    }

    for (final row in rows) {
      ensure(row['from_asset'] as String?);
      ensure(row['to_asset'] as String?);

      final ts = '${row['timestamp'] ?? ''}';
      final day = ts.length >= 10 ? ts.substring(0, 10) : 'unknown';
      final tt = '${row['txn_type']}';
      final fa = row['from_asset'] as String?;
      final ta = row['to_asset'] as String?;
      final faAmt = _num(row['from_amount']);
      final taAmt = _num(row['to_amount']);
      final fee = _num(row['fee_usd']);

      var label = tt;
      if (tt == 'Buy' || tt == 'Buy with USD') {
        if (ta != null) {
          final h = holdings[ta]!;
          h['qty'] = h['qty']! + taAmt;
          h['cost_basis'] = h['cost_basis']! + faAmt + fee;
        }
        if (fa == 'USD') netFiat += faAmt;
        label = 'Buy ${ta ?? "?"} (\$${faAmt.toStringAsFixed(0)})';
      } else if (tt == 'Sell' || tt == 'Sell for USD') {
        if (fa != null) {
          final hf = holdings[fa]!;
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            final costRemoved = unitCost * faAmt;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - costRemoved;
            realized += (taAmt - costRemoved) - fee;
          }
        }
        if (ta == 'USD') netFiat -= taAmt;
        label = 'Sell ${fa ?? "?"} (\$${taAmt.toStringAsFixed(0)})';
      } else if (tt == 'Swap' || tt == 'Swap between assets') {
        var costTransferred = 0.0;
        if (fa != null) {
          final hf = holdings[fa]!;
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            costTransferred = unitCost * faAmt;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - costTransferred;
          }
        }
        if (ta != null) {
          final ht = holdings[ta]!;
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + costTransferred + fee;
        }
        label = 'Swap ${fa ?? "?"}→${ta ?? "?"}';
      } else if (tt == 'Spend' || tt == 'Deposit / Airdrop / Receive') {
        if (fa != null && faAmt > 0) {
          final hf = holdings[fa]!;
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - unitCost * faAmt;
          }
          label = 'Spend $fa';
        } else if (fa == null && ta != null) {
          final ht = holdings[ta]!;
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + fee;
          label = 'Deposit $ta';
        }
      }

      final activeCost = holdings.values
          .where((h) => (h['qty'] ?? 0.0) > 1e-9)
          .fold<double>(0.0, (s, h) => s + (h['cost_basis'] ?? 0.0));

      final existing = byDay[day];
      if (existing == null) {
        byDay[day] = TimelinePoint(
          date: day,
          netFiatOut: netFiat,
          carriedCostBasis: activeCost,
          realizedPnl: realized,
          events: <String>[label],
          txnCount: 1,
        );
      } else {
        byDay[day] = TimelinePoint(
          date: day,
          netFiatOut: netFiat,
          carriedCostBasis: activeCost,
          realizedPnl: realized,
          events: <String>[...existing.events, label],
          txnCount: existing.txnCount + 1,
        );
      }
    }

    final keys = byDay.keys.toList()..sort();
    return keys.map((k) => byDay[k]!).toList();
  }

  static List<HoldingRow> buildHoldingRows({
    required Map<String, Map<String, double>> holdings,
    required Map<String, double> prices,
  }) {
    final rows = <HoldingRow>[];
    for (final entry in holdings.entries) {
      final sym = entry.key;
      final qty = entry.value['qty'] ?? 0.0;
      final cost = entry.value['cost_basis'] ?? 0.0;
      final px = prices[sym] ?? prices[sym.toLowerCase()] ?? prices[sym.toUpperCase()] ?? 0.0;
      final val = qty * px;
      final avg = qty > 1e-12 ? cost / qty : 0.0;
      rows.add(HoldingRow(
        symbol: sym,
        qty: qty,
        costBasis: cost,
        avgCost: avg,
        price: px,
        value: val,
        unrealizedPnl: val - cost,
      ));
    }
    return rows;
  }

  static List<HoldingRow> sortHoldings(List<HoldingRow> rows, HoldingsSort sort) {
    final copy = List<HoldingRow>.from(rows);
    switch (sort) {
      case HoldingsSort.value:
        copy.sort((a, b) => b.value.compareTo(a.value));
      case HoldingsSort.pnl:
        copy.sort((a, b) => b.unrealizedPnl.compareTo(a.unrealizedPnl));
      case HoldingsSort.name:
        copy.sort((a, b) => a.symbol.toUpperCase().compareTo(b.symbol.toUpperCase()));
    }
    return copy;
  }

  /// Approximate USD P/L vs ~24h ago using per-asset 24h % moves (web `portfolio_day_pnl`).
  static ({double dayUsd, double dayPct}) dayPnl({
    required Map<String, Map<String, double>> holdings,
    required Map<String, double> prices,
    required Map<String, double> changes24h,
  }) {
    var totalNow = 0.0;
    var totalThen = 0.0;
    for (final e in holdings.entries) {
      final sym = e.key;
      final qty = e.value['qty'] ?? 0.0;
      final p = prices[sym] ??
          prices[sym.toLowerCase()] ??
          prices[sym.toUpperCase()] ??
          0.0;
      totalNow += qty * p;
      final ch = changes24h[sym] ??
          changes24h[sym.toUpperCase()] ??
          changes24h[sym.toLowerCase()];
      if (p > 0 && ch != null && (1.0 + ch / 100.0) > 1e-6) {
        totalThen += qty * p / (1.0 + ch / 100.0);
      } else {
        totalThen += qty * p;
      }
    }
    final dayUsd = totalNow - totalThen;
    final dayPct = totalThen > 1e-9 ? (dayUsd / totalThen) * 100.0 : 0.0;
    return (dayUsd: dayUsd, dayPct: dayPct);
  }
}

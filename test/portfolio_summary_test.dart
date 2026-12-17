import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:tablesalt/services/database_service.dart' as ts;
import 'package:tablesalt/services/portfolio_analytics.dart';

void main() {
  late ts.DatabaseService db;

  setUp(() async {
    sqfliteFfiInit();
    final inMemory = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    db = await ts.DatabaseService.forTesting(inMemory);
  });

  tearDown(() async {
    await db.close();
  });

  group('PortfolioAnalytics (web parity with core.py)', () {
    test('summary matches buy→sell realized + unrealized math', () async {
      // Buy 1.5 SOL for $100, then sell 0.5 SOL for $60.
      await db.insertTransaction(
        timestamp: '2026-01-01 10:00:00',
        txnType: 'Buy',
        fromAsset: 'USD',
        fromAmount: 100,
        toAsset: 'SOL',
        toAmount: 1.5,
      );
      await db.insertTransaction(
        timestamp: '2026-01-02 10:00:00',
        txnType: 'Sell',
        fromAsset: 'SOL',
        fromAmount: 0.5,
        toAsset: 'USD',
        toAmount: 60,
      );

      final holdings = await db.computeHoldings();
      // Remaining 1.0 SOL at $100/1.5 = $66.666… basis.
      expect(holdings['SOL']!['qty'], closeTo(1.0, 1e-9));
      expect(holdings['SOL']!['cost_basis'], closeTo(100 * (1.0 / 1.5), 1e-6));

      // Live price $80 → value $80, unrealized = 80 - remaining basis.
      final prices = <String, double>{'SOL': 80.0};
      final summary = await PortfolioAnalytics.summarize(
        db: db,
        prices: prices,
      );

      final remainingBasis = 100 * (1.0 / 1.5);
      final costRemoved = 100 * (0.5 / 1.5);
      final expectedRealized = 60 - costRemoved; // no fee

      expect(summary.portfolioValue, closeTo(80.0, 1e-6));
      expect(summary.totalCostBasis, closeTo(remainingBasis, 1e-6));
      expect(summary.unrealizedPnl, closeTo(80.0 - remainingBasis, 1e-6));
      expect(summary.realizedPnl, closeTo(expectedRealized, 1e-6));
      expect(summary.netFiatOut, closeTo(100 - 60, 1e-6));
      expect(summary.txnCount, 2);
      expect(summary.assetCount, 1);
      expect(summary.stackMultiple, closeTo(80.0 / 40.0, 1e-6));
    });

    test('timeline emits cumulative net_fiat_out and realized by day', () async {
      await db.insertTransaction(
        timestamp: '2026-03-01 09:00:00',
        txnType: 'Buy',
        fromAsset: 'USD',
        fromAmount: 200,
        toAsset: 'BTC',
        toAmount: 0.01,
      );
      await db.insertTransaction(
        timestamp: '2026-03-02 11:00:00',
        txnType: 'Sell',
        fromAsset: 'BTC',
        fromAmount: 0.005,
        toAsset: 'USD',
        toAmount: 150,
      );

      final timeline = await PortfolioAnalytics.timeline(db: db);
      expect(timeline.length, 2);
      expect(timeline[0].date, '2026-03-01');
      expect(timeline[0].netFiatOut, closeTo(200, 1e-6));
      expect(timeline[0].realizedPnl, closeTo(0, 1e-6));
      expect(timeline[1].date, '2026-03-02');
      expect(timeline[1].netFiatOut, closeTo(50, 1e-6)); // 200 - 150
      expect(timeline[1].realizedPnl, greaterThan(0));
      expect(timeline[1].events, isNotEmpty);
    });

    test('sortHoldings supports value, pnl, and name', () {
      final rows = <HoldingRow>[
        const HoldingRow(symbol: 'AAA', value: 10, unrealizedPnl: 1, costBasis: 9, qty: 1, price: 10, avgCost: 9),
        const HoldingRow(symbol: 'ZZZ', value: 50, unrealizedPnl: -5, costBasis: 55, qty: 1, price: 50, avgCost: 55),
        const HoldingRow(symbol: 'MMM', value: 30, unrealizedPnl: 20, costBasis: 10, qty: 1, price: 30, avgCost: 10),
      ];

      expect(
        PortfolioAnalytics.sortHoldings(rows, HoldingsSort.value).map((h) => h.symbol).toList(),
        ['ZZZ', 'MMM', 'AAA'],
      );
      expect(
        PortfolioAnalytics.sortHoldings(rows, HoldingsSort.pnl).map((h) => h.symbol).toList(),
        ['MMM', 'AAA', 'ZZZ'],
      );
      expect(
        PortfolioAnalytics.sortHoldings(rows, HoldingsSort.name).map((h) => h.symbol).toList(),
        ['AAA', 'MMM', 'ZZZ'],
      );
    });
  });
}

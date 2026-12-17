import 'package:flutter_test/flutter_test.dart';

import 'package:tablesalt/services/portfolio_analytics.dart';

void main() {
  test('dayPnl reconstructs yesterday value from 24h % like core.py', () {
    // BTC: $100k now, +10% → was ~90.909k; qty 1 → day pnl ~9.091k
    // ETH: $2k now, no change data → contributes 0 to day move
    final result = PortfolioAnalytics.dayPnl(
      holdings: <String, Map<String, double>>{
        'BTC': <String, double>{'qty': 1.0, 'cost_basis': 50000},
        'ETH': <String, double>{'qty': 2.0, 'cost_basis': 3000},
      },
      prices: <String, double>{'BTC': 100000, 'ETH': 2000},
      changes24h: <String, double>{'BTC': 10.0},
    );
    expect(result.dayUsd, closeTo(100000 - 100000 / 1.10, 0.01));
    expect(result.dayPct, closeTo(result.dayUsd / (100000 / 1.10 + 4000) * 100, 0.01));
  });
}

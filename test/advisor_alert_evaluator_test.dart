import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/models/goal.dart';
import 'package:tablesalt/services/advisor_alert_evaluator.dart';

void main() {
  const evaluator = AdvisorAlertEvaluator();

  Map<String, Map<String, double>> holdings(Map<String, double> qtyBySym) {
    return {
      for (final e in qtyBySym.entries)
        e.key: <String, double>{'qty': e.value, 'cost_basis': e.value * 100},
    };
  }

  test('price move fires bucketed alert when abs % >= threshold', () {
    final alerts = evaluator.evaluate(
      holdings: holdings({'BTC': 1}),
      quotes: const {'BTC': 110000},
      goals: const [],
      previousQuotes: const {'BTC': 100000},
      priceMovePct: 5,
    );
    expect(alerts.map((a) => a.id), contains('price:BTC:10'));
    expect(alerts.where((a) => a.id.startsWith('price:BTC:')).length, 1);
  });

  test('price move below threshold is silent', () {
    final alerts = evaluator.evaluate(
      holdings: holdings({'BTC': 1}),
      quotes: const {'BTC': 103000},
      goals: const [],
      previousQuotes: const {'BTC': 100000},
      priceMovePct: 5,
    );
    expect(alerts.where((a) => a.id.startsWith('price:')), isEmpty);
  });

  test('goal milestones fire at 80 and 100', () {
    final goals = [
      const Goal(
        id: 7,
        goalText: 'Stack sats',
        targetAssetSymbol: 'BTC',
        targetValueUsd: 10000,
      ),
    ];
    final at80 = evaluator.evaluate(
      holdings: holdings({'BTC': 0.08}),
      quotes: const {'BTC': 100000},
      goals: goals,
    );
    expect(at80.map((a) => a.id).toSet(), {'goal:7:80'});

    final at100 = evaluator.evaluate(
      holdings: holdings({'BTC': 0.1}),
      quotes: const {'BTC': 100000},
      goals: goals,
    );
    expect(at100.map((a) => a.id).toSet(), {'goal:7:80', 'goal:7:100'});
  });

  test('goal without symbol uses total portfolio mark', () {
    final goals = [
      const Goal(
        id: 3,
        goalText: 'Net worth',
        targetAssetSymbol: '',
        targetValueUsd: 10000,
      ),
    ];
    final alerts = evaluator.evaluate(
      holdings: holdings({'BTC': 0.05, 'ETH': 2}),
      quotes: const {'BTC': 100000, 'ETH': 2500},
      goals: goals,
    );
    // 5000 + 5000 = 10000 → 100%
    expect(alerts.map((a) => a.id).toSet(), {'goal:3:80', 'goal:3:100'});
  });

  test('drift fires when position USD moves >= driftPct', () {
    final alerts = evaluator.evaluate(
      holdings: holdings({'ETH': 2}),
      quotes: const {'ETH': 3000},
      goals: const [],
      previousPositionUsd: const {'ETH': 5000},
      driftPct: 10,
    );
    // 6000 vs 5000 = +20%
    expect(alerts.map((a) => a.id), contains('drift:ETH'));
  });

  test('same inputs produce identical alert ids (no random spam)', () {
    final goals = [
      const Goal(
        id: 1,
        goalText: 'BTC bag',
        targetAssetSymbol: 'BTC',
        targetValueUsd: 5000,
      ),
    ];
    List<AdvisorAlert> once() => evaluator.evaluate(
          holdings: holdings({'BTC': 0.1}),
          quotes: const {'BTC': 100000},
          goals: goals,
          previousQuotes: const {'BTC': 90000},
          previousPositionUsd: const {'BTC': 9000},
          priceMovePct: 5,
          driftPct: 10,
        );
    final a = once().map((e) => e.id).toList();
    final b = once().map((e) => e.id).toList();
    expect(a, b);
    expect(a.toSet(), containsAll(['price:BTC:10', 'goal:1:80', 'goal:1:100', 'drift:BTC']));
  });

  test('targetValueUsd <= 0 skips goal alerts', () {
    final alerts = evaluator.evaluate(
      holdings: holdings({'BTC': 1}),
      quotes: const {'BTC': 100000},
      goals: const [
        Goal(
          id: 9,
          goalText: 'soft goal',
          targetAssetSymbol: 'BTC',
          targetValueUsd: 0,
        ),
      ],
    );
    expect(alerts.where((a) => a.id.startsWith('goal:')), isEmpty);
  });
}

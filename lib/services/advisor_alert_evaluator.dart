import '../models/goal.dart';

/// A local advisor alert candidate (title/body for notification).
class AdvisorAlert {
  const AdvisorAlert({
    required this.id,
    required this.title,
    required this.body,
  });

  final String id;
  final String title;
  final String body;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AdvisorAlert &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          body == other.body;

  @override
  int get hashCode => Object.hash(id, title, body);
}

/// Pure rules for price / goal-milestone / drift alerts. No Flutter plugins.
class AdvisorAlertEvaluator {
  const AdvisorAlertEvaluator();

  /// Evaluate holdings vs quotes/goals and optional previous snapshots.
  ///
  /// [holdings] keys are symbols; values must include `qty`.
  /// [quotes] is symbol → mark USD.
  List<AdvisorAlert> evaluate({
    required Map<String, Map<String, double>> holdings,
    required Map<String, double> quotes,
    required List<Goal> goals,
    Map<String, double>? previousQuotes,
    Map<String, double>? previousPositionUsd,
    double priceMovePct = 5,
    double driftPct = 10,
  }) {
    final out = <AdvisorAlert>[];
    final marks = _normalizeQuotes(quotes);
    final prevQuotes = previousQuotes == null ? null : _normalizeQuotes(previousQuotes);
    final prevPos = previousPositionUsd == null ? null : _normalizeQuotes(previousPositionUsd);

    if (prevQuotes != null && priceMovePct > 0) {
      for (final e in marks.entries) {
        final sym = e.key;
        final prev = prevQuotes[sym];
        if (prev == null || prev <= 0) continue;
        final pct = ((e.value - prev) / prev) * 100.0;
        final absPct = pct.abs();
        if (absPct < priceMovePct) continue;
        final bucket = (absPct / 5).floor() * 5;
        if (bucket < 5) continue;
        final dir = pct >= 0 ? 'up' : 'down';
        out.add(
          AdvisorAlert(
            id: 'price:$sym:$bucket',
            title: '$sym price $dir ${absPct.toStringAsFixed(1)}%',
            body:
                '$sym moved ${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}% '
                '(${prev.toStringAsFixed(2)} → ${e.value.toStringAsFixed(2)}). Advisory only.',
          ),
        );
      }
    }

    double portfolioMark = 0;
    final qtyBySym = <String, double>{};
    for (final e in holdings.entries) {
      final sym = e.key.trim().toUpperCase();
      if (sym.isEmpty || sym == 'USD') continue;
      final qty = e.value['qty'] ?? 0.0;
      if (qty <= 1e-12) continue;
      qtyBySym[sym] = qty;
      final mark = marks[sym];
      if (mark != null && mark > 0) {
        portfolioMark += qty * mark;
      }
    }

    for (final g in goals) {
      if (g.archived) continue;
      if (g.targetValueUsd <= 0) continue;
      final id = g.id;
      if (id == null) continue;
      final targetSym = g.targetAssetSymbol.trim().toUpperCase();
      double markValue;
      if (targetSym.isEmpty) {
        markValue = portfolioMark;
      } else {
        final qty = qtyBySym[targetSym] ?? 0.0;
        final px = marks[targetSym];
        if (px == null || px <= 0 || qty <= 0) continue;
        markValue = qty * px;
      }
      final ratio = markValue / g.targetValueUsd;
      if (ratio >= 1.0) {
        out.add(
          AdvisorAlert(
            id: 'goal:$id:100',
            title: 'Goal reached',
            body: '"${g.goalText}" hit 100% of \$${g.targetValueUsd.toStringAsFixed(0)} '
                '(mark \$${markValue.toStringAsFixed(0)}). Advisory only.',
          ),
        );
      }
      if (ratio >= 0.8) {
        out.add(
          AdvisorAlert(
            id: 'goal:$id:80',
            title: 'Goal milestone 80%',
            body: '"${g.goalText}" is at ${(ratio * 100).toStringAsFixed(0)}% of '
                '\$${g.targetValueUsd.toStringAsFixed(0)}. Advisory only.',
          ),
        );
      }
    }

    if (prevPos != null && driftPct > 0) {
      for (final e in qtyBySym.entries) {
        final sym = e.key;
        final px = marks[sym];
        if (px == null || px <= 0) continue;
        final newUsd = e.value * px;
        final oldUsd = prevPos[sym];
        if (oldUsd == null || oldUsd <= 0) continue;
        final pct = ((newUsd - oldUsd) / oldUsd) * 100.0;
        if (pct.abs() < driftPct) continue;
        out.add(
          AdvisorAlert(
            id: 'drift:$sym',
            title: '$sym position drift',
            body:
                '$sym USD value changed ${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}% '
                '(\$${oldUsd.toStringAsFixed(0)} → \$${newUsd.toStringAsFixed(0)}). Advisory only.',
          ),
        );
      }
    }

    return out;
  }

  static Map<String, double> _normalizeQuotes(Map<String, double> raw) {
    final out = <String, double>{};
    for (final e in raw.entries) {
      final sym = e.key.trim().toUpperCase();
      if (sym.isEmpty) continue;
      out[sym] = e.value;
    }
    return out;
  }
}

import 'dart:convert';

import '../models/goal.dart';
import 'database_service.dart';
import 'goals_database_service.dart';

/// Builds consultation-only portfolio context for the AI advisor system prompt.
class AdvisorContextBuilder {
  AdvisorContextBuilder({
    required DatabaseService db,
    required GoalsDatabaseService goals,
    Map<String, double> prices = const <String, double>{},
  })  : _db = db,
        _goals = goals,
        _prices = prices;

  final DatabaseService _db;
  final GoalsDatabaseService _goals;
  final Map<String, double> _prices;

  /// Serializes holdings + goals + optional mark prices.
  ///
  /// Portfolio shape: `[{ "BTC": { amount, avg_cost_basis_per_unit, mark_price_usd? } }]`.
  Future<Map<String, dynamic>> build() async {
    final holdings = await _db.computeHoldings();
    final portfolio = <Map<String, dynamic>>[];
    for (final entry in holdings.entries) {
      final sym = entry.key.trim().toUpperCase();
      if (sym.isEmpty || sym == 'USD') continue;
      final qty = entry.value['qty'] ?? 0.0;
      if (qty <= 1e-9) continue;
      final cost = entry.value['cost_basis'] ?? 0.0;
      final avg = qty > 0 ? cost / qty : 0.0;
      final mark = _lookupPrice(sym);
      final body = <String, dynamic>{
        'amount': qty,
        'avg_cost_basis_per_unit': avg,
        if (mark != null) 'mark_price_usd': mark,
      };
      portfolio.add(<String, dynamic>{sym: body});
    }

    final goals = await _goals.getAllGoals();
    return <String, dynamic>{
      'portfolio': portfolio,
      'goals': goals.map((Goal g) => g.toContextJson()).toList(),
      'last_updated': DateTime.now().toUtc().toIso8601String(),
    };
  }

  /// Prose consultation rules + JSON context. Tests decode from the first `{`.
  String toSystemPrompt(Map<String, dynamic> ctx) {
    final json = jsonEncode(ctx);
    return 'You are a financial consultation advisor for TableSalt. '
        'Provide analysis and suggestions only — never execute trades, '
        'never modify the ledger, and never claim you placed an order. '
        'The user confirms every action manually.\n\n'
        'Current portfolio context (JSON):\n$json';
  }

  double? _lookupPrice(String sym) {
    if (_prices.containsKey(sym)) return _prices[sym];
    final lower = sym.toLowerCase();
    if (_prices.containsKey(lower)) return _prices[lower];
    for (final e in _prices.entries) {
      if (e.key.toUpperCase() == sym) return e.value;
    }
    return null;
  }
}

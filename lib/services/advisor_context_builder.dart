import 'dart:convert';

import '../models/goal.dart';
import 'database_service.dart';
import 'goals_database_service.dart';

/// Builds consultation-only portfolio context for the AI advisor system prompt.
class AdvisorContextBuilder {
  AdvisorContextBuilder({
    required this._db,
    required this._goals,
    Map<String, double> prices = const <String, double>{},
    Map<String, int> priceAgeSeconds = const <String, int>{},
  })  : _prices = prices,
        _priceAgeSeconds = priceAgeSeconds;

  final DatabaseService _db;
  final GoalsDatabaseService _goals;
  final Map<String, double> _prices;
  final Map<String, int> _priceAgeSeconds;

  /// Serializes holdings + goals + optional mark prices / ages.
  ///
  /// Portfolio shape: `[{ "BTC": { amount, avg_cost_basis_per_unit, mark_price_usd?, price_age_seconds? } }]`.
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
      final age = _lookupAge(sym);
      final body = <String, dynamic>{
        'amount': qty,
        'avg_cost_basis_per_unit': avg,
        if (mark != null) 'mark_price_usd': mark,
        if (age != null) 'price_age_seconds': age,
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
        'Risk tolerance rules (each goal has its own risk_tolerance in the JSON):\n'
        '- conservative: prefer capital preservation; flag suggestions that widen '
        'risk or concentration meaningfully.\n'
        '- moderate: balanced; note tradeoffs between growth and drawdown risk.\n'
        '- aggressive: growth OK but still no auto-execute; flag extreme leverage '
        'or FOMO-driven ideas.\n\n'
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

  int? _lookupAge(String sym) {
    if (_priceAgeSeconds.containsKey(sym)) return _priceAgeSeconds[sym];
    final lower = sym.toLowerCase();
    if (_priceAgeSeconds.containsKey(lower)) return _priceAgeSeconds[lower];
    for (final e in _priceAgeSeconds.entries) {
      if (e.key.toUpperCase() == sym) return e.value;
    }
    return null;
  }
}

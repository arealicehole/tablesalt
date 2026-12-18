import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tablesalt/models/goal.dart';
import 'package:tablesalt/services/advisor_context_builder.dart';
import 'package:tablesalt/services/database_service.dart';
import 'package:tablesalt/services/goals_database_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<(DatabaseService db, GoalsDatabaseService goals, Database raw)> _seed() async {
    final raw = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1),
    );
    final db = await DatabaseService.forTesting(raw);
    await db.insertTransaction(
      timestamp: '2026-01-01 10:00:00',
      txnType: 'Buy',
      fromAsset: 'USD',
      fromAmount: 1000,
      toAsset: 'BTC',
      toAmount: 0.01,
      feeUsd: 0,
      notes: 'test',
    );
    final goals = GoalsDatabaseService(db);
    return (db, goals, raw);
  }

  test('AdvisorContextBuilder serializes holdings + goals + prices', () async {
    final (db, goals, raw) = await _seed();
    await goals.saveGoal(
      Goal(
        goalText: 'Stack sats',
        targetAssetSymbol: 'BTC',
        targetValueUsd: 10000,
        riskTolerance: RiskTolerance.conservative,
      ),
    );

    final builder = AdvisorContextBuilder(
      db: db,
      goals: goals,
      prices: const {'BTC': 100000.0},
      priceAgeSeconds: const {'BTC': 12},
    );
    final ctx = await builder.build();
    expect(ctx['last_updated'], isA<String>());
    final portfolio = ctx['portfolio'] as List;
    expect(portfolio, isNotEmpty);
    final btc = portfolio.cast<Map>().firstWhere((e) => e.containsKey('BTC'));
    expect(btc['BTC']['amount'], closeTo(0.01, 1e-9));
    expect(btc['BTC']['avg_cost_basis_per_unit'], closeTo(100000.0, 1e-6));
    expect(btc['BTC']['mark_price_usd'], 100000.0);
    expect(btc['BTC']['price_age_seconds'], 12);
    final g = (ctx['goals'] as List).single as Map;
    expect(g['goal_text'], 'Stack sats');
    expect(g['target_asset_symbol'], 'BTC');
    expect(g['risk_tolerance'], 'conservative');

    final prompt = builder.toSystemPrompt(ctx);
    expect(prompt, contains('consultation'));
    expect(prompt, contains('never execute'));
    expect(prompt, contains('risk_tolerance'));
    expect(prompt, contains('conservative'));
    expect(prompt, contains('capital preservation'));
    final decoded = jsonDecode(prompt.substring(prompt.indexOf('{')));
    expect(decoded['portfolio'], isA<List>());

    await raw.close();
  });

  test('toSystemPrompt includes rules for all risk tolerances', () async {
    final (db, goals, raw) = await _seed();
    final builder = AdvisorContextBuilder(db: db, goals: goals);
    final prompt = builder.toSystemPrompt(await builder.build());
    expect(prompt, contains('conservative'));
    expect(prompt, contains('capital preservation'));
    expect(prompt, contains('moderate'));
    expect(prompt, contains('balanced'));
    expect(prompt, contains('aggressive'));
    expect(prompt, contains('growth'));
    expect(prompt, contains('no auto-execute'));
    expect(prompt, contains('risk_tolerance'));
    await raw.close();
  });

  test('omits price_age_seconds when unknown', () async {
    final (db, goals, raw) = await _seed();
    final builder = AdvisorContextBuilder(
      db: db,
      goals: goals,
      prices: const {'BTC': 50000.0},
    );
    final ctx = await builder.build();
    final btc = (ctx['portfolio'] as List).cast<Map>().firstWhere((e) => e.containsKey('BTC'));
    expect(btc['BTC'].containsKey('price_age_seconds'), isFalse);
    await raw.close();
  });
}

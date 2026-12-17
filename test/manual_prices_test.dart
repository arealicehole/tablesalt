import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:tablesalt/services/database_service.dart' as ts;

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

  test('persistPrices + getManualPrices round-trip uppercase symbols', () async {
    await db.persistPrices(<String, double>{'gold': 2725.5, 'IAG': 0.05});
    final map = await db.getManualPrices();
    expect(map['GOLD'], closeTo(2725.5, 1e-6));
    expect(map['IAG'], closeTo(0.05, 1e-9));
  });

  test('getPriceRows includes held symbols even before persist', () async {
    await db.insertTransaction(
      timestamp: '2026-01-01 10:00:00',
      txnType: 'Buy',
      fromAsset: 'USD',
      fromAmount: 100,
      toAsset: 'SILVER',
      toAmount: 5,
    );
    final rows = await db.getPriceRows();
    expect(rows.any((r) => r['symbol'] == 'SILVER'), isTrue);
  });

  test('persist updates existing row', () async {
    await db.persistPrices(<String, double>{'BTC': 1});
    await db.persistPrices(<String, double>{'BTC': 90000});
    final map = await db.getManualPrices();
    expect(map['BTC'], closeTo(90000, 1e-6));
  });
}

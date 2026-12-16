import 'dart:io';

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

  group('insertTransaction', () {
    test('records a buy transaction in USD-swap schema', () async {
      await db.insertTransaction(
        timestamp: '2026-12-14T12:00:00Z',
        txnType: 'Buy',
        fromAsset: 'USD',
        fromAmount: 50.0,
        toAsset: 'BTC',
        toAmount: 0.001,
      );
      final txns = await db.getTransactions();
      expect(txns.length, 1);
      expect(txns.first['txn_type'], 'Buy');
      expect(txns.first['to_asset'], 'BTC');
    });

    test('records a sell transaction', () async {
      await db.insertTransaction(
        timestamp: '2026-12-14T13:00:00Z',
        txnType: 'Sell',
        fromAsset: 'ETH',
        fromAmount: 2.0,
        toAsset: 'USD',
        toAmount: 5000.0,
      );
      final txns = await db.getTransactions(symbol: 'ETH');
      expect(txns.length, 1);
      expect(txns.first['from_asset'], 'ETH');
    });

    test('computeHoldings derives qty and cost basis from full ledger', () async {
      // Two buys, one sell.
      await db.insertTransaction(timestamp: '2026-12-14T10:00Z', txnType: 'Buy', fromAsset: 'USD', fromAmount: 30, toAsset: 'SOL', toAmount: 0.5);
      await db.insertTransaction(timestamp: '2026-12-14T11:00Z', txnType: 'Buy', fromAsset: 'USD', fromAmount: 70, toAsset: 'SOL', toAmount: 1.0);
      // Sell 0.3 SOL for $80 USD proceeds.
      await db.insertTransaction(timestamp: '2026-12-14T12:00Z', txnType: 'Sell', fromAsset: 'SOL', fromAmount: 0.3, toAsset: 'USD', toAmount: 80);

      final holdings = await db.computeHoldings();
      expect(holdings.containsKey('SOL'), isTrue);
      // Net qty should be 1.2 SOL (0.5 + 1.0 - 0.3).
      expect((holdings['SOL']!['qty'] ?? 0), closeTo(1.2, 1e-6));
    });

    test('getAssetSymbols returns distinct non-fiat symbols', () async {
      await db.insertTransaction(timestamp: '2026-12-14T10:00Z', txnType: 'Buy', fromAsset: 'USD', fromAmount: 10, toAsset: 'ADA', toAmount: 5);
      await db.insertTransaction(timestamp: '2026-12-14T10:30Z', txnType: 'Swap', fromAsset: 'ADA', fromAmount: 2, toAsset: 'DASH', toAmount: 0.05);

      final symbols = await db.getAssetSymbols();
      expect(symbols.contains('ADA'), isTrue);
      expect(symbols.contains('DASH'), isTrue);
      expect(symbols.contains('USD'), isFalse);
    });
  });

  group('importFromJson', () {
    test('throws on missing file', () async {
      await expectLater(
        db.importFromJson('/nonexistent/path.json'),
        throwsA(isA<ts.DatabaseException>()),
      );
    });

    test('returns 0 for invalid structure (no assets key)', () async {
      // Write a temp file with wrong structure.
      final tempFile = '${(await _tempDir()).path}/bad.json';
      await _writeTempFile(tempFile, '{"not_assets": []}');
      final count = await db.importFromJson(tempFile);
      expect(count, 0);
    });
  });

  group('setAssetType (TSALT-2 asset-type editor)', () {
    test('upserts an asset type override that getAssetTypes reflects', () async {
      // Register via a transaction first, so the symbol exists in the registry.
      await db.insertTransaction(
        timestamp: '2026-12-14T10:00Z',
        txnType: 'Buy',
        fromAsset: 'USD',
        fromAmount: 100,
        toAsset: 'IAG',
        toAmount: 50,
      );

      // Default registration is crypto.
      var types = await db.getAssetTypes();
      expect(types['IAG'], 'crypto');

      // Editor promotes it to a stock.
      await db.setAssetType('IAG', 'stock');
      types = await db.getAssetTypes();
      expect(types['IAG'], 'stock');

      // And demotes an existing one (idempotent upsert, no duplicate row).
      await db.setAssetType('iag', 'metal');
      types = await db.getAssetTypes();
      final matches = types.entries.where((e) => e.key == 'IAG').toList();
      expect(matches.length, 1);
      expect(types['IAG'], 'metal');

      // Unknown symbols are normalized: uppercased and trimmed.
      await db.setAssetType(' aapl ', 'stock');
      types = await db.getAssetTypes();
      expect(types['AAPL'], 'stock');
    });
  });

  group('swap handling', () {
    test('computeHoldings transfers cost basis on swap', () async {
      // Buy 10 SOL for $100.
      await db.insertTransaction(timestamp: '2026-12-14T10:00Z', txnType: 'Buy', fromAsset: 'USD', fromAmount: 100, toAsset: 'SOL', toAmount: 10);
      // Swap 5 SOL -> ADA (cost basis transfers out of SOL).
      await db.insertTransaction(timestamp: '2026-12-14T10:30Z', txnType: 'Swap', fromAsset: 'SOL', fromAmount: 5, toAsset: 'ADA', toAmount: 20);

      final holdings = await db.computeHoldings();
      // Remaining SOL qty should be 5; ADA cost basis should reflect the transferred $50.
      expect((holdings['SOL']!['qty'] ?? 0), closeTo(5, 1e-6));
      expect((holdings['ADA']!['cost_basis'] ?? 0), closeTo(50, 1e-6));
    });
  });

  group('deposit handling', () {
    test('computeHoldings adds quantity with zero cost for deposits', () async {
      await db.insertTransaction(timestamp: '2026-12-14T10:00Z', txnType: 'Deposit / Airdrop / Receive', toAsset: 'DOGE', toAmount: 100);

      final holdings = await db.computeHoldings();
      expect((holdings['DOGE']!['qty'] ?? 0), closeTo(100, 1e-6));
      expect((holdings['DOGE']!['cost_basis'] ?? 0), closeTo(0, 1e-6));
    });
  });
}

// Helpers for temp file operations in tests.
Future<Directory> _tempDir() => Directory.systemTemp.createTemp('ts_test');
Future<void> _writeTempFile(String path, String content) async {
  final f = File(path);
  await f.writeAsString(content);
}

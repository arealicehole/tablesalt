import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting, debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Thrown when the local database fails to open or a query errors.
class DatabaseException implements Exception {
  const DatabaseException(this.message);
  final String message;
  @override
  String toString() => 'DatabaseException: $message';
}

/// Owns the on-device TableSalt database.
///
/// v1.4.0 adopts the WEB APP's USD-swap ledger schema verbatim:
///   transactions(id, timestamp, txn_type, from_asset, from_amount,
///                to_asset, to_amount, fee_usd, notes)
/// Holdings are DERIVED by replaying the full ledger (computeHoldings(),
/// same semantics as app.py compute_portfolio()) — there is no stored
/// quantity/cost_basis column, so ledger and holdings can never disagree.
class DatabaseService {
  final Database _db;

  DatabaseService._(this._db);

  /// Underlying sqflite handle (goals CRUD + tests). Prefer typed methods when available.
  Database get sqfliteDb => _db;

  /// Ensures assets/prices/goals/transactions schema. Safe to call repeatedly.
  Future<void> ensureSchema() => _ensureSchema();

  /// Test-only: wraps an already-open database (in-memory or custom path).
  @visibleForTesting
  static Future<DatabaseService> forTesting(Database db) async {
    final svc = DatabaseService._(db);
    await svc._ensureSchema();
    return svc;
  }

  /// Opens the TableSalt database inside the app's documents directory.
  static Future<DatabaseService> open() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final dbPath = p.join(dir.path, 'tablesalt.db');
      final db = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(version: 1),
      );
      return DatabaseService._(db);
    } catch (e) {
      throw DatabaseException('Could not open local database: $e');
    }
  }

  Future<void> _ensureSchema() async {
    // Asset registry (symbol/name/type only — quantities are derived).
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS assets ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      "symbol TEXT NOT NULL UNIQUE, "
      "name TEXT NOT NULL DEFAULT '', "
      "type TEXT NOT NULL DEFAULT 'crypto')",
    );

    // Web-parity price store (manual overrides + last live snapshot).
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS prices ('
      'symbol TEXT PRIMARY KEY, '
      'current_price_usd REAL DEFAULT 0, '
      'updated_at TEXT)',
    );

    // Advisor goals (Slice 1) — always ensure before early returns below.
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS goals ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'goal_text TEXT NOT NULL, '
      "target_asset_symbol TEXT NOT NULL DEFAULT '', "
      'target_value_usd REAL NOT NULL DEFAULT 0, '
      'deadline_date TEXT, '
      "risk_tolerance TEXT NOT NULL DEFAULT 'moderate', "
      'archived INTEGER NOT NULL DEFAULT 0)',
    );

    // Advisor multi-session chat (TSALT-5) — ensure before early returns.
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS advisor_chat_sessions ('
      'id TEXT PRIMARY KEY, '
      "title TEXT NOT NULL DEFAULT '', "
      'updated_at TEXT NOT NULL, '
      'created_at TEXT NOT NULL)',
    );
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS advisor_chat_messages ('
      'id TEXT PRIMARY KEY, '
      'session_id TEXT NOT NULL, '
      'role TEXT NOT NULL, '
      'text TEXT NOT NULL, '
      'is_error INTEGER NOT NULL DEFAULT 0, '
      'created_at TEXT NOT NULL, '
      'sort_index INTEGER NOT NULL DEFAULT 0)',
    );
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS advisor_chat_meta ('
      'key TEXT PRIMARY KEY, '
      'value TEXT)',
    );

    final txnCols = await _db.rawQuery('PRAGMA table_info(transactions)');
    if (txnCols.isEmpty) {
      await _createLedgerTable();
      return;
    }
    final colNames = txnCols.map((c) => '${c['name']}').toSet();
    if (!colNames.contains('txn_type')) {
      // Legacy native v1 schema (asset_id/type/quantity/price_usd): migrate.
      await _migrateLegacyTransactions();
    }
  }

  Future<void> _createLedgerTable() async {
    await _db.execute(
      'CREATE TABLE IF NOT EXISTS transactions ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      "timestamp TEXT NOT NULL, "
      "txn_type TEXT NOT NULL, "
      'from_asset TEXT, '
      'from_amount REAL DEFAULT 0, '
      'to_asset TEXT, '
      'to_amount REAL DEFAULT 0, '
      'fee_usd REAL DEFAULT 0, '
      'notes TEXT)',
    );
  }

  /// Shared SQL for the v1.4 USD-swap ledger table (used by fresh create + migration).
  static const String _ledgerCreateSql =
      'CREATE TABLE IF NOT EXISTS transactions ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      "timestamp TEXT NOT NULL, "
      "txn_type TEXT NOT NULL, "
      'from_asset TEXT, '
      'from_amount REAL DEFAULT 0, '
      'to_asset TEXT, '
      'to_amount REAL DEFAULT 0, '
      'fee_usd REAL DEFAULT 0, '
      'notes TEXT)';

  /// Converts legacy native buy/sell rows into the ledger schema.
  Future<void> _migrateLegacyTransactions() async {
    // Check if there's a legacy transactions table to migrate from.
    final hasLegacy = await _db.rawQuery(
      "SELECT COUNT(*) AS n FROM sqlite_master WHERE type='table' AND name='transactions_legacy'",
    );
    if (hasLegacy.isEmpty || (_num(hasLegacy.first['n']).toInt() == 0)) {
      // No legacy table yet — just create the new ledger schema.
      await _createLedgerTable();
      return;
    }

    final unresolved = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM transactions_legacy t '
      'WHERE t.asset_id IS NOT NULL AND t.asset_id NOT IN (SELECT id FROM assets)',
    );
    final skipped = (_num(unresolved.first['n'])).toInt();

    await _db.transaction<void>((txn) async {
      await txn.execute('ALTER TABLE transactions RENAME TO transactions_legacy');
      await txn.execute(_ledgerCreateSql);
      
      // Buy rows: USD spent -> asset received. Skip unresolved symbols.
      await txn.execute(
        "INSERT INTO transactions (timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes) "
        "SELECT timestamp, 'Buy', 'USD', quantity * price_usd, "
        "(SELECT UPPER(symbol) FROM assets a WHERE a.id = t.asset_id), quantity, 0, COALESCE(notes, '') "
        "FROM transactions_legacy t WHERE LOWER(t.type) != 'sell' AND t.asset_id IN (SELECT id FROM assets)",
      );
      
      // Sell rows: asset sent -> USD proceeds. Skip unresolved symbols.
      await txn.execute(
        "INSERT INTO transactions (timestamp, txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes) "
        "SELECT timestamp, 'Sell', "
        "(SELECT UPPER(symbol) FROM assets a WHERE a.id = t.asset_id), quantity, 'USD', quantity * price_usd, 0, COALESCE(notes, '') "
        "FROM transactions_legacy t WHERE LOWER(t.type) = 'sell' AND t.asset_id IN (SELECT id FROM assets)",
      );
      
      await txn.execute('DROP TABLE transactions_legacy');
    });

    if (skipped > 0) {
      debugPrint('[TableSalt] Legacy migration: skipped $skipped row(s) with unresolved asset_id.');
    }
  }

  // ------------------------------------------------------------ transactions

  /// Full transaction ledger, newest first. Optionally filtered by symbol
  /// (matches from_asset/to_asset) and/or txn_type (exact match).
  Future<List<Map<String, Object?>>> getTransactions({String? symbol, String? txnType}) async {
    await _ensureSchema();
    final whereParts = <String>[];
    final args = <Object?>[];

    if (symbol != null && symbol.trim().isNotEmpty) {
      whereParts.add("UPPER(COALESCE(from_asset, '')) = ? OR UPPER(COALESCE(to_asset, '')) = ?");
      args.addAll(<String>[symbol.trim().toUpperCase(), symbol.trim().toUpperCase()]);
    }
    if (txnType != null && txnType.trim().isNotEmpty) {
      whereParts.add('txn_type = ?');
      args.add(txnType);
    }

    final whereClause = whereParts.isEmpty ? null : '(${whereParts.join(' AND ')})';
    // OR within a symbol clause needs parens; wrap it.
    String? finalWhere = whereClause;
    if (symbol != null && symbol.trim().isNotEmpty) {
      // Already parenthesized in the parts above when combined with txnType.
      finalWhere = whereParts.length == 1 ? whereClause : '(${whereParts.first}) AND ${whereParts[1]}';
    }

    return _db.query(
      'transactions',
      where: finalWhere,
      whereArgs: args.isEmpty ? null : args.where((a) => a != null).toList(),
      orderBy: 'timestamp DESC, id ASC',
    );
  }

  /// Full ledger in chronological order for analytics replay (web `core.py` parity).
  Future<List<Map<String, Object?>>> getLedgerAsc() async {
    await _ensureSchema();
    return _db.query('transactions', orderBy: 'timestamp ASC, id ASC');
  }

  /// Distinct non-fiat symbols seen in the ledger (for form dropdowns).
  Future<List<String>> getAssetSymbols() async {
    await _ensureSchema();
    final rows = await _db.rawQuery(
      "SELECT DISTINCT UPPER(sym) AS s FROM ("
      '  SELECT from_asset AS sym FROM transactions WHERE from_asset IS NOT NULL AND from_asset != \'USD\' '
      '  UNION ALL '
      '  SELECT to_asset AS sym FROM transactions WHERE to_asset IS NOT NULL AND to_asset != \'USD\''
      ') WHERE s IS NOT NULL AND TRIM(s) != \'\' ORDER BY s ASC',
    );
    return rows.map((r) => '${r['s']}').toList();
  }

  /// Uppercase symbol -> asset type from the assets registry (default `crypto`).
  Future<Map<String, String>> getAssetTypes() async {
    await _ensureSchema();
    final rows = await _db.query('assets', columns: <String>['symbol', 'type']);
    final out = <String, String>{};
    for (final r in rows) {
      final sym = '${r['symbol']}'.trim().toUpperCase();
      if (sym.isEmpty) continue;
      final t = '${r['type']}'.trim().toLowerCase();
      out[sym] = t.isEmpty ? 'crypto' : t;
    }
    return out;
  }

  /// Inserts one ledger transaction (web-app signature). Returns the row id.
  Future<int> insertTransaction({
    required String timestamp,
    required String txnType,
    String? fromAsset,
    double fromAmount = 0,
    String? toAsset,
    double toAmount = 0,
    double feeUsd = 0,
    String notes = '',
  }) async {
    await _ensureSchema();
    final normTs = normalizeTimestamp(timestamp);
    // Mirror app.py add_new_asset_if_needed for unseen symbols.
    if (toAsset != null && toAsset.trim().isNotEmpty && toAsset != 'USD') {
      await registerAsset(symbol: toAsset, type: 'crypto');
    }
    return _db.insert('transactions', <String, Object?>{
      'timestamp': normTs,
      'txn_type': txnType,
      'from_asset': fromAsset,
      'from_amount': fromAmount,
      'to_asset': toAsset,
      'to_amount': toAmount,
      'fee_usd': feeUsd,
      'notes': notes.trim(),
    });
  }

  Future<void> registerAsset({required String symbol, String type = 'crypto', String? name}) async {
    await _ensureSchema();
    final sym = symbol.trim().toUpperCase();
    if (sym.isEmpty || sym == 'USD') return;
    final existing = await _db.query('assets', where: 'symbol = ?', whereArgs: <Object>[sym]);
    if (existing.isNotEmpty) return;
    await _db.insert('assets', <String, Object?>{
      'symbol': sym,
      'name': name ?? sym,
      'type': type,
    });
  }

  /// TSALT-2 in-app asset-type editor: upsert the classification for a symbol.
  /// Normalizes to UPPERCASE (matching getAssetTypes' keying) and inserts the
  /// registry row when missing, so Frank can classify holdings before any trade.
  Future<void> setAssetType(String symbol, String type) async {
    await _ensureSchema();
    final sym = symbol.trim().toUpperCase();
    if (sym.isEmpty || sym == 'USD') return;
    final t = type.trim().toLowerCase();
    final normalized = const <String>{'crypto', 'stock', 'metal'}.contains(t) ? t : 'crypto';
    final existing = await _db.query('assets', where: 'symbol = ?', whereArgs: <Object>[sym]);
    if (existing.isNotEmpty) {
      await _db.update(
        'assets',
        <String, Object?>{'type': normalized},
        where: 'symbol = ?',
        whereArgs: <Object>[sym],
      );
      return;
    }
    await _db.insert('assets', <String, Object?>{
      'symbol': sym,
      'name': sym,
      'type': normalized,
    });
  }

  Future<void> deleteTransaction(int id) async {
    await _ensureSchema();
    await _db.delete('transactions', where: 'id = ?', whereArgs: <Object>[id]);
  }

  // ---------------------------------------------------------------- holdings

  /// DERIVED holdings replaying the full ledger — same semantics as app.py
  /// compute_portfolio(): Buy adds basis, Sell removes at avg unit cost,
  /// Swap transfers basis, deposits add quantity with zero basis.
  Future<Map<String, Map<String, double>>> computeHoldings() async {
    final txns = await _db.query('transactions', orderBy: 'timestamp ASC, id ASC');
    final holdings = <String, Map<String, double>>{};

    void ensure(String? sym) {
      if (sym == null || sym.isEmpty) return;
      holdings.putIfAbsent(sym, () => <String, double>{'qty': 0.0, 'cost_basis': 0.0});
    }

    for (final row in txns) {
      ensure(row['from_asset'] as String?);
      ensure(row['to_asset'] as String?);
    }

    Map<String, double> hold(String sym) => holdings[sym]!;

    for (final row in txns) {
      final tt = '${row['txn_type']}';
      final fa = row['from_asset'] as String?;
      final ta = row['to_asset'] as String?;
      final faAmt = _num(row['from_amount']);
      final taAmt = _num(row['to_amount']);
      final fee = _num(row['fee_usd']);

      if (tt == 'Buy' || tt == 'Buy with USD') {
        if (ta == null) continue;
        final h = hold(ta);
        h['qty'] = h['qty']! + taAmt;
        h['cost_basis'] = h['cost_basis']! + faAmt + fee;
      } else if (tt == 'Sell' || tt == 'Sell for USD') {
        if (fa == null) continue;
        final hf = hold(fa);
        final qty = hf['qty'] ?? 0.0;
        if (qty > 1e-12) {
          final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
          hf['qty'] = qty - faAmt;
          hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - unitCost * faAmt;
        }
      } else if (tt == 'Swap' || tt == 'Swap between assets') {
        var costTransferred = 0.0;
        if (fa != null) {
          final hf = hold(fa);
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            costTransferred = unitCost * faAmt;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - costTransferred;
          }
        }
        if (ta != null) {
          final ht = hold(ta);
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + costTransferred + fee;
        }
      } else if (tt == 'Spend') {
        if (fa != null && faAmt > 0) {
          final hf = hold(fa);
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - unitCost * faAmt;
          }
        }
      } else if (tt == 'Deposit / Airdrop / Receive') {
        // Web behavior: legacy deposit rows add quantity with zero basis,
        // or reduce a held asset when from_asset is set (Spend-style).
        if (fa != null && faAmt > 0) {
          final hf = hold(fa);
          final qty = hf['qty'] ?? 0.0;
          if (qty > 1e-12) {
            final unitCost = (hf['cost_basis'] ?? 0.0) / qty;
            hf['qty'] = qty - faAmt;
            hf['cost_basis'] = (hf['cost_basis'] ?? 0.0) - unitCost * faAmt;
          }
        } else if (fa == null && ta != null) {
          final ht = hold(ta);
          ht['qty'] = (ht['qty'] ?? 0.0) + taAmt;
          ht['cost_basis'] = (ht['cost_basis'] ?? 0.0) + fee;
        }
      }
    }

    holdings.removeWhere((_, h) => (h['qty'] ?? 0.0) <= 1e-9);
    return holdings;
  }

  static double _num(Object? v) =>
      v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;

  /// Canonicalizes any timestamp variant to local-naive 'YYYY-MM-DD HH:MM:SS'.
  /// The web app stores naive local stamps and displays them as-is; keeping the
  /// whole transactions.timestamp column in ONE format family makes TEXT
  /// ordering correct (mixing ' ' and 'T' separators breaks lexicographic sort)
  /// while preserving Frank's dates exactly as the web app shows them.
  static String normalizeTimestamp(String ts) {
    final s = ts.trim();
    if (s.isEmpty) return _fmtLocal(DateTime.now());
    DateTime? dt;
    try {
      // Already ISO-8601 with zone info -> convert to local wall time.
      if (s.contains('T')) dt = DateTime.parse(s);
      // Naive stamp ('YYYY-MM-DD HH:MM[:SS]') -> parse in local tz, re-format canonically.
      else dt = DateTime.tryParse(s.replaceFirst(' ', 'T'));
    } catch (_) {
      return s;
    }
    if (dt == null) return s;
    return _fmtLocal(dt);
  }

  static String _fmtLocal(DateTime dt) {
    final l = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
  }

  // ------------------------------------------------------------------ import

  /// Imports a TableSalt backup JSON in the web USD-swap ledger format.
  /// The entire file is imported inside ONE db transaction; helper keys
  /// (like `symbol`) are stripped before insertion so sqflite never sees
  /// unknown columns. Returns rows inserted.
  Future<int> importFromJson(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw DatabaseException('File not found: $filePath');

    Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } catch (e) {
      throw DatabaseException('Invalid JSON: $e');
    }
    if (decoded is! Map<String, dynamic>) throw DatabaseException('Invalid backup format');

    final rawTxns = decoded['transactions'];
    if (rawTxns is! List || rawTxns.isEmpty) return 0;

    var imported = 0;
    await _db.transaction<void>((txn) async {
      for (final row in rawTxns) {
        if (row is! Map<String, dynamic>) continue;

        // Legacy native format (asset_id + type/quantity/price_usd [+ symbol
        // helper key]) -> convert to a ledger row so old export files import.
        if (!row.containsKey('txn_type')) {
          final ok = await _insertLegacyNativeRow(txn, row);
          if (ok) imported++;
          continue;
        }

        // Web USD-swap ledger format: strip helper keys that aren't columns.
        final clean = Map<String, Object?>.from(row)..removeWhere((k, _) => k == 'id');
        await _ensureAssetRegisteredIn(txn, clean['from_asset']);
        await _ensureAssetRegisteredIn(txn, clean['to_asset']);
        clean['timestamp'] = normalizeTimestamp('${clean['timestamp']}');
        await txn.insert('transactions', clean);
        imported++;
      }
    });
    return imported;
  }

  /// Converts one legacy native buy/sell leg row into a ledger transaction.
  Future<bool> _insertLegacyNativeRow(Transaction txn, Map<String, dynamic> row) async {
    final isSell = '${row['type']}'.toLowerCase() == 'sell';
    final qty = _num(row['quantity']);
    final price = _num(row['price_usd']);

    // Resolve the symbol: helper key first, then asset_id lookup.
    String? symbol = row['symbol'] == null ? null : '${row['symbol']}'.trim().toUpperCase();
    if (symbol == null && row['asset_id'] != null) {
      final rows = await txn.query('assets', where: 'id = ?', whereArgs: <Object>[row['asset_id'] as int]);
      if (rows.isNotEmpty) symbol = '${rows.first['symbol']}'.trim().toUpperCase();
    }
    if (symbol == null || symbol.isEmpty) return false;

    await _ensureAssetRegisteredIn(txn, isSell ? symbol : 'USD');
    await _ensureAssetRegisteredIn(txn, isSell ? 'USD' : symbol);
    await txn.insert('transactions', <String, Object?>{
      'timestamp': normalizeTimestamp('${row['timestamp']}'),
      'txn_type': isSell ? 'Sell' : 'Buy',
      // Sell: asset -> USD proceeds. Buy: USD cost -> asset qty.
      'from_asset': isSell ? symbol : 'USD',
      'from_amount': isSell ? qty : qty * price,
      'to_asset': isSell ? 'USD' : symbol,
      'to_amount': isSell ? qty * price : qty,
      'fee_usd': 0.0,
      'notes': row['notes'] == null ? '' : '${row['notes']}',
    });
    return true;
  }

  Future<void> _ensureAssetRegisteredIn(Transaction txn, Object? sym) async {
    if (sym == null) return;
    final s = '$sym'.trim().toUpperCase();
    if (s.isEmpty || s == 'USD') return;
    final existing = await txn.query('assets', where: 'symbol = ?', whereArgs: <Object>[s]);
    if (existing.isNotEmpty) return;
    await txn.insert('assets', <String, Object?>{'symbol': s, 'name': s, 'type': 'crypto'});
  }

  /// Last-known / manual USD prices keyed by UPPERCASE symbol (web `get_manual_prices`).
  Future<Map<String, double>> getManualPrices() async {
    await _ensureSchema();
    final rows = await _db.query('prices');
    final out = <String, double>{};
    for (final r in rows) {
      final sym = '${r['symbol']}'.toUpperCase();
      out[sym] = _num(r['current_price_usd']);
    }
    return out;
  }

  /// `updated_at` timestamps for stored prices (UPPERCASE symbol → UTC DateTime).
  Future<Map<String, DateTime>> getPriceUpdatedAt() async {
    await _ensureSchema();
    final rows = await _db.query('prices');
    final out = <String, DateTime>{};
    for (final r in rows) {
      final sym = '${r['symbol']}'.toUpperCase();
      final raw = r['updated_at'];
      if (raw == null || '$raw'.trim().isEmpty) continue;
      final dt = DateTime.tryParse('$raw');
      if (dt != null) out[sym] = dt.toUtc();
    }
    return out;
  }

  /// Upsert price map (web `persist_prices_to_db`). Keys normalized UPPERCASE.
  Future<void> persistPrices(Map<String, double> priceMap) async {
    await _ensureSchema();
    if (priceMap.isEmpty) return;
    final now = DateTime.now().toIso8601String();
    final batch = _db.batch();
    for (final e in priceMap.entries) {
      final sym = e.key.trim().toUpperCase();
      if (sym.isEmpty) continue;
      batch.insert(
        'prices',
        <String, Object?>{
          'symbol': sym,
          'current_price_usd': e.value,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Price rows for the Prices UI: union of held symbols + any stored prices.
  Future<List<Map<String, Object?>>> getPriceRows() async {
    await _ensureSchema();
    final holdings = await computeHoldings();
    final stored = await _db.query('prices', orderBy: 'symbol ASC');
    final bySym = <String, Map<String, Object?>>{};
    for (final r in stored) {
      final sym = '${r['symbol']}'.toUpperCase();
      bySym[sym] = <String, Object?>{
        'symbol': sym,
        'current_price_usd': _num(r['current_price_usd']),
        'updated_at': r['updated_at'],
      };
    }
    for (final sym in holdings.keys) {
      bySym.putIfAbsent(
        sym,
        () => <String, Object?>{
          'symbol': sym,
          'current_price_usd': 0.0,
          'updated_at': null,
        },
      );
    }
    final keys = bySym.keys.toList()..sort();
    return keys.map((k) => bySym[k]!).toList();
  }

  Future<void> close() => _db.close();
}

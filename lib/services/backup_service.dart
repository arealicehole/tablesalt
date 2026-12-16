import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'database_service.dart';

/// Writes JSON/CSV backups to the temp directory and hands them to the OS
/// share sheet. API keys are NEVER included — this service only reads assets
/// + transactions from [DatabaseService].
class BackupService {
  const BackupService(this._db);

  final DatabaseService _db;

  /// Writes a JSON backup file and opens the share sheet. Returns the path.
  Future<String> exportJson() async {
    final transactions = await _db.getTransactions();
    // No API keys here — secrets live in secure storage only.
    final payload = <String, Object?>{
      'app': 'TableSalt',
      'exported_at_utc': DateTime.now().toUtc().toIso8601String(),
      'transactions': transactions,
    };
    return _writeAndShare(
      jsonEncode(payload),
      'tablesalt_backup.json',
    );
  }

  /// Writes a CSV backup file and opens the share sheet. Returns the path.
  Future<String> exportCsv() async {
    final transactions = await _db.getTransactions();

    // Holdings are derived from the ledger; compute them for the summary.
    final holdings = await _db.computeHoldings();

    final buffer = StringBuffer()
      ..writeln('# TableSalt backup — derived holdings (from full transaction ledger)')
      ..writeln('symbol,quantity,cost_basis');
    for (final entry in holdings.entries) {
      buffer.writeln('${entry.key},${entry.value['qty']},${entry.value['cost_basis']}');
    }
    buffer
      ..writeln()
      ..writeln('# TableSalt backup — full transaction ledger')
      ..writeln('id,timestamp,txn_type,from_asset,from_amount,to_asset,to_amount,fee_usd,notes');
    for (final row in transactions) {
      buffer.writeln([
        row['id'], row['timestamp'], row['txn_type'], row['from_asset'],
        row['from_amount'], row['to_asset'], row['to_amount'],
        row['fee_usd'], row['notes'] ?? '',
      ].map(_csvEscape).join(','));
    }

    return _writeAndShare(buffer.toString(), 'tablesalt_backup.csv');
  }

  Future<String> _writeAndShare(String content, String fileName) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsString(content);
    // share_plus 13.x API.
    await SharePlus.instance.share(ShareParams(files: <XFile>[XFile(file.path)]));
    return file.path;
  }

  /// Minimal CSV field escaping.
  static String _csvEscape(Object? value) {
    final s = value == null ? '' : '$value';
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }
}
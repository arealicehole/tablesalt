/// Client-side ledger filtering matching web `static/app.js` renderActivity().
class LedgerFilter {
  LedgerFilter._();

  /// Web `txKindClass`: buy/sell/swap/spend/deposit buckets.
  static String kindClass(String? txnType) {
    final t = (txnType ?? '').toLowerCase();
    if (t.startsWith('buy')) return 'buy';
    if (t.startsWith('sell')) return 'sell';
    if (t.startsWith('swap')) return 'swap';
    if (t.startsWith('spend')) return 'spend';
    return 'deposit';
  }

  /// [type] is the chip label (`Buy`, `Sell`, …) or null/`All` for no type filter.
  /// [asset] empty/null = all assets. [query] is case-insensitive substring.
  static List<Map<String, Object?>> apply(
    List<Map<String, Object?>> rows, {
    String? type,
    String? asset,
    String query = '',
  }) {
    final q = query.trim().toLowerCase();
    final assetSel = (asset == null || asset.trim().isEmpty) ? null : asset.trim().toUpperCase();
    final typeSel = (type == null || type.trim().isEmpty || type == 'All')
        ? null
        : kindClass(type);

    return rows.where((t) {
      if (typeSel != null) {
        if (kindClass('${t['txn_type']}') != typeSel) return false;
      }
      if (assetSel != null) {
        final fa = t['from_asset'] == null ? '' : '${t['from_asset']}'.toUpperCase();
        final ta = t['to_asset'] == null ? '' : '${t['to_asset']}'.toUpperCase();
        if (fa != assetSel && ta != assetSel) return false;
      }
      if (q.isNotEmpty) {
        final hay =
            '${t['txn_type']} ${t['from_asset'] ?? ''} ${t['to_asset'] ?? ''} ${t['notes'] ?? ''} ${t['timestamp'] ?? ''}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }
}

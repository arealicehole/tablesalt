import 'package:flutter_test/flutter_test.dart';

import 'package:tablesalt/services/ledger_filter.dart';

void main() {
  Map<String, Object?> tx({
    required String type,
    String? from,
    String? to,
    String notes = '',
    String ts = '2026-01-01 10:00:00',
  }) =>
      <String, Object?>{
        'txn_type': type,
        'from_asset': from,
        'to_asset': to,
        'notes': notes,
        'timestamp': ts,
        'from_amount': 1,
        'to_amount': 2,
      };

  final rows = <Map<String, Object?>>[
    tx(type: 'Buy', from: 'USD', to: 'BTC', notes: 'cold storage'),
    tx(type: 'Sell', from: 'BTC', to: 'USD'),
    tx(type: 'Swap', from: 'ETH', to: 'SOL', notes: 'rebalance'),
    tx(type: 'Spend', from: 'SOL', to: null, notes: 'coffee'),
    tx(type: 'Deposit / Airdrop / Receive', from: null, to: 'IAG', notes: 'airdrop'),
  ];

  test('type chip filters by web kind class', () {
    final buys = LedgerFilter.apply(rows, type: 'Buy');
    expect(buys.length, 1);
    expect(buys.first['txn_type'], 'Buy');

    final deposits = LedgerFilter.apply(rows, type: 'Deposit / Airdrop / Receive');
    expect(deposits.length, 1);
    expect(deposits.first['to_asset'], 'IAG');
  });

  test('asset filter matches from or to', () {
    final btc = LedgerFilter.apply(rows, asset: 'BTC');
    expect(btc.length, 2);
    expect(btc.every((t) => t['from_asset'] == 'BTC' || t['to_asset'] == 'BTC'), isTrue);
  });

  test('query matches notes / assets / type / timestamp haystack', () {
    final coffee = LedgerFilter.apply(rows, query: 'coffee');
    expect(coffee.length, 1);
    expect(coffee.first['txn_type'], 'Spend');

    final eth = LedgerFilter.apply(rows, query: 'eth');
    expect(eth.length, 1);
    expect(eth.first['txn_type'], 'Swap');
  });

  test('type + asset + query compose', () {
    final out = LedgerFilter.apply(rows, type: 'Buy', asset: 'BTC', query: 'cold');
    expect(out.length, 1);
    expect(out.first['notes'], 'cold storage');

    final none = LedgerFilter.apply(rows, type: 'Sell', asset: 'BTC', query: 'coffee');
    expect(none, isEmpty);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/ai_parse_service.dart';

void main() {
  group('normalizeTxn', () {
    test('Buy from usd/amount aliases', () {
      final t = AiParseService.normalizeTxn({
        'type': 'buy',
        'usd': 85,
        'symbol': 'ADA',
        'amount': 200,
        'fee': 0.5,
        'date': '2026-01-02',
      });
      expect(t, isNotNull);
      expect(t!['txn_type'], 'Buy');
      expect(t['from_asset'], 'USD');
      expect(t['from_amount'], 85);
      expect(t['to_asset'], 'ADA');
      expect(t['to_amount'], 200);
      expect(t['fee_usd'], 0.5);
      expect(t['date'], '2026-01-02');
    });

    test('rejects unknown type', () {
      expect(AiParseService.normalizeTxn({'txn_type': 'mint'}), isNull);
    });
  });

  group('extractJsonObject', () {
    test('strips fences and reads transactions array', () {
      const raw = '''```json
{"transactions":[{"txn_type":"Swap","from_asset":"ADA","from_amount":100,"to_asset":"IAG","to_amount":450}]}
```''';
      final parsed = AiParseService.extractJsonObject(raw);
      expect(parsed, isA<Map>());
      expect((parsed as Map)['transactions'], hasLength(1));
    });
  });
}

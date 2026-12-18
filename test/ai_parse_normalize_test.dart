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

  group('buildUserContent', () {
    test('emits one image_url part per screenshot plus combine instruction', () {
      final content = AiParseService.buildUserContent(
        text: '',
        images: const [
          AiParseImage(bytes: [1, 2, 3], mime: 'image/png', name: 'a.png'),
          AiParseImage(bytes: [4, 5], mime: 'image/jpeg', name: 'b.jpg'),
          AiParseImage(bytes: [6], mime: 'image/webp', name: 'c.webp'),
        ],
      );
      final imageParts = content.where((p) => p['type'] == 'image_url').toList();
      expect(imageParts, hasLength(3));
      expect(
        content.any(
          (p) =>
              p['type'] == 'text' &&
              '${p['text']}'.contains('Screenshot 1/3 (a.png)'),
        ),
        isTrue,
      );
      expect(
        content.any(
          (p) =>
              p['type'] == 'text' &&
              '${p['text']}'.contains('ALL 3 screenshots') &&
              '${p['text']}'.contains('Do not skip any image'),
        ),
        isTrue,
      );
    });
  });
}

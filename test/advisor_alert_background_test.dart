import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/advisor_alert_background.dart';
import 'package:tablesalt/services/price_service.dart';

void main() {
  group('advisor alert background constants', () {
    test('unique task name is tablesalt.advisorAlerts', () {
      expect(kAdvisorAlertsTaskName, 'tablesalt.advisorAlerts');
    });

    test('frequency is Android periodic minimum (15 min)', () {
      expect(kAdvisorAlertsFrequency, const Duration(minutes: 15));
    });
  });

  group('quotePricesUpper', () {
    test('maps lowercase keys to UPPERCASE prices', () {
      final quotes = <String, PriceQuote>{
        'btc': const PriceQuote(symbol: 'btc', price: 100.0, source: 'live', resolvedId: 'bitcoin'),
        'eth': const PriceQuote(symbol: 'eth', price: 50.5, source: 'live', resolvedId: 'ethereum'),
      };
      expect(quotePricesUpper(quotes), <String, double>{'BTC': 100.0, 'ETH': 50.5});
    });

    test('empty quotes → empty map', () {
      expect(quotePricesUpper(<String, PriceQuote>{}), isEmpty);
    });
  });

  group('positionUsdFromHoldings', () {
    test('multiplies qty × mark for held symbols', () {
      final holdings = <String, Map<String, double>>{
        'BTC': <String, double>{'qty': 2.0, 'cost_basis': 10.0},
        'ETH': <String, double>{'qty': 1.5, 'cost_basis': 5.0},
        'DUST': <String, double>{'qty': 0.0, 'cost_basis': 0.0},
      };
      final quotes = <String, double>{'BTC': 100.0, 'ETH': 40.0};
      expect(
        positionUsdFromHoldings(holdings: holdings, quotePrices: quotes),
        <String, double>{'BTC': 200.0, 'ETH': 60.0},
      );
    });

    test('skips symbols without a quote', () {
      final holdings = <String, Map<String, double>>{
        'BTC': <String, double>{'qty': 1.0, 'cost_basis': 1.0},
      };
      expect(
        positionUsdFromHoldings(holdings: holdings, quotePrices: <String, double>{}),
        isEmpty,
      );
    });
  });
}

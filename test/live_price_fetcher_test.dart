import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/live_price_fetcher.dart';
import 'package:tablesalt/services/price_service.dart';

void main() {
  test('quotesToAdvisorPrices ages live at 0 and manual from updatedAt', () {
    final fetchedAt = DateTime.utc(2026, 12, 18, 12);
    final mapped = quotesToAdvisorPrices(
      {
        'btc': const PriceQuote(
          symbol: 'btc',
          price: 100000,
          source: 'coingecko',
          resolvedId: 'bitcoin',
        ),
        'eth': const PriceQuote(
          symbol: 'eth',
          price: 3000,
          source: 'manual',
          resolvedId: 'db:eth',
        ),
        'dash': const PriceQuote(
          symbol: 'dash',
          price: 40,
          source: 'manual',
          resolvedId: 'db:dash',
        ),
      },
      fetchedAt: fetchedAt,
      updatedAt: {
        'ETH': fetchedAt.subtract(const Duration(hours: 2)),
      },
    );
    expect(mapped.prices['BTC'], 100000);
    expect(mapped.ages['BTC'], 0);
    expect(mapped.ages['ETH'], 7200);
    expect(mapped.ages['DASH'], 86400);
  });
}

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/price_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

void main() {
  test('CoinGecko keys results by input ticker, not coin id', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.coingecko.com/api/v3'));
    dio.httpClientAdapter = _FakeAdapter((opts) {
      expect(opts.path, '/simple/price');
      expect(opts.queryParameters['ids'], contains('iagon'));
      expect(opts.queryParameters['ids'], contains('monero'));
      // API returns coin-id keys — service must remap onto tickers.
      return ResponseBody.fromString(
        '{"iagon":{"usd":0.018},"monero":{"usd":357.0}}',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final svc = CoinGeckoPriceService(dio: dio);
    final quotes = await svc.fetchQuotes(['IAG', 'XMR']);

    expect(quotes.containsKey('iag'), isTrue, reason: 'must key by ticker iag');
    expect(quotes.containsKey('iagon'), isFalse, reason: 'must NOT key by coin id');
    expect(quotes['iag']!.price, closeTo(0.018, 1e-9));
    expect(quotes['iag']!.resolvedId, 'iagon');
    expect(quotes['iag']!.source, 'coingecko');
    expect(quotes['xmr']!.price, closeTo(357.0, 1e-9));
    expect(quotes['xmr']!.resolvedId, 'monero');

    final prices = await svc.fetchPrices(['IAG', 'XMR']);
    expect(prices['iag'], closeTo(0.018, 1e-9));
  });

  test('idOverrides win over static map', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.coingecko.com/api/v3'));
    dio.httpClientAdapter = _FakeAdapter((opts) {
      expect(opts.queryParameters['ids'], 'custom-iag-id');
      return ResponseBody.fromString(
        '{"custom-iag-id":{"usd":1.23}}',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final svc = CoinGeckoPriceService(
      dio: dio,
      idOverrides: <String, String>{'iag': 'custom-iag-id'},
    );
    final quotes = await svc.fetchQuotes(['IAG']);
    expect(quotes['iag']!.resolvedId, 'custom-iag-id');
    expect(quotes['iag']!.price, closeTo(1.23, 1e-9));
  });

  test('resolveCoinId prefers overrides', () {
    expect(resolveCoinId('IAG'), 'iagon');
    expect(resolveCoinId('IAG', overrides: {'iag': 'other-id'}), 'other-id');
  });

  test('decodeIdOverrides handles bad json', () {
    expect(decodeIdOverrides(null), isEmpty);
    expect(decodeIdOverrides('{bad'), isEmpty);
    expect(decodeIdOverrides('{"IAG":"iagon"}'), {'iag': 'iagon'});
  });
}

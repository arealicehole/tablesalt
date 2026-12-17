import 'dart:convert';

import 'package:dio/dio.dart';

/// Thrown when live prices cannot be fetched.
class PriceFetchException implements Exception {
  const PriceFetchException(this.message);

  final String message;

  @override
  String toString() => 'PriceFetchException: $message';
}

/// One priced symbol with enough metadata for the UI to verify the binding.
class PriceQuote {
  const PriceQuote({
    required this.symbol,
    required this.price,
    required this.source,
    required this.resolvedId,
    this.change24hPct,
  });

  /// User-facing ticker, lowercase (e.g. `iag`).
  final String symbol;

  /// USD price.
  final double price;

  /// `coingecko` | `alphavantage` | `metals` | `manual`
  final String source;

  /// Provider-native id (CoinGecko coin id, stock symbol, or metal code).
  final String resolvedId;

  /// Optional 24h percent change (CoinGecko `usd_24h_change`, AV change %).
  final double? change24hPct;
}

/// Abstraction over any price source so screens never touch dio directly.
abstract class PriceService {
  /// Returns a map of lowercase **user ticker** -> USD price for [symbols].
  Future<Map<String, double>> fetchPrices(List<String> symbols);
}

/// Well-known crypto ticker -> CoinGecko coin id map.
/// CoinGecko's /simple/price expects coin ids, NOT tickers.
final Map<String, String> kTickerToCoinId = <String, String>{
  'btc': 'bitcoin',
  'eth': 'ethereum',
  'sol': 'solana',
  'ada': 'cardano',
  'dot': 'polkadot',
  'matic': 'polygon-ecosystem-token',
  'doge': 'dogecoin',
  'xrp': 'ripple',
  'avax': 'avalanche-2',
  'link': 'chainlink',
  'uni': 'uniswap',
  'atom': 'cosmos',
  'ltc': 'litecoin',
  'bnb': 'binancecoin',
  'near': 'near',
  'apt': 'aptos',
  'arb': 'arbitrum',
  'op': 'optimism',
  'sui': 'sui',
  'pepe': 'pepe',
  'shib': 'shiba-inu',
  'pol': 'polygon-ecosystem-token',
  'ton': 'the-open-network',
  'trx': 'tron',
  'xmr': 'monero',
  'zec': 'zcash',
  'dash': 'dash',
  'akt': 'akash-network',
  'iag': 'iagon',
};

/// Resolves a user-entered ticker to a CoinGecko coin id.
/// [overrides] win over the static map. Falls back to lowercased ticker.
String resolveCoinId(String ticker, {Map<String, String>? overrides}) {
  final t = ticker.trim().toLowerCase();
  if (overrides != null) {
    final o = overrides[t];
    if (o != null && o.trim().isNotEmpty) return o.trim();
  }
  return kTickerToCoinId[t] ?? t;
}

/// Decode overrides JSON from secure storage. Invalid JSON → empty map.
Map<String, String> decodeIdOverrides(String? raw) {
  if (raw == null || raw.trim().isEmpty) return <String, String>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, String>{};
    return decoded.map((k, v) => MapEntry('$k'.toLowerCase(), '$v'.trim()));
  } catch (_) {
    return <String, String>{};
  }
}

/// Alpha Vantage free-tier implementation for stock quotes (requires API key).
/// Only call this for symbols whose asset type is `stock`.
class AlphaVantageStockService implements PriceService {
  AlphaVantageStockService({required this.apiKey, Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://www.alphavantage.co',
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
              ),
            );

  final String apiKey;
  final Dio _dio;

  @override
  Future<Map<String, double>> fetchPrices(List<String> symbols) async {
    final quotes = await fetchQuotes(symbols);
    return quotes.map((k, v) => MapEntry(k, v.price));
  }

  Future<Map<String, PriceQuote>> fetchQuotes(List<String> symbols) async {
    if (symbols.isEmpty) return const <String, PriceQuote>{};
    if (apiKey.trim().isEmpty) {
      throw const PriceFetchException(
        'Alpha Vantage API key not set. Open Settings and add your key.',
      );
    }
    final result = <String, PriceQuote>{};
    for (final symbol in symbols.take(5)) {
      final key = symbol.trim().toLowerCase();
      if (key.isEmpty) continue;
      try {
        final response = await _dio.get<dynamic>(
          '/query',
          queryParameters: <String, dynamic>{
            'function': 'GLOBAL_QUOTE',
            'symbol': symbol.trim().toUpperCase(),
            'apikey': apiKey.trim(),
          },
        );
        final data = response.data;
        if (data is Map && data['Global Quote'] is Map) {
          final quote = data['Global Quote'] as Map;
          final price = double.tryParse('${quote['05. price']}');
          if (price != null) {
            final chRaw = '${quote['10. change percent'] ?? ''}'.replaceAll('%', '').trim();
            final ch = double.tryParse(chRaw);
            result[key] = PriceQuote(
              symbol: key,
              price: price,
              source: 'alphavantage',
              resolvedId: symbol.trim().toUpperCase(),
              change24hPct: ch,
            );
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 1300));
      } on DioException catch (_) {
        continue;
      }
    }
    if (result.isEmpty) {
      throw const PriceFetchException(
        'Alpha Vantage returned no quotes. Check your API key and try again.',
      );
    }
    return result;
  }
}

/// Gold-API.com free implementation for precious metals (no API key required).
class MetalsPriceService implements PriceService {
  MetalsPriceService({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://api.gold-api.com',
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
              ),
            );

  final Dio _dio;

  static const Map<String, String> _symbolMap = <String, String>{
    'xau': '/price/XAU',
    'gold': '/price/XAU',
    'xag': '/price/XAG',
    'silver': '/price/XAG',
    'xpt': '/price/XPT',
    'platinum': '/price/XPT',
    'xpd': '/price/XPD',
    'palladium': '/price/XPD',
  };

  @override
  Future<Map<String, double>> fetchPrices(List<String> symbols) async {
    final quotes = await fetchQuotes(symbols);
    return quotes.map((k, v) => MapEntry(k, v.price));
  }

  Future<Map<String, PriceQuote>> fetchQuotes(List<String> symbols) async {
    if (symbols.isEmpty) return const <String, PriceQuote>{};
    final result = <String, PriceQuote>{};
    for (final symbol in symbols) {
      final key = symbol.trim().toLowerCase();
      final path = _symbolMap[key];
      if (path == null) continue;
      try {
        final response = await _dio.get<dynamic>(path);
        final data = response.data;
        if (data is Map && data['price'] != null) {
          final price = double.tryParse('${data['price']}');
          if (price != null) {
            final code = path.split('/').last;
            result[key] = PriceQuote(
              symbol: key,
              price: price,
              source: 'metals',
              resolvedId: code,
            );
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      } catch (_) {
        continue;
      }
    }
    return result;
  }
}

/// CoinGecko free-tier implementation (no API key required; optional demo key raises rate limits).
class CoinGeckoPriceService implements PriceService {
  CoinGeckoPriceService({Dio? dio, String? apiKey, Map<String, String>? idOverrides})
      : _apiKey = apiKey,
        _idOverrides = idOverrides ?? const <String, String>{},
        _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://api.coingecko.com/api/v3',
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 20),
                headers: <String, String>{'Accept': 'application/json'},
              ),
            );

  final Dio _dio;
  final String? _apiKey;
  final Map<String, String> _idOverrides;

  @override
  Future<Map<String, double>> fetchPrices(List<String> symbols) async {
    final quotes = await fetchQuotes(symbols);
    return quotes.map((k, v) => MapEntry(k, v.price));
  }

  /// Fetch quotes keyed by the **original user ticker** (lowercase), not coin id.
  Future<Map<String, PriceQuote>> fetchQuotes(List<String> symbols) async {
    if (symbols.isEmpty) return const <String, PriceQuote>{};

    final tickers = symbols
        .map((e) => e.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();

    for (final t in tickers) {
      final override = _idOverrides[t];
      if (override != null && override.trim().isNotEmpty) continue;
      if (kTickerToCoinId.containsKey(t)) continue;
      final id = await _searchCoinId(t);
      if (id != null) kTickerToCoinId[t] = id;
    }

    final tickerToId = <String, String>{
      for (final t in tickers) t: resolveCoinId(t, overrides: _idOverrides),
    };
    final idToTickers = <String, List<String>>{};
    for (final e in tickerToId.entries) {
      idToTickers.putIfAbsent(e.value, () => <String>[]).add(e.key);
    }

    final ids = tickerToId.values.where((s) => s.isNotEmpty).toSet().join(',');
    if (ids.isEmpty) return const <String, PriceQuote>{};

    try {
      final response = await _dio.get<dynamic>(
        '/simple/price',
        queryParameters: <String, dynamic>{
          'ids': ids,
          'vs_currencies': 'usd',
          'include_24hr_change': 'true',
        },
        options: Options(
          headers: {
            if ((_apiKey ?? '').trim().isNotEmpty) 'x-cg-demo-api-key': _apiKey!.trim(),
          },
        ),
      );
      final data = response.data;
      if (data is! Map) {
        throw const PriceFetchException('Unexpected response shape from CoinGecko');
      }

      final result = <String, PriceQuote>{};
      data.forEach((key, value) {
        if (value is! Map || value['usd'] == null) return;
        final price = double.tryParse('${value['usd']}');
        if (price == null) return;
        final chRaw = value['usd_24h_change'];
        final ch = chRaw == null ? null : double.tryParse('$chRaw');
        final coinId = '$key'.toLowerCase();
        for (final t in idToTickers[coinId] ?? const <String>[]) {
          result[t] = PriceQuote(
            symbol: t,
            price: price,
            source: 'coingecko',
            resolvedId: coinId,
            change24hPct: ch,
          );
        }
      });
      return result;
    } on PriceFetchException {
      rethrow;
    } catch (e) {
      throw PriceFetchException('Could not fetch prices from CoinGecko: $e');
    }
  }

  Future<String?> _searchCoinId(String ticker) async {
    try {
      final res = await _dio.get<dynamic>(
        '/search',
        queryParameters: <String, dynamic>{'query': ticker},
      );
      final coins = res.data is Map ? (res.data['coins'] as List?) : null;
      if (coins == null || coins.isEmpty) return null;
      for (final c in coins.take(5)) {
        if (c is Map && '${c['symbol']}'.toLowerCase() == ticker) return '${c['id']}';
      }
      final first = coins.first;
      if (first is Map && '${first['name']}'.toLowerCase().contains(ticker)) {
        return '${first['id']}';
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

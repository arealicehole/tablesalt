import 'database_service.dart';
import 'price_service.dart';
import 'settings_service.dart';

/// Result of a portfolio live-price pull (same path as Overview refresh).
class LivePriceFetchResult {
  const LivePriceFetchResult({
    required this.quotes,
    required this.fetchedAt,
  });

  /// Lowercase ticker → quote (live sources + manual DB fill).
  final Map<String, PriceQuote> quotes;

  /// Wall-clock when this fetch finished assembling quotes.
  final DateTime fetchedAt;
}

/// Shared CoinGecko / Alpha Vantage / Metals + manual-DB fallback used by
/// Portfolio refresh and advisor chat context.
Future<LivePriceFetchResult> fetchPortfolioQuotes({
  required DatabaseService db,
  required SettingsService settings,
  List<String>? symbols,
}) async {
  final syms = symbols ?? await db.getAssetSymbols();
  if (syms.isEmpty) {
    return LivePriceFetchResult(quotes: <String, PriceQuote>{}, fetchedAt: DateTime.now());
  }

  final types = await db.getAssetTypes();
  final overrides = await settings.getCoinGeckoIdOverrides();
  final avKey = await settings.getAlphaVantageApiKey();
  final cgKey = await settings.getCoinGeckoApiKey();

  final stocks = <String>[];
  final metals = <String>[];
  final cryptos = <String>[];
  for (final s in syms) {
    final t = (types[s.toUpperCase()] ?? 'crypto').toLowerCase();
    if (t == 'stock') {
      stocks.add(s);
    } else if (t == 'metal') {
      metals.add(s);
    } else {
      cryptos.add(s);
    }
  }

  final quotes = <String, PriceQuote>{};

  if (stocks.isNotEmpty && avKey != null && avKey.trim().isNotEmpty) {
    try {
      quotes.addAll(await AlphaVantageStockService(apiKey: avKey).fetchQuotes(stocks));
    } catch (_) {}
  }

  if (cryptos.isNotEmpty) {
    try {
      quotes.addAll(await CoinGeckoPriceService(
        apiKey: cgKey,
        idOverrides: overrides,
      ).fetchQuotes(cryptos));
    } catch (_) {}
  }

  if (metals.isNotEmpty) {
    try {
      quotes.addAll(await MetalsPriceService().fetchQuotes(metals));
    } catch (_) {}
  }

  final manual = await db.getManualPrices();
  for (final s in syms) {
    final key = s.toLowerCase();
    if (quotes.containsKey(key)) continue;
    final px = manual[s.toUpperCase()];
    if (px != null && px > 0) {
      quotes[key] = PriceQuote(
        symbol: key,
        price: px,
        source: 'manual',
        resolvedId: 'db:$key',
      );
    }
  }

  return LivePriceFetchResult(quotes: quotes, fetchedAt: DateTime.now());
}

/// Builds UPPERCASE mark map + age seconds for [AdvisorContextBuilder].
///
/// Live quotes → age 0. Manual/DB fills → age from [updatedAt] when known,
/// otherwise a large sentinel (86400) so the model treats them as stale.
({Map<String, double> prices, Map<String, int> ages}) quotesToAdvisorPrices(
  Map<String, PriceQuote> quotes, {
  required DateTime fetchedAt,
  Map<String, DateTime> updatedAt = const <String, DateTime>{},
  int unknownManualAgeSeconds = 86400,
}) {
  final prices = <String, double>{};
  final ages = <String, int>{};
  for (final e in quotes.entries) {
    final upper = e.key.toUpperCase();
    prices[e.key] = e.value.price;
    prices[upper] = e.value.price;
    if (e.value.source == 'manual') {
      final ts = updatedAt[upper] ?? updatedAt[e.key];
      if (ts != null) {
        ages[upper] = fetchedAt.toUtc().difference(ts.toUtc()).inSeconds.clamp(0, 365 * 86400);
      } else {
        ages[upper] = unknownManualAgeSeconds;
      }
    } else {
      ages[upper] = 0;
    }
  }
  return (prices: prices, ages: ages);
}

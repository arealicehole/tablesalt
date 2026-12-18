import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'price_service.dart' show decodeIdOverrides;

/// Secure key/value storage for secrets and AI configuration.
///
/// NOTE: API keys live here only — they are never written into backups.
class SettingsService {
  SettingsService({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const String coingeckoApiKeyKey = 'coingecko_api_key';
  static const String alphaVantageApiKeyKey = 'alpha_vantage_api_key';
  static const String aiBaseUrlKey = 'ai_base_url';
  static const String aiModelKey = 'ai_model';
  static const String aiParseModelKey = 'ai_parse_model';
  static const String aiAdvisorApiKey = 'ai_api_key';
  static const String aiDisableThinkingKey = 'ai_disable_thinking';
  static const String enableAdvisorKey = 'enable_advisor';
  static const String enableAdvisorAlertsKey = 'enable_advisor_alerts';
  static const String priceMovePctKey = 'price_move_pct';
  static const String driftPctKey = 'drift_pct';
  static const String firedAlertKeysKey = 'fired_advisor_alert_keys';
  static const String previousAlertQuotesKey = 'previous_advisor_alert_quotes';
  static const String previousAlertPositionsKey = 'previous_advisor_alert_positions';
  static const String coingeckoIdOverridesKey = 'coingecko_id_overrides';

  // ------------------------------------------------------------- API keys

  Future<String?> getCoinGeckoApiKey() => _storage.read(key: coingeckoApiKeyKey);

  Future<void> setCoinGeckoApiKey(String value) => _write(coingeckoApiKeyKey, value);

  /// Alpha Vantage stock quotes (free tier, requires key).
  Future<String?> getAlphaVantageApiKey() => _storage.read(key: alphaVantageApiKeyKey);

  Future<void> setAlphaVantageApiKey(String value) => _write(alphaVantageApiKeyKey, value);

  // ----------------------------------------------- CoinGecko id overrides

  /// ticker (lowercase) -> CoinGecko coin id. Never exported in backups.
  Future<Map<String, String>> getCoinGeckoIdOverrides() async {
    final raw = await _storage.read(key: coingeckoIdOverridesKey);
    return decodeIdOverrides(raw);
  }

  /// Set or clear a per-ticker CoinGecko id override. Empty [coinId] deletes.
  Future<void> setCoinGeckoIdOverride(String ticker, String coinId) async {
    final t = ticker.trim().toLowerCase();
    if (t.isEmpty) return;
    final map = await getCoinGeckoIdOverrides();
    final id = coinId.trim();
    if (id.isEmpty) {
      map.remove(t);
    } else {
      map[t] = id;
    }
    if (map.isEmpty) {
      await _storage.delete(key: coingeckoIdOverridesKey);
    } else {
      await _storage.write(key: coingeckoIdOverridesKey, value: jsonEncode(map));
    }
  }

  // --------------------------------------------------------- AI advisor

  Future<String?> getAiBaseUrl() => _storage.read(key: aiBaseUrlKey);

  Future<String?> getAiModel() => _storage.read(key: aiModelKey);

  Future<String?> getAiParseModel() => _storage.read(key: aiParseModelKey);

  Future<void> setAiParseModel(String value) => _write(aiParseModelKey, value);

  Future<String?> getAiAdvisorApiKey() => _storage.read(key: aiAdvisorApiKey);

  /// Whether thinking mode should be disabled for Qwen-style models.
  /// Returns null if not set (treated as false).
  Future<bool?> getDisableThinking() async {
    final raw = await _storage.read(key: aiDisableThinkingKey);
    return raw == 'true';
  }

  Future<void> setDisableThinking(bool value) => _write(aiDisableThinkingKey, value ? 'true' : '');

  /// Portfolio-aware advisor context injection. Missing key → default ON.
  Future<bool> getEnableAdvisor() async {
    final raw = await _storage.read(key: enableAdvisorKey);
    if (raw == null || raw.trim().isEmpty) return true;
    return raw == 'true' || raw == '1';
  }

  Future<void> setEnableAdvisor(bool value) =>
      _storage.write(key: enableAdvisorKey, value: value ? 'true' : 'false');

  /// Foreground local advisor alerts. Missing key → default ON.
  Future<bool> getEnableAdvisorAlerts() async {
    final raw = await _storage.read(key: enableAdvisorAlertsKey);
    if (raw == null || raw.trim().isEmpty) return true;
    return raw == 'true' || raw == '1';
  }

  Future<void> setEnableAdvisorAlerts(bool value) =>
      _storage.write(key: enableAdvisorAlertsKey, value: value ? 'true' : 'false');

  /// Absolute % price move vs previous snapshot before alerting (default 5).
  Future<double> getPriceMovePct() async {
    final raw = await _storage.read(key: priceMovePctKey);
    return double.tryParse(raw ?? '') ?? 5.0;
  }

  Future<void> setPriceMovePct(double value) =>
      _storage.write(key: priceMovePctKey, value: value.toString());

  /// Absolute % USD-position change vs previous snapshot (default 10).
  Future<double> getDriftPct() async {
    final raw = await _storage.read(key: driftPctKey);
    return double.tryParse(raw ?? '') ?? 10.0;
  }

  Future<void> setDriftPct(double value) =>
      _storage.write(key: driftPctKey, value: value.toString());

  /// Dedup keys already shown (goal:1:80, price:BTC:5, drift:ETH, …).
  Future<Set<String>> getFiredAlertKeys() async {
    final raw = await _storage.read(key: firedAlertKeysKey);
    if (raw == null || raw.trim().isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => '$e').where((s) => s.isNotEmpty).toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  Future<void> setFiredAlertKeys(Set<String> keys) async {
    if (keys.isEmpty) {
      await _storage.delete(key: firedAlertKeysKey);
    } else {
      await _storage.write(key: firedAlertKeysKey, value: jsonEncode(keys.toList()..sort()));
    }
  }

  /// Last quote snapshot (UPPERCASE symbol → USD) for cross-restart price alerts.
  Future<Map<String, double>> getPreviousAlertQuotes() async {
    final raw = await _storage.read(key: previousAlertQuotesKey);
    return decodeDoubleMap(raw);
  }

  Future<void> setPreviousAlertQuotes(Map<String, double> quotes) async {
    if (quotes.isEmpty) {
      await _storage.delete(key: previousAlertQuotesKey);
    } else {
      await _storage.write(key: previousAlertQuotesKey, value: encodeDoubleMap(quotes));
    }
  }

  /// Last position USD snapshot (UPPERCASE symbol → USD) for drift alerts.
  Future<Map<String, double>> getPreviousAlertPositions() async {
    final raw = await _storage.read(key: previousAlertPositionsKey);
    return decodeDoubleMap(raw);
  }

  Future<void> setPreviousAlertPositions(Map<String, double> positions) async {
    if (positions.isEmpty) {
      await _storage.delete(key: previousAlertPositionsKey);
    } else {
      await _storage.write(key: previousAlertPositionsKey, value: encodeDoubleMap(positions));
    }
  }

  /// Persists AI advisor endpoint + model (and optional API key).
  Future<void> setAiConfig({required String baseUrl, required String model, String? apiKey}) async {
    await _write(aiBaseUrlKey, baseUrl);
    await _write(aiModelKey, model);
    if (apiKey != null) await _write(aiAdvisorApiKey, apiKey);
  }

  // -------------------------------------------------------------- helpers

  Future<void> _write(String key, String value) =>
      value.trim().isEmpty ? _storage.delete(key: key) : _storage.write(key: key, value: value);
}

/// Encode symbol→USD maps for secure storage (keys preserved as given).
String encodeDoubleMap(Map<String, double> map) => jsonEncode(map);

/// Decode JSON object of numbers; invalid/empty → empty map.
Map<String, double> decodeDoubleMap(String? raw) {
  if (raw == null || raw.trim().isEmpty) return <String, double>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, double>{};
    final out = <String, double>{};
    for (final e in decoded.entries) {
      final v = e.value;
      final n = v is num ? v.toDouble() : double.tryParse('$v');
      if (n == null) continue;
      out['${e.key}'] = n;
    }
    return out;
  } catch (_) {
    return <String, double>{};
  }
}

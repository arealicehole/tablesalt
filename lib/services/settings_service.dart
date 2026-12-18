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

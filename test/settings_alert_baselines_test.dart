import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tablesalt/services/settings_service.dart';

/// In-memory stand-in for FlutterSecureStorage round-trip tests.
class _MemSecureStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> _data = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _data.remove(key);
  }
}

void main() {
  test('decode/encode double map round-trip', () {
    const src = <String, double>{'BTC': 100.5, 'ETH': 20};
    final raw = encodeDoubleMap(src);
    expect(decodeDoubleMap(raw), src);
    expect(decodeDoubleMap(null), isEmpty);
    expect(decodeDoubleMap(''), isEmpty);
    expect(decodeDoubleMap('not-json'), isEmpty);
  });

  test('SettingsService previous alert quotes/positions persist', () async {
    final settings = SettingsService(storage: _MemSecureStorage());
    expect(await settings.getPreviousAlertQuotes(), isEmpty);
    expect(await settings.getPreviousAlertPositions(), isEmpty);

    await settings.setPreviousAlertQuotes({'BTC': 90000, 'ETH': 3000});
    await settings.setPreviousAlertPositions({'BTC': 4500, 'ETH': 600});

    expect(await settings.getPreviousAlertQuotes(), {'BTC': 90000, 'ETH': 3000});
    expect(await settings.getPreviousAlertPositions(), {'BTC': 4500, 'ETH': 600});

    await settings.setPreviousAlertQuotes({});
    await settings.setPreviousAlertPositions({});
    expect(await settings.getPreviousAlertQuotes(), isEmpty);
    expect(await settings.getPreviousAlertPositions(), isEmpty);
  });
}

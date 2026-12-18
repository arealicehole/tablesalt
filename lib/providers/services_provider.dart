import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;

import '../services/ai_service.dart';
import '../services/database_service.dart';
import '../services/goals_database_service.dart';
import '../services/advisor_chat_store.dart';
import '../services/price_service.dart';
import '../services/settings_service.dart';

/// Riverpod 3.x providers — hand-written with the plain `Provider(...)` /
/// `FutureProvider` function API. No codegen, no riverpod_generator/macros.

/// SQLite database service. Overridden in main() after DatabaseService.open().
final Provider<DatabaseService> databaseServiceProvider = Provider<DatabaseService>((Ref ref) {
  throw StateError('databaseServiceProvider must be overridden in main() before use');
});

/// Goals CRUD on the shared sqflite DB.
final Provider<GoalsDatabaseService> goalsDatabaseServiceProvider = Provider<GoalsDatabaseService>((Ref ref) {
  return GoalsDatabaseService(ref.watch(databaseServiceProvider));
});

/// Multi-session advisor chat persistence on the shared sqflite DB.
final Provider<AdvisorChatStore> advisorChatStoreProvider = Provider<AdvisorChatStore>((Ref ref) {
  return AdvisorChatStore(ref.watch(databaseServiceProvider));
});

/// Secure storage wrapper for API keys and AI configuration.
/// Secrets live here only and are never part of backups.
final Provider<SettingsService> settingsServiceProvider = Provider<SettingsService>((Ref ref) {
  return SettingsService();
});

/// Bumped by the Settings screen after saving AI config so
/// [aiServiceProvider] rebuilds with fresh values.
final StateProvider<int> aiConfigEpochProvider = StateProvider<int>((Ref ref) => 0);

/// Current AI advisor client, resolved from secure storage. Rebuilds when
/// [aiConfigEpochProvider] is bumped or the settings service changes.
final FutureProvider<AiChatService> aiServiceProvider = FutureProvider<AiChatService>((Ref ref) async {
  ref.watch(aiConfigEpochProvider); // rebuild trigger
  final settings = ref.watch(settingsServiceProvider);
  return AiChatService(
    baseUrl: await settings.getAiBaseUrl() ?? '',
    apiKey: await settings.getAiAdvisorApiKey() ?? '',
    model: await settings.getAiModel() ?? '',
    disableThinking: await settings.getDisableThinking() ?? false,
  );
});

/// Bumped by AddTransactionScreen after a save so PortfolioTab reloads.
final StateProvider<int> assetListReloadProvider = StateProvider<int>((Ref ref) => 0);
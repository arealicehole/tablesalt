import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'advisor_alert_runner.dart';
import 'database_service.dart';
import 'goals_database_service.dart';
import 'live_price_fetcher.dart';
import 'local_notification_service.dart';
import 'price_service.dart';
import 'settings_service.dart';

/// Unique Workmanager task id for Slice 2b advisor alerts.
const String kAdvisorAlertsTaskName = 'tablesalt.advisorAlerts';

/// Android periodic floor (~15 min). OS may defer further (often ~15–30 min).
const Duration kAdvisorAlertsFrequency = Duration(minutes: 15);

/// Top-level entry point required by workmanager (separate isolate).
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await runAdvisorAlertBackgroundCheck();
      return true;
    } catch (_) {
      // Retry on next period rather than crashing the worker.
      return false;
    }
  });
}

/// Pure helper: UPPERCASE symbol → mark USD from live quotes.
Map<String, double> quotePricesUpper(Map<String, PriceQuote> quotes) {
  final out = <String, double>{};
  for (final e in quotes.entries) {
    out[e.key.toUpperCase()] = e.value.price;
  }
  return out;
}

/// Pure helper: UPPERCASE symbol → position USD from holdings × quotes.
Map<String, double> positionUsdFromHoldings({
  required Map<String, Map<String, double>> holdings,
  required Map<String, double> quotePrices,
}) {
  final positionUsd = <String, double>{};
  for (final e in holdings.entries) {
    final sym = e.key.toUpperCase();
    final qty = e.value['qty'] ?? 0.0;
    final px = quotePrices[sym];
    if (px == null || qty <= 0) continue;
    positionUsd[sym] = qty * px;
  }
  return positionUsd;
}

/// Headless alert pass: settings + DB + live quotes → [AdvisorAlertRunner] → baselines.
///
/// Injectable deps are for unit tests; production callback uses defaults.
Future<void> runAdvisorAlertBackgroundCheck({
  SettingsService? settings,
  DatabaseService? database,
  GoalsDatabaseService? goals,
  AdvisorAlertRunner? runner,
  Future<LivePriceFetchResult> Function({
    required DatabaseService db,
    required SettingsService settings,
    List<String>? symbols,
  })? fetchQuotes,
}) async {
  final settingsSvc = settings ?? SettingsService();
  final enabled = await settingsSvc.getEnableAdvisorAlerts();
  if (!enabled) return;

  final db = database ?? await DatabaseService.open();
  final goalsSvc = goals ?? GoalsDatabaseService(db);
  await LocalNotificationService.instance.init();

  final fetch = fetchQuotes ?? fetchPortfolioQuotes;
  final fetched = await fetch(db: db, settings: settingsSvc);
  final holdings = await db.computeHoldings();
  final quotePrices = quotePricesUpper(fetched.quotes);
  final positionUsd = positionUsdFromHoldings(
    holdings: holdings,
    quotePrices: quotePrices,
  );

  final prevQuotes = await settingsSvc.getPreviousAlertQuotes();
  final prevPos = await settingsSvc.getPreviousAlertPositions();

  final alertRunner = runner ?? AdvisorAlertRunner(settings: settingsSvc, goals: goalsSvc);
  await alertRunner.run(
    holdings: holdings,
    quotes: quotePrices,
    previousQuotes: prevQuotes.isEmpty ? null : prevQuotes,
    previousPositionUsd: prevPos.isEmpty ? null : prevPos,
  );

  await settingsSvc.setPreviousAlertQuotes(quotePrices);
  await settingsSvc.setPreviousAlertPositions(positionUsd);
}

/// Register the periodic background check (network preferred).
Future<void> scheduleAdvisorAlertBackgroundTask() async {
  await Workmanager().registerPeriodicTask(
    kAdvisorAlertsTaskName,
    kAdvisorAlertsTaskName,
    frequency: kAdvisorAlertsFrequency,
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    constraints: Constraints(networkType: NetworkType.connected),
  );
}

/// Cancel the unique periodic task.
Future<void> cancelAdvisorAlertBackgroundTask() async {
  await Workmanager().cancelByUniqueName(kAdvisorAlertsTaskName);
}

/// Enable → schedule; disable → cancel. Swallows platform errors (desktop/web).
Future<void> syncAdvisorAlertBackgroundSchedule({required bool enabled}) async {
  try {
    if (enabled) {
      await scheduleAdvisorAlertBackgroundTask();
    } else {
      await cancelAdvisorAlertBackgroundTask();
    }
  } catch (_) {
    // Unsupported host / plugin channel — foreground path still works.
  }
}

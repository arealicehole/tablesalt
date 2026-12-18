import 'advisor_alert_evaluator.dart';
import 'goals_database_service.dart';
import 'local_notification_service.dart';
import 'settings_service.dart';

/// Loads settings + fired keys, evaluates alerts, shows only new ones.
class AdvisorAlertRunner {
  AdvisorAlertRunner({
    required SettingsService settings,
    required GoalsDatabaseService goals,
    LocalNotificationService? notifications,
    this.evaluator = const AdvisorAlertEvaluator(),
  })  : _settings = settings,
        _goals = goals,
        _notifications = notifications ?? LocalNotificationService.instance;

  final SettingsService _settings;
  final GoalsDatabaseService _goals;
  final LocalNotificationService _notifications;
  final AdvisorAlertEvaluator evaluator;

  /// Returns newly fired alerts (empty when disabled / none / all already fired).
  Future<List<AdvisorAlert>> run({
    required Map<String, Map<String, double>> holdings,
    required Map<String, double> quotes,
    Map<String, double>? previousQuotes,
    Map<String, double>? previousPositionUsd,
    Future<void> Function(String message)? onPermissionDenied,
  }) async {
    final enabled = await _settings.getEnableAdvisorAlerts();
    if (!enabled) return const <AdvisorAlert>[];

    final priceMovePct = await _settings.getPriceMovePct();
    final driftPct = await _settings.getDriftPct();
    final goals = await _goals.getAllGoals();
    final fired = await _settings.getFiredAlertKeys();

    final candidates = evaluator.evaluate(
      holdings: holdings,
      quotes: quotes,
      goals: goals,
      previousQuotes: previousQuotes,
      previousPositionUsd: previousPositionUsd,
      priceMovePct: priceMovePct,
      driftPct: driftPct,
    );

    final fresh = <AdvisorAlert>[];
    for (final a in candidates) {
      if (fired.contains(a.id)) continue;
      fresh.add(a);
    }
    if (fresh.isEmpty) return fresh;

    final allowed = await _notifications.requestPermissions();
    if (!allowed) {
      if (onPermissionDenied != null) {
        await onPermissionDenied(
          'Notifications permission denied — enable in system settings for advisor alerts.',
        );
      }
      // Still record keys so we don't spam snackbars every refresh.
      for (final a in fresh) {
        fired.add(a.id);
      }
      await _settings.setFiredAlertKeys(fired);
      return fresh;
    }

    for (final a in fresh) {
      await _notifications.show(
        id: a.id.hashCode & 0x7fffffff,
        title: a.title,
        body: a.body,
      );
      fired.add(a.id);
    }
    await _settings.setFiredAlertKeys(fired);
    return fresh;
  }
}

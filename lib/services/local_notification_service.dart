import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Thin wrapper around [FlutterLocalNotificationsPlugin] for advisor alerts.
class LocalNotificationService {
  LocalNotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static final LocalNotificationService instance = LocalNotificationService();

  static const String channelId = 'advisor_alerts';
  static const String channelName = 'Advisor Alerts';
  static const String channelDescription =
      'Price moves, goal milestones, and portfolio drift (advisory only).';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  /// Init Android plugin + create [channelId]. Safe to call more than once.
  Future<void> init() async {
    if (_initialized) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _plugin.initialize(settings: settings);

    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDescription,
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }

  /// Request POST_NOTIFICATIONS on Android 13+. Returns whether notifications are allowed.
  Future<bool> requestPermissions() async {
    if (kIsWeb) return false;
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      final granted = await androidPlugin.requestNotificationsPermission();
      return granted ?? false;
    }
    return true;
  }

  /// Show a local notification. [id] should be a stable hash of the alert key.
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_initialized) await init();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.high,
        priority: Priority.high,
      ),
    );
    await _plugin.show(id: id, title: title, body: body, notificationDetails: details);
  }
}

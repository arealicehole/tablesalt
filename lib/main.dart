import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'providers/services_provider.dart';
import 'screens/home_screen.dart';
import 'services/advisor_alert_background.dart';
import 'services/database_service.dart';
import 'services/local_notification_service.dart';
import 'services/settings_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalNotificationService.instance.init();
  await Workmanager().initialize(callbackDispatcher, isInDebugMode: false);
  // Open the database before the widget tree exists, then inject it so every
  // consumer gets the same open DatabaseService instance.
  final db = await DatabaseService.open();
  final settings = SettingsService();
  if (await settings.getEnableAdvisorAlerts()) {
    await syncAdvisorAlertBackgroundSchedule(enabled: true);
  }
  runApp(
    ProviderScope(
      overrides: [databaseServiceProvider.overrideWithValue(db)],
      child: const TableSaltApp(),
    ),
  );
}

/// Root widget for TableSalt.
class TableSaltApp extends StatelessWidget {
  const TableSaltApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TableSalt',
      debugShowCheckedModeBanner: false,
      theme: appTheme,
      home: const HomeScreen(),
    );
  }
}

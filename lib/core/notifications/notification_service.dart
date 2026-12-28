import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Cross-platform notification service covering Android, Windows, Linux, and Web.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  int _nextId = 1;

  Future<void> init() async {
    if (_initialized) return;
    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const linuxSettings = LinuxInitializationSettings(
        defaultActionName: 'Open RoamForge',
      );
      const windowsSettings = WindowsInitializationSettings(
        appName: 'RoamForge',
        appUserModelId: 'com.grimmdev.roamforge',
        guid: '8f1c9a2e-6d4b-4b71-9c3a-5e2d8a1b4f09',
      );
      const webSettings = WebInitializationSettings();
      const initSettings = InitializationSettings(
        android: androidSettings,
        linux: linuxSettings,
        windows: windowsSettings,
        web: webSettings,
      );
      await _plugin.initialize(settings: initSettings);
      _initialized = true;
    } catch (e) {
      debugPrint('NotificationService init skipped: $e');
    }
  }

  Future<bool> requestPermission() async {
    await init();
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return await android?.requestNotificationsPermission() ?? true;
      }
      if (kIsWeb) {
        final web = _plugin.resolvePlatformSpecificImplementation<
            WebFlutterLocalNotificationsPlugin>();
        return await web?.requestNotificationsPermission() ?? true;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> show({
    required String title,
    required String body,
  }) async {
    await init();
    if (!_initialized) return;
    try {
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'roamforge_prints',
          'Print Status',
          channelDescription: 'Print completion, pause, and error alerts.',
          importance: Importance.high,
          priority: Priority.high,
        ),
        linux: LinuxNotificationDetails(),
        windows: WindowsNotificationDetails(),
        web: WebNotificationDetails(),
      );
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (e) {
      debugPrint('NotificationService show failed: $e');
    }
  }
}

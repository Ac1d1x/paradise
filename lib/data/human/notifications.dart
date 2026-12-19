
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

const _channel = AndroidNotificationDetails(
  'lib3_messages',
  'Messages',
  channelDescription: 'Messages and reminders from your assistants',
  importance: Importance.high,
  priority: Priority.high,
);
const _details = NotificationDetails(android: _channel);

int notifId(String key) => key.hashCode & 0x7fffffff;

class Notifier {
  Notifier._();
  static final Notifier instance = Notifier._();
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  var _ready = false;
  void Function(String chatId)? _onTap;

  Future<void> init({void Function(String chatId)? onTap}) async {
    if (onTap != null) _onTap = onTap;
    if (_ready) return;
    try {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (resp) {
          final id = resp.payload?.trim() ?? '';
          if (id.isNotEmpty) _onTap?.call(id);
        },
      );
      _ready = true;
    } catch (_) {
      // Desktop and test runs have no notification plugin.
    }
  }

  /// Returns the chatId payload if the app was cold-launched by tapping a
  /// local notification.
  Future<String?> launchPayload() async {
    if (!_ready) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true) {
        final id = details!.notificationResponse?.payload?.trim() ?? '';
        if (id.isNotEmpty) return id;
      }
    } catch (_) {}
    return null;
  }

  Future<bool> requestPermission() async {
    if (!_ready) return true;
    try {
      final impl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await impl?.requestNotificationsPermission() ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> show(String key, String title, String body,
      {String? payload}) async {
    if (!_ready) return;
    try {
      await _plugin.show(notifId(key), title, body, _details, payload: payload);
    } catch (_) {}
  }

  Future<bool> cancel(String key) async {
    if (!_ready) return false;
    try {
      await _plugin.cancel(notifId(key));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> schedule(String key, int atMs, String title, String body,
      {String? payload}) async {
    if (!_ready) return false;
    try {
      await _plugin.zonedSchedule(
        notifId(key),
        title,
        body,
        tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, atMs),
        _details,
        payload: payload,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

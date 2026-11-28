import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../core/prefs/app_prefs.dart';

/// Local reminders only. Correctness of the timer never depends on a notification arriving.
abstract class NotificationScheduler {
  Future<void> init();

  /// Android 13+ runtime permission; ask in context (starting a timer, adding an exam).
  Future<bool> requestPermission();
  Future<void> schedule({required int id, required NotificationType type, required String title, required String body, required DateTime at, bool exact = false});
  Future<void> cancel(int id);
  Future<void> cancelType(NotificationType type);
}

class NoopNotificationScheduler implements NotificationScheduler {
  const NoopNotificationScheduler();
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<void> schedule({required int id, required NotificationType type, required String title, required String body, required DateTime at, bool exact = false}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelType(NotificationType type) async {}
}

/// Stable ids so rescheduling replaces rather than duplicates.
abstract final class NotificationIds {
  static const focusEnd = 1;
  static const dailySummary = 2;
  static const flashcardsDue = 3;
  static int exam(String examId, int daysBefore) => 1000 + (examId.hashCode.abs() % 100000) * 10 + daysBefore;
  static int task(String taskId) => 2000000 + taskId.hashCode.abs() % 1000000;
}

class LocalNotificationScheduler implements NotificationScheduler {
  LocalNotificationScheduler({this.enabled = _alwaysOn});
  final bool Function(NotificationType) enabled;
  static bool _alwaysOn(NotificationType _) => true;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  final _byType = <NotificationType, Set<int>>{};

  @override
  Future<void> init() async {
    try {
      tzdata.initializeTimeZones();
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
      await _plugin.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    return await _android?.requestNotificationsPermission() ?? false;
  }

  @override
  Future<void> schedule({required int id, required NotificationType type, required String title, required String body, required DateTime at, bool exact = false}) async {
    if (!_ready || !enabled(type) || at.isBefore(DateTime.now())) return;
    var mode = AndroidScheduleMode.inexactAllowWhileIdle;
    if (exact && (await _android?.canScheduleExactNotifications() ?? false)) mode = AndroidScheduleMode.exactAllowWhileIdle;
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.from(at, tz.local),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(type.name, type.label, importance: type == NotificationType.focus ? Importance.high : Importance.defaultImportance),
        ),
        androidScheduleMode: mode,
      );
      (_byType[type] ??= {}).add(id);
    } catch (e) {
      debugPrint('Could not schedule notification: $e');
    }
  }

  @override
  Future<void> cancel(int id) async {
    if (!_ready) return;
    await _plugin.cancel(id: id);
    for (final s in _byType.values) {
      s.remove(id);
    }
  }

  @override
  Future<void> cancelType(NotificationType type) async {
    for (final id in [...?_byType[type]]) {
      await cancel(id);
    }
  }
}

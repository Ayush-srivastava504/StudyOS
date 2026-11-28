import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/engines/timetable_generator.dart';

enum EducationLevel {
  school('School'),
  highSchool('High school'),
  college('College / university'),
  competitive('Competitive exam'),
  other('Other');

  const EducationLevel(this.label);
  final String label;
}

enum NotificationType {
  focus('Focus timer'),
  study('Study reminders'),
  exams('Exams'),
  deadlines('Deadlines'),
  flashcards('Flashcards due'),
  daily('Daily summary');

  const NotificationType(this.label);
  final String label;
}

@immutable
class AppPrefs {
  const AppPrefs({
    this.onboardingDone = false,
    this.name = '',
    this.level = EducationLevel.highSchool,
    this.themeMode = ThemeMode.system,
    this.dailyMinutes = 120,
    this.sessionMin = 45,
    this.breakMin = 10,
    this.dayStartMin = 17 * 60,
    this.dailyGoalMin = 120,
    this.goals = '',
    this.notifications = const {
      NotificationType.focus: true,
      NotificationType.study: true,
      NotificationType.exams: true,
      NotificationType.deadlines: true,
      NotificationType.flashcards: true,
      NotificationType.daily: false,
    },
    this.preciseTimer = false,
    this.notificationAsked = false,
    this.sessionsLaunched = 0,
  });

  final bool onboardingDone;
  final String name;
  final EducationLevel level;
  final ThemeMode themeMode;
  final int dailyMinutes;
  final int sessionMin;
  final int breakMin;
  final int dayStartMin;
  final int dailyGoalMin;
  final String goals;
  final Map<NotificationType, bool> notifications;
  final bool preciseTimer;
  final bool notificationAsked;

  /// App launches so far; ads never show in the first session.
  final int sessionsLaunched;

  bool notify(NotificationType t) => notifications[t] ?? true;

  PlanSettings get planSettings => PlanSettings(days: 7, defaultDailyMinutes: dailyMinutes, dayStartMin: dayStartMin, sessionMin: sessionMin, breakMin: breakMin);

  AppPrefs copyWith({
    bool? onboardingDone,
    String? name,
    EducationLevel? level,
    ThemeMode? themeMode,
    int? dailyMinutes,
    int? sessionMin,
    int? breakMin,
    int? dayStartMin,
    int? dailyGoalMin,
    String? goals,
    Map<NotificationType, bool>? notifications,
    bool? preciseTimer,
    bool? notificationAsked,
    int? sessionsLaunched,
  }) => AppPrefs(
    onboardingDone: onboardingDone ?? this.onboardingDone,
    name: name ?? this.name,
    level: level ?? this.level,
    themeMode: themeMode ?? this.themeMode,
    dailyMinutes: dailyMinutes ?? this.dailyMinutes,
    sessionMin: sessionMin ?? this.sessionMin,
    breakMin: breakMin ?? this.breakMin,
    dayStartMin: dayStartMin ?? this.dayStartMin,
    dailyGoalMin: dailyGoalMin ?? this.dailyGoalMin,
    goals: goals ?? this.goals,
    notifications: notifications ?? this.notifications,
    preciseTimer: preciseTimer ?? this.preciseTimer,
    notificationAsked: notificationAsked ?? this.notificationAsked,
    sessionsLaunched: sessionsLaunched ?? this.sessionsLaunched,
  );

  static AppPrefs read(SharedPreferences sp) {
    const d = AppPrefs();
    return AppPrefs(
      onboardingDone: sp.getBool('onboardingDone') ?? false,
      name: sp.getString('name') ?? '',
      level: EducationLevel.values.firstWhere((e) => e.name == sp.getString('level'), orElse: () => d.level),
      themeMode: ThemeMode.values.firstWhere((m) => m.name == sp.getString('themeMode'), orElse: () => ThemeMode.system),
      dailyMinutes: sp.getInt('dailyMinutes') ?? d.dailyMinutes,
      sessionMin: sp.getInt('sessionMin') ?? d.sessionMin,
      breakMin: sp.getInt('breakMin') ?? d.breakMin,
      dayStartMin: sp.getInt('dayStartMin') ?? d.dayStartMin,
      dailyGoalMin: sp.getInt('dailyGoalMin') ?? d.dailyGoalMin,
      goals: sp.getString('goals') ?? '',
      notifications: {for (final t in NotificationType.values) t: sp.getBool('notify_${t.name}') ?? d.notify(t)},
      preciseTimer: sp.getBool('preciseTimer') ?? false,
      notificationAsked: sp.getBool('notificationAsked') ?? false,
      sessionsLaunched: sp.getInt('sessionsLaunched') ?? 0,
    );
  }

  Future<void> write(SharedPreferences sp) async {
    await sp.setBool('onboardingDone', onboardingDone);
    await sp.setString('name', name);
    await sp.setString('level', level.name);
    await sp.setString('themeMode', themeMode.name);
    await sp.setInt('dailyMinutes', dailyMinutes);
    await sp.setInt('sessionMin', sessionMin);
    await sp.setInt('breakMin', breakMin);
    await sp.setInt('dayStartMin', dayStartMin);
    await sp.setInt('dailyGoalMin', dailyGoalMin);
    await sp.setString('goals', goals);
    for (final t in NotificationType.values) {
      await sp.setBool('notify_${t.name}', notify(t));
    }
    await sp.setBool('preciseTimer', preciseTimer);
    await sp.setBool('notificationAsked', notificationAsked);
    await sp.setInt('sessionsLaunched', sessionsLaunched);
  }
}

final sharedPrefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('overridden in main'));

class AppPrefsNotifier extends Notifier<AppPrefs> {
  @override
  AppPrefs build() => AppPrefs.read(ref.read(sharedPrefsProvider));

  Future<void> update(AppPrefs Function(AppPrefs) change) async {
    state = change(state);
    await state.write(ref.read(sharedPrefsProvider));
  }
}

final appPrefsProvider = NotifierProvider<AppPrefsNotifier, AppPrefs>(AppPrefsNotifier.new);

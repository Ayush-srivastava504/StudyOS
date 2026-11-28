import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../domain/engines/sm2_scheduler.dart';
import '../../domain/engines/streak_calculator.dart';
import '../db/app_database.dart';
import 'study_repository.dart' show StartWith;

class SubjectMinutes {
  const SubjectMinutes(this.subject, this.minutes);

  /// Null = sessions without a subject.
  final Subject? subject;
  final int minutes;
}

class AnalyticsData {
  const AnalyticsData({
    required this.days,
    required this.minutesByDay,
    required this.subjectSplit,
    required this.streak,
    required this.flashcardAccuracy,
    required this.reviewsCount,
    required this.quizAverage,
    required this.quizAttempts,
    required this.focusCompleted,
    required this.focusStarted,
    required this.tasksCompleted,
  });

  final int days;

  /// Oldest → newest, one entry per day in the window (today last).
  final List<int> minutesByDay;
  final List<SubjectMinutes> subjectSplit;
  final StreakStats streak;
  final double flashcardAccuracy;
  final int reviewsCount;

  /// 0..100, null when no attempts.
  final double? quizAverage;
  final int quizAttempts;
  final int focusCompleted;
  final int focusStarted;
  final int tasksCompleted;

  int get totalMinutes => minutesByDay.fold(0, (a, b) => a + b);
  int get todayMinutes => minutesByDay.isEmpty ? 0 : minutesByDay.last;
  double get focusCompletionRate => focusStarted == 0 ? 0 : focusCompleted / focusStarted;
  bool get isEmpty => totalMinutes == 0 && reviewsCount == 0 && quizAttempts == 0 && tasksCompleted == 0;
}

class AnalyticsRepository {
  AnalyticsRepository(this.db, {this.clock = const SystemClock()});
  final AppDatabase db;
  final Clock clock;

  Stream<AnalyticsData> watch({int days = 30}) => db
      .tableUpdates(TableUpdateQuery.onAllTables([db.studySessions, db.tasks, db.reviews, db.quizAttempts, db.focusSessions, db.subjects]))
      .asyncMap((_) => load(days: days))
      .startWithFuture(load(days: days));

  Future<AnalyticsData> load({int days = 30}) async {
    final today = dateOnly(clock.now());
    final from = DateTime(today.year, today.month, today.day - days + 1);
    // Streak/consistency always look back 28+ days regardless of the chart window.
    final streakFrom = DateTime(today.year, today.month, today.day - 400);

    final sessions = await (db.select(db.studySessions)..where((s) => s.startedAt.isBiggerOrEqualValue(streakFrom))).get();
    final doneTasks = await (db.select(db.tasks)..where((t) => t.status.equals('done') & t.completedAt.isBiggerOrEqualValue(streakFrom))).get();

    final byDay = List<int>.filled(days, 0);
    final bySubject = <String?, int>{};
    for (final s in sessions) {
      final idx = daysBetween(from, s.startedAt);
      if (idx < 0 || idx >= days) continue;
      byDay[idx] += s.minutes;
      bySubject[s.subjectId] = (bySubject[s.subjectId] ?? 0) + s.minutes;
    }
    final subjects = {for (final s in await db.select(db.subjects).get()) s.id: s};
    final split = bySubject.entries.map((e) => SubjectMinutes(e.key == null ? null : subjects[e.key], e.value)).toList()..sort((a, b) => b.minutes.compareTo(a.minutes));

    final activity = [
      for (final s in sessions) DayActivity(day: s.startedAt, studyMinutes: s.minutes),
      for (final t in doneTasks) DayActivity(day: t.completedAt!, tasksCompleted: 1),
    ];
    final streak = StreakCalculator(clock).compute(activity);

    final reviews = await (db.select(db.reviews)..where((r) => r.reviewedAt.isBiggerOrEqualValue(from))).get();
    final attempts = await (db.select(db.quizAttempts)..where((a) => a.finishedAt.isBiggerOrEqualValue(from))).get();
    final scored = attempts.where((a) => a.total > 0).toList();
    final focus = await (db.select(db.focusSessions)..where((f) => f.startedAt.isBiggerOrEqualValue(from) & f.phase.equals('focus'))).get();

    return AnalyticsData(
      days: days,
      minutesByDay: byDay,
      subjectSplit: split,
      streak: streak,
      flashcardAccuracy: Sm2Scheduler.accuracy(reviews.map((r) => r.grade)),
      reviewsCount: reviews.length,
      quizAverage: scored.isEmpty ? null : scored.map((a) => a.score * 100 / a.total).reduce((a, b) => a + b) / scored.length,
      quizAttempts: attempts.length,
      focusCompleted: focus.where((f) => f.completed).length,
      focusStarted: focus.length,
      tasksCompleted: doneTasks.where((t) => !t.completedAt!.isBefore(from)).length,
    );
  }
}

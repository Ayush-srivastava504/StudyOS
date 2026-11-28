import '../../core/clock.dart';

class DayActivity {
  const DayActivity({required this.day, this.studyMinutes = 0, this.tasksCompleted = 0});
  final DateTime day;
  final int studyMinutes;
  final int tasksCompleted;
}

class StreakStats {
  const StreakStats({required this.current, required this.best, required this.consistency});
  final int current;
  final int best;

  /// Counted days in the last 28 (including today) ÷ 28.
  final double consistency;
}

/// A day counts if study minutes >= 15 or at least one task was completed.
/// The current streak ends today or yesterday ("yesterday grace").
class StreakCalculator {
  const StreakCalculator(this.clock);
  final Clock clock;
  static const minMinutes = 15;

  StreakStats compute(Iterable<DayActivity> activity) {
    final totals = <DateTime, (int, int)>{};
    for (final a in activity) {
      final d = dateOnly(a.day);
      final prev = totals[d] ?? (0, 0);
      totals[d] = (prev.$1 + a.studyMinutes, prev.$2 + a.tasksCompleted);
    }
    final counted = {
      for (final e in totals.entries)
        if (e.value.$1 >= minMinutes || e.value.$2 > 0) e.key,
    };
    final today = dateOnly(clock.now());

    var cursor = counted.contains(today) ? today : _addDays(today, -1);
    var current = 0;
    while (counted.contains(cursor)) {
      current++;
      cursor = _addDays(cursor, -1);
    }

    var best = 0;
    final sorted = counted.toList()..sort();
    var run = 0;
    DateTime? prev;
    for (final d in sorted) {
      run = (prev != null && _addDays(prev, 1) == d) ? run + 1 : 1;
      if (run > best) best = run;
      prev = d;
    }

    var last28 = 0;
    for (var i = 0; i < 28; i++) {
      if (counted.contains(_addDays(today, -i))) last28++;
    }
    return StreakStats(current: current, best: best, consistency: last28 / 28);
  }

  // Calendar arithmetic (not Duration) so DST changes never skip or repeat a day.
  static DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
}

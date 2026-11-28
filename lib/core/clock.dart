/// Injectable time source so planners, SM-2, streaks and the timer are deterministic in tests.
abstract class Clock {
  DateTime now();
  const Clock();
}

class SystemClock extends Clock {
  const SystemClock();
  @override
  DateTime now() => DateTime.now();
}

class FixedClock extends Clock {
  FixedClock(this.current);
  DateTime current;
  @override
  DateTime now() => current;
  void advance(Duration d) => current = current.add(d);
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole calendar days from [a] to [b], safe across DST changes.
int daysBetween(DateTime a, DateTime b) => (dateOnly(b).difference(dateOnly(a)).inHours / 24).round();

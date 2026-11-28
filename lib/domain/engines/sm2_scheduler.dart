import '../../core/clock.dart';

/// Review grades shown in the UI, mapped to SM-2 quality 0..5.
enum ReviewGrade {
  again(1),
  hard(3),
  good(4),
  easy(5);

  const ReviewGrade(this.quality);
  final int quality;
}

class CardSchedule {
  const CardSchedule({this.ease = 2.5, this.intervalDays = 0, this.reps = 0, this.lapses = 0, this.dueAt, this.lastReviewedAt});
  final double ease;
  final int intervalDays;
  final int reps;
  final int lapses;
  final DateTime? dueAt;
  final DateTime? lastReviewedAt;

  bool get isDifficult => lapses >= 3 || ease < 1.8;
  bool isDue(DateTime now) => dueAt == null || !dueAt!.isAfter(now);
}

/// Classic SuperMemo-2 as specified in docs/ARCHITECTURE.md §7.2.
class Sm2Scheduler {
  const Sm2Scheduler(this.clock);
  final Clock clock;

  CardSchedule review(CardSchedule s, int quality) {
    if (quality < 0 || quality > 5) throw ArgumentError.value(quality, 'quality', 'must be 0..5');
    final now = clock.now();
    var reps = s.reps;
    var interval = s.intervalDays;
    var lapses = s.lapses;
    if (quality < 3) {
      reps = 0;
      interval = 1;
      lapses++;
    } else {
      reps++;
      interval = reps == 1 ? 1 : reps == 2 ? 6 : (interval * s.ease).round();
    }
    final q = 5 - quality;
    final ease = (s.ease + 0.1 - q * (0.08 + q * 0.02)).clamp(1.3, double.infinity).toDouble();
    return CardSchedule(
      ease: ease,
      intervalDays: interval,
      reps: reps,
      lapses: lapses,
      dueAt: dateOnly(now).add(Duration(days: interval)),
      lastReviewedAt: now,
    );
  }

  /// Share of grades >= 3.
  static double accuracy(Iterable<int> grades) {
    final list = grades.toList();
    if (list.isEmpty) return 0;
    return list.where((g) => g >= 3).length / list.length;
  }
}

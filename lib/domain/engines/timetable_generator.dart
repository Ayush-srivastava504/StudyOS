import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../../core/clock.dart';

class PlanSubject {
  const PlanSubject({required this.id, required this.name, this.difficulty = 3});
  final String id;
  final String name;

  /// 1..5
  final int difficulty;
}

/// Something that needs study time: an unfinished topic or a pending task.
class PlanItem {
  const PlanItem({required this.id, required this.subjectId, required this.title, required this.estMinutes, this.importance = 2, this.dueDate, this.isTask = false});
  final String id;
  final String subjectId;
  final String title;
  final int estMinutes;

  /// 1..3
  final int importance;
  final DateTime? dueDate;
  final bool isTask;
}

class PlanExam {
  const PlanExam({required this.subjectId, required this.date, this.title});
  final String subjectId;
  final DateTime date;
  final String? title;
}

enum BlockKind { study, revision, breakTime }

class PlanBlock {
  const PlanBlock({required this.date, required this.startMin, required this.endMin, required this.kind, this.subjectId, this.itemId, this.reason = '', this.locked = false});
  final DateTime date;
  final int startMin;
  final int endMin;
  final BlockKind kind;
  final String? subjectId;
  final String? itemId;
  final String reason;

  /// Pinned by the user; the generator plans around it and never changes it.
  final bool locked;

  int get minutes => endMin - startMin;
}

class PlanSettings {
  const PlanSettings({this.days = 7, this.dailyMinutes = const {}, this.defaultDailyMinutes = 120, this.dayStartMin = 17 * 60, this.sessionMin = 45, this.breakMin = 10});
  final int days;

  /// Per weekday (DateTime.monday..sunday). Missing weekdays use [defaultDailyMinutes].
  final Map<int, int> dailyMinutes;
  final int defaultDailyMinutes;
  final int dayStartMin;
  final int sessionMin;
  final int breakMin;

  int minutesFor(DateTime d) => dailyMinutes[d.weekday] ?? defaultDailyMinutes;
}

class PlanResult {
  const PlanResult(this.blocks, this.warnings);
  final List<PlanBlock> blocks;
  final List<String> warnings;
}

/// Deterministic, explainable planner (docs/ARCHITECTURE.md §7.1).
///
/// Re-planning is the caller's job: delete future unlocked blocks, then call [generate] with
/// today's clock and the locked blocks. Past blocks are history and are never passed in.
class TimetableGenerator {
  const TimetableGenerator(this.clock);
  final Clock clock;
  static const maxConsecutive = 2;

  PlanResult generate({
    required List<PlanSubject> subjects,
    required List<PlanItem> items,
    List<PlanExam> exams = const [],
    List<PlanBlock> locked = const [],
    PlanSettings settings = const PlanSettings(),
  }) {
    final today = dateOnly(clock.now());
    final subjectById = {for (final s in subjects) s.id: s};
    final validExams = exams.where((e) => subjectById.containsKey(e.subjectId)).toList();
    final itemById = {for (final i in items) i.id: i};
    final remaining = <String, int>{
      for (final i in items)
        if (i.estMinutes > 0 && subjectById.containsKey(i.subjectId)) i.id: i.estMinutes,
    };
    for (final b in locked) {
      final id = b.itemId;
      if (id != null && remaining.containsKey(id) && !b.date.isBefore(today)) {
        remaining[id] = remaining[id]! - b.minutes;
      }
    }
    remaining.removeWhere((_, v) => v <= 0);

    final blocks = <PlanBlock>[];
    // Unplanned minutes per subject on the morning of each exam inside the horizon.
    final leftAtExam = <PlanExam, int>{};
    int leftFor(String sid) => remaining.entries.where((r) => itemById[r.key]!.subjectId == sid).fold<int>(0, (a, r) => a + r.value);

    for (var dayIdx = 0; dayIdx < settings.days; dayIdx++) {
      final day = DateTime(today.year, today.month, today.day + dayIdx);
      for (final e in validExams) {
        if (dateOnly(e.date) == day) leftAtExam[e] = leftFor(e.subjectId);
      }
      final dayLocked = locked.where((b) => dateOnly(b.date) == day).toList()..sort((a, b) => a.startMin.compareTo(b.startMin));
      blocks.addAll(dayLocked);
      final lockedStudy = dayLocked.where((b) => b.kind != BlockKind.breakTime).fold<int>(0, (s, b) => s + b.minutes);
      var budget = settings.minutesFor(day) - lockedStudy;
      // The final break is trimmed, so n slots need n·S + (n−1)·B minutes.
      final slotCount = budget <= 0 ? 0 : (budget + settings.breakMin) ~/ (settings.sessionMin + settings.breakMin);

      // Exam guard: an exam tomorrow reserves half of today's slots for that subject.
      final tomorrow = DateTime(day.year, day.month, day.day + 1);
      final guardExam = validExams.where((e) => dateOnly(e.date) == tomorrow).firstOrNull;
      var reserved = guardExam == null ? 0 : (slotCount / 2).ceil();

      var cursor = settings.dayStartMin;
      String? lastSubject;
      var streak = 0;

      for (var slot = 0; slot < slotCount && budget > 0; slot++) {
        String subjectId;
        String? itemId;
        String reason;
        var kind = BlockKind.study;

        if (reserved > 0) {
          reserved--;
          subjectId = guardExam!.subjectId;
          itemId = _bestItemFor(subjectId, remaining, itemById);
          final sName = subjectById[subjectId]!.name;
          if (itemId == null) {
            kind = BlockKind.revision;
            reason = '$sName: exam tomorrow, revision.';
          } else {
            reason = '$sName: exam tomorrow, finishing unfinished topics.';
          }
        } else {
          final pick = _pick(day, remaining, itemById, subjectById, validExams, lastSubject, streak);
          if (pick != null) {
            (subjectId, itemId, reason) = pick;
          } else {
            // Nothing left to learn: revise the subject with the nearest upcoming exam, if any.
            final next = _nextExam(day, validExams);
            if (next == null) break;
            subjectId = next.subjectId;
            kind = BlockKind.revision;
            reason = '${subjectById[subjectId]!.name}: revision, exam ${_inDays(day, next.date)}.';
          }
        }

        final itemLeft = itemId == null ? settings.sessionMin : remaining[itemId]!;
        final length = math.min(settings.sessionMin, math.min(budget, itemLeft));
        cursor = _skipLocked(cursor, length, dayLocked, settings.breakMin);
        blocks.add(PlanBlock(date: day, startMin: cursor, endMin: cursor + length, kind: kind, subjectId: subjectId, itemId: itemId, reason: reason));
        cursor += length;
        budget -= length;
        if (itemId != null) {
          remaining[itemId] = remaining[itemId]! - length;
          if (remaining[itemId]! <= 0) remaining.remove(itemId);
        }
        streak = subjectId == lastSubject ? streak + 1 : 1;
        lastSubject = subjectId;

        if (slot < slotCount - 1 && budget > 0) {
          blocks.add(PlanBlock(date: day, startMin: cursor, endMin: cursor + settings.breakMin, kind: BlockKind.breakTime, reason: 'Break'));
          cursor += settings.breakMin;
        }
      }
    }

    blocks.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.startMin.compareTo(b.startMin);
    });

    return PlanResult(blocks, _warnings(validExams, subjectById, leftAtExam));
  }

  List<String> _warnings(List<PlanExam> exams, Map<String, PlanSubject> subjects, Map<PlanExam, int> leftAtExam) {
    final fmt = DateFormat('d MMM');
    final warnings = <String>[];
    final seen = <String>{};
    for (final e in [...exams]..sort((a, b) => a.date.compareTo(b.date))) {
      final left = leftAtExam[e];
      if (left == null || left <= 0 || !seen.add(e.subjectId)) continue;
      final h = left / 60;
      final hours = h == h.roundToDouble() ? h.toStringAsFixed(0) : h.toStringAsFixed(1);
      warnings.add('${subjects[e.subjectId]!.name} needs ~$hours h more than you have before ${fmt.format(e.date)}. '
          'Increase daily hours or mark lower-importance topics optional.');
    }
    return warnings;
  }

  int _skipLocked(int start, int length, List<PlanBlock> dayLocked, int gap) {
    var s = start;
    for (final b in dayLocked) {
      if (s < b.endMin && s + length > b.startMin) s = b.endMin + gap;
    }
    return s;
  }

  (String, String, String)? _pick(DateTime day, Map<String, int> remaining, Map<String, PlanItem> itemById, Map<String, PlanSubject> subjects, List<PlanExam> exams, String? last, int streak) {
    if (remaining.isEmpty) return null;
    final available = remaining.keys.map((k) => itemById[k]!).toList();
    final subjectsWithDemand = available.map((i) => i.subjectId).toSet();
    bool blocked(String sid) => sid == last && streak >= maxConsecutive && subjectsWithDemand.length > 1;

    // 1. Items with due dates, earliest deadline first.
    final dated = available.where((i) => i.dueDate != null && !blocked(i.subjectId)).toList()
      ..sort((a, b) {
        final c = a.dueDate!.compareTo(b.dueDate!);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    if (dated.isNotEmpty) {
      final i = dated.first;
      return (i.subjectId, i.id, '${subjects[i.subjectId]!.name}: "${i.title}" is due ${_inDays(day, i.dueDate!)}.');
    }

    // 2. Largest weighted remaining demand per subject.
    String? best;
    var bestScore = -1.0;
    for (final sid in subjectsWithDemand.toList()..sort()) {
      if (blocked(sid)) continue;
      final its = available.where((i) => i.subjectId == sid);
      final demand = its.fold<int>(0, (a, i) => a + remaining[i.id]!);
      final score = weight(subjects[sid]!, its.map((i) => i.importance), _nextExam(day, exams.where((e) => e.subjectId == sid)), day) * demand;
      if (score > bestScore) {
        bestScore = score;
        best = sid;
      }
    }
    if (best == null) return null;
    final itemId = _bestItemFor(best, remaining, itemById)!;
    final s = subjects[best]!;
    final exam = _nextExam(day, exams.where((e) => e.subjectId == best));
    final why = <String>[
      if (exam != null) 'exam ${_inDays(day, exam.date)}',
      if (s.difficulty >= 4) 'difficulty ${s.difficulty}/5',
      if (itemById[itemId]!.importance == 3) 'high-importance topic',
    ];
    if (why.isEmpty) why.add('most study time remaining');
    return (best, itemId, '${s.name}: ${why.join(', ')}.');
  }

  /// w = (1 + 0.25·(d−3)) × (1 + 0.3·(i_avg−2)) × urgency, urgency = 1 + 6 / max(1, days until exam).
  static double weight(PlanSubject s, Iterable<int> importances, PlanExam? exam, DateTime day) {
    final imp = importances.toList();
    final iAvg = imp.isEmpty ? 2.0 : imp.reduce((a, b) => a + b) / imp.length;
    final urgency = exam == null ? 1.0 : 1 + 6 / math.max(1, daysBetween(day, exam.date));
    return (1 + 0.25 * (s.difficulty - 3)) * (1 + 0.3 * (iAvg - 2)) * urgency;
  }

  String? _bestItemFor(String sid, Map<String, int> remaining, Map<String, PlanItem> itemById) {
    final its = remaining.keys.map((k) => itemById[k]!).where((i) => i.subjectId == sid).toList()
      ..sort((a, b) {
        final c = b.importance.compareTo(a.importance);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return its.firstOrNull?.id;
  }

  PlanExam? _nextExam(DateTime day, Iterable<PlanExam> exams) {
    final upcoming = exams.where((e) => !dateOnly(e.date).isBefore(day)).toList()..sort((a, b) => a.date.compareTo(b.date));
    return upcoming.firstOrNull;
  }

  static String _inDays(DateTime day, DateTime target) {
    final n = daysBetween(day, target);
    if (n < 0) return 'overdue';
    if (n == 0) return 'today';
    if (n == 1) return 'tomorrow';
    return 'in $n days';
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:studyos/core/clock.dart';
import 'package:studyos/domain/engines/extractive_summarizer.dart';
import 'package:studyos/domain/engines/pomodoro_machine.dart';
import 'package:studyos/domain/engines/question_drafter.dart';
import 'package:studyos/domain/engines/quiz_scorer.dart';
import 'package:studyos/domain/engines/sm2_scheduler.dart';
import 'package:studyos/domain/engines/streak_calculator.dart';
import 'package:studyos/domain/engines/timetable_generator.dart';

void main() {
  group('SM-2', () {
    final clock = FixedClock(DateTime(2026, 11, 20, 9));
    final sm2 = Sm2Scheduler(clock);

    test('q=5,5,5 gives intervals 1, 6, 16', () {
      var s = const CardSchedule();
      final intervals = <int>[];
      for (var i = 0; i < 3; i++) {
        s = sm2.review(s, 5);
        intervals.add(s.intervalDays);
      }
      // ease grows 2.5 → 2.6 → 2.7 → 2.8; third interval = round(6 × 2.7) = 16
      expect(intervals, [1, 6, 16]);
      expect(s.dueAt, DateTime(2026, 12, 6));
    });

    test('lapse resets reps and counts lapses', () {
      var s = sm2.review(sm2.review(const CardSchedule(), 4), 4);
      s = sm2.review(s, ReviewGrade.again.quality);
      expect(s.reps, 0);
      expect(s.intervalDays, 1);
      expect(s.lapses, 1);
    });

    test('ease never drops below 1.3', () {
      var s = const CardSchedule();
      for (var i = 0; i < 20; i++) {
        s = sm2.review(s, 0);
      }
      expect(s.ease, 1.3);
      expect(s.isDifficult, isTrue);
    });

    test('accuracy is share of grades >= 3', () {
      expect(Sm2Scheduler.accuracy([1, 3, 4, 5]), 0.75);
      expect(Sm2Scheduler.accuracy([]), 0);
    });
  });

  group('Streak', () {
    final clock = FixedClock(DateTime(2026, 11, 20, 23, 50));
    final calc = StreakCalculator(clock);
    DayActivity day(int d, {int min = 30, int tasks = 0}) => DayActivity(day: DateTime(2026, 11, d, 12), studyMinutes: min, tasksCompleted: tasks);

    test('counts consecutive days ending today', () {
      final s = calc.compute([day(18), day(19), day(20)]);
      expect(s.current, 3);
      expect(s.best, 3);
    });

    test('yesterday grace keeps the streak alive', () {
      expect(calc.compute([day(18), day(19)]).current, 2);
    });

    test('a gap breaks the streak; best remembers older run', () {
      final s = calc.compute([day(10), day(11), day(12), day(13), day(19), day(20)]);
      expect(s.current, 2);
      expect(s.best, 4);
    });

    test('under 15 minutes only counts with a completed task', () {
      expect(calc.compute([day(20, min: 10)]).current, 0);
      expect(calc.compute([day(20, min: 0, tasks: 1)]).current, 1);
    });

    test('several sessions on one day add up', () {
      expect(calc.compute([day(20, min: 8), day(20, min: 8)]).current, 1);
    });

    test('consistency over 28 days', () {
      final s = calc.compute([for (var d = 1; d <= 14; d++) day(d + 6)]);
      expect(s.consistency, 14 / 28);
    });
  });

  group('Pomodoro', () {
    late FixedClock clock;
    late PomodoroMachine m;
    setUp(() {
      clock = FixedClock(DateTime(2026, 11, 20, 10));
      m = PomodoroMachine(clock);
    });

    test('pause/resume preserves remaining time', () {
      var s = m.start(PomodoroPreset.classic);
      clock.advance(const Duration(minutes: 10));
      s = m.pause(s);
      expect(s.remaining(clock.now()), const Duration(minutes: 15));
      clock.advance(const Duration(hours: 2));
      expect(s.remaining(clock.now()), const Duration(minutes: 15));
      s = m.resume(s);
      expect(s.phaseEndsAt, clock.now().add(const Duration(minutes: 15)));
    });

    test('backgrounded past the end auto-advances to the break', () {
      var s = m.start(PomodoroPreset.classic);
      clock.advance(const Duration(minutes: 27));
      final r = m.advance(s);
      s = r.state;
      expect(r.completed.single.phase, PomodoroPhase.focus);
      expect(s.phase, PomodoroPhase.shortBreak);
      expect(s.remaining(clock.now()), const Duration(minutes: 3));
    });

    test('away through focus and break stops idle before the next focus', () {
      final s = m.start(PomodoroPreset.classic);
      clock.advance(const Duration(hours: 3));
      final r = m.advance(s);
      expect(r.completed.map((c) => c.phase), [PomodoroPhase.focus, PomodoroPhase.shortBreak]);
      expect(r.state.phase, PomodoroPhase.idle);
      expect(r.state.completedFocus, 1);
    });

    test('long break after 4 focus cycles', () {
      var s = m.start(PomodoroPreset.classic);
      final phases = <PomodoroPhase>[];
      for (var i = 0; i < 4; i++) {
        clock.advance(const Duration(minutes: 25));
        s = m.advance(s).state;
        phases.add(s.phase);
        clock.current = s.phaseEndsAt!;
        s = m.advance(s).state;
        s = m.nextFocus(s);
      }
      expect(phases, [PomodoroPhase.shortBreak, PomodoroPhase.shortBreak, PomodoroPhase.shortBreak, PomodoroPhase.longBreak]);
    });

    test('state survives JSON round-trip (cold start)', () {
      final s = m.pause(m.start(PomodoroPreset.deep));
      final back = PomodoroState.fromJson(s.toJson());
      expect(back.phase, PomodoroPhase.focus);
      expect(back.preset.focusMin, 50);
      expect(back.pausedRemaining, const Duration(minutes: 50));
    });
  });

  group('Timetable', () {
    final clock = FixedClock(DateTime(2026, 11, 20, 8)); // Friday
    final gen = TimetableGenerator(clock);
    const maths = PlanSubject(id: 'm', name: 'Maths', difficulty: 3);
    const physics = PlanSubject(id: 'p', name: 'Physics', difficulty: 5);
    const history = PlanSubject(id: 'h', name: 'History', difficulty: 2);
    List<PlanItem> topics(String sid, int n, {int minutes = 90, int importance = 2}) =>
        [for (var i = 0; i < n; i++) PlanItem(id: '$sid$i', subjectId: sid, title: '$sid topic $i', estMinutes: minutes, importance: importance)];
    const settings = PlanSettings(days: 7, defaultDailyMinutes: 120, sessionMin: 45, breakMin: 10);

    Iterable<PlanBlock> study(PlanResult r) => r.blocks.where((b) => b.kind != BlockKind.breakTime);

    test('respects the daily cap and never overlaps', () {
      final r = gen.generate(subjects: [maths, physics], items: [...topics('m', 10), ...topics('p', 10)], settings: settings);
      final byDay = <DateTime, List<PlanBlock>>{};
      for (final b in r.blocks) {
        byDay.putIfAbsent(b.date, () => []).add(b);
      }
      expect(byDay.length, 7);
      for (final blocks in byDay.values) {
        expect(blocks.where((b) => b.kind != BlockKind.breakTime).fold<int>(0, (a, b) => a + b.minutes), lessThanOrEqualTo(120));
        for (var i = 1; i < blocks.length; i++) {
          expect(blocks[i].startMin, greaterThanOrEqualTo(blocks[i - 1].endMin));
        }
        expect(blocks.last.kind, isNot(BlockKind.breakTime), reason: 'final break is trimmed');
      }
    });

    test('every block explains itself', () {
      final r = gen.generate(subjects: [maths], items: topics('m', 3), settings: settings);
      expect(study(r).every((b) => b.reason.startsWith('Maths')), isTrue);
    });

    test('higher difficulty gets a larger share', () {
      final r = gen.generate(subjects: [history, physics], items: [...topics('h', 20), ...topics('p', 20)], settings: settings);
      final p = study(r).where((b) => b.subjectId == 'p').length;
      final h = study(r).where((b) => b.subjectId == 'h').length;
      expect(p, greaterThan(h));
    });

    test('a near exam raises that subject\'s share', () {
      final items = [...topics('m', 20), ...topics('h', 20)];
      final base = gen.generate(subjects: [maths, history], items: items, settings: settings);
      final withExam = gen.generate(subjects: [maths, history], items: items, exams: [PlanExam(subjectId: 'h', date: DateTime(2026, 11, 23))], settings: settings);
      int hist(PlanResult r) => study(r).where((b) => b.subjectId == 'h' && b.date.isBefore(DateTime(2026, 11, 23))).length;
      expect(hist(withExam), greaterThan(hist(base)));
    });

    test('no more than 2 consecutive slots of one subject when others have work', () {
      final r = gen.generate(subjects: [physics, history], items: [...topics('p', 20), ...topics('h', 20)], settings: const PlanSettings(days: 2, defaultDailyMinutes: 300));
      for (final day in {for (final b in r.blocks) b.date}) {
        final seq = study(r).where((b) => b.date == day).map((b) => b.subjectId).toList();
        for (var i = 2; i < seq.length; i++) {
          expect(seq[i] == seq[i - 1] && seq[i] == seq[i - 2], isFalse, reason: '$seq');
        }
      }
    });

    test('day before an exam reserves half the slots', () {
      final r = gen.generate(
        subjects: [maths, history],
        items: [...topics('m', 20), ...topics('h', 20)],
        exams: [PlanExam(subjectId: 'm', date: DateTime(2026, 11, 21))],
        settings: const PlanSettings(days: 1, defaultDailyMinutes: 230),
      );
      final today = study(r).toList();
      expect(today.length, 4);
      expect(today.take(2).every((b) => b.subjectId == 'm' && b.reason.contains('exam tomorrow')), isTrue);
    });

    test('due tasks come first, earliest deadline first', () {
      final r = gen.generate(
        subjects: [maths, history],
        items: [
          ...topics('h', 5),
          PlanItem(id: 't2', subjectId: 'm', title: 'Worksheet', estMinutes: 45, dueDate: DateTime(2026, 11, 24), isTask: true),
          PlanItem(id: 't1', subjectId: 'h', title: 'Essay', estMinutes: 45, dueDate: DateTime(2026, 11, 22), isTask: true),
        ],
        settings: settings,
      );
      final first = study(r).take(2).map((b) => b.itemId).toList();
      expect(first, ['t1', 't2']);
      expect(study(r).first.reason, contains('due in 2 days'));
    });

    test('infeasible plan warns instead of overfilling', () {
      final r = gen.generate(
        subjects: [physics],
        items: topics('p', 10, minutes: 120),
        exams: [PlanExam(subjectId: 'p', date: DateTime(2026, 11, 23))],
        settings: settings,
      );
      expect(r.warnings.single, startsWith('Physics needs ~'));
      expect(r.warnings.single, contains('23 Nov'));
    });

    test('locked blocks are kept and planned around', () {
      final lockedBlock = PlanBlock(date: DateTime(2026, 11, 20), startMin: 17 * 60, endMin: 17 * 60 + 60, kind: BlockKind.study, subjectId: 'h', itemId: 'h0', reason: 'Pinned', locked: true);
      final r = gen.generate(subjects: [maths, history], items: [...topics('m', 5), ...topics('h', 5, minutes: 60)], locked: [lockedBlock], settings: settings);
      final todays = r.blocks.where((b) => b.date == DateTime(2026, 11, 20)).toList();
      expect(todays.where((b) => b.locked).single.reason, 'Pinned');
      for (final b in todays.where((b) => !b.locked)) {
        expect(b.startMin >= lockedBlock.endMin || b.endMin <= lockedBlock.startMin, isTrue);
      }
      expect(study(r).where((b) => b.itemId == 'h0' && !b.locked), isEmpty, reason: 'locked block already covers h0');
      expect(todays.where((b) => !b.locked && b.kind != BlockKind.breakTime).fold<int>(0, (a, b) => a + b.minutes), lessThanOrEqualTo(60));
    });

    test('deterministic for the same input', () {
      List<String> run() => gen.generate(subjects: [maths, physics, history], items: [...topics('m', 6), ...topics('p', 6), ...topics('h', 6)], settings: settings).blocks.map((b) => '${b.date}${b.startMin}${b.itemId}').toList();
      expect(run(), run());
    });
  });

  group('Quiz', () {
    final qs = [
      const QuizQuestion(id: '1', type: QuestionType.mcq, prompt: '2+2?', options: ['3', '4', '5'], correctIndex: 1),
      QuizQuestion.trueFalse(id: '2', prompt: 'Sky is green', answer: false),
      QuizQuestion.trueFalse(id: '3', prompt: 'Water is wet', answer: true),
    ];

    test('scores answers and lists mistakes', () {
      final s = const QuizScorer().score(qs, {'1': 1, '2': 0});
      expect(s.correct, 1);
      expect(s.unanswered, 1);
      expect(s.mistakes.map((m) => m.question.id), ['2', '3']);
      expect(s.percent, closeTo(33.3, 0.1));
    });

    test('time-out remaining hits zero', () {
      final start = DateTime(2026, 1, 1, 10);
      expect(QuizScorer.remaining(startedAt: start, timeLimitSec: 60, now: start.add(const Duration(seconds: 90))), Duration.zero);
    });

    test('validation catches duplicate options', () {
      expect(const QuizQuestion(id: 'x', type: QuestionType.mcq, prompt: 'Q', options: ['a', 'A'], correctIndex: 0).validate(), isNotNull);
      expect(qs.first.validate(), isNull);
    });
  });

  group('Summarizer & drafter', () {
    const text = '''
Photosynthesis is the process by which green plants convert light energy into chemical energy. It takes place mainly in the chloroplasts of leaf cells.
The light-dependent reactions occur in the thylakoid membranes and produce ATP and NADPH. Oxygen is released as a by-product of splitting water.

The Calvin cycle uses ATP and NADPH to fix carbon dioxide into glucose. This cycle happens in the stroma.
Chlorophyll is a green pigment that absorbs mostly blue and red light. Plants look green because chlorophyll reflects green wavelengths.
Factors such as light intensity, carbon dioxide concentration and temperature limit the rate of photosynthesis. Farmers use greenhouses to control these factors.
''';

    test('summary is deterministic, ordered and sized', () {
      const s = ExtractiveSummarizer();
      final a = s.summarize(text, k: 3);
      expect(a.length, 3);
      expect(a.map((x) => x.index).toList(), [...a.map((x) => x.index)]..sort());
      expect(s.summarize(text, k: 3).map((x) => x.text), a.map((x) => x.text));
    });

    test('empty and tiny text', () {
      expect(const ExtractiveSummarizer().summarize(''), isEmpty);
      expect(const ExtractiveSummarizer().summarize('One sentence only.').single.text, 'One sentence only.');
    });

    test('large text stays fast', () {
      final big = List.generate(4000, (i) => 'Sentence number $i discusses topic ${i % 37} with detail ${i % 11}.').join(' ');
      final sw = Stopwatch()..start();
      final r = const ExtractiveSummarizer().summarize(big);
      expect(r.length, 30);
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });

    test('drafts definition cards and cloze cards', () {
      final drafts = const QuestionDrafter().draft(text, max: 6);
      expect(drafts.any((d) => d.front == 'What is Photosynthesis?' && d.back.startsWith('The process')), isTrue);
      expect(drafts.any((d) => d.front == 'What is Chlorophyll?'), isTrue);
      expect(drafts.any((d) => d.front.contains('_____')), isTrue);
      expect(drafts.length, lessThanOrEqualTo(6));
    });
  });
}

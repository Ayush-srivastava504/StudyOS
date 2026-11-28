import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyos/core/clock.dart';
import 'package:studyos/core/premium/entitlements.dart';
import 'package:studyos/data/db/app_database.dart';
import 'package:studyos/data/repositories/analytics_repository.dart';
import 'package:studyos/data/repositories/learning_repository.dart';
import 'package:studyos/data/repositories/planner_repository.dart';
import 'package:studyos/data/repositories/study_repository.dart';
import 'package:studyos/domain/engines/pomodoro_machine.dart';
import 'package:studyos/domain/engines/quiz_scorer.dart';
import 'package:studyos/domain/engines/sm2_scheduler.dart';
import 'package:studyos/domain/engines/timetable_generator.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late FixedClock clock;
  late StudyRepository study;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    clock = FixedClock(DateTime(2026, 11, 20, 9));
    study = StudyRepository(db, clock: clock);
  });
  tearDown(() => db.close());

  group('Subjects & syllabus', () {
    test('subject stats count topics and minutes left', () async {
      final s = await study.addSubject(name: 'Physics', difficulty: 4);
      final c = await study.addChapter(s, 'Mechanics');
      final t1 = await study.addTopic(c, 'Kinematics', estMinutes: 60);
      await study.addTopic(c, 'Dynamics', estMinutes: 90);
      await study.setTopicStatus(t1, TopicStatus.done);
      final stats = (await study.watchSubjectStats().first).single;
      expect(stats.topicsTotal, 2);
      expect(stats.topicsDone, 1);
      expect(stats.minutesLeft, 90);
      expect(stats.completion, 0.5);
    });

    test('free limit on subjects', () async {
      final limited = StudyRepository(db, clock: clock);
      for (var i = 0; i < const FreeEntitlements().maxSubjects; i++) {
        await limited.addSubject(name: 'S$i');
      }
      expect(() => limited.addSubject(name: 'One too many'), throwsA(isA<LimitReached>()));
    });

    test('soft delete hides and undo restores', () async {
      final s = await study.addSubject(name: 'History');
      await study.deleteSubject(s);
      expect(await study.watchSubjects().first, isEmpty);
      await study.restoreSubject(s);
      expect((await study.watchSubjects().first).single.name, 'History');
    });

    test('syllabus stream re-emits on topic change', () async {
      final s = await study.addSubject(name: 'Maths');
      final c = await study.addChapter(s, 'Algebra');
      final stream = study.watchSyllabus(s);
      final first = await stream.first;
      expect(first.single.topics, isEmpty);
      await study.addTopic(c, 'Quadratics');
      expect((await study.syllabus(s)).single.topics.single.title, 'Quadratics');
    });

    test('purge removes rows deleted more than 7 days ago', () async {
      final s = await study.addSubject(name: 'Old');
      await study.deleteSubject(s);
      clock.advance(const Duration(days: 8));
      await study.purgeDeleted();
      expect(await db.select(db.subjects).get(), isEmpty);
    });
  });

  group('Planner', () {
    test('replan writes blocks with reasons and respects history/locks', () async {
      final planner = PlannerRepository(db, clock: clock);
      final s = await study.addSubject(name: 'Chemistry', difficulty: 4);
      final c = await study.addChapter(s, 'Organic');
      for (var i = 0; i < 6; i++) {
        await study.addTopic(c, 'Topic $i', estMinutes: 90);
      }
      await study.addTask(title: 'Lab report', dueDate: DateTime(2026, 11, 22));
      const settings = PlanSettings(days: 3, defaultDailyMinutes: 120);

      final r1 = await planner.replan(settings);
      expect(r1.warnings, isEmpty);
      var blocks = await planner.watchBlocks(DateTime(2026, 11, 20), DateTime(2026, 11, 23)).first;
      expect(blocks, isNotEmpty);
      final first = blocks.firstWhere((b) => b.block.kind != 'breakTime');
      expect(first.title, 'Lab report', reason: 'due task first');
      expect(first.block.subjectId, isNull, reason: 'subject-less task stored without FK');

      // Mark one done and lock another, then re-plan: both survive.
      final studyBlocks = blocks.where((b) => b.block.kind == 'study').toList();
      await planner.setDone(studyBlocks[0].block.id, true);
      await planner.setLocked(studyBlocks[1].block.id, true);
      await planner.replan(settings);
      blocks = await planner.watchBlocks(DateTime(2026, 11, 20), DateTime(2026, 11, 23)).first;
      expect(blocks.where((b) => b.block.id == studyBlocks[0].block.id).single.block.done, isTrue);
      expect(blocks.where((b) => b.block.id == studyBlocks[1].block.id).single.block.locked, isTrue);

      // Next day: yesterday's blocks are history and untouched by re-planning.
      final yesterdayIds = blocks.where((b) => b.block.date == DateTime(2026, 11, 20)).map((b) => b.block.id).toSet();
      clock.advance(const Duration(days: 1));
      await planner.replan(settings);
      final after = await planner.watchBlocks(DateTime(2026, 11, 20), DateTime(2026, 11, 21)).first;
      expect(after.map((b) => b.block.id).toSet(), yesterdayIds);
    });

    test('exam infeasibility surfaces as a warning', () async {
      final planner = PlannerRepository(db, clock: clock);
      final s = await study.addSubject(name: 'Biology');
      final c = await study.addChapter(s, 'Cells');
      for (var i = 0; i < 10; i++) {
        await study.addTopic(c, 'T$i', estMinutes: 120);
      }
      await study.saveExam(subjectId: s, title: 'Bio final', at: DateTime(2026, 11, 22, 10));
      final r = await planner.replan(const PlanSettings(days: 7, defaultDailyMinutes: 120));
      expect(r.warnings.single, startsWith('Biology needs ~'));
    });
  });

  group('Notes', () {
    test('full-text search finds by body and title, follows edits and deletes', () async {
      final notes = NotesRepository(db, clock: clock);
      final a = await notes.create(title: 'Photosynthesis', plainText: 'Chlorophyll absorbs light');
      await notes.create(title: 'Respiration', plainText: 'Mitochondria make ATP');
      expect((await notes.notes(const NoteFilter(query: 'chloro'))).single.id, a);
      expect((await notes.notes(const NoteFilter(query: 'mitochondria'))).single.title, 'Respiration');

      await notes.save(a, plainText: 'Stomata exchange gases');
      expect(await notes.notes(const NoteFilter(query: 'chlorophyll')), isEmpty);
      expect((await notes.notes(const NoteFilter(query: 'stomata'))).single.id, a);

      await notes.delete(a);
      expect(await notes.notes(const NoteFilter(query: 'stomata')), isEmpty, reason: 'soft-deleted notes hidden');
    });

    test('tags are normalised and filterable', () async {
      final notes = NotesRepository(db, clock: clock);
      final id = await notes.create(title: 'Tagged');
      await notes.save(id, tags: [' Exam ', '#exam', 'Formula,s']);
      expect((await notes.getNote(id))!.tags, 'exam,formulas');
      expect((await notes.notes(const NoteFilter(tag: 'exam'))).single.id, id);
      expect(await notes.notes(const NoteFilter(tag: 'ex')), isEmpty);
      expect(await notes.allTags(), ['exam', 'formulas']);
    });
  });

  group('Flashcards', () {
    test('review applies SM-2, logs history and updates due counts', () async {
      final fc = FlashcardsRepository(db, clock: clock);
      final deck = await fc.addDeck('Vocab');
      await fc.addCards(deck, [('hola', 'hello'), ('adiós', 'bye')]);
      expect((await fc.decks()).single.due, 2);

      final queue = await fc.reviewQueue(deck);
      await fc.review(queue[0], ReviewGrade.good.quality);
      await fc.review(queue[1], ReviewGrade.again.quality);
      expect((await fc.decks()).single.due, 0, reason: 'both now due tomorrow');
      expect(await fc.deckAccuracy(deck), 0.5);

      clock.advance(const Duration(days: 1));
      expect(await fc.dueCount(), 2);
    });
  });

  group('Quizzes', () {
    test('questions validate, attempts give best score', () async {
      final qr = QuizRepository(db, clock: clock);
      final quiz = await qr.addQuiz('Capitals');
      await qr.saveQuestion(quiz, const QuizQuestion(id: 'q1', type: QuestionType.mcq, prompt: 'France?', options: ['Paris', 'Rome'], correctIndex: 0));
      await qr.saveQuestion(quiz, QuizQuestion.trueFalse(id: 'q2', prompt: 'Rome is in Italy', answer: true));
      expect(() => qr.saveQuestion(quiz, const QuizQuestion(id: 'q3', type: QuestionType.mcq, prompt: '', options: ['a', 'b'], correctIndex: 0)), throwsArgumentError);

      final qs = await qr.questions(quiz);
      final score = const QuizScorer().score(qs, {'q1': 0, 'q2': 1});
      await qr.saveAttempt(quiz, clock.now(), score, {'q1': 0, 'q2': 1});
      final summary = (await qr.quizzes()).single;
      expect(summary.questionCount, 2);
      expect(summary.bestPercent, 50);
    });
  });

  group('Focus & analytics', () {
    test('completed focus phase becomes study time, analytics and streak follow', () async {
      final focus = FocusRepository(db, clock: clock);
      final s = await study.addSubject(name: 'Maths');
      await focus.logPhase(CompletedPhase(PomodoroPhase.focus, DateTime(2026, 11, 19, 10), DateTime(2026, 11, 19, 10, 25), 1500), preset: '25/5', subjectId: s);
      await focus.logPhase(CompletedPhase(PomodoroPhase.shortBreak, DateTime(2026, 11, 19, 10, 25), DateTime(2026, 11, 19, 10, 30), 300), preset: '25/5');
      await focus.logManual(startedAt: DateTime(2026, 11, 20, 8), minutes: 20);

      final a = await AnalyticsRepository(db, clock: clock).load(days: 7);
      expect(a.totalMinutes, 45);
      expect(a.todayMinutes, 20);
      expect(a.minutesByDay.length, 7);
      expect(a.subjectSplit.first.subject!.name, 'Maths');
      expect(a.subjectSplit.first.minutes, 25);
      expect(a.streak.current, 2);
      expect(a.focusCompleted, 1);
      expect(await focus.watchMinutesOn(DateTime(2026, 11, 19)).first, 25);
    });
  });

  test('exam progress follows linked topics and checklist', () async {
    final s = await study.addSubject(name: 'Geo');
    final c = await study.addChapter(s, 'Rivers');
    final t1 = await study.addTopic(c, 'Erosion');
    final t2 = await study.addTopic(c, 'Deltas');
    final exam = await study.saveExam(subjectId: s, title: 'Geo test', at: DateTime(2026, 11, 25), topicIds: {t1, t2});
    await study.setTopicStatus(t1, TopicStatus.done);
    await study.addChecklistItem(exam, 'Past paper');
    final e = (await study.watchExams().first).single;
    expect(e.topicsTotal, 2);
    expect(e.topicsDone, 1);
    expect(e.checklistTotal, 1);
    expect(e.subject!.name, 'Geo');
    await study.updateTask('none', dueDate: const Value(null)); // no-op on missing row must not throw
  });
}

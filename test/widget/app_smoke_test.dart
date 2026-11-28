import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studyos/core/clock.dart';
import 'package:studyos/core/prefs/app_prefs.dart';
import 'package:studyos/core/providers.dart';
import 'package:studyos/core/router/app_router.dart';
import 'package:studyos/data/db/app_database.dart';
import 'package:studyos/domain/engines/quiz_scorer.dart';
import 'package:studyos/main.dart';

/// Boots the real app on an in-memory DB and walks every tab, so a screen that
/// throws during build fails here instead of on a phone.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<AppDatabase> boot(WidgetTester tester, {required bool onboarded}) async {
    SharedPreferences.setMockInitialValues({'onboardingDone': onboarded});
    final sp = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(sp),
        databaseProvider.overrideWithValue(db),
        appDirProvider.overrideWithValue('.'),
        clockProvider.overrideWithValue(FixedClock(DateTime(2026, 11, 21, 9))),
      ],
      child: const StudyOSApp(),
    ));
    await settle(tester);
    return db;
  }

  Future<void> shutdown(WidgetTester tester, AppDatabase db) async {
    // Unmount first so drift stream subscriptions cancel before the DB closes.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }

  testWidgets('first launch shows onboarding and Skip lands on Home', (tester) async {
    final db = await boot(tester, onboarded: false);
    expect(find.text('Skip'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await settle(tester);
    expect(find.text('Today\'s plan'), findsOneWidget);
    await shutdown(tester, db);
  });

  testWidgets('every tab and profile page builds without errors', (tester) async {
    final db = await boot(tester, onboarded: true);
    expect(find.text('Today\'s plan'), findsOneWidget);

    for (final tab in ['Planner', 'Subjects', 'Focus', 'Profile', 'Home']) {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$tab tab threw');
    }

    final container = ProviderScope.containerOf(tester.element(find.byType(StudyOSApp)));
    final router = container.read(routerProvider);
    for (final path in [
      '/home/exams',
      '/subjects/notes',
      '/focus/history',
      '/profile/analytics',
      '/profile/settings',
      '/profile/notifications',
      '/profile/backup',
      '/profile/premium',
      '/profile/privacy',
    ]) {
      router.go(path);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$path threw');
    }
    await shutdown(tester, db);
  });

  testWidgets('detail screens build with real data', (tester) async {
    final db = await boot(tester, onboarded: true);
    final container = ProviderScope.containerOf(tester.element(find.byType(StudyOSApp)));
    late String subject, note, deck, quiz, exam;
    Future<void> seed() async {
      final study = container.read(studyRepoProvider);
      subject = await study.addSubject(name: 'Physics', difficulty: 4);
      final chapter = await study.addChapter(subject, 'Mechanics');
      final topic = await study.addTopic(chapter, 'Kinematics', estMinutes: 60);
      await study.addTopic(chapter, 'Dynamics', estMinutes: 90);
      await study.addTask(title: 'Revise vectors', subjectId: subject, dueDate: DateTime(2026, 11, 23));
      exam = await study.saveExam(subjectId: subject, title: 'Physics midterm', at: DateTime(2026, 12, 5, 10), topicIds: {topic});
      await study.addChecklistItem(exam, 'Formula sheet');
      note = await container.read(notesRepoProvider).create(subjectId: subject, title: 'Newton laws', plainText: 'F = ma');
      final fc = container.read(flashcardsRepoProvider);
      deck = await fc.addDeck('Units', subjectId: subject);
      await fc.addCards(deck, [('Force', 'Newton'), ('Energy', 'Joule')]);
      final qr = container.read(quizRepoProvider);
      quiz = await qr.addQuiz('Basics', subjectId: subject);
      await qr.saveQuestion(quiz, const QuizQuestion(id: 'q1', type: QuestionType.mcq, prompt: 'Unit of force?', options: ['Newton', 'Watt'], correctIndex: 0));
      await qr.saveQuestion(quiz, QuizQuestion.trueFalse(id: 'q2', prompt: 'Energy is in joules', answer: true));
      await container.read(replanProvider)();
    }

    // Drive the seed future with frames: the in-memory DB lives in the test's fake-async zone.
    var seeded = false;
    seed().then((_) => seeded = true);
    for (var i = 0; i < 50 && !seeded; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(seeded, isTrue, reason: 'seeding did not finish');
    await settle(tester);

    final router = container.read(routerProvider);
    // path → text that proves the seeded data reached the screen (null: just must build).
    final visits = <String, String?>{
      '/home': null,
      '/planner': null,
      '/subjects': 'Physics',
      '/subjects/$subject': 'Mechanics',
      '/home/exams': 'Physics midterm',
      '/home/exams/$exam': 'Formula sheet',
      '/home/exams/$exam/edit': null,
      '/notes/$note': null,
      '/decks/$deck': 'Force',
      '/decks/$deck/review': '1 / 2', // queue is shuffled, so check progress not the card
      '/quizzes/$quiz': 'Unit of force?',
      '/quizzes/$quiz/play': 'Unit of force?',
      '/profile/analytics': null,
    };
    for (final MapEntry(key: path, value: text) in visits.entries) {
      router.go(path);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$path threw');
      if (text != null) expect(find.textContaining(text), findsWidgets, reason: '$path should show "$text"');
    }
    await shutdown(tester, db);
  });
}

/// pumpAndSettle can spin forever on looping animations (progress rings,
/// timers), so pump a fixed number of frames instead.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backup/backup_service.dart';
import '../data/db/app_database.dart';
import '../data/files/file_store.dart';
import '../data/notifications/notification_scheduler.dart';
import '../data/repositories/analytics_repository.dart';
import '../data/repositories/learning_repository.dart';
import '../data/repositories/planner_repository.dart';
import '../data/repositories/study_repository.dart';
import '../domain/engines/timetable_generator.dart';
import 'ads/ad_service.dart';
import 'clock.dart';
import 'premium/entitlements.dart';
import 'prefs/app_prefs.dart';

/// Overridden in main() / tests.
final databaseProvider = Provider<AppDatabase>((ref) => throw UnimplementedError());
final appDirProvider = Provider<String>((ref) => throw UnimplementedError());
final adServiceProvider = Provider<AdService>((ref) => const NoopAdService());
final clockProvider = Provider<Clock>((ref) => const SystemClock());
final notificationsProvider = Provider<NotificationScheduler>((ref) => const NoopNotificationScheduler());
final entitlementsProvider = Provider<Entitlements>((ref) => const FreeEntitlements());

final fileStoreProvider = Provider((ref) => FileStore(ref.watch(appDirProvider)));
final studyRepoProvider = Provider((ref) => StudyRepository(ref.watch(databaseProvider), entitlements: ref.watch(entitlementsProvider), clock: ref.watch(clockProvider)));
final plannerRepoProvider = Provider((ref) => PlannerRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider)));
final notesRepoProvider = Provider((ref) => NotesRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider)));
final flashcardsRepoProvider = Provider((ref) => FlashcardsRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider), entitlements: ref.watch(entitlementsProvider)));
final quizRepoProvider = Provider((ref) => QuizRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider)));
final focusRepoProvider = Provider((ref) => FocusRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider)));
final pdfRepoProvider = Provider((ref) => PdfRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider), entitlements: ref.watch(entitlementsProvider)));
final analyticsRepoProvider = Provider((ref) => AnalyticsRepository(ref.watch(databaseProvider), clock: ref.watch(clockProvider)));
final backupServiceProvider = Provider((ref) => BackupService(ref.watch(databaseProvider), ref.watch(appDirProvider), ref.watch(sharedPrefsProvider)));

// ── Streams used across screens ──
final subjectsProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchSubjects());
final subjectStatsProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchSubjectStats());
final subjectProvider = StreamProvider.family((ref, String id) => ref.watch(studyRepoProvider).watchSubject(id));
final syllabusProvider = StreamProvider.family((ref, String subjectId) => ref.watch(studyRepoProvider).watchSyllabus(subjectId));
final pendingTasksProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchTasks(pendingOnly: true));
final allTasksProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchTasks());
final examsProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchExams());
final upcomingExamsProvider = StreamProvider((ref) => ref.watch(studyRepoProvider).watchExams(upcomingOnly: true));
final checklistProvider = StreamProvider.family((ref, String examId) => ref.watch(studyRepoProvider).watchChecklist(examId));

final blocksProvider = StreamProvider.family((ref, (DateTime, DateTime) range) => ref.watch(plannerRepoProvider).watchBlocks(range.$1, range.$2));

final notesProvider = StreamProvider.family((ref, NoteFilter f) => ref.watch(notesRepoProvider).watchNotes(f));
final decksProvider = StreamProvider.family((ref, String? subjectId) => ref.watch(flashcardsRepoProvider).watchDecks(subjectId: subjectId));
final cardsProvider = StreamProvider.family((ref, String deckId) => ref.watch(flashcardsRepoProvider).watchCards(deckId));
final quizzesProvider = StreamProvider.family((ref, String? subjectId) => ref.watch(quizRepoProvider).watchQuizzes(subjectId: subjectId));
final questionsProvider = StreamProvider.family((ref, String quizId) => ref.watch(quizRepoProvider).watchQuestions(quizId));
final attemptsProvider = StreamProvider.family((ref, String quizId) => ref.watch(quizRepoProvider).watchAttempts(quizId));
final pdfsProvider = StreamProvider.family((ref, String? subjectId) => ref.watch(pdfRepoProvider).watchPdfs(subjectId: subjectId));
final bookmarksProvider = StreamProvider.family((ref, String pdfId) => ref.watch(pdfRepoProvider).watchBookmarks(pdfId));
final focusHistoryProvider = StreamProvider((ref) => ref.watch(focusRepoProvider).watchFocusHistory());
final todayMinutesProvider = StreamProvider((ref) => ref.watch(focusRepoProvider).watchMinutesOn(ref.watch(clockProvider).now()));
final analyticsProvider = StreamProvider.family((ref, int days) => ref.watch(analyticsRepoProvider).watch(days: days));

/// Re-plans from today with the student's settings. Call after completing, skipping or delaying work.
final replanProvider = Provider<Future<PlanResult> Function()>((ref) {
  return () async {
    final result = await ref.read(plannerRepoProvider).replan(ref.read(appPrefsProvider).planSettings);
    ref.read(planWarningsProvider.notifier).set(result.warnings);
    return result;
  };
});

class PlanWarnings extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void set(List<String> w) => state = w;
}

final planWarningsProvider = NotifierProvider<PlanWarnings, List<String>>(PlanWarnings.new);

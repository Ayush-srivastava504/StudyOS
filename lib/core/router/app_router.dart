import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/analytics/analytics_screen.dart';
import '../../features/dashboard/home_screen.dart';
import '../../features/exams/exams_screens.dart';
import '../../features/flashcards/flashcards_screens.dart';
import '../../features/notes/notes_screens.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../features/pdf_assistant/pdf_screens.dart';
import '../../features/planner/planner_screen.dart';
import '../../features/pomodoro/focus_screen.dart';
import '../../features/quizzes/quiz_screens.dart';
import '../../features/settings/settings_screens.dart';
import '../../features/subjects/subjects_screens.dart';
import '../prefs/app_prefs.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final onboarded = ValueNotifier(ref.read(appPrefsProvider).onboardingDone);
  ref.listen(appPrefsProvider.select((p) => p.onboardingDone), (_, v) => onboarded.value = v);
  ref.onDispose(onboarded.dispose);

  GoRoute full(String path, Widget Function(GoRouterState s) build) =>
      GoRoute(path: path, parentNavigatorKey: rootNavigatorKey, builder: (_, s) => build(s));

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/home',
    refreshListenable: onboarded,
    redirect: (_, s) {
      final atOnboarding = s.matchedLocation == '/onboarding';
      if (!onboarded.value && !atOnboarding) return '/onboarding';
      if (onboarded.value && atOnboarding) return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const HomeScreen(), routes: [
              GoRoute(path: 'exams', builder: (_, _) => const ExamsScreen(), routes: [
                GoRoute(path: 'new', parentNavigatorKey: rootNavigatorKey, builder: (_, s) => ExamFormScreen(subjectId: s.uri.queryParameters['subject'])),
                GoRoute(path: ':id', builder: (_, s) => ExamDetailScreen(examId: s.pathParameters['id']!)),
                GoRoute(path: ':id/edit', parentNavigatorKey: rootNavigatorKey, builder: (_, s) => ExamFormScreen(examId: s.pathParameters['id'])),
              ]),
            ]),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/planner', builder: (_, _) => const PlannerScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/subjects', builder: (_, _) => const SubjectsScreen(), routes: [
              GoRoute(path: 'notes', builder: (_, _) => const AllNotesScreen()),
              GoRoute(path: ':id', builder: (_, s) => SubjectDetailScreen(subjectId: s.pathParameters['id']!)),
            ]),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/focus', builder: (_, _) => const FocusScreen(), routes: [
              GoRoute(path: 'history', builder: (_, _) => const FocusHistoryScreen()),
            ]),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen(), routes: [
              GoRoute(path: 'analytics', builder: (_, _) => const AnalyticsScreen()),
              GoRoute(path: 'settings', builder: (_, _) => const SettingsScreen()),
              GoRoute(path: 'notifications', builder: (_, _) => const NotificationSettingsScreen()),
              GoRoute(path: 'backup', builder: (_, _) => const BackupScreen()),
              GoRoute(path: 'premium', builder: (_, _) => const PremiumScreen()),
              GoRoute(path: 'privacy', builder: (_, _) => const PrivacyScreen()),
            ]),
          ]),
        ],
      ),
      // Full-screen flows: no nav bar, no banner.
      full('/notes/:id', (s) => NoteEditorScreen(noteId: s.pathParameters['id']!)),
      full('/decks/:id', (s) => DeckScreen(deckId: s.pathParameters['id']!)),
      full('/decks/:id/review', (s) => ReviewScreen(deckId: s.pathParameters['id']!, cram: s.uri.queryParameters['all'] == '1')),
      full('/quizzes/:id', (s) => QuizEditorScreen(quizId: s.pathParameters['id']!)),
      full('/quizzes/:id/play', (s) => QuizPlayScreen(quizId: s.pathParameters['id']!)),
      full('/pdfs/:id', (s) => PdfReaderScreen(pdfId: s.pathParameters['id']!)),
    ],
  );
});

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: shell,
    bottomNavigationBar: NavigationBar(
      selectedIndex: shell.currentIndex,
      onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Planner'),
        NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'Subjects'),
        NavigationDestination(icon: Icon(Icons.timer_outlined), selectedIcon: Icon(Icons.timer), label: 'Focus'),
        NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
      ],
    ),
  );
}

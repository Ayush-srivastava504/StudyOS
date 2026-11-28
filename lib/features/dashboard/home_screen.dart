import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/ads/ad_service.dart';
import '../../core/clock.dart';
import '../../core/prefs/app_prefs.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets.dart';
import '../planner/planner_screen.dart' show BlockTile, showTaskSheet;

const _messages = [
  'Small steps every day beat cramming.',
  'Start with the hardest topic while your mind is fresh.',
  'A 25-minute session is enough to make progress.',
  'Review yesterday\'s notes for five minutes before new work.',
  'Consistency builds the streak. The streak builds the habit.',
  'Testing yourself beats re-reading. Try a flashcard review.',
  'Sleep is part of studying: memories settle overnight.',
  'Explain a topic out loud. Gaps show up quickly.',
];

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPrefsProvider);
    final now = ref.watch(clockProvider).now();
    final today = dateOnly(now);
    final hour = now.hour;
    final greeting = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening';
    final ads = ref.watch(adServiceProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(prefs.name.isEmpty ? greeting : '$greeting, ${prefs.name}'),
        actions: [IconButton(onPressed: () => context.go('/home/exams'), icon: const Icon(Icons.event_note_outlined), tooltip: 'Exams')],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          _GoalCard(goalMin: prefs.dailyGoalMin),
          const SizedBox(height: 12),
          _TodayCard(today: today),
          const SizedBox(height: 12),
          const _ExamsCard(),
          const SizedBox(height: 12),
          const _TasksCard(),
          const SizedBox(height: 12),
          const _QuickActions(),
          const SizedBox(height: 16),
          Text(
            _messages[today.difference(DateTime(2026)).inDays.abs() % _messages.length],
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
      bottomNavigationBar: ads.banner(AdPlacement.dashboard),
    );
  }
}

class _GoalCard extends ConsumerWidget {
  const _GoalCard({required this.goalMin});
  final int goalMin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final minutes = ref.watch(todayMinutesProvider).value ?? 0;
    final stats = ref.watch(analyticsProvider(7)).value;
    final streak = stats?.streak.current ?? 0;
    final sessions = ref.watch(focusHistoryProvider).value?.where((f) => f.phase == 'focus' && f.completed && DateUtils.isSameDay(f.startedAt, DateTime.now())).length ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            ProgressRing(
              value: goalMin == 0 ? 0 : minutes / goalMin,
              size: 88,
              semanticLabel: 'Daily goal: ${formatMinutes(minutes)} of ${formatMinutes(goalMin)}',
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$minutes', style: t.textTheme.titleLarge),
                  Text('of $goalMin min', style: t.textTheme.labelSmall),
                ],
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Today', style: t.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  _stat(context, Icons.local_fire_department, streak == 1 ? '1-day streak' : '$streak-day streak', streak > 0 ? AppColors.amber : null),
                  _stat(context, Icons.timer_outlined, sessions == 1 ? '1 focus session' : '$sessions focus sessions', null),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(BuildContext context, IconData icon, String text, Color? color) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Icon(icon, size: 18, color: color ?? Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Flexible(child: Text(text)),
      ],
    ),
  );
}

class _TodayCard extends ConsumerWidget {
  const _TodayCard({required this.today});
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final blocks = ref.watch(blocksProvider((today, tomorrow)));
    final warnings = ref.watch(planWarningsProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Today\'s plan', style: Theme.of(context).textTheme.titleMedium)),
                TextButton(onPressed: () => context.go('/planner'), child: const Text('Open planner')),
              ],
            ),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 8, right: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.warning_amber_rounded, color: AppColors.amber, size: 20),
                  const SizedBox(width: 6),
                  Expanded(child: Text(w, style: Theme.of(context).textTheme.bodySmall)),
                ]),
              ),
            blocks.when(
              loading: () => const Padding(padding: EdgeInsets.all(16), child: loader),
              error: (e, _) => Text('$e'),
              data: (list) {
                final study = list.where((b) => b.block.kind != 'breakTime').toList();
                if (study.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(0, 4, 8, 8),
                    child: Text('Nothing planned for today. Add subjects and topics, then generate a plan.', style: Theme.of(context).textTheme.bodyMedium),
                  );
                }
                final upcoming = study.where((b) => !b.block.done).take(4).toList();
                final done = study.where((b) => b.block.done).length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$done of ${study.length} sessions done', style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 4),
                    if (upcoming.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('All done for today. Great work!')),
                    for (final b in upcoming) BlockTile(view: b, dense: true),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamsCard extends ConsumerWidget {
  const _ExamsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exams = ref.watch(upcomingExamsProvider).value ?? const [];
    if (exams.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final today = dateOnly(DateTime.now());
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('Next exams', style: t.textTheme.titleMedium)),
          for (final e in exams.take(3))
            ListTile(
              leading: SubjectDot(e.subject?.color),
              title: Text(e.exam.title),
              subtitle: Text('${DateFormat.MMMEd().format(e.exam.at)} · syllabus ${(e.syllabus * 100).round()}%'),
              trailing: _Countdown(days: daysBetween(today, e.exam.at)),
              onTap: () => context.go('/home/exams/${e.exam.id}'),
            ),
        ],
      ),
    );
  }
}

class _Countdown extends StatelessWidget {
  const _Countdown({required this.days});
  final int days;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.countdown(days, Theme.of(context).colorScheme);
    return Semantics(
      label: days == 0 ? 'Today' : '$days days left',
      excludeSemantics: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(days == 0 ? 'Today' : '$days', style: TextStyle(fontSize: days == 0 ? 14 : 22, fontWeight: FontWeight.w800, color: c)),
          if (days > 0) Text(days == 1 ? 'day' : 'days', style: TextStyle(fontSize: 11, color: c)),
        ],
      ),
    );
  }
}

class _TasksCard extends ConsumerWidget {
  const _TasksCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(pendingTasksProvider).value ?? const [];
    final t = Theme.of(context);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(children: [
              Expanded(child: Text(tasks.isEmpty ? 'Tasks' : 'Tasks (${tasks.length} pending)', style: t.textTheme.titleMedium)),
              IconButton(onPressed: () => showTaskSheet(context, ref), icon: const Icon(Icons.add), tooltip: 'Add task'),
            ]),
          ),
          if (tasks.isEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text('No pending tasks.')),
          for (final task in tasks.take(4))
            CheckboxListTile(
              value: false,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(task.title),
              subtitle: task.dueDate == null ? null : Text('Due ${DateFormat.MMMEd().format(task.dueDate!)}'),
              onChanged: (_) async {
                await ref.read(studyRepoProvider).completeTask(task.id);
                await ref.read(replanProvider)();
              },
            ),
        ],
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
      child: Card(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
            child: Column(children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium, maxLines: 2),
            ]),
          ),
        ),
      ),
    );
    return Row(
      children: [
        action(Icons.play_circle_outline, 'Focus', () => context.go('/focus')),
        const SizedBox(width: 8),
        action(Icons.style_outlined, 'Flashcards', () => context.go('/subjects')),
        const SizedBox(width: 8),
        action(Icons.edit_note, 'Notes', () => context.go('/subjects/notes')),
        const SizedBox(width: 8),
        action(Icons.insights_outlined, 'Progress', () => context.go('/profile/analytics')),
      ],
    );
  }
}

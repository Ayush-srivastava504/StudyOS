import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../core/clock.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/planner_repository.dart';
import '../../data/repositories/study_repository.dart' show TopicStatus;
import '../../shared/widgets.dart';
import '../pomodoro/focus_screen.dart' show focusSubjectProvider;

enum _View { day, week, month }

class PlannerScreen extends ConsumerStatefulWidget {
  const PlannerScreen({super.key});
  @override
  ConsumerState<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends ConsumerState<PlannerScreen> {
  _View _view = _View.day;
  late DateTime _day = dateOnly(ref.read(clockProvider).now());
  bool _busy = false;

  Future<void> _replan() async {
    setState(() => _busy = true);
    try {
      final r = await ref.read(replanProvider)();
      if (mounted) showSnack(context, r.warnings.isEmpty ? 'Plan updated for the next 7 days.' : 'Plan updated. ${r.warnings.length} warning(s) shown below.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Planner'),
        actions: [
          IconButton(onPressed: () => showTaskSheet(context, ref, day: _day), icon: const Icon(Icons.add_task), tooltip: 'Add task'),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null, onPressed: _busy ? null : _replan,
        icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
        label: const Text('Generate plan'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<_View>(
              segments: const [
                ButtonSegment(value: _View.day, label: Text('Day')),
                ButtonSegment(value: _View.week, label: Text('Week')),
                ButtonSegment(value: _View.month, label: Text('Month')),
              ],
              selected: {_view},
              onSelectionChanged: (s) => setState(() => _view = s.first),
            ),
          ),
          for (final w in ref.watch(planWarningsProvider))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Card(
                color: AppColors.amber.withValues(alpha: 0.12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded, color: AppColors.amber),
                    const SizedBox(width: 8),
                    Expanded(child: Text(w)),
                  ]),
                ),
              ),
            ),
          Expanded(
            child: switch (_view) {
              _View.day => _DayView(day: _day, onDay: (d) => setState(() => _day = d)),
              _View.week => _WeekView(start: _day, onOpen: (d) => setState(() {
                _day = d;
                _view = _View.day;
              })),
              _View.month => _MonthView(focused: _day, onOpen: (d) => setState(() {
                _day = d;
                _view = _View.day;
              })),
            },
          ),
        ],
      ),
    );
  }
}

class _DayView extends ConsumerWidget {
  const _DayView({required this.day, required this.onDay});
  final DateTime day;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = DateTime(day.year, day.month, day.day + 1);
    final blocks = ref.watch(blocksProvider((day, next)));
    final tasks = ref.watch(allTasksProvider).value ?? const <Task>[];
    final dayTasks = tasks.where((t) => t.status == 'pending' && ((t.scheduledDate != null && DateUtils.isSameDay(t.scheduledDate, day)) || (t.dueDate != null && DateUtils.isSameDay(t.dueDate, day)))).toList();
    final today = dateOnly(DateTime.now());

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      children: [
        Row(
          children: [
            IconButton(onPressed: () => onDay(DateTime(day.year, day.month, day.day - 1)), icon: const Icon(Icons.chevron_left), tooltip: 'Previous day'),
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final d = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: day);
                  if (d != null) onDay(d);
                },
                child: Text(
                  DateUtils.isSameDay(day, today) ? 'Today · ${DateFormat.MMMEd().format(day)}' : DateFormat.yMMMEd().format(day),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            IconButton(onPressed: () => onDay(next), icon: const Icon(Icons.chevron_right), tooltip: 'Next day'),
          ],
        ),
        blocks.when(
          loading: () => const Padding(padding: EdgeInsets.all(32), child: loader),
          error: (e, _) => ErrorView(e),
          data: (list) => list.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: EmptyState(icon: Icons.event_available, title: 'No study blocks', message: 'Tap "Generate plan" to build a schedule from your topics, tasks and exams.'),
                )
              : Column(children: [for (final b in list) BlockTile(view: b)]),
        ),
        if (dayTasks.isNotEmpty) ...[
          const SectionHeader('Tasks for this day'),
          for (final t in dayTasks) TaskTile(task: t),
        ],
      ],
    );
  }
}

/// One plan block with its explanation. Tap for actions.
class BlockTile extends ConsumerWidget {
  const BlockTile({super.key, required this.view, this.dense = false});
  final PlanBlockView view;
  final bool dense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = view.block;
    final t = Theme.of(context);
    final time = '${formatClock(b.startMin)}–${formatClock(b.endMin)}';
    if (b.kind == 'breakTime') {
      if (dense) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(56, 2, 0, 2),
        child: Text('$time  ·  Break', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      );
    }
    final color = view.subject == null ? t.colorScheme.outline : Color(view.subject!.color);
    final title = b.kind == 'revision' ? 'Revision' : (view.title ?? 'Study');
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: () => _actions(context, ref),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 6, color: color),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Checkbox(
                  value: b.done,
                  semanticLabel: 'Mark $title done',
                  onChanged: (v) async {
                    await ref.read(plannerRepoProvider).setDone(b.id, v ?? false);
                  },
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$time  ·  ${view.subject?.name ?? 'Tasks'}',
                        style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                      ),
                      Text(title, style: t.textTheme.titleSmall?.copyWith(decoration: b.done ? TextDecoration.lineThrough : null)),
                      if (!dense && b.reason.isNotEmpty) Text(b.reason, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
              if (b.locked) const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.push_pin, size: 18, semanticLabel: 'Pinned')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    final b = view.block;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (b.reason.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text('Why: ${b.reason}')),
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: const Text('Start focus session'),
              onTap: () {
                Navigator.pop(c);
                ref.read(focusSubjectProvider.notifier).set(b.subjectId);
                context.go('/focus');
              },
            ),
            ListTile(
              leading: Icon(b.locked ? Icons.push_pin_outlined : Icons.push_pin),
              title: Text(b.locked ? 'Unpin (planner may move it)' : 'Pin (keep when re-planning)'),
              onTap: () {
                Navigator.pop(c);
                ref.read(plannerRepoProvider).setLocked(b.id, !b.locked);
              },
            ),
            ListTile(
              leading: const Icon(Icons.schedule),
              title: const Text('Move to another time'),
              onTap: () async {
                Navigator.pop(c);
                final d = await showDatePicker(context: context, firstDate: dateOnly(DateTime.now()), lastDate: DateTime(2100), initialDate: b.date.isBefore(dateOnly(DateTime.now())) ? DateTime.now() : b.date);
                if (d == null || !context.mounted) return;
                final tm = await showTimePicker(context: context, initialTime: TimeOfDay(hour: b.startMin ~/ 60, minute: b.startMin % 60));
                if (tm == null) return;
                await ref.read(plannerRepoProvider).moveBlock(b.id, date: d, startMin: tm.hour * 60 + tm.minute);
              },
            ),
            if (b.topicId != null)
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Mark topic finished & re-plan'),
                onTap: () async {
                  Navigator.pop(c);
                  await ref.read(plannerRepoProvider).setDone(b.id, true);
                  await ref.read(studyRepoProvider).setTopicStatus(b.topicId!, TopicStatus.done);
                  await ref.read(replanProvider)();
                },
              ),
            if (b.taskId != null)
              ListTile(
                leading: const Icon(Icons.task_alt),
                title: const Text('Complete task & re-plan'),
                onTap: () async {
                  Navigator.pop(c);
                  await ref.read(plannerRepoProvider).setDone(b.id, true);
                  await ref.read(studyRepoProvider).completeTask(b.taskId!);
                  await ref.read(replanProvider)();
                },
              ),
          ],
        ),
      ),
    );
  }
}

class TaskTile extends ConsumerWidget {
  const TaskTile({super.key, required this.task});
  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(studyRepoProvider);
    final done = task.status == 'done';
    final overdue = !done && task.dueDate != null && task.dueDate!.isBefore(dateOnly(DateTime.now()));
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: Checkbox(
          value: done,
          semanticLabel: 'Complete ${task.title}',
          onChanged: (v) async {
            await repo.completeTask(task.id, done: v ?? false);
            await ref.read(replanProvider)();
          },
        ),
        title: Text(task.title, style: TextStyle(decoration: done ? TextDecoration.lineThrough : null)),
        subtitle: Text([
          ['Low', 'Normal', 'High'][task.priority - 1],
          formatMinutes(task.estMinutes),
          if (task.dueDate != null) 'due ${DateFormat.MMMd().format(task.dueDate!)}',
          if (task.status == 'skipped') 'skipped',
        ].join(' · '), style: overdue ? const TextStyle(color: AppColors.red) : null),
        trailing: PopupMenuButton<String>(
          tooltip: 'Task options',
          onSelected: (v) async {
            switch (v) {
              case 'edit':
                await showTaskSheet(context, ref, task: task);
              case 'tomorrow':
                await repo.rescheduleTask(task.id, DateTime.now().add(const Duration(days: 1)));
                await ref.read(replanProvider)();
              case 'skip':
                await repo.skipTask(task.id);
                await ref.read(replanProvider)();
              case 'delete':
                await repo.deleteTask(task.id);
                if (context.mounted) showUndo(context, 'Task deleted', () => repo.restoreTask(task.id));
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'tomorrow', child: Text('Move to tomorrow')),
            PopupMenuItem(value: 'skip', child: Text('Skip')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

class _WeekView extends ConsumerWidget {
  const _WeekView({required this.start, required this.onOpen});
  final DateTime start;
  final ValueChanged<DateTime> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = DateTime(start.year, start.month, start.day - (start.weekday - 1));
    final to = DateTime(from.year, from.month, from.day + 7);
    final blocks = ref.watch(blocksProvider((from, to)));
    return blocks.build((list) => ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      children: [
        for (var i = 0; i < 7; i++)
          Builder(builder: (context) {
            final d = DateTime(from.year, from.month, from.day + i);
            final dayBlocks = list.where((b) => DateUtils.isSameDay(b.block.date, d) && b.block.kind != 'breakTime').toList();
            final minutes = dayBlocks.fold<int>(0, (a, b) => a + b.block.endMin - b.block.startMin);
            final done = dayBlocks.where((b) => b.block.done).length;
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              child: ListTile(
                title: Text(DateFormat.MMMEd().format(d), style: TextStyle(fontWeight: DateUtils.isSameDay(d, DateTime.now()) ? FontWeight.w800 : null)),
                subtitle: dayBlocks.isEmpty
                    ? const Text('Free')
                    : Wrap(spacing: 4, runSpacing: 4, children: [
                        for (final b in dayBlocks) SubjectDot(b.subject?.color, size: 10),
                        Text('  ${formatMinutes(minutes)} · $done/${dayBlocks.length} done'),
                      ]),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => onOpen(d),
              ),
            );
          }),
      ],
    ));
  }
}

class _MonthView extends ConsumerStatefulWidget {
  const _MonthView({required this.focused, required this.onOpen});
  final DateTime focused;
  final ValueChanged<DateTime> onOpen;
  @override
  ConsumerState<_MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends ConsumerState<_MonthView> {
  late DateTime _focused = widget.focused;

  @override
  Widget build(BuildContext context) {
    final from = DateTime(_focused.year, _focused.month - 1, 20);
    final to = DateTime(_focused.year, _focused.month + 1, 12);
    final blocks = ref.watch(blocksProvider((from, to))).value ?? const [];
    final exams = ref.watch(examsProvider).value ?? const [];
    final tasks = ref.watch(pendingTasksProvider).value ?? const [];
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 96),
      child: TableCalendar<Object>(
        firstDay: DateTime(2020),
        lastDay: DateTime(2100),
        focusedDay: _focused,
        startingDayOfWeek: StartingDayOfWeek.monday,
        availableCalendarFormats: const {CalendarFormat.month: 'Month'},
        eventLoader: (d) => [
          ...blocks.where((b) => b.block.kind != 'breakTime' && DateUtils.isSameDay(b.block.date, d)),
          ...exams.where((e) => DateUtils.isSameDay(e.exam.at, d)),
          ...tasks.where((t) => t.dueDate != null && DateUtils.isSameDay(t.dueDate, d)),
        ],
        onPageChanged: (d) => setState(() => _focused = d),
        onDaySelected: (d, _) => widget.onOpen(dateOnly(d)),
        calendarBuilders: CalendarBuilders(
          markerBuilder: (context, day, events) {
            if (events.isEmpty) return null;
            final hasExam = events.any((e) => e is! PlanBlockView && e is! Task);
            return Positioned(
              bottom: 4,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (hasExam) const Icon(Icons.star, size: 10, color: AppColors.red),
                Container(width: 6, height: 6, decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, shape: BoxShape.circle)),
              ]),
            );
          },
        ),
      ),
    );
  }
}

/// Add or edit a task.
Future<void> showTaskSheet(BuildContext context, WidgetRef ref, {Task? task, DateTime? day}) async {
  final title = TextEditingController(text: task?.title ?? '');
  var subjectId = task?.subjectId;
  var priority = task?.priority ?? 2;
  var est = task?.estMinutes ?? 30;
  DateTime? due = task?.dueDate;
  final subjects = ref.read(subjectsProvider).value ?? await ref.read(studyRepoProvider).watchSubjects().first;
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, MediaQuery.viewInsetsOf(c).bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(task == null ? 'New task' : 'Edit task', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(controller: title, autofocus: task == null, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'What needs doing?')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: subjectId,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('No subject')),
                  for (final s in subjects) DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => subjectId = v),
              ),
              const SizedBox(height: 12),
              LevelPicker(value: priority, max: 3, label: 'Priority', names: const ['Low', 'Normal', 'High'], onChanged: (v) => setState(() => priority = v)),
              const SizedBox(height: 8),
              Text('Estimated time: ${formatMinutes(est)}'),
              Slider(value: est.toDouble(), min: 5, max: 240, divisions: 47, label: formatMinutes(est), onChanged: (v) => setState(() => est = v.round())),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(due == null ? 'No deadline' : 'Due ${DateFormat.yMMMEd().format(due!)}'),
                trailing: due == null ? null : IconButton(onPressed: () => setState(() => due = null), icon: const Icon(Icons.clear), tooltip: 'Clear deadline'),
                onTap: () async {
                  final d = await showDatePicker(context: c, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: due ?? day ?? DateTime.now());
                  if (d != null) setState(() => due = d);
                },
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    if (title.text.trim().isEmpty) return;
                    final repo = ref.read(studyRepoProvider);
                    if (task == null) {
                      await repo.addTask(title: title.text, subjectId: subjectId, priority: priority, estMinutes: est, dueDate: due, scheduledDate: due == null ? day : null);
                    } else {
                      await repo.updateTask(task.id, title: title.text, subjectId: Value(subjectId), priority: priority, estMinutes: est, dueDate: Value(due));
                    }
                    if (c.mounted) Navigator.pop(c);
                    await ref.read(replanProvider)();
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

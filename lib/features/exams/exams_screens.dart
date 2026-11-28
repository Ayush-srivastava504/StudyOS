import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/ads/ad_service.dart';
import '../../core/clock.dart';
import '../../core/prefs/app_prefs.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/notifications/notification_scheduler.dart';
import '../../data/repositories/study_repository.dart';
import '../../shared/widgets.dart';

class ExamsScreen extends ConsumerWidget {
  const ExamsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ads = ref.watch(adServiceProvider);
    final today = dateOnly(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('Exams')),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => context.push('/home/exams/new'), icon: const Icon(Icons.add), label: const Text('Exam')),
      bottomNavigationBar: ads.banner(AdPlacement.exams),
      body: ref.watch(examsProvider).build((exams) {
        if (exams.isEmpty) return const EmptyState(icon: Icons.event_note_outlined, title: 'No exams', message: 'Add an exam to see a countdown, track syllabus completion and get reminders.');
        final upcoming = exams.where((e) => !e.exam.isDone && !dateOnly(e.exam.at).isBefore(today)).toList();
        final past = exams.where((e) => !upcoming.contains(e)).toList().reversed.toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          children: [
            for (final e in upcoming) _ExamCard(e: e),
            if (past.isNotEmpty) const SectionHeader('History'),
            for (final e in past) _ExamCard(e: e, past: true),
          ],
        );
      }),
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.e, this.past = false});
  final ExamWithProgress e;
  final bool past;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final days = daysBetween(DateTime.now(), e.exam.at);
    final color = past ? t.colorScheme.outline : AppColors.countdown(days, t.colorScheme);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => context.go('/home/exams/${e.exam.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: Semantics(
                  label: past ? 'Finished' : days == 0 ? 'Today' : '$days days left',
                  excludeSemantics: true,
                  child: Column(children: [
                    Text(past ? '✓' : days == 0 ? 'Today' : '$days', style: TextStyle(fontSize: days == 0 && !past ? 16 : 28, fontWeight: FontWeight.w800, color: color)),
                    if (!past && days > 0) Text(days == 1 ? 'day' : 'days', style: TextStyle(color: color)),
                  ]),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.exam.title, style: t.textTheme.titleMedium),
                    Row(children: [SubjectDot(e.subject?.color, size: 10), const SizedBox(width: 6), Flexible(child: Text(e.subject?.name ?? ''))]),
                    Text(DateFormat.yMMMEd().add_jm().format(e.exam.at), style: t.textTheme.bodySmall),
                    if (e.topicsTotal > 0) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: e.syllabus, color: color, borderRadius: BorderRadius.circular(4)),
                      Text('Syllabus ${(e.syllabus * 100).round()}% · ${e.topicsDone}/${e.topicsTotal} topics', style: t.textTheme.labelSmall),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ExamDetailScreen extends ConsumerWidget {
  const ExamDetailScreen({super.key, required this.examId});
  final String examId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exams = ref.watch(examsProvider).value;
    final e = exams?.where((x) => x.exam.id == examId).firstOrNull;
    if (e == null) return Scaffold(appBar: AppBar(), body: exams == null ? loader : const EmptyState(icon: Icons.event_busy, title: 'Exam not found'));
    final repo = ref.read(studyRepoProvider);
    final t = Theme.of(context);
    final days = daysBetween(DateTime.now(), e.exam.at);
    final checklist = ref.watch(checklistProvider(examId)).value ?? const <ChecklistItem>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(e.exam.title),
        actions: [
          IconButton(onPressed: () => context.push('/home/exams/$examId/edit'), icon: const Icon(Icons.edit_outlined), tooltip: 'Edit exam'),
          PopupMenuButton<String>(
            tooltip: 'Exam options',
            onSelected: (v) async {
              switch (v) {
                case 'done':
                  await repo.markExamDone(examId, !e.exam.isDone);
                  await ref.read(replanProvider)();
                case 'delete':
                  await repo.deleteExam(examId);
                  await ref.read(replanProvider)();
                  if (context.mounted) {
                    context.pop();
                    showUndo(context, 'Exam deleted', () => repo.restoreExam(examId));
                  }
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'done', child: Text(e.exam.isDone ? 'Mark as upcoming' : 'Mark as finished')),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ProgressRing(value: e.syllabus, size: 96, stroke: 10, color: AppColors.countdown(days, t.colorScheme), semanticLabel: 'Syllabus completion'),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.exam.isDone ? 'Finished' : days < 0 ? 'Past' : days == 0 ? 'Today!' : '$days days to go',
                          style: t.textTheme.headlineSmall?.copyWith(color: AppColors.countdown(days, t.colorScheme))),
                      Text(DateFormat.yMMMMEEEEd().add_jm().format(e.exam.at)),
                      Text(e.subject?.name ?? '', style: t.textTheme.bodySmall),
                    ]),
                  ),
                ],
              ),
            ),
          ),
          if (e.exam.notes?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 12), child: Text(e.exam.notes!)),
          SectionHeader('Syllabus (${e.topicsDone}/${e.topicsTotal})'),
          _ExamTopics(examId: examId),
          SectionHeader(
            'Revision checklist',
            action: IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Add checklist item',
              onPressed: () async {
                final label = await promptText(context, title: 'Checklist item', label: 'e.g. Solve 2 past papers', action: 'Add', maxLength: 120);
                if (label != null) await repo.addChecklistItem(examId, label);
              },
            ),
          ),
          if (checklist.isEmpty) const Text('Add steps like "Revise formulas" or "Past paper 2023".'),
          for (final c in checklist)
            CheckboxListTile(
              value: c.checked,
              title: Text(c.label, style: TextStyle(decoration: c.checked ? TextDecoration.lineThrough : null)),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) => repo.toggleChecklistItem(c.id, v ?? false),
              secondary: IconButton(onPressed: () => repo.deleteChecklistItem(c.id), icon: const Icon(Icons.close), tooltip: 'Remove item'),
            ),
        ],
      ),
    );
  }
}

class _ExamTopics extends ConsumerStatefulWidget {
  const _ExamTopics({required this.examId});
  final String examId;
  @override
  ConsumerState<_ExamTopics> createState() => _ExamTopicsState();
}

class _ExamTopicsState extends ConsumerState<_ExamTopics> {
  @override
  Widget build(BuildContext context) {
    // Rebuilds whenever exams progress changes (it includes topic status).
    ref.watch(examsProvider);
    final repo = ref.read(studyRepoProvider);
    return FutureBuilder<List<Topic>>(
      future: () async {
        final ids = await repo.examTopicIds(widget.examId);
        final all = await repo.topicsWithSubject();
        return all.map((r) => r.$1).where((t) => ids.contains(t.id)).toList();
      }(),
      builder: (context, snap) {
        final topics = snap.data;
        if (topics == null) return const SizedBox(height: 48);
        if (topics.isEmpty) return const Text('No topics linked. Edit the exam to choose which topics it covers.');
        return Column(children: [
          for (final t in topics)
            CheckboxListTile(
              value: t.status == 'done',
              title: Text(t.title),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) async {
                await repo.setTopicStatus(t.id, v == true ? TopicStatus.done : TopicStatus.todo);
                await ref.read(replanProvider)();
              },
            ),
        ]);
      },
    );
  }
}

class ExamFormScreen extends ConsumerStatefulWidget {
  const ExamFormScreen({super.key, this.examId, this.subjectId});
  final String? examId;
  final String? subjectId;
  @override
  ConsumerState<ExamFormScreen> createState() => _ExamFormScreenState();
}

class _ExamFormScreenState extends ConsumerState<ExamFormScreen> {
  final _title = TextEditingController();
  final _notes = TextEditingController();
  String? _subjectId;
  DateTime _at = DateTime.now().add(const Duration(days: 14)).copyWith(hour: 9, minute: 0, second: 0, millisecond: 0, microsecond: 0);
  Set<String> _topics = {};
  List<(Topic, String)> _allTopics = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _subjectId = widget.subjectId;
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(studyRepoProvider);
    if (widget.examId != null) {
      final e = await repo.getExam(widget.examId!);
      if (e != null) {
        _title.text = e.title;
        _notes.text = e.notes ?? '';
        _subjectId = e.subjectId;
        _at = e.at;
        _topics = await repo.examTopicIds(e.id);
      }
    }
    _allTopics = await repo.topicsWithSubject();
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_subjectId == null || _title.text.trim().isEmpty) {
      showSnack(context, 'Choose a subject and enter a title.');
      return;
    }
    final repo = ref.read(studyRepoProvider);
    final id = await repo.saveExam(id: widget.examId, subjectId: _subjectId!, title: _title.text, at: _at, notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(), topicIds: _topics);

    // Reminders a week and a day before (inexact; harmless if permission is denied).
    final n = ref.read(notificationsProvider);
    if (!ref.read(appPrefsProvider).notificationAsked) {
      await ref.read(appPrefsProvider.notifier).update((p) => p.copyWith(notificationAsked: true));
      await n.requestPermission();
    }
    for (final d in [7, 1]) {
      await n.cancel(NotificationIds.exam(id, d));
      final at = DateTime(_at.year, _at.month, _at.day - d, 18);
      await n.schedule(id: NotificationIds.exam(id, d), type: NotificationType.exams, title: '${_title.text.trim()} in $d day${d == 1 ? '' : 's'}', body: 'Open StudyOS to check your syllabus and revision checklist.', at: at);
    }
    await ref.read(replanProvider)();
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(subjectsProvider).value ?? const [];
    final topics = _allTopics.where((r) => r.$2 == _subjectId).map((r) => r.$1).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.examId == null ? 'New exam' : 'Edit exam'), actions: [TextButton(onPressed: _save, child: const Text('Save'))]),
      body: !_loaded
          ? loader
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (subjects.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Add a subject first (Subjects tab).')),
                DropdownButtonFormField<String>(
                  initialValue: subjects.any((s) => s.id == _subjectId) ? _subjectId : null,
                  decoration: const InputDecoration(labelText: 'Subject'),
                  items: [for (final s in subjects) DropdownMenuItem(value: s.id, child: Text(s.name))],
                  onChanged: (v) => setState(() {
                    _subjectId = v;
                    _topics = {};
                    if (_title.text.isEmpty && v != null) _title.text = '${subjects.firstWhere((s) => s.id == v).name} exam';
                  }),
                ),
                const SizedBox(height: 12),
                TextField(controller: _title, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Title')),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event),
                  title: Text(DateFormat.yMMMMEEEEd().add_jm().format(_at)),
                  onTap: () async {
                    final d = await showDatePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: _at);
                    if (d == null || !context.mounted) return;
                    final tm = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
                    setState(() => _at = DateTime(d.year, d.month, d.day, tm?.hour ?? _at.hour, tm?.minute ?? _at.minute));
                  },
                ),
                TextField(controller: _notes, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Notes (room, allowed materials…)')),
                if (topics.isNotEmpty) ...[
                  SectionHeader(
                    'Topics covered (${_topics.length})',
                    action: TextButton(
                      onPressed: () => setState(() => _topics = _topics.length == topics.length ? {} : topics.map((t) => t.id).toSet()),
                      child: Text(_topics.length == topics.length ? 'None' : 'All'),
                    ),
                  ),
                  for (final t in topics)
                    CheckboxListTile(
                      value: _topics.contains(t.id),
                      title: Text(t.title),
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (v) => setState(() => v == true ? _topics.add(t.id) : _topics.remove(t.id)),
                    ),
                ] else if (_subjectId != null)
                  const Padding(padding: EdgeInsets.only(top: 16), child: Text('This subject has no topics yet. Add them on the subject\'s Syllabus tab to track exam readiness.')),
              ],
            ),
    );
  }
}

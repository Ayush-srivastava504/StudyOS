import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ads/ad_service.dart';
import '../../core/premium/entitlements.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/study_repository.dart';
import '../../shared/widgets.dart';
import '../flashcards/flashcards_screens.dart' show DecksTab;
import '../notes/notes_screens.dart' show NotesList, createNote;
import '../pdf_assistant/pdf_screens.dart' show PdfsTab;
import '../quizzes/quiz_screens.dart' show QuizzesTab;

class SubjectsScreen extends ConsumerWidget {
  const SubjectsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ads = ref.watch(adServiceProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Subjects'),
        actions: [IconButton(onPressed: () => context.go('/subjects/notes'), icon: const Icon(Icons.search), tooltip: 'Search notes')],
      ),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => showSubjectDialog(context, ref), icon: const Icon(Icons.add), label: const Text('Subject')),
      bottomNavigationBar: ads.banner(AdPlacement.subjects),
      body: ref.watch(subjectStatsProvider).build((list) {
        if (list.isEmpty) {
          return EmptyState(
            icon: Icons.menu_book_outlined,
            title: 'No subjects yet',
            message: 'Add a subject, then break it into chapters and topics. The planner uses them to build your schedule.',
            action: FilledButton(onPressed: () => showSubjectDialog(context, ref), child: const Text('Add subject')),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _SubjectCard(stats: list[i]),
        );
      }),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.stats});
  final SubjectStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats.subject;
    final t = Theme.of(context);
    return Card(
      child: InkWell(
        onTap: () => context.go('/subjects/${s.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              ProgressRing(value: stats.completion, size: 56, stroke: 6, color: Color(s.color), semanticLabel: '${s.name} completion'),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, style: t.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      stats.topicsTotal == 0
                          ? 'No topics yet'
                          : '${stats.topicsDone}/${stats.topicsTotal} topics · ${formatMinutes(stats.minutesLeft)} left',
                      style: t.textTheme.bodySmall,
                    ),
                    Text('Difficulty ${s.difficulty}/5', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showSubjectDialog(BuildContext context, WidgetRef ref, {Subject? subject}) async {
  final name = TextEditingController(text: subject?.name ?? '');
  var difficulty = subject?.difficulty ?? 3;
  int? color = subject?.color;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text(subject == null ? 'New subject' : 'Edit subject'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: name, autofocus: subject == null, maxLength: 60, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name')),
              LevelPicker(value: difficulty, max: 5, label: 'Difficulty', onChanged: (v) => setState(() => difficulty = v)),
              const SizedBox(height: 12),
              Text('Colour', style: Theme.of(c).textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final col in AppColors.subjects)
                    Semantics(
                      button: true,
                      selected: color == col.toARGB32(),
                      label: 'Colour',
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setState(() => color = col.toARGB32()),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: color == col.toARGB32() ? Border.all(width: 3, color: Theme.of(c).colorScheme.onSurface) : null),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (name.text.trim().isEmpty) return;
              final repo = ref.read(studyRepoProvider);
              try {
                if (subject == null) {
                  await repo.addSubject(name: name.text, color: color, difficulty: difficulty);
                } else {
                  await repo.updateSubject(subject.id, name: name.text, color: color, difficulty: difficulty);
                }
                if (c.mounted) Navigator.pop(c);
              } on LimitReached catch (e) {
                if (c.mounted) {
                  Navigator.pop(c);
                  showSnack(context, e.message);
                }
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

class SubjectDetailScreen extends ConsumerWidget {
  const SubjectDetailScreen({super.key, required this.subjectId});
  final String subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subject = ref.watch(subjectProvider(subjectId)).value;
    if (subject == null) return Scaffold(appBar: AppBar(), body: loader);
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Row(children: [SubjectDot(subject.color, size: 14), const SizedBox(width: 8), Flexible(child: Text(subject.name, overflow: TextOverflow.ellipsis))]),
          actions: [
            PopupMenuButton<String>(
              tooltip: 'Subject options',
              onSelected: (v) async {
                final repo = ref.read(studyRepoProvider);
                switch (v) {
                  case 'edit':
                    await showSubjectDialog(context, ref, subject: subject);
                  case 'exam':
                    context.push('/home/exams/new?subject=${subject.id}');
                  case 'archive':
                    await repo.updateSubject(subject.id, archived: true);
                    if (context.mounted) {
                      context.pop();
                      showUndo(context, '${subject.name} archived', () => repo.updateSubject(subject.id, archived: false));
                    }
                  case 'delete':
                    if (!await confirm(context, title: 'Delete ${subject.name}?', message: 'Its chapters, topics and exams are hidden too. You can undo for a few seconds.')) return;
                    await repo.deleteSubject(subject.id);
                    await ref.read(replanProvider)();
                    if (context.mounted) {
                      context.pop();
                      showUndo(context, '${subject.name} deleted', () => repo.restoreSubject(subject.id));
                    }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'exam', child: Text('Add exam')),
                PopupMenuItem(value: 'archive', child: Text('Archive')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [Tab(text: 'Syllabus'), Tab(text: 'Notes'), Tab(text: 'Flashcards'), Tab(text: 'Quizzes'), Tab(text: 'PDFs')],
          ),
        ),
        body: TabBarView(
          children: [
            _SyllabusTab(subjectId: subjectId),
            Scaffold(
              floatingActionButton: FloatingActionButton(heroTag: null, onPressed: () => createNote(context, ref, subjectId: subjectId), tooltip: 'New note', child: const Icon(Icons.add)),
              body: NotesList(subjectId: subjectId),
            ),
            DecksTab(subjectId: subjectId),
            QuizzesTab(subjectId: subjectId),
            PdfsTab(subjectId: subjectId),
          ],
        ),
      ),
    );
  }
}

class _SyllabusTab extends ConsumerWidget {
  const _SyllabusTab({required this.subjectId});
  final String subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(studyRepoProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () async {
          final title = await promptText(context, title: 'New chapter', label: 'Chapter title', action: 'Add');
          if (title != null) await repo.addChapter(subjectId, title);
        },
        icon: const Icon(Icons.add),
        label: const Text('Chapter'),
      ),
      body: ref.watch(syllabusProvider(subjectId)).build((chapters) {
        if (chapters.isEmpty) {
          return const EmptyState(icon: Icons.list_alt, title: 'No chapters yet', message: 'Add chapters, then topics with time estimates. Mark topics done as you go.');
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          children: [for (final c in chapters) _ChapterCard(chapter: c)],
        );
      }),
    );
  }
}

class _ChapterCard extends ConsumerWidget {
  const _ChapterCard({required this.chapter});
  final ChapterWithTopics chapter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(studyRepoProvider);
    final c = chapter.chapter;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        initiallyExpanded: true,
        shape: const Border(),
        title: Text(c.title, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text('${chapter.topics.where((t) => t.status == 'done').length}/${chapter.topics.length} topics · ${(chapter.completion * 100).round()}%'),
        trailing: PopupMenuButton<String>(
          tooltip: 'Chapter options',
          onSelected: (v) async {
            switch (v) {
              case 'topic':
                await showTopicDialog(context, ref, chapterId: c.id);
              case 'rename':
                final t = await promptText(context, title: 'Rename chapter', initial: c.title, label: 'Chapter title');
                if (t != null) await repo.renameChapter(c.id, t);
              case 'delete':
                await repo.deleteChapter(c.id);
                await ref.read(replanProvider)();
                if (context.mounted) showUndo(context, 'Chapter deleted', () => repo.restoreChapter(c.id));
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'topic', child: Text('Add topic')),
            PopupMenuItem(value: 'rename', child: Text('Rename')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
        children: [
          for (final t in chapter.topics) _TopicTile(topic: t),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Add topic'),
            onTap: () => showTopicDialog(context, ref, chapterId: c.id),
          ),
        ],
      ),
    );
  }
}

class _TopicTile extends ConsumerWidget {
  const _TopicTile({required this.topic});
  final Topic topic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(studyRepoProvider);
    final status = TopicStatus.values.byName(topic.status);
    final icon = switch (status) {
      TopicStatus.todo => Icons.radio_button_unchecked,
      TopicStatus.learning => Icons.timelapse,
      TopicStatus.done => Icons.check_circle,
    };
    final next = TopicStatus.values[(status.index + 1) % TopicStatus.values.length];
    return ListTile(
      leading: IconButton(
        icon: Icon(icon, color: status == TopicStatus.done ? AppColors.green : null),
        tooltip: '${topic.title}: ${status.name}. Tap to mark ${next.name}',
        onPressed: () async {
          await repo.setTopicStatus(topic.id, next);
          if (next == TopicStatus.done || status == TopicStatus.done) await ref.read(replanProvider)();
        },
      ),
      title: Text(topic.title, style: TextStyle(decoration: status == TopicStatus.done ? TextDecoration.lineThrough : null)),
      subtitle: Text('${formatMinutes(topic.estMinutes)} · ${['Low', 'Medium', 'High'][topic.importance - 1]} importance'),
      onTap: () => showTopicDialog(context, ref, chapterId: topic.chapterId, topic: topic),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: 'Delete ${topic.title}',
        onPressed: () async {
          await repo.deleteTopic(topic.id);
          if (context.mounted) showUndo(context, 'Topic deleted', () => repo.restoreTopic(topic.id));
        },
      ),
    );
  }
}

Future<void> showTopicDialog(BuildContext context, WidgetRef ref, {required String chapterId, Topic? topic}) async {
  final title = TextEditingController(text: topic?.title ?? '');
  var importance = topic?.importance ?? 2;
  var est = topic?.estMinutes ?? 60;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text(topic == null ? 'New topic' : 'Edit topic'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: title, autofocus: topic == null, maxLength: 160, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Topic')),
              LevelPicker(value: importance, max: 3, label: 'Importance', names: const ['Low', 'Medium', 'High'], onChanged: (v) => setState(() => importance = v)),
              const SizedBox(height: 8),
              Text('Time needed: ${formatMinutes(est)}'),
              Slider(value: est.toDouble(), min: 15, max: 480, divisions: 31, label: formatMinutes(est), onChanged: (v) => setState(() => est = v.round())),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (title.text.trim().isEmpty) return;
              final repo = ref.read(studyRepoProvider);
              if (topic == null) {
                await repo.addTopic(chapterId, title.text, importance: importance, estMinutes: est);
              } else {
                await repo.updateTopic(topic.id, title: title.text, importance: importance, estMinutes: est);
              }
              if (c.mounted) Navigator.pop(c);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

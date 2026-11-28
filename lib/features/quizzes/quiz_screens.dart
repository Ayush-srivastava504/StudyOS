import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/ads/ad_service.dart';
import '../../core/ids.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/engines/quiz_scorer.dart';
import '../../shared/widgets.dart';

class QuizzesTab extends ConsumerWidget {
  const QuizzesTab({super.key, this.subjectId});
  final String? subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () async {
          final title = await promptText(context, title: 'New quiz', label: 'Quiz title', action: 'Create');
          if (title == null) return;
          final id = await ref.read(quizRepoProvider).addQuiz(title, subjectId: subjectId);
          if (context.mounted) context.push('/quizzes/$id');
        },
        icon: const Icon(Icons.add),
        label: const Text('Quiz'),
      ),
      body: ref.watch(quizzesProvider(subjectId)).build((list) {
        if (list.isEmpty) {
          return const EmptyState(icon: Icons.quiz_outlined, title: 'No quizzes yet', message: 'Write multiple-choice or true/false questions and test yourself before the exam.');
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final q = list[i];
            return Card(
              child: ListTile(
                leading: const Icon(Icons.quiz),
                title: Text(q.quiz.title),
                subtitle: Text([
                  '${q.questionCount} questions',
                  if (q.quiz.timeLimitSec != null) '${q.quiz.timeLimitSec! ~/ 60} min',
                  if (q.bestPercent != null) 'best ${q.bestPercent!.round()}%',
                ].join(' · ')),
                trailing: q.questionCount == 0 ? const Icon(Icons.chevron_right) : FilledButton.tonal(onPressed: () => context.push('/quizzes/${q.quiz.id}/play'), child: const Text('Start')),
                onTap: () => context.push('/quizzes/${q.quiz.id}'),
              ),
            );
          },
        );
      }),
    );
  }
}

class QuizEditorScreen extends ConsumerWidget {
  const QuizEditorScreen({super.key, required this.quizId});
  final String quizId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(quizRepoProvider);
    final quiz = ref.watch(_quizProvider(quizId)).value;
    final questions = ref.watch(questionsProvider(quizId));
    final attempts = ref.watch(attemptsProvider(quizId)).value ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: Text(quiz?.title ?? 'Quiz'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Quiz options',
            onSelected: (v) async {
              switch (v) {
                case 'rename':
                  final t = await promptText(context, title: 'Rename quiz', initial: quiz?.title ?? '');
                  if (t != null) await repo.updateQuiz(quizId, title: t);
                case 'timer':
                  if (context.mounted) await _timerDialog(context, ref, quiz?.timeLimitSec);
                case 'delete':
                  await repo.deleteQuiz(quizId);
                  if (context.mounted) {
                    context.pop();
                    showUndo(context, 'Quiz deleted', () => repo.restoreQuiz(quizId));
                  }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'timer', child: Text('Time limit')),
              PopupMenuItem(value: 'delete', child: Text('Delete quiz')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => showQuestionDialog(context, ref, quizId: quizId), icon: const Icon(Icons.add), label: const Text('Question')),
      body: questions.build((qs) => ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        children: [
          if (qs.isNotEmpty)
            FilledButton.icon(
              onPressed: () => context.push('/quizzes/$quizId/play'),
              icon: const Icon(Icons.play_arrow),
              label: Text('Start quiz${quiz?.timeLimitSec != null ? ' (${quiz!.timeLimitSec! ~/ 60} min)' : ''}'),
            ),
          if (qs.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No questions yet. Tap "Question" to add one.', textAlign: TextAlign.center)),
          for (var i = 0; i < qs.length; i++)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: ListTile(
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(qs[i].prompt),
                subtitle: Text('${qs[i].type == QuestionType.mcq ? 'Multiple choice' : 'True / false'} · answer: ${qs[i].options[qs[i].correctIndex]}'),
                onTap: () => showQuestionDialog(context, ref, quizId: quizId, question: qs[i]),
                trailing: IconButton(onPressed: () => repo.deleteQuestion(qs[i].id), icon: const Icon(Icons.delete_outline), tooltip: 'Delete question'),
              ),
            ),
          if (attempts.isNotEmpty) ...[
            const SectionHeader('History'),
            for (final a in attempts.take(10))
              ListTile(
                dense: true,
                leading: Icon(a.timedOut ? Icons.timer_off_outlined : Icons.check),
                title: Text('${a.score}/${a.total} · ${a.total == 0 ? 0 : (a.score * 100 / a.total).round()}%'),
                subtitle: Text(DateFormat.yMMMd().add_jm().format(a.finishedAt) + (a.timedOut ? ' · time ran out' : '')),
              ),
          ],
        ],
      )),
    );
  }

  Future<void> _timerDialog(BuildContext context, WidgetRef ref, int? current) async {
    var minutes = (current ?? 0) ~/ 60;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setState) => AlertDialog(
          title: const Text('Time limit'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(minutes == 0 ? 'No time limit' : '$minutes minutes'),
            Slider(value: minutes.toDouble(), min: 0, max: 120, divisions: 24, onChanged: (v) => setState(() => minutes = v.round())),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                await ref.read(quizRepoProvider).updateQuiz(quizId, timeLimitSec: Value(minutes == 0 ? null : minutes * 60));
                if (c.mounted) Navigator.pop(c);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

final _quizProvider = StreamProvider.family((ref, String id) => ref.watch(quizRepoProvider).watchQuiz(id));

Future<void> showQuestionDialog(BuildContext context, WidgetRef ref, {required String quizId, QuizQuestion? question}) async {
  var type = question?.type ?? QuestionType.mcq;
  final prompt = TextEditingController(text: question?.prompt ?? '');
  final explanation = TextEditingController(text: question?.explanation ?? '');
  final options = [
    for (final o in (question?.type == QuestionType.mcq ? question!.options : ['', '', '', ''])) TextEditingController(text: o),
  ];
  var correct = question?.correctIndex ?? 0;
  String? error;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text(question == null ? 'New question' : 'Edit question'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<QuestionType>(
                  segments: const [ButtonSegment(value: QuestionType.mcq, label: Text('Multiple choice')), ButtonSegment(value: QuestionType.trueFalse, label: Text('True/false'))],
                  selected: {type},
                  onSelectionChanged: (s) => setState(() {
                    type = s.first;
                    correct = 0;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(controller: prompt, maxLines: 3, minLines: 1, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Question')),
                const SizedBox(height: 8),
                Text('Tap the circle next to the correct answer', style: Theme.of(c).textTheme.labelMedium),
                RadioGroup<int>(
                  groupValue: correct,
                  onChanged: (v) => setState(() => correct = v ?? 0),
                  child: Column(
                    children: type == QuestionType.trueFalse
                        ? [
                            const RadioListTile(value: 0, title: Text('True'), contentPadding: EdgeInsets.zero),
                            const RadioListTile(value: 1, title: Text('False'), contentPadding: EdgeInsets.zero),
                          ]
                        : [
                            for (var i = 0; i < options.length; i++)
                              Row(children: [
                                Radio<int>(value: i),
                                Expanded(child: TextField(controller: options[i], decoration: InputDecoration(labelText: 'Option ${i + 1}${i >= 2 ? ' (optional)' : ''}'))),
                              ]),
                          ],
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: explanation, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Explanation (shown after answering, optional)')),
                if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: TextStyle(color: Theme.of(c).colorScheme.error))),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              QuizQuestion q;
              final id = question?.id ?? newId();
              if (type == QuestionType.trueFalse) {
                q = QuizQuestion.trueFalse(id: id, prompt: prompt.text, answer: correct == 0, explanation: explanation.text);
              } else {
                // Drop empty optional options, keeping track of where the correct answer moves.
                final filled = <String>[];
                var newCorrect = -1;
                for (var i = 0; i < options.length; i++) {
                  if (options[i].text.trim().isEmpty) continue;
                  if (i == correct) newCorrect = filled.length;
                  filled.add(options[i].text);
                }
                q = QuizQuestion(id: id, type: type, prompt: prompt.text, options: filled, correctIndex: newCorrect, explanation: explanation.text);
              }
              final err = q.validate();
              if (err != null) {
                setState(() => error = err);
                return;
              }
              await ref.read(quizRepoProvider).saveQuestion(quizId, q);
              if (c.mounted) Navigator.pop(c);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

class QuizPlayScreen extends ConsumerStatefulWidget {
  const QuizPlayScreen({super.key, required this.quizId});
  final String quizId;
  @override
  ConsumerState<QuizPlayScreen> createState() => _QuizPlayScreenState();
}

class _QuizPlayScreenState extends ConsumerState<QuizPlayScreen> {
  List<QuizQuestion>? _questions;
  int? _limit;
  late final DateTime _startedAt = DateTime.now();
  final _answers = <String, int>{};
  int _index = 0;
  QuizScore? _result;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(quizRepoProvider);
    final quiz = await repo.getQuiz(widget.quizId);
    final qs = await repo.questions(widget.quizId);
    if (!mounted) return;
    setState(() {
      _questions = qs;
      _limit = quiz?.timeLimitSec;
    });
    if (_limit != null) _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    if (!mounted || _result != null) return;
    final left = QuizScorer.remaining(startedAt: _startedAt, timeLimitSec: _limit!, now: DateTime.now());
    if (left == Duration.zero) {
      _submit(timedOut: true);
    } else {
      setState(() {});
    }
  }

  Future<void> _submit({bool timedOut = false}) async {
    if (_result != null) return;
    _timer?.cancel();
    final score = const QuizScorer().score(_questions!, _answers, timedOut: timedOut);
    setState(() => _result = score);
    await ref.read(quizRepoProvider).saveAttempt(widget.quizId, _startedAt, score, Map.of(_answers));
    ref.read(adServiceProvider).maybeShowInterstitial(AdTrigger.quizResult);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qs = _questions;
    if (qs == null) return Scaffold(appBar: AppBar(), body: loader);
    if (qs.isEmpty) return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.quiz_outlined, title: 'This quiz has no questions'));
    if (_result != null) return _ResultView(score: _result!);

    final q = qs[_index];
    final t = Theme.of(context);
    final left = _limit == null ? null : QuizScorer.remaining(startedAt: _startedAt, timeLimitSec: _limit!, now: DateTime.now());
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, title: 'Leave the quiz?', message: 'Your answers so far won\'t be saved.', confirmLabel: 'Leave') && context.mounted) context.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Question ${_index + 1} of ${qs.length}'),
          actions: [
            if (left != null)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Text(
                    formatDuration(left),
                    semanticsLabel: '${left.inMinutes} minutes left',
                    style: t.textTheme.titleMedium?.copyWith(color: left.inSeconds <= 30 ? AppColors.red : null, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
          ],
          bottom: PreferredSize(preferredSize: const Size.fromHeight(4), child: LinearProgressIndicator(value: (_index + 1) / qs.length)),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(q.prompt, style: t.textTheme.headlineSmall),
              const SizedBox(height: 20),
              for (var i = 0; i < q.options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    color: _answers[q.id] == i ? t.colorScheme.primaryContainer : null,
                    child: ListTile(
                      selected: _answers[q.id] == i,
                      leading: CircleAvatar(radius: 14, child: Text(String.fromCharCode(65 + i), style: const TextStyle(fontSize: 13))),
                      title: Text(q.options[i]),
                      onTap: () => setState(() => _answers[q.id] = i),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (_index > 0) OutlinedButton(onPressed: () => setState(() => _index--), child: const Text('Previous')),
                  const Spacer(),
                  if (_index < qs.length - 1)
                    FilledButton(onPressed: () => setState(() => _index++), child: const Text('Next'))
                  else
                    FilledButton(
                      onPressed: () async {
                        final unanswered = qs.length - _answers.length;
                        if (unanswered > 0 && !await confirm(context, title: 'Submit now?', message: '$unanswered question(s) unanswered count as wrong.', confirmLabel: 'Submit', destructive: false)) return;
                        _submit();
                      },
                      child: const Text('Submit'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultView extends StatelessWidget {
  const _ResultView({required this.score});
  final QuizScore score;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Result')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ProgressRing(
              value: score.percent / 100,
              size: 140,
              stroke: 12,
              color: score.percent >= 70 ? AppColors.green : score.percent >= 40 ? AppColors.amber : AppColors.red,
              semanticLabel: 'Score',
              center: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${score.correct}/${score.total}', style: t.textTheme.headlineMedium),
                Text('${score.percent.round()}%'),
              ]),
            ),
          ),
          if (score.timedOut) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Time ran out. Unanswered questions count as wrong.', textAlign: TextAlign.center)),
          if (score.mistakes.isNotEmpty) ...[
            const SectionHeader('Review your mistakes'),
            for (final m in score.mistakes)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.question.prompt, style: t.textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text('Your answer: ${m.chosen == null ? '(none)' : m.question.options[m.chosen!]}', style: const TextStyle(color: AppColors.red)),
                      Text('Correct: ${m.question.options[m.question.correctIndex]}', style: const TextStyle(color: AppColors.green)),
                      if (m.question.explanation != null) ...[const SizedBox(height: 6), Text(m.question.explanation!)],
                    ],
                  ),
                ),
              ),
          ] else
            const Padding(padding: EdgeInsets.all(24), child: Text('Perfect score!', textAlign: TextAlign.center)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => context.pop(), child: const Text('Done')),
        ],
      ),
    );
  }
}

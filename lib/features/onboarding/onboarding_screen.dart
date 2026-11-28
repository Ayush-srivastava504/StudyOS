import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/prefs/app_prefs.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets.dart';

class _DraftSubject {
  _DraftSubject(this.name, this.color);
  String name;
  int difficulty = 3;
  int color;
  DateTime? examDate;
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  final _name = TextEditingController();
  final _goals = TextEditingController();
  final _subjectCtrl = TextEditingController();
  EducationLevel _level = EducationLevel.highSchool;
  final _subjects = <_DraftSubject>[];
  int _dailyMinutes = 120;
  int _sessionMin = 45;
  int _startMin = 17 * 60;
  bool _saving = false;

  static const _pageCount = 4;

  @override
  void dispose() {
    _pages.dispose();
    _name.dispose();
    _goals.dispose();
    _subjectCtrl.dispose();
    super.dispose();
  }

  void _addSubject() {
    final n = _subjectCtrl.text.trim();
    if (n.isEmpty || _subjects.any((s) => s.name.toLowerCase() == n.toLowerCase())) return;
    if (_subjects.length >= ref.read(entitlementsProvider).maxSubjects) return;
    setState(() {
      _subjects.add(_DraftSubject(n, AppColors.subjects[_subjects.length % AppColors.subjects.length].toARGB32()));
      _subjectCtrl.clear();
    });
  }

  Future<void> _finish({bool skipped = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    final notifier = ref.read(appPrefsProvider.notifier);
    if (!skipped) {
      final repo = ref.read(studyRepoProvider);
      for (final s in _subjects) {
        final id = await repo.addSubject(name: s.name, color: s.color, difficulty: s.difficulty);
        if (s.examDate != null) await repo.saveExam(subjectId: id, title: '${s.name} exam', at: DateTime(s.examDate!.year, s.examDate!.month, s.examDate!.day, 9));
      }
      await notifier.update((p) => p.copyWith(
        name: _name.text.trim(),
        level: _level,
        dailyMinutes: _dailyMinutes,
        dailyGoalMin: _dailyMinutes,
        sessionMin: _sessionMin,
        breakMin: _sessionMin >= 50 ? 10 : 5,
        dayStartMin: _startMin,
        goals: _goals.text.trim(),
      ));
      if (_subjects.isNotEmpty) await ref.read(replanProvider)();
    }
    await notifier.update((p) => p.copyWith(onboardingDone: true));
  }

  void _next() {
    FocusScope.of(context).unfocus();
    if (_page == _pageCount - 1) {
      _finish();
    } else {
      _pages.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(child: LinearProgressIndicator(value: (_page + 1) / _pageCount, borderRadius: BorderRadius.circular(4))),
                  TextButton(onPressed: _saving ? null : () => _finish(skipped: true), child: const Text('Skip')),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _page = i),
                children: [_welcome(t), _subjectsPage(t), _examsPage(t), _timePage(t)],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Row(
                children: [
                  if (_page > 0)
                    TextButton(onPressed: () => _pages.previousPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOut), child: const Text('Back')),
                  const Spacer(),
                  FilledButton(
                    onPressed: _saving ? null : _next,
                    child: _saving
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : Text(_page == _pageCount - 1 ? 'Build my plan' : 'Next'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scroll(List<Widget> children) => ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 16), children: children);

  Widget _title(ThemeData t, String title, String sub) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: t.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(sub, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ],
    ),
  );

  Widget _welcome(ThemeData t) => _scroll([
    Icon(Icons.auto_stories, size: 56, color: t.colorScheme.primary),
    const SizedBox(height: 16),
    _title(t, 'Welcome to StudyOS', 'Plan your study, remember more and track real progress. Everything stays on your phone.'),
    TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Your name (optional)')),
    const SizedBox(height: 20),
    Text('I\'m studying for', style: t.textTheme.labelLarge),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [for (final l in EducationLevel.values) ChoiceChip(label: Text(l.label), selected: _level == l, onSelected: (_) => setState(() => _level = l))],
    ),
    const SizedBox(height: 20),
    TextField(controller: _goals, maxLines: 2, decoration: const InputDecoration(labelText: 'Your goal (optional)', hintText: 'e.g. Score 90% in finals')),
  ]);

  Widget _subjectsPage(ThemeData t) => _scroll([
    _title(t, 'Your subjects', 'Add what you study. Difficulty helps the planner give hard subjects more time.'),
    Row(
      children: [
        Expanded(
          child: TextField(
            controller: _subjectCtrl,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Subject name'),
            onSubmitted: (_) => _addSubject(),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(onPressed: _addSubject, icon: const Icon(Icons.add), tooltip: 'Add subject'),
      ],
    ),
    const SizedBox(height: 12),
    for (final s in _subjects)
      Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SubjectDot(s.color),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.name, style: t.textTheme.titleMedium)),
                  IconButton(onPressed: () => setState(() => _subjects.remove(s)), icon: const Icon(Icons.close), tooltip: 'Remove ${s.name}'),
                ],
              ),
              LevelPicker(value: s.difficulty, max: 5, label: 'Difficulty', onChanged: (v) => setState(() => s.difficulty = v)),
            ],
          ),
        ),
      ),
    if (_subjects.isEmpty) Text('You can also add subjects later.', style: t.textTheme.bodySmall),
  ]);

  Widget _examsPage(ThemeData t) => _scroll([
    _title(t, 'Exam dates', 'Optional. The planner gives more time to subjects as their exam gets closer.'),
    if (_subjects.isEmpty) Text('Add subjects on the previous page to set exam dates.', style: t.textTheme.bodyMedium),
    for (final s in _subjects)
      Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: SubjectDot(s.color),
          title: Text(s.name),
          subtitle: Text(s.examDate == null ? 'No exam date' : DateFormat.yMMMEd().format(s.examDate!)),
          trailing: s.examDate == null
              ? const Icon(Icons.event_outlined)
              : IconButton(onPressed: () => setState(() => s.examDate = null), icon: const Icon(Icons.clear), tooltip: 'Clear date'),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, firstDate: now, lastDate: DateTime(now.year + 2), initialDate: s.examDate ?? now.add(const Duration(days: 30)));
            if (d != null) setState(() => s.examDate = d);
          },
        ),
      ),
  ]);

  Widget _timePage(ThemeData t) => _scroll([
    _title(t, 'Study time', 'How much time can you give each day? You can change this any time.'),
    Text('Daily study time: ${formatMinutes(_dailyMinutes)}', style: t.textTheme.titleMedium),
    Slider(value: _dailyMinutes.toDouble(), min: 30, max: 600, divisions: 19, label: formatMinutes(_dailyMinutes), onChanged: (v) => setState(() => _dailyMinutes = v.round())),
    const SizedBox(height: 12),
    Text('Session length', style: t.textTheme.titleMedium),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      children: [for (final m in [25, 45, 60]) ChoiceChip(label: Text('$m min'), selected: _sessionMin == m, onSelected: (_) => setState(() => _sessionMin = m))],
    ),
    const SizedBox(height: 20),
    ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('I usually start studying at'),
      trailing: Text(formatClock(_startMin), style: t.textTheme.titleMedium),
      onTap: () async {
        final r = await showTimePicker(context: context, initialTime: TimeOfDay(hour: _startMin ~/ 60, minute: _startMin % 60));
        if (r != null) setState(() => _startMin = r.hour * 60 + r.minute);
      },
    ),
  ]);
}

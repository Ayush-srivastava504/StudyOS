import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/prefs/app_prefs.dart';
import '../../core/providers.dart';
import '../../data/notifications/notification_scheduler.dart';
import '../../domain/engines/pomodoro_machine.dart';
import '../../shared/widgets.dart';

/// Subject the next focus session counts toward (set from the planner or picked here).
class FocusSubject extends Notifier<String?> {
  @override
  String? build() => ref.read(sharedPrefsProvider).getString('focusSubject');
  void set(String? id) {
    state = id;
    final sp = ref.read(sharedPrefsProvider);
    id == null ? sp.remove('focusSubject') : sp.setString('focusSubject', id);
  }
}

final focusSubjectProvider = NotifierProvider<FocusSubject, String?>(FocusSubject.new);

/// Owns the persisted [PomodoroState]. Remaining time is always derived from wall-clock times.
class PomodoroController extends Notifier<PomodoroState> {
  static const _key = 'pomodoro';

  PomodoroMachine get _m => PomodoroMachine(ref.read(clockProvider));

  @override
  PomodoroState build() {
    final raw = ref.read(sharedPrefsProvider).getString(_key);
    if (raw == null) return const PomodoroState();
    try {
      return PomodoroState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const PomodoroState();
    }
  }

  Future<void> _set(PomodoroState s) async {
    state = s;
    await ref.read(sharedPrefsProvider).setString(_key, jsonEncode(s.toJson()));
    final n = ref.read(notificationsProvider);
    await n.cancel(NotificationIds.focusEnd);
    if (s.isRunning && s.phaseEndsAt != null) {
      final focus = s.phase == PomodoroPhase.focus;
      await n.schedule(
        id: NotificationIds.focusEnd,
        type: NotificationType.focus,
        title: focus ? 'Focus session complete' : 'Break is over',
        body: focus ? 'Nice work. Time for a break.' : 'Ready for the next focus session?',
        at: s.phaseEndsAt!,
        exact: ref.read(appPrefsProvider).preciseTimer,
      );
    }
  }

  Future<void> start(PomodoroPreset preset) async {
    final prefs = ref.read(appPrefsProvider);
    if (!prefs.notificationAsked) {
      await ref.read(appPrefsProvider.notifier).update((p) => p.copyWith(notificationAsked: true));
      await ref.read(notificationsProvider).requestPermission();
    }
    await _set(_m.start(preset));
  }

  Future<void> pause() => _set(_m.pause(state));
  Future<void> resume() => _set(_m.resume(state));
  Future<void> nextFocus() => _set(_m.nextFocus(state));

  /// Stops now. A focus phase stopped after 1+ minute is logged as an incomplete session.
  Future<void> stop() async {
    final s = state;
    if (s.phase == PomodoroPhase.focus && s.phaseStartedAt != null) {
      final now = ref.read(clockProvider).now();
      final planned = s.preset.lengthOf(s.phase);
      final elapsed = planned - s.remaining(now);
      if (elapsed.inMinutes >= 1) {
        await ref.read(focusRepoProvider).logPhase(
          CompletedPhase(s.phase, s.phaseStartedAt!, s.phaseStartedAt!.add(elapsed), planned.inSeconds),
          preset: s.preset.name,
          subjectId: ref.read(focusSubjectProvider),
          completed: false,
        );
      }
    }
    await _set(_m.reset(s));
  }

  Future<void> skip() => _set(_m.skip(state));

  /// Called every tick and on resume: completes phases whose end has passed and logs them.
  Future<List<CompletedPhase>> sync() async {
    if (!state.isRunning) return const [];
    final r = _m.advance(state);
    if (r.completed.isEmpty) return const [];
    for (final p in r.completed) {
      await ref.read(focusRepoProvider).logPhase(p, preset: state.preset.name, subjectId: p.phase == PomodoroPhase.focus ? ref.read(focusSubjectProvider) : null);
    }
    await _set(r.state);
    return r.completed;
  }
}

final pomodoroProvider = NotifierProvider<PomodoroController, PomodoroState>(PomodoroController.new);

class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key});
  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen> with WidgetsBindingObserver {
  Timer? _ticker;
  PomodoroPreset _preset = PomodoroPreset.classic;
  int _customFocus = 30;
  int _customBreak = 5;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _tick();
  }

  Future<void> _tick() async {
    if (!mounted) return;
    final done = await ref.read(pomodoroProvider.notifier).sync();
    if (!mounted) return;
    if (done.any((p) => p.phase == PomodoroPhase.focus)) showSnack(context, 'Focus session logged. Take a break!');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = ref.watch(pomodoroProvider);
    final now = ref.watch(clockProvider).now();
    final subjects = ref.watch(subjectsProvider).value ?? const [];
    final subjectId = ref.watch(focusSubjectProvider);
    final remaining = s.remaining(now);
    final total = s.preset.lengthOf(s.phase);
    final progress = s.phase == PomodoroPhase.idle || total.inSeconds == 0 ? 0.0 : 1 - remaining.inSeconds / total.inSeconds;
    final label = switch (s.phase) {
      PomodoroPhase.idle => s.completedFocus > 0 ? 'Break over' : 'Ready',
      PomodoroPhase.focus => 'Focus',
      PomodoroPhase.shortBreak => 'Short break',
      PomodoroPhase.longBreak => 'Long break',
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Focus'),
        actions: [IconButton(onPressed: () => context.go('/focus/history'), icon: const Icon(Icons.history), tooltip: 'Focus history')],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        children: [
          DropdownButtonFormField<String?>(
            initialValue: subjects.any((x) => x.id == subjectId) ? subjectId : null,
            decoration: const InputDecoration(labelText: 'Studying', prefixIcon: Icon(Icons.menu_book_outlined)),
            items: [
              const DropdownMenuItem(value: null, child: Text('General study')),
              for (final x in subjects) DropdownMenuItem(value: x.id, child: Text(x.name)),
            ],
            onChanged: (v) => ref.read(focusSubjectProvider.notifier).set(v),
          ),
          const SizedBox(height: 24),
          Center(
            child: ProgressRing(
              value: progress,
              size: 240,
              stroke: 14,
              semanticLabel: '$label, ${remaining.inMinutes} minutes ${remaining.inSeconds % 60} seconds left',
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  Text(
                    s.phase == PomodoroPhase.idle ? formatDuration(Duration(minutes: _preset.focusMin)) : formatDuration(remaining),
                    style: t.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                  if (s.isPaused) Text('Paused', style: t.textTheme.labelLarge),
                  if (s.completedFocus > 0) Text('${s.completedFocus} done this run', style: t.textTheme.labelMedium),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (s.phase == PomodoroPhase.idle) ...[
            if (s.completedFocus == 0) ...[
              Text('Preset', style: t.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: const Text('25 / 5'), selected: _preset.name == '25/5', onSelected: (_) => setState(() => _preset = PomodoroPreset.classic)),
                  ChoiceChip(label: const Text('50 / 10'), selected: _preset.name == '50/10', onSelected: (_) => setState(() => _preset = PomodoroPreset.deep)),
                  ChoiceChip(label: const Text('Custom'), selected: _preset.name == 'custom', onSelected: (_) => setState(() => _preset = _custom())),
                ],
              ),
              if (_preset.name == 'custom') ...[
                const SizedBox(height: 8),
                Text('Focus: $_customFocus min'),
                Slider(value: _customFocus.toDouble(), min: 5, max: 120, divisions: 23, onChanged: (v) => setState(() {
                  _customFocus = v.round();
                  _preset = _custom();
                })),
                Text('Break: $_customBreak min'),
                Slider(value: _customBreak.toDouble(), min: 1, max: 30, divisions: 29, onChanged: (v) => setState(() {
                  _customBreak = v.round();
                  _preset = _custom();
                })),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: () => ref.read(pomodoroProvider.notifier).start(_preset), icon: const Icon(Icons.play_arrow), label: const Text('Start focus')),
            ] else ...[
              FilledButton.icon(onPressed: () => ref.read(pomodoroProvider.notifier).nextFocus(), icon: const Icon(Icons.play_arrow), label: const Text('Start next focus')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: () => ref.read(pomodoroProvider.notifier).stop(), child: const Text('Finish for now')),
            ],
          ] else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      if (s.phase == PomodoroPhase.focus && !await confirm(context, title: 'Stop this session?', message: 'Time so far is saved as an unfinished session.', confirmLabel: 'Stop')) return;
                      await ref.read(pomodoroProvider.notifier).stop();
                    },
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => s.isPaused ? ref.read(pomodoroProvider.notifier).resume() : ref.read(pomodoroProvider.notifier).pause(),
                    icon: Icon(s.isPaused ? Icons.play_arrow : Icons.pause),
                    label: Text(s.isPaused ? 'Resume' : 'Pause'),
                  ),
                ),
                if (s.phase != PomodoroPhase.focus) ...[
                  const SizedBox(width: 12),
                  IconButton.outlined(onPressed: () => ref.read(pomodoroProvider.notifier).skip(), icon: const Icon(Icons.skip_next), tooltip: 'Skip break'),
                ],
              ],
            ),
          const SizedBox(height: 24),
          Text(
            'The timer keeps running if you leave the app or your phone restarts it. Long break after every ${s.preset.cyclesBeforeLong} focus sessions.',
            textAlign: TextAlign.center,
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  PomodoroPreset _custom() => PomodoroPreset(name: 'custom', focusMin: _customFocus, shortBreakMin: _customBreak, longBreakMin: (_customBreak * 3).clamp(5, 45));
}

class FocusHistoryScreen extends ConsumerWidget {
  const FocusHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subjects = {for (final s in ref.watch(subjectsProvider).value ?? const []) s.id: s};
    return Scaffold(
      appBar: AppBar(title: const Text('Focus history')),
      body: ref.watch(focusHistoryProvider).build((list) {
        final focus = list.where((f) => f.phase == 'focus').toList();
        if (focus.isEmpty) return const EmptyState(icon: Icons.timer_outlined, title: 'No focus sessions yet', message: 'Start a timer on the Focus tab.');
        return ListView.builder(
          itemCount: focus.length,
          itemBuilder: (_, i) {
            final f = focus[i];
            return ListTile(
              leading: Icon(f.completed ? Icons.check_circle : Icons.timelapse, color: f.completed ? Colors.green : null),
              title: Text('${(f.actualSec / 60).round()} min · ${subjects[f.subjectId]?.name ?? 'General'}'),
              subtitle: Text('${DateFormat.MMMEd().add_jm().format(f.startedAt)} · ${f.preset}${f.completed ? '' : ' · stopped early'}'),
            );
          },
        );
      }),
    );
  }
}

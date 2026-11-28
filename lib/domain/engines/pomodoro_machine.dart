import '../../core/clock.dart';

enum PomodoroPhase { idle, focus, shortBreak, longBreak }

class PomodoroPreset {
  const PomodoroPreset({required this.name, required this.focusMin, required this.shortBreakMin, this.longBreakMin = 15, this.cyclesBeforeLong = 4});
  final String name;
  final int focusMin;
  final int shortBreakMin;
  final int longBreakMin;
  final int cyclesBeforeLong;

  static const classic = PomodoroPreset(name: '25/5', focusMin: 25, shortBreakMin: 5);
  static const deep = PomodoroPreset(name: '50/10', focusMin: 50, shortBreakMin: 10, longBreakMin: 20);

  Duration lengthOf(PomodoroPhase p) => switch (p) {
        PomodoroPhase.focus => Duration(minutes: focusMin),
        PomodoroPhase.shortBreak => Duration(minutes: shortBreakMin),
        PomodoroPhase.longBreak => Duration(minutes: longBreakMin),
        PomodoroPhase.idle => Duration.zero,
      };

  Map<String, Object> toJson() => {'name': name, 'focus': focusMin, 'short': shortBreakMin, 'long': longBreakMin, 'cycles': cyclesBeforeLong};
  factory PomodoroPreset.fromJson(Map<String, dynamic> j) => PomodoroPreset(
        name: j['name'] as String,
        focusMin: j['focus'] as int,
        shortBreakMin: j['short'] as int,
        longBreakMin: j['long'] as int,
        cyclesBeforeLong: j['cycles'] as int,
      );
}

/// Persisted timer state. The timer is never a ticking counter: remaining = phaseEndsAt − now.
class PomodoroState {
  const PomodoroState({
    this.phase = PomodoroPhase.idle,
    this.preset = PomodoroPreset.classic,
    this.phaseEndsAt,
    this.phaseStartedAt,
    this.pausedRemaining,
    this.completedFocus = 0,
  });
  final PomodoroPhase phase;
  final PomodoroPreset preset;
  final DateTime? phaseEndsAt;
  final DateTime? phaseStartedAt;
  final Duration? pausedRemaining;

  /// Focus phases completed in the current run (drives the long break).
  final int completedFocus;

  bool get isPaused => pausedRemaining != null;
  bool get isRunning => phase != PomodoroPhase.idle && !isPaused;

  Duration remaining(DateTime now) {
    if (phase == PomodoroPhase.idle) return Duration.zero;
    if (pausedRemaining != null) return pausedRemaining!;
    final r = phaseEndsAt!.difference(now);
    return r.isNegative ? Duration.zero : r;
  }

  Map<String, Object?> toJson() => {
        'phase': phase.name,
        'preset': preset.toJson(),
        'endsAt': phaseEndsAt?.toIso8601String(),
        'startedAt': phaseStartedAt?.toIso8601String(),
        'pausedMs': pausedRemaining?.inMilliseconds,
        'done': completedFocus,
      };

  factory PomodoroState.fromJson(Map<String, dynamic> j) => PomodoroState(
        phase: PomodoroPhase.values.byName(j['phase'] as String),
        preset: PomodoroPreset.fromJson((j['preset'] as Map).cast<String, dynamic>()),
        phaseEndsAt: j['endsAt'] == null ? null : DateTime.parse(j['endsAt'] as String),
        phaseStartedAt: j['startedAt'] == null ? null : DateTime.parse(j['startedAt'] as String),
        pausedRemaining: j['pausedMs'] == null ? null : Duration(milliseconds: j['pausedMs'] as int),
        completedFocus: j['done'] as int? ?? 0,
      );
}

/// A finished phase, reported so the caller can log a focus session.
class CompletedPhase {
  const CompletedPhase(this.phase, this.startedAt, this.endedAt, this.plannedSec);
  final PomodoroPhase phase;
  final DateTime startedAt;
  final DateTime endedAt;
  final int plannedSec;
}

class AdvanceResult {
  const AdvanceResult(this.state, this.completed);
  final PomodoroState state;
  final List<CompletedPhase> completed;
}

class PomodoroMachine {
  const PomodoroMachine(this.clock);
  final Clock clock;

  PomodoroState start(PomodoroPreset preset) => _enter(PomodoroPhase.focus, preset, 0, clock.now());

  PomodoroState pause(PomodoroState s) {
    if (!s.isRunning) return s;
    return PomodoroState(phase: s.phase, preset: s.preset, phaseStartedAt: s.phaseStartedAt, pausedRemaining: s.remaining(clock.now()), completedFocus: s.completedFocus);
  }

  PomodoroState resume(PomodoroState s) {
    if (!s.isPaused) return s;
    return PomodoroState(phase: s.phase, preset: s.preset, phaseStartedAt: s.phaseStartedAt, phaseEndsAt: clock.now().add(s.pausedRemaining!), completedFocus: s.completedFocus);
  }

  PomodoroState reset(PomodoroState s) => PomodoroState(preset: s.preset);

  /// Skip the current phase immediately (counts as not completed).
  PomodoroState skip(PomodoroState s) {
    if (s.phase == PomodoroPhase.idle) return s;
    final (next, done) = _nextPhase(s.phase, s.completedFocus, s.preset, countFocus: false);
    return _enter(next, s.preset, done, clock.now());
  }

  /// Rehydrate after resume / cold start: completes every phase whose end passed while away,
  /// back-to-back from its scheduled end time.
  AdvanceResult advance(PomodoroState s) {
    final now = clock.now();
    final completed = <CompletedPhase>[];
    var cur = s;
    // Bounded so a timer left for weeks can't loop forever.
    for (var i = 0; i < 64 && cur.isRunning && !cur.phaseEndsAt!.isAfter(now); i++) {
      final end = cur.phaseEndsAt!;
      completed.add(CompletedPhase(cur.phase, cur.phaseStartedAt ?? end.subtract(cur.preset.lengthOf(cur.phase)), end, cur.preset.lengthOf(cur.phase).inSeconds));
      final (next, done) = _nextPhase(cur.phase, cur.completedFocus, cur.preset, countFocus: true);
      // After a break the user starts the next focus deliberately; don't auto-run focus while away.
      if (next == PomodoroPhase.focus) {
        cur = PomodoroState(preset: cur.preset, completedFocus: done);
        break;
      }
      cur = _enter(next, cur.preset, done, end);
    }
    return AdvanceResult(cur, completed);
  }

  /// Starts the next focus phase after a break, keeping the cycle count.
  PomodoroState nextFocus(PomodoroState s) => _enter(PomodoroPhase.focus, s.preset, s.completedFocus, clock.now());

  PomodoroState _enter(PomodoroPhase p, PomodoroPreset preset, int done, DateTime from) =>
      PomodoroState(phase: p, preset: preset, phaseStartedAt: from, phaseEndsAt: from.add(preset.lengthOf(p)), completedFocus: done);

  (PomodoroPhase, int) _nextPhase(PomodoroPhase p, int done, PomodoroPreset preset, {required bool countFocus}) {
    if (p == PomodoroPhase.focus) {
      final d = countFocus ? done + 1 : done;
      final long = countFocus && d > 0 && d % preset.cyclesBeforeLong == 0;
      return (long ? PomodoroPhase.longBreak : PomodoroPhase.shortBreak, d);
    }
    return (PomodoroPhase.focus, done);
  }
}

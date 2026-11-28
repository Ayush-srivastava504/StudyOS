enum QuestionType { mcq, trueFalse }

class QuizQuestion {
  const QuizQuestion({required this.id, required this.type, required this.prompt, required this.options, required this.correctIndex, this.explanation});
  final String id;
  final QuestionType type;
  final String prompt;

  /// For true/false this is always ['True', 'False'].
  final List<String> options;
  final int correctIndex;
  final String? explanation;

  factory QuizQuestion.trueFalse({required String id, required String prompt, required bool answer, String? explanation}) =>
      QuizQuestion(id: id, type: QuestionType.trueFalse, prompt: prompt, options: const ['True', 'False'], correctIndex: answer ? 0 : 1, explanation: explanation);

  /// Null when valid; otherwise a message for the editor.
  String? validate() {
    if (prompt.trim().isEmpty) return 'Write the question.';
    if (options.length < 2) return 'Add at least two options.';
    if (options.any((o) => o.trim().isEmpty)) return 'Options can\'t be empty.';
    if (options.map((o) => o.trim().toLowerCase()).toSet().length != options.length) return 'Options must be different.';
    if (correctIndex < 0 || correctIndex >= options.length) return 'Pick the correct answer.';
    return null;
  }
}

class QuestionResult {
  const QuestionResult(this.question, this.chosen);
  final QuizQuestion question;

  /// Null when unanswered (e.g. time ran out).
  final int? chosen;
  bool get correct => chosen == question.correctIndex;
}

class QuizScore {
  const QuizScore(this.results, {this.timedOut = false});
  final List<QuestionResult> results;
  final bool timedOut;

  int get total => results.length;
  int get correct => results.where((r) => r.correct).length;
  int get unanswered => results.where((r) => r.chosen == null).length;
  double get percent => total == 0 ? 0 : correct * 100 / total;
  List<QuestionResult> get mistakes => results.where((r) => !r.correct).toList();
}

class QuizScorer {
  const QuizScorer();

  /// [answers] maps question id → chosen option index. Missing answers count as wrong.
  QuizScore score(List<QuizQuestion> questions, Map<String, int> answers, {bool timedOut = false}) =>
      QuizScore([for (final q in questions) QuestionResult(q, answers[q.id])], timedOut: timedOut);

  /// Remaining time for a timed quiz; zero means auto-submit.
  static Duration remaining({required DateTime startedAt, required int timeLimitSec, required DateTime now}) {
    final r = startedAt.add(Duration(seconds: timeLimitSec)).difference(now);
    return r.isNegative ? Duration.zero : r;
  }
}

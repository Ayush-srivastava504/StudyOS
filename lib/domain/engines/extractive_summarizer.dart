import 'dart:math' as math;

/// Splits text into sentences and words. Shared by the summarizer and question drafter.
class TextTools {
  static final _sentenceEnd = RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9"(\[])');
  static final _word = RegExp(r"[A-Za-z][A-Za-z'\-]+");

  static const stopwords = {
    'a', 'an', 'and', 'are', 'as', 'at', 'be', 'been', 'but', 'by', 'can', 'did', 'do', 'does', 'for', 'from', 'had', 'has',
    'have', 'he', 'her', 'his', 'how', 'i', 'if', 'in', 'into', 'is', 'it', 'its', 'may', 'more', 'most', 'not', 'of', 'on',
    'or', 'our', 'she', 'so', 'such', 'than', 'that', 'the', 'their', 'them', 'then', 'there', 'these', 'they', 'this',
    'those', 'to', 'was', 'we', 'were', 'what', 'when', 'where', 'which', 'while', 'who', 'will', 'with', 'would', 'you',
    'your', 'also', 'each', 'other', 'some', 'any', 'all', 'only', 'very', 'about', 'after', 'before', 'between', 'over',
    'under', 'up', 'down', 'out', 'one', 'two', 'used', 'use', 'using',
  };

  /// Sentences in order. Line breaks inside paragraphs (common in PDF text) are joined.
  static List<String> sentences(String text) {
    final paragraphs = text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'));
    final out = <String>[];
    for (final p in paragraphs) {
      final flat = p.replaceAll(RegExp(r'-\n(?=[a-z])'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (flat.isEmpty) continue;
      out.addAll(flat.split(_sentenceEnd).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    return out;
  }

  static List<String> words(String s) =>
      _word.allMatches(s.toLowerCase()).map((m) => m.group(0)!).where((w) => w.length > 2 && !stopwords.contains(w)).toList();
}

class SummarySentence {
  const SummarySentence(this.index, this.text, this.score);
  final int index;
  final String text;
  final double score;
}

/// "Key sentences (automatic extract)" — TF-IDF scoring with position and length adjustments.
/// Not an AI summary; deterministic for the same input.
class ExtractiveSummarizer {
  const ExtractiveSummarizer();

  static const label = 'Key sentences (automatic extract)';

  /// Picks the top [k] sentences (default: max(5, 10 % of sentences), capped at 30) in original order.
  List<SummarySentence> summarize(String text, {int? k}) {
    final sents = TextTools.sentences(text);
    if (sents.isEmpty) return const [];
    final count = math.min(sents.length, k ?? math.min(30, math.max(5, (sents.length * 0.1).round())));
    if (count >= sents.length) return [for (var i = 0; i < sents.length; i++) SummarySentence(i, sents[i], 0)];

    final tokenized = sents.map(TextTools.words).toList();
    final df = <String, int>{};
    for (final t in tokenized) {
      for (final w in t.toSet()) {
        df[w] = (df[w] ?? 0) + 1;
      }
    }
    final n = sents.length;
    final scored = <SummarySentence>[];
    for (var i = 0; i < n; i++) {
      final words = tokenized[i];
      if (words.isEmpty) {
        scored.add(SummarySentence(i, sents[i], 0));
        continue;
      }
      final tf = <String, int>{};
      for (final w in words) {
        tf[w] = (tf[w] ?? 0) + 1;
      }
      var s = 0.0;
      tf.forEach((w, c) => s += c * math.log((n + 1) / (df[w]! + 0.5)));
      s /= math.sqrt(words.length); // don't favour long sentences just for being long
      final len = sents[i].length;
      if (len < 40) s *= 0.5; // fragments, headings
      if (len > 400) s *= 0.7; // run-on extraction artefacts
      if (i < 3) s *= 1.2; // opening sentences usually state the topic
      scored.add(SummarySentence(i, sents[i], s));
    }
    final top = [...scored]..sort((a, b) {
        final c = b.score.compareTo(a.score);
        return c != 0 ? c : a.index.compareTo(b.index);
      });
    return top.take(count).toList()..sort((a, b) => a.index.compareTo(b.index));
  }
}

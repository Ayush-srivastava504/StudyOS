import 'extractive_summarizer.dart';

/// An editable flashcard draft. Drafts never enter a deck until the user approves them.
class CardDraft {
  const CardDraft({required this.front, required this.back, required this.source});
  final String front;
  final String back;

  /// The sentence the draft came from, shown so the user can check it.
  final String source;
}

/// Drafts cards from definition-style sentences ("X is …", "X refers to …") and, failing that,
/// cloze deletions of high-TF-IDF terms. Deterministic.
class QuestionDrafter {
  const QuestionDrafter();

  static final _definition = RegExp(
    r'^(?:An?\s+|The\s+)?([A-Z][\w\- ]{1,60}?)\s+(?:is|are|refers to|means|is defined as|is called)\s+(.{10,300})$',
  );

  static const _pronouns = {'it', 'this', 'that', 'these', 'those', 'they', 'there', 'he', 'she', 'we', 'what', 'which', 'here'};

  List<CardDraft> draft(String text, {int max = 20}) {
    final sents = TextTools.sentences(text);
    final out = <CardDraft>[];
    final usedFronts = <String>{};

    for (final s in sents) {
      if (out.length >= max) break;
      final m = _definition.firstMatch(s);
      if (m == null) continue;
      final term = m.group(1)!.trim();
      if (term.split(' ').length > 6 || _pronouns.contains(term.toLowerCase())) continue;
      var answer = m.group(2)!.trim();
      if (answer.endsWith('.')) answer = answer.substring(0, answer.length - 1);
      final front = 'What is $term?';
      if (usedFronts.add(front.toLowerCase())) out.add(CardDraft(front: front, back: _capitalize(answer), source: s));
    }

    if (out.length < max) {
      final key = const ExtractiveSummarizer().summarize(text, k: (max - out.length) * 2);
      final df = <String, int>{};
      for (final s in sents) {
        for (final w in TextTools.words(s).toSet()) {
          df[w] = (df[w] ?? 0) + 1;
        }
      }
      for (final k in key) {
        if (out.length >= max) break;
        if (out.any((d) => d.source == k.text) || k.text.length < 40) continue;
        final words = TextTools.words(k.text).where((w) => w.length >= 5).toList();
        if (words.isEmpty) continue;
        // Rarest meaningful word in the document is the most likely "key term".
        words.sort((a, b) {
          final c = (df[a] ?? 0).compareTo(df[b] ?? 0);
          return c != 0 ? c : b.length.compareTo(a.length);
        });
        final term = words.first;
        final re = RegExp('\\b${RegExp.escape(term)}\\b', caseSensitive: false);
        final hit = re.firstMatch(k.text);
        if (hit == null) continue;
        final front = k.text.replaceRange(hit.start, hit.end, '_____');
        if (usedFronts.add(front.toLowerCase())) out.add(CardDraft(front: front, back: hit.group(0)!, source: k.text));
      }
    }
    return out;
  }

  static String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

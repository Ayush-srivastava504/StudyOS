import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/ids.dart';
import '../../core/premium/entitlements.dart';
import '../../domain/engines/pomodoro_machine.dart';
import '../../domain/engines/quiz_scorer.dart';
import '../../domain/engines/sm2_scheduler.dart';
import '../db/app_database.dart';
import 'study_repository.dart' show StartWith;

// ═════════════════════════════ Notes ═════════════════════════════

class NoteFilter {
  const NoteFilter({this.subjectId, this.favoritesOnly = false, this.tag, this.query = ''});
  final String? subjectId;
  final bool favoritesOnly;
  final String? tag;
  final String query;

  @override
  bool operator ==(Object other) => other is NoteFilter && other.subjectId == subjectId && other.favoritesOnly == favoritesOnly && other.tag == tag && other.query == query;
  @override
  int get hashCode => Object.hash(subjectId, favoritesOnly, tag, query);
}

class NotesRepository {
  NotesRepository(this.db, {this.clock = const SystemClock()});
  final AppDatabase db;
  final Clock clock;

  Stream<List<Note>> watchNotes([NoteFilter f = const NoteFilter()]) =>
      db.tableUpdates(TableUpdateQuery.onTable(db.notes)).asyncMap((_) => notes(f)).startWithFuture(notes(f));

  Future<List<Note>> notes(NoteFilter f) async {
    final q = db.select(db.notes)..where((n) => n.deletedAt.isNull());
    if (f.subjectId != null) q.where((n) => n.subjectId.equals(f.subjectId!));
    if (f.favoritesOnly) q.where((n) => n.isFavorite.equals(true));
    if (f.tag != null) q.where((n) => (const CustomExpression<String>("',' || tags || ','")).like('%,${f.tag},%'));
    if (f.query.trim().isEmpty) {
      q.orderBy([(n) => OrderingTerm(expression: n.isFavorite, mode: OrderingMode.desc), (n) => OrderingTerm(expression: n.updatedAt, mode: OrderingMode.desc)]);
      return q.get();
    }
    final ids = await db.searchNoteIds(f.query);
    if (ids.isEmpty) return const [];
    q.where((n) => n.id.isIn(ids));
    final rows = await q.get();
    final rank = {for (var i = 0; i < ids.length; i++) ids[i]: i};
    return rows..sort((a, b) => rank[a.id]!.compareTo(rank[b.id]!));
  }

  Stream<Note?> watchNote(String id) => (db.select(db.notes)..where((n) => n.id.equals(id))).watchSingleOrNull();
  Future<Note?> getNote(String id) => (db.select(db.notes)..where((n) => n.id.equals(id))).getSingleOrNull();

  Future<String> create({String? subjectId, String title = '', String plainText = '', String? deltaJson}) async {
    final id = newId();
    final now = clock.now();
    await db.into(db.notes).insert(NotesCompanion.insert(
      id: id,
      subjectId: Value(subjectId),
      title: Value(title),
      plainText: Value(plainText),
      deltaJson: deltaJson == null ? const Value.absent() : Value(deltaJson),
      createdAt: now,
      updatedAt: now,
    ));
    return id;
  }

  /// Autosave target. Writes only what changed.
  Future<void> save(String id, {String? title, String? deltaJson, String? plainText, List<String>? tags, Value<String?> subjectId = const Value.absent()}) =>
      (db.update(db.notes)..where((n) => n.id.equals(id))).write(NotesCompanion(
        title: Value.absentIfNull(title),
        deltaJson: Value.absentIfNull(deltaJson),
        plainText: Value.absentIfNull(plainText),
        tags: tags == null ? const Value.absent() : Value(normalizeTags(tags).join(',')),
        subjectId: subjectId,
        updatedAt: Value(clock.now()),
      ));

  Future<void> setFavorite(String id, bool fav) => (db.update(db.notes)..where((n) => n.id.equals(id))).write(NotesCompanion(isFavorite: Value(fav)));
  Future<void> delete(String id) => (db.update(db.notes)..where((n) => n.id.equals(id))).write(NotesCompanion(deletedAt: Value(clock.now())));
  Future<void> restore(String id) => (db.update(db.notes)..where((n) => n.id.equals(id))).write(const NotesCompanion(deletedAt: Value(null)));

  Future<List<String>> allTags() async {
    final rows = await (db.selectOnly(db.notes)
          ..addColumns([db.notes.tags])
          ..where(db.notes.deletedAt.isNull()))
        .map((r) => r.read(db.notes.tags) ?? '')
        .get();
    return (rows.expand((t) => t.split(',')).where((t) => t.isNotEmpty).toSet().toList())..sort();
  }

  static List<String> normalizeTags(Iterable<String> tags) =>
      tags.map((t) => t.trim().toLowerCase().replaceAll(RegExp(r'[,#]'), '')).where((t) => t.isNotEmpty).toSet().toList();
}

// ═════════════════════════════ Flashcards ═════════════════════════════

class DeckStats {
  const DeckStats(this.deck, {required this.total, required this.due, required this.difficult});
  final Deck deck;
  final int total;
  final int due;
  final int difficult;
}

class FlashcardsRepository {
  FlashcardsRepository(this.db, {this.clock = const SystemClock(), this.entitlements = const FreeEntitlements()});
  final AppDatabase db;
  final Clock clock;
  final Entitlements entitlements;

  Stream<List<DeckStats>> watchDecks({String? subjectId}) =>
      db.tableUpdates(TableUpdateQuery.onAllTables([db.decks, db.cards])).asyncMap((_) => decks(subjectId: subjectId)).startWithFuture(decks(subjectId: subjectId));

  Future<List<DeckStats>> decks({String? subjectId}) async {
    final q = db.select(db.decks)..where((d) => d.deletedAt.isNull());
    if (subjectId != null) q.where((d) => d.subjectId.equals(subjectId));
    q.orderBy([(d) => OrderingTerm(expression: d.createdAt)]);
    final decks = await q.get();
    if (decks.isEmpty) return const [];
    final cards = await (db.select(db.cards)..where((c) => c.deletedAt.isNull() & c.deckId.isIn(decks.map((d) => d.id)))).get();
    final now = clock.now();
    return [
      for (final d in decks)
        DeckStats(
          d,
          total: cards.where((c) => c.deckId == d.id).length,
          due: cards.where((c) => c.deckId == d.id && _schedule(c).isDue(now)).length,
          difficult: cards.where((c) => c.deckId == d.id && _schedule(c).isDifficult).length,
        ),
    ];
  }

  Future<int> dueCount() async {
    final now = clock.now();
    final c = countAll();
    final q = db.selectOnly(db.cards).join([innerJoin(db.decks, db.decks.id.equalsExp(db.cards.deckId))])
      ..addColumns([c])
      ..where(db.cards.deletedAt.isNull() & db.decks.deletedAt.isNull() & (db.cards.dueAt.isNull() | db.cards.dueAt.isSmallerOrEqualValue(now)));
    return (await q.getSingle()).read(c) ?? 0;
  }

  Future<Deck?> getDeck(String id) => (db.select(db.decks)..where((d) => d.id.equals(id))).getSingleOrNull();

  Future<String> addDeck(String name, {String? subjectId}) async {
    final count = (await decks()).length;
    if (count >= entitlements.maxDecks) throw LimitReached('The free version holds up to ${entitlements.maxDecks} decks.');
    final id = newId();
    await db.into(db.decks).insert(DecksCompanion.insert(id: id, name: name.trim(), subjectId: Value(subjectId), createdAt: clock.now()));
    return id;
  }

  Future<void> renameDeck(String id, String name) => (db.update(db.decks)..where((d) => d.id.equals(id))).write(DecksCompanion(name: Value(name.trim())));
  Future<void> deleteDeck(String id) => (db.update(db.decks)..where((d) => d.id.equals(id))).write(DecksCompanion(deletedAt: Value(clock.now())));
  Future<void> restoreDeck(String id) => (db.update(db.decks)..where((d) => d.id.equals(id))).write(const DecksCompanion(deletedAt: Value(null)));

  Stream<List<Flashcard>> watchCards(String deckId) =>
      (db.select(db.cards)..where((c) => c.deckId.equals(deckId) & c.deletedAt.isNull())..orderBy([(c) => OrderingTerm(expression: c.createdAt)])).watch();

  Future<String> addCard(String deckId, String front, String back) async {
    final id = newId();
    await db.into(db.cards).insert(CardsCompanion.insert(id: id, deckId: deckId, front: front.trim(), back: back.trim(), createdAt: clock.now()));
    return id;
  }

  Future<void> addCards(String deckId, Iterable<(String, String)> cards) => db.batch((b) {
    final now = clock.now();
    for (final (f, k) in cards) {
      b.insert(db.cards, CardsCompanion.insert(id: newId(), deckId: deckId, front: f.trim(), back: k.trim(), createdAt: now));
    }
  });

  Future<void> updateCard(String id, String front, String back) =>
      (db.update(db.cards)..where((c) => c.id.equals(id))).write(CardsCompanion(front: Value(front.trim()), back: Value(back.trim())));
  Future<void> deleteCard(String id) => (db.update(db.cards)..where((c) => c.id.equals(id))).write(CardsCompanion(deletedAt: Value(clock.now())));
  Future<void> restoreCard(String id) => (db.update(db.cards)..where((c) => c.id.equals(id))).write(const CardsCompanion(deletedAt: Value(null)));

  /// Due cards (never-reviewed first, then most overdue). [all] = cram mode: every card.
  Future<List<Flashcard>> reviewQueue(String deckId, {bool all = false, int limit = 100}) async {
    final now = clock.now();
    final q = db.select(db.cards)..where((c) => c.deckId.equals(deckId) & c.deletedAt.isNull());
    if (!all) q.where((c) => c.dueAt.isNull() | c.dueAt.isSmallerOrEqualValue(now));
    q
      ..orderBy([(c) => OrderingTerm(expression: c.dueAt, nulls: NullsOrder.first)])
      ..limit(limit);
    return q.get();
  }

  /// Applies SM-2, updates the card and logs the review.
  Future<CardSchedule> review(Flashcard card, int quality) async {
    final before = _schedule(card);
    final after = Sm2Scheduler(clock).review(before, quality);
    await db.transaction(() async {
      await (db.update(db.cards)..where((c) => c.id.equals(card.id))).write(CardsCompanion(
        ease: Value(after.ease),
        intervalDays: Value(after.intervalDays),
        reps: Value(after.reps),
        lapses: Value(after.lapses),
        dueAt: Value(after.dueAt),
        lastReviewedAt: Value(after.lastReviewedAt),
      ));
      await db.into(db.reviews).insert(ReviewsCompanion.insert(cardId: card.id, reviewedAt: clock.now(), grade: quality, prevInterval: before.intervalDays, newInterval: after.intervalDays));
    });
    return after;
  }

  Future<double> deckAccuracy(String deckId) async {
    final rows = await (db.select(db.reviews).join([innerJoin(db.cards, db.cards.id.equalsExp(db.reviews.cardId))])..where(db.cards.deckId.equals(deckId))).get();
    return Sm2Scheduler.accuracy(rows.map((r) => r.readTable(db.reviews).grade));
  }

  static CardSchedule _schedule(Flashcard c) =>
      CardSchedule(ease: c.ease, intervalDays: c.intervalDays, reps: c.reps, lapses: c.lapses, dueAt: c.dueAt, lastReviewedAt: c.lastReviewedAt);
}

// ═════════════════════════════ Quizzes ═════════════════════════════

class QuizSummary {
  const QuizSummary(this.quiz, {required this.questionCount, this.bestPercent, required this.attempts});
  final Quiz quiz;
  final int questionCount;
  final double? bestPercent;
  final int attempts;
}

class QuizRepository {
  QuizRepository(this.db, {this.clock = const SystemClock()});
  final AppDatabase db;
  final Clock clock;

  Stream<List<QuizSummary>> watchQuizzes({String? subjectId}) => db
      .tableUpdates(TableUpdateQuery.onAllTables([db.quizzes, db.questions, db.quizAttempts]))
      .asyncMap((_) => quizzes(subjectId: subjectId))
      .startWithFuture(quizzes(subjectId: subjectId));

  Future<List<QuizSummary>> quizzes({String? subjectId}) async {
    final q = db.select(db.quizzes)..where((z) => z.deletedAt.isNull());
    if (subjectId != null) q.where((z) => z.subjectId.equals(subjectId));
    q.orderBy([(z) => OrderingTerm(expression: z.createdAt)]);
    final list = await q.get();
    if (list.isEmpty) return const [];
    final ids = list.map((z) => z.id);
    final qs = await (db.select(db.questions)..where((x) => x.quizId.isIn(ids))).get();
    final atts = await (db.select(db.quizAttempts)..where((x) => x.quizId.isIn(ids))).get();
    return [
      for (final z in list)
        QuizSummary(
          z,
          questionCount: qs.where((x) => x.quizId == z.id).length,
          attempts: atts.where((a) => a.quizId == z.id).length,
          bestPercent: atts.where((a) => a.quizId == z.id && a.total > 0).map((a) => a.score * 100 / a.total).fold<double?>(null, (m, v) => m == null || v > m ? v : m),
        ),
    ];
  }

  Future<Quiz?> getQuiz(String id) => (db.select(db.quizzes)..where((z) => z.id.equals(id))).getSingleOrNull();
  Stream<Quiz?> watchQuiz(String id) => (db.select(db.quizzes)..where((z) => z.id.equals(id))).watchSingleOrNull();

  Future<String> addQuiz(String title, {String? subjectId, int? timeLimitSec}) async {
    final id = newId();
    await db.into(db.quizzes).insert(QuizzesCompanion.insert(id: id, title: title.trim(), subjectId: Value(subjectId), timeLimitSec: Value(timeLimitSec), createdAt: clock.now()));
    return id;
  }

  Future<void> updateQuiz(String id, {String? title, Value<int?> timeLimitSec = const Value.absent()}) =>
      (db.update(db.quizzes)..where((z) => z.id.equals(id))).write(QuizzesCompanion(title: title == null ? const Value.absent() : Value(title.trim()), timeLimitSec: timeLimitSec));
  Future<void> deleteQuiz(String id) => (db.update(db.quizzes)..where((z) => z.id.equals(id))).write(QuizzesCompanion(deletedAt: Value(clock.now())));
  Future<void> restoreQuiz(String id) => (db.update(db.quizzes)..where((z) => z.id.equals(id))).write(const QuizzesCompanion(deletedAt: Value(null)));

  Stream<List<QuizQuestion>> watchQuestions(String quizId) =>
      (db.select(db.questions)..where((x) => x.quizId.equals(quizId))..orderBy([(x) => OrderingTerm(expression: x.sortOrder)])).watch().map((rows) => rows.map(_toDomain).toList());

  Future<List<QuizQuestion>> questions(String quizId) =>
      (db.select(db.questions)..where((x) => x.quizId.equals(quizId))..orderBy([(x) => OrderingTerm(expression: x.sortOrder)])).get().then((rows) => rows.map(_toDomain).toList());

  Future<void> saveQuestion(String quizId, QuizQuestion q) async {
    final err = q.validate();
    if (err != null) throw ArgumentError(err);
    final existing = await (db.select(db.questions)..where((x) => x.id.equals(q.id))).getSingleOrNull();
    final order = existing?.sortOrder ?? (await questions(quizId)).length;
    await db.into(db.questions).insertOnConflictUpdate(QuestionsCompanion.insert(
      id: q.id,
      quizId: quizId,
      type: q.type.name,
      prompt: q.prompt.trim(),
      optionsJson: jsonEncode(q.options.map((o) => o.trim()).toList()),
      correctIndex: q.correctIndex,
      explanation: Value(q.explanation?.trim().isEmpty ?? true ? null : q.explanation!.trim()),
      sortOrder: Value(order),
    ));
  }

  Future<void> deleteQuestion(String id) => (db.delete(db.questions)..where((x) => x.id.equals(id))).go();

  Future<String> saveAttempt(String quizId, DateTime startedAt, QuizScore score, Map<String, int> answers) async {
    final id = newId();
    await db.into(db.quizAttempts).insert(QuizAttemptsCompanion.insert(
      id: id,
      quizId: quizId,
      startedAt: startedAt,
      finishedAt: clock.now(),
      score: score.correct,
      total: score.total,
      answersJson: jsonEncode(answers),
      timedOut: Value(score.timedOut),
    ));
    return id;
  }

  Stream<List<QuizAttempt>> watchAttempts(String quizId) =>
      (db.select(db.quizAttempts)..where((a) => a.quizId.equals(quizId))..orderBy([(a) => OrderingTerm(expression: a.finishedAt, mode: OrderingMode.desc)])).watch();

  static QuizQuestion _toDomain(Question r) => QuizQuestion(
    id: r.id,
    type: QuestionType.values.byName(r.type),
    prompt: r.prompt,
    options: (jsonDecode(r.optionsJson) as List).cast<String>(),
    correctIndex: r.correctIndex,
    explanation: r.explanation,
  );
}

// ═════════════════════════════ Focus & sessions ═════════════════════════════

class FocusRepository {
  FocusRepository(this.db, {this.clock = const SystemClock()});
  final AppDatabase db;
  final Clock clock;

  /// Logs a finished Pomodoro phase; completed focus phases also count as study time.
  Future<void> logPhase(CompletedPhase p, {required String preset, String? subjectId, bool completed = true}) async {
    final actual = p.endedAt.difference(p.startedAt).inSeconds;
    await db.transaction(() async {
      await db.into(db.focusSessions).insert(FocusSessionsCompanion.insert(
        id: newId(),
        preset: preset,
        phase: p.phase.name,
        plannedSec: p.plannedSec,
        actualSec: actual,
        startedAt: p.startedAt,
        endedAt: p.endedAt,
        completed: completed,
        subjectId: Value(subjectId),
      ));
      if (p.phase == PomodoroPhase.focus && actual >= 60) {
        await db.into(db.studySessions).insert(StudySessionsCompanion.insert(
          id: newId(),
          subjectId: Value(subjectId),
          startedAt: p.startedAt,
          endedAt: p.endedAt,
          minutes: (actual / 60).round(),
          source: 'pomodoro',
        ));
      }
    });
  }

  Future<void> logManual({String? subjectId, required DateTime startedAt, required int minutes}) => db.into(db.studySessions).insert(StudySessionsCompanion.insert(
    id: newId(),
    subjectId: Value(subjectId),
    startedAt: startedAt,
    endedAt: startedAt.add(Duration(minutes: minutes)),
    minutes: minutes,
    source: 'manual',
  ));

  Stream<List<FocusSession>> watchFocusHistory({int limit = 100}) =>
      (db.select(db.focusSessions)..orderBy([(f) => OrderingTerm(expression: f.startedAt, mode: OrderingMode.desc)])..limit(limit)).watch();

  Stream<int> watchMinutesOn(DateTime day) {
    final from = dateOnly(day);
    final to = DateTime(from.year, from.month, from.day + 1);
    final sum = db.studySessions.minutes.sum();
    return (db.selectOnly(db.studySessions)
          ..addColumns([sum])
          ..where(db.studySessions.startedAt.isBiggerOrEqualValue(from) & db.studySessions.startedAt.isSmallerThanValue(to)))
        .map((r) => r.read(sum) ?? 0)
        .watchSingle();
  }
}

// ═════════════════════════════ PDFs ═════════════════════════════

class PdfRepository {
  PdfRepository(this.db, {this.clock = const SystemClock(), this.entitlements = const FreeEntitlements()});
  final AppDatabase db;
  final Clock clock;
  final Entitlements entitlements;

  Stream<List<PdfDoc>> watchPdfs({String? subjectId}) {
    final q = db.select(db.pdfDocs)..where((p) => p.deletedAt.isNull());
    if (subjectId != null) q.where((p) => p.subjectId.equals(subjectId));
    q.orderBy([(p) => OrderingTerm(expression: p.importedAt, mode: OrderingMode.desc)]);
    return q.watch();
  }

  Future<PdfDoc?> getPdf(String id) => (db.select(db.pdfDocs)..where((p) => p.id.equals(id))).getSingleOrNull();

  Future<void> checkLimit() async {
    final n = (await (db.select(db.pdfDocs)..where((p) => p.deletedAt.isNull())).get()).length;
    if (n >= entitlements.maxPdfs) throw LimitReached('The free version holds up to ${entitlements.maxPdfs} PDFs. Delete one to import another.');
  }

  Future<String> add({required String id, required String title, required String filePath, required int sizeBytes, String? subjectId}) async {
    await db.into(db.pdfDocs).insert(PdfDocsCompanion.insert(id: id, title: title, filePath: filePath, sizeBytes: Value(sizeBytes), subjectId: Value(subjectId), importedAt: clock.now()));
    return id;
  }

  Future<void> setPages(String id, int pages) => (db.update(db.pdfDocs)..where((p) => p.id.equals(id))).write(PdfDocsCompanion(pages: Value(pages)));
  Future<void> setLastPage(String id, int page) => (db.update(db.pdfDocs)..where((p) => p.id.equals(id))).write(PdfDocsCompanion(lastPage: Value(page)));
  Future<void> rename(String id, String title) => (db.update(db.pdfDocs)..where((p) => p.id.equals(id))).write(PdfDocsCompanion(title: Value(title.trim())));
  Future<void> delete(String id) => (db.update(db.pdfDocs)..where((p) => p.id.equals(id))).write(PdfDocsCompanion(deletedAt: Value(clock.now())));

  /// Hard delete (after the undo window) — returns the relative file path to remove.
  Future<String?> purge(String id) async {
    final p = await getPdf(id);
    await (db.delete(db.pdfDocs)..where((x) => x.id.equals(id))).go();
    return p?.filePath;
  }

  Stream<List<PdfBookmark>> watchBookmarks(String pdfId) =>
      (db.select(db.pdfBookmarks)..where((b) => b.pdfId.equals(pdfId))..orderBy([(b) => OrderingTerm(expression: b.page)])).watch();
  Future<void> addBookmark(String pdfId, int page, {String? snippet, String? note}) =>
      db.into(db.pdfBookmarks).insert(PdfBookmarksCompanion.insert(id: newId(), pdfId: pdfId, page: page, snippet: Value(snippet), note: Value(note), createdAt: clock.now()));
  Future<void> deleteBookmark(String id) => (db.delete(db.pdfBookmarks)..where((b) => b.id.equals(id))).go();

  Future<String?> cachedPageText(String pdfId, int page) async =>
      (await (db.select(db.pdfPageTexts)..where((t) => t.pdfId.equals(pdfId) & t.page.equals(page))).getSingleOrNull())?.content;
  Future<void> cachePageText(String pdfId, int page, String text) =>
      db.into(db.pdfPageTexts).insertOnConflictUpdate(PdfPageTextsCompanion.insert(pdfId: pdfId, page: page, content: text));
  Future<Map<int, String>> allCachedText(String pdfId) async =>
      {for (final t in await (db.select(db.pdfPageTexts)..where((t) => t.pdfId.equals(pdfId))).get()) t.page: t.content};
}

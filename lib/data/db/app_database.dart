import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// Shared columns for user content: soft delete enables undo and safe sync of backups.
mixin SoftDelete on Table {
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

class Subjects extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  IntColumn get color => integer()();

  /// 1..5
  IntColumn get difficulty => integer().withDefault(const Constant(3))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Chapters extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withLength(min: 1, max: 120)();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class Topics extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get chapterId => text().references(Chapters, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withLength(min: 1, max: 160)();

  /// 1..3
  IntColumn get importance => integer().withDefault(const Constant(2))();
  IntColumn get estMinutes => integer().withDefault(const Constant(60))();

  /// todo | learning | done
  TextColumn get status => text().withDefault(const Constant('todo'))();
  DateTimeColumn get doneAt => dateTime().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class Tasks extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  TextColumn get topicId => text().nullable().references(Topics, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text().withLength(min: 1, max: 160)();

  /// 1 (low) .. 3 (high)
  IntColumn get priority => integer().withDefault(const Constant(2))();
  DateTimeColumn get dueDate => dateTime().nullable()();
  IntColumn get estMinutes => integer().withDefault(const Constant(30))();

  /// pending | done | skipped
  TextColumn get status => text().withDefault(const Constant('pending'))();
  DateTimeColumn get scheduledDate => dateTime().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PlanBlockRow')
class PlanBlocks extends Table {
  TextColumn get id => text()();

  /// Local date at midnight.
  DateTimeColumn get date => dateTime()();
  IntColumn get startMin => integer()();
  IntColumn get endMin => integer()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get topicId => text().nullable()();
  TextColumn get taskId => text().nullable()();

  /// study | revision | breakTime
  TextColumn get kind => text()();
  TextColumn get reason => text().withDefault(const Constant(''))();
  BoolColumn get locked => boolean().withDefault(const Constant(false))();
  BoolColumn get done => boolean().withDefault(const Constant(false))();
  IntColumn get planVersion => integer().withDefault(const Constant(1))();

  @override
  Set<Column> get primaryKey => {id};
}

class StudySessions extends Table {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime()();
  IntColumn get minutes => integer()();

  /// pomodoro | manual
  TextColumn get source => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class Notes extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text().withDefault(const Constant(''))();

  /// Quill delta JSON; [plainText] is kept alongside so a corrupt delta never loses the words.
  TextColumn get deltaJson => text().withDefault(const Constant('[{"insert":"\\n"}]'))();
  TextColumn get plainText => text().withDefault(const Constant(''))();

  /// Comma-separated, lower-case.
  TextColumn get tags => text().withDefault(const Constant(''))();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Decks extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('Flashcard')
class Cards extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get deckId => text().references(Decks, #id, onDelete: KeyAction.cascade)();
  TextColumn get front => text()();
  TextColumn get back => text()();
  RealColumn get ease => real().withDefault(const Constant(2.5))();
  IntColumn get intervalDays => integer().withDefault(const Constant(0))();
  IntColumn get reps => integer().withDefault(const Constant(0))();
  IntColumn get lapses => integer().withDefault(const Constant(0))();
  DateTimeColumn get dueAt => dateTime().nullable()();
  DateTimeColumn get lastReviewedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Reviews extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get cardId => text().references(Cards, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get reviewedAt => dateTime()();
  IntColumn get grade => integer()();
  IntColumn get prevInterval => integer()();
  IntColumn get newInterval => integer()();
}

@DataClassName('Quiz')
class Quizzes extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text().withLength(min: 1, max: 120)();
  IntColumn get timeLimitSec => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Questions extends Table {
  TextColumn get id => text()();
  TextColumn get quizId => text().references(Quizzes, #id, onDelete: KeyAction.cascade)();

  /// mcq | trueFalse
  TextColumn get type => text()();
  TextColumn get prompt => text()();
  TextColumn get optionsJson => text()();
  IntColumn get correctIndex => integer()();
  TextColumn get explanation => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class QuizAttempts extends Table {
  TextColumn get id => text()();
  TextColumn get quizId => text().references(Quizzes, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get finishedAt => dateTime()();
  IntColumn get score => integer()();
  IntColumn get total => integer()();

  /// {questionId: chosenIndex}
  TextColumn get answersJson => text()();
  BoolColumn get timedOut => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Exams extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().references(Subjects, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withLength(min: 1, max: 120)();
  DateTimeColumn get at => dateTime()();
  TextColumn get notes => text().nullable()();
  BoolColumn get isDone => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class ExamTopics extends Table {
  TextColumn get examId => text().references(Exams, #id, onDelete: KeyAction.cascade)();
  TextColumn get topicId => text().references(Topics, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {examId, topicId};
}

@DataClassName('ChecklistItem')
class ExamChecklist extends Table {
  TextColumn get id => text()();
  TextColumn get examId => text().references(Exams, #id, onDelete: KeyAction.cascade)();
  TextColumn get label => text()();
  BoolColumn get checked => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class FocusSessions extends Table {
  TextColumn get id => text()();
  TextColumn get preset => text()();

  /// focus | shortBreak | longBreak
  TextColumn get phase => text()();
  IntColumn get plannedSec => integer()();
  IntColumn get actualSec => integer()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime()();
  BoolColumn get completed => boolean()();
  TextColumn get subjectId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PdfDocs extends Table with SoftDelete {
  TextColumn get id => text()();
  TextColumn get subjectId => text().nullable().references(Subjects, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text()();

  /// Relative to the app documents directory.
  TextColumn get filePath => text()();
  IntColumn get pages => integer().withDefault(const Constant(0))();
  IntColumn get lastPage => integer().withDefault(const Constant(1))();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();
  DateTimeColumn get importedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class PdfBookmarks extends Table {
  TextColumn get id => text()();
  TextColumn get pdfId => text().references(PdfDocs, #id, onDelete: KeyAction.cascade)();
  IntColumn get page => integer()();
  TextColumn get snippet => text().nullable()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Lazily extracted page text, cached so search and summaries don't re-parse the PDF.
class PdfPageTexts extends Table {
  TextColumn get pdfId => text().references(PdfDocs, #id, onDelete: KeyAction.cascade)();
  IntColumn get page => integer()();
  TextColumn get content => text()();

  @override
  Set<Column> get primaryKey => {pdfId, page};
}

@DriftDatabase(
  tables: [
    Subjects, Chapters, Topics, Tasks, PlanBlocks, StudySessions, Notes, Decks, Cards, Reviews, Quizzes, Questions,
    QuizAttempts, Exams, ExamTopics, ExamChecklist, FocusSessions, PdfDocs, PdfBookmarks, PdfPageTexts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  static QueryExecutor _open() => driftDatabase(name: 'studyos');

  @override
  int get schemaVersion => 1;

  static const _indexes = [
    'CREATE INDEX IF NOT EXISTS idx_chapters_subject ON chapters (subject_id)',
    'CREATE INDEX IF NOT EXISTS idx_topics_chapter ON topics (chapter_id)',
    'CREATE INDEX IF NOT EXISTS idx_tasks_sched ON tasks (scheduled_date, status)',
    'CREATE INDEX IF NOT EXISTS idx_tasks_subject ON tasks (subject_id)',
    'CREATE INDEX IF NOT EXISTS idx_blocks_date ON plan_blocks (date)',
    'CREATE INDEX IF NOT EXISTS idx_sessions_started ON study_sessions (started_at)',
    'CREATE INDEX IF NOT EXISTS idx_notes_subject ON notes (subject_id)',
    'CREATE INDEX IF NOT EXISTS idx_cards_deck ON cards (deck_id)',
    'CREATE INDEX IF NOT EXISTS idx_cards_due ON cards (due_at)',
    'CREATE INDEX IF NOT EXISTS idx_reviews_card ON reviews (card_id)',
    'CREATE INDEX IF NOT EXISTS idx_questions_quiz ON questions (quiz_id)',
    'CREATE INDEX IF NOT EXISTS idx_attempts_quiz ON quiz_attempts (quiz_id)',
    'CREATE INDEX IF NOT EXISTS idx_exams_at ON exams ("at")',
    'CREATE INDEX IF NOT EXISTS idx_bookmarks_pdf ON pdf_bookmarks (pdf_id)',
  ];

  /// Full-text search over notes. The FTS table stores its own copy, kept in sync by triggers.
  static const _fts = [
    'CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(note_id UNINDEXED, title, plain_text, tokenize = "unicode61 remove_diacritics 2")',
    '''CREATE TRIGGER IF NOT EXISTS notes_ai AFTER INSERT ON notes BEGIN
         INSERT INTO notes_fts (note_id, title, plain_text) VALUES (new.id, new.title, new.plain_text);
       END''',
    '''CREATE TRIGGER IF NOT EXISTS notes_au AFTER UPDATE OF title, plain_text ON notes BEGIN
         UPDATE notes_fts SET title = new.title, plain_text = new.plain_text WHERE note_id = new.id;
       END''',
    '''CREATE TRIGGER IF NOT EXISTS notes_ad AFTER DELETE ON notes BEGIN
         DELETE FROM notes_fts WHERE note_id = old.id;
       END''',
  ];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final s in [..._indexes, ..._fts]) {
        await customStatement(s);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Note ids matching [query] (prefix search per word), best match first.
  Future<List<String>> searchNoteIds(String query) async {
    final terms = RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(query).map((m) => '"${m.group(0)}"*').toList();
    if (terms.isEmpty) return const [];
    final rows = await customSelect(
      'SELECT note_id FROM notes_fts WHERE notes_fts MATCH ? ORDER BY bm25(notes_fts, 0, 5.0, 1.0) LIMIT 200',
      variables: [Variable.withString(terms.join(' '))],
    ).get();
    return rows.map((r) => r.read<String>('note_id')).toList();
  }
}

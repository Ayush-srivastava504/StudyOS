import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/ids.dart';
import '../../core/premium/entitlements.dart';
import '../../core/theme/app_theme.dart';
import '../db/app_database.dart';

enum TopicStatus { todo, learning, done }

class SubjectStats {
  const SubjectStats(this.subject, {required this.topicsTotal, required this.topicsDone, required this.minutesLeft});
  final Subject subject;
  final int topicsTotal;
  final int topicsDone;
  final int minutesLeft;
  double get completion => topicsTotal == 0 ? 0 : topicsDone / topicsTotal;
}

class ChapterWithTopics {
  const ChapterWithTopics(this.chapter, this.topics);
  final Chapter chapter;
  final List<Topic> topics;
  double get completion => topics.isEmpty ? 0 : topics.where((t) => t.status == 'done').length / topics.length;
}

class ExamWithProgress {
  const ExamWithProgress(this.exam, this.subject, {required this.topicsTotal, required this.topicsDone, required this.checklistTotal, required this.checklistDone});
  final Exam exam;
  final Subject? subject;
  final int topicsTotal;
  final int topicsDone;
  final int checklistTotal;
  final int checklistDone;
  double get syllabus => topicsTotal == 0 ? 0 : topicsDone / topicsTotal;
}

class StudyRepository {
  StudyRepository(this.db, {this.entitlements = const FreeEntitlements(), this.clock = const SystemClock()});
  final AppDatabase db;
  final Entitlements entitlements;
  final Clock clock;

  // ───────────────────────── Subjects ─────────────────────────

  Stream<List<Subject>> watchSubjects({bool includeArchived = false}) {
    final q = db.select(db.subjects)..where((s) => s.deletedAt.isNull());
    if (!includeArchived) q.where((s) => s.archived.equals(false));
    q.orderBy([(s) => OrderingTerm(expression: s.createdAt)]);
    return q.watch();
  }

  Stream<Subject?> watchSubject(String id) => (db.select(db.subjects)..where((s) => s.id.equals(id))).watchSingleOrNull();

  /// Subjects with topic completion; re-emits whenever subjects, chapters or topics change.
  Stream<List<SubjectStats>> watchSubjectStats() {
    final query = db.customSelect(
      '''SELECT s.id AS sid,
                COUNT(t.id) AS total,
                COALESCE(SUM(CASE WHEN t.status = 'done' THEN 1 ELSE 0 END), 0) AS done,
                COALESCE(SUM(CASE WHEN t.status != 'done' THEN t.est_minutes ELSE 0 END), 0) AS left_min
         FROM subjects s
         LEFT JOIN chapters c ON c.subject_id = s.id AND c.deleted_at IS NULL
         LEFT JOIN topics t ON t.chapter_id = c.id AND t.deleted_at IS NULL
         WHERE s.deleted_at IS NULL AND s.archived = 0
         GROUP BY s.id''',
      readsFrom: {db.subjects, db.chapters, db.topics},
    );
    return query.watch().asyncMap((rows) async {
      final subjects = await (db.select(db.subjects)
            ..where((s) => s.deletedAt.isNull() & s.archived.equals(false))
            ..orderBy([(s) => OrderingTerm(expression: s.createdAt)]))
          .get();
      final byId = {for (final r in rows) r.read<String>('sid'): r};
      return [
        for (final s in subjects)
          SubjectStats(
            s,
            topicsTotal: byId[s.id]?.read<int>('total') ?? 0,
            topicsDone: byId[s.id]?.read<int>('done') ?? 0,
            minutesLeft: byId[s.id]?.read<int>('left_min') ?? 0,
          ),
      ];
    });
  }

  Future<String> addSubject({required String name, int? color, int difficulty = 3}) async {
    final count = await (db.selectOnly(db.subjects)
          ..addColumns([db.subjects.id.count()])
          ..where(db.subjects.deletedAt.isNull()))
        .map((r) => r.read(db.subjects.id.count()) ?? 0)
        .getSingle();
    if (count >= entitlements.maxSubjects) {
      throw LimitReached('The free version holds up to ${entitlements.maxSubjects} subjects. Archive or delete one to add another.');
    }
    final id = newId();
    await db.into(db.subjects).insert(SubjectsCompanion.insert(
      id: id,
      name: name.trim(),
      color: color ?? AppColors.subjects[count % AppColors.subjects.length].toARGB32(),
      difficulty: Value(difficulty.clamp(1, 5)),
      createdAt: clock.now(),
    ));
    return id;
  }

  Future<void> updateSubject(String id, {String? name, int? color, int? difficulty, bool? archived}) =>
      (db.update(db.subjects)..where((s) => s.id.equals(id))).write(SubjectsCompanion(
        name: name == null ? const Value.absent() : Value(name.trim()),
        color: Value.absentIfNull(color),
        difficulty: difficulty == null ? const Value.absent() : Value(difficulty.clamp(1, 5)),
        archived: Value.absentIfNull(archived),
      ));

  Future<void> deleteSubject(String id) => _softDelete(db.subjects, id);
  Future<void> restoreSubject(String id) => _restore(db.subjects, id);

  // ───────────────────────── Chapters & topics ─────────────────────────

  /// Re-emits when chapters or topics change (topic edits don't touch the chapters table).
  Stream<List<ChapterWithTopics>> watchSyllabus(String subjectId) => db
      .tableUpdates(TableUpdateQuery.onAllTables([db.chapters, db.topics]))
      .asyncMap((_) => syllabus(subjectId))
      .startWithFuture(syllabus(subjectId));

  Future<List<ChapterWithTopics>> syllabus(String subjectId) async {
    final cs = await (db.select(db.chapters)
          ..where((c) => c.subjectId.equals(subjectId) & c.deletedAt.isNull())
          ..orderBy([(c) => OrderingTerm(expression: c.sortOrder), (c) => OrderingTerm(expression: c.title)]))
        .get();
    if (cs.isEmpty) return const <ChapterWithTopics>[];
    final topics = await (db.select(db.topics)
          ..where((t) => t.chapterId.isIn(cs.map((c) => c.id)) & t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm(expression: t.sortOrder), (t) => OrderingTerm(expression: t.title)]))
        .get();
    return [for (final c in cs) ChapterWithTopics(c, topics.where((t) => t.chapterId == c.id).toList())];
  }

  Future<String> addChapter(String subjectId, String title) async {
    final n = await _count(db.chapters, db.chapters.subjectId.equals(subjectId));
    final id = newId();
    await db.into(db.chapters).insert(ChaptersCompanion.insert(id: id, subjectId: subjectId, title: title.trim(), sortOrder: Value(n)));
    return id;
  }

  Future<void> renameChapter(String id, String title) =>
      (db.update(db.chapters)..where((c) => c.id.equals(id))).write(ChaptersCompanion(title: Value(title.trim())));
  Future<void> deleteChapter(String id) => _softDelete(db.chapters, id);
  Future<void> restoreChapter(String id) => _restore(db.chapters, id);

  Future<String> addTopic(String chapterId, String title, {int importance = 2, int estMinutes = 60}) async {
    final n = await _count(db.topics, db.topics.chapterId.equals(chapterId));
    final id = newId();
    await db.into(db.topics).insert(TopicsCompanion.insert(
      id: id,
      chapterId: chapterId,
      title: title.trim(),
      importance: Value(importance.clamp(1, 3)),
      estMinutes: Value(estMinutes.clamp(5, 1200)),
      sortOrder: Value(n),
    ));
    return id;
  }

  Future<void> updateTopic(String id, {String? title, int? importance, int? estMinutes}) =>
      (db.update(db.topics)..where((t) => t.id.equals(id))).write(TopicsCompanion(
        title: title == null ? const Value.absent() : Value(title.trim()),
        importance: importance == null ? const Value.absent() : Value(importance.clamp(1, 3)),
        estMinutes: estMinutes == null ? const Value.absent() : Value(estMinutes.clamp(5, 1200)),
      ));

  Future<void> setTopicStatus(String id, TopicStatus status) =>
      (db.update(db.topics)..where((t) => t.id.equals(id))).write(TopicsCompanion(
        status: Value(status.name),
        doneAt: Value(status == TopicStatus.done ? clock.now() : null),
      ));

  Future<void> deleteTopic(String id) => _softDelete(db.topics, id);
  Future<void> restoreTopic(String id) => _restore(db.topics, id);

  /// All live topics with their subject id (for exam syllabus pickers and the planner).
  Future<List<(Topic, String)>> topicsWithSubject({String? subjectId}) async {
    final q = db.select(db.topics).join([innerJoin(db.chapters, db.chapters.id.equalsExp(db.topics.chapterId))])
      ..where(db.topics.deletedAt.isNull() & db.chapters.deletedAt.isNull());
    if (subjectId != null) q.where(db.chapters.subjectId.equals(subjectId));
    q.orderBy([OrderingTerm(expression: db.chapters.sortOrder), OrderingTerm(expression: db.topics.sortOrder)]);
    final rows = await q.get();
    return [for (final r in rows) (r.readTable(db.topics), r.readTable(db.chapters).subjectId)];
  }

  // ───────────────────────── Tasks ─────────────────────────

  /// Pending tasks plus tasks completed/skipped in the window [from, to).
  Stream<List<Task>> watchTasks({DateTime? from, DateTime? to, bool pendingOnly = false}) {
    final q = db.select(db.tasks)..where((t) => t.deletedAt.isNull());
    if (pendingOnly) q.where((t) => t.status.equals('pending'));
    if (from != null && to != null) {
      q.where((t) =>
          (t.dueDate.isBiggerOrEqualValue(from) & t.dueDate.isSmallerThanValue(to)) |
          (t.scheduledDate.isBiggerOrEqualValue(from) & t.scheduledDate.isSmallerThanValue(to)) |
          (t.completedAt.isBiggerOrEqualValue(from) & t.completedAt.isSmallerThanValue(to)));
    }
    q.orderBy([
      (t) => OrderingTerm(expression: t.status),
      (t) => OrderingTerm(expression: t.dueDate, nulls: NullsOrder.last),
      (t) => OrderingTerm(expression: t.priority, mode: OrderingMode.desc),
    ]);
    return q.watch();
  }

  Future<String> addTask({required String title, String? subjectId, String? topicId, int priority = 2, DateTime? dueDate, int estMinutes = 30, DateTime? scheduledDate}) async {
    final id = newId();
    await db.into(db.tasks).insert(TasksCompanion.insert(
      id: id,
      title: title.trim(),
      subjectId: Value(subjectId),
      topicId: Value(topicId),
      priority: Value(priority.clamp(1, 3)),
      dueDate: Value(dueDate),
      estMinutes: Value(estMinutes.clamp(5, 1200)),
      scheduledDate: Value(scheduledDate == null ? null : dateOnly(scheduledDate)),
      createdAt: clock.now(),
    ));
    return id;
  }

  Future<void> updateTask(String id, {String? title, Value<String?> subjectId = const Value.absent(), int? priority, Value<DateTime?> dueDate = const Value.absent(), int? estMinutes}) =>
      (db.update(db.tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(
        title: title == null ? const Value.absent() : Value(title.trim()),
        subjectId: subjectId,
        priority: Value.absentIfNull(priority),
        dueDate: dueDate,
        estMinutes: Value.absentIfNull(estMinutes),
      ));

  Future<void> completeTask(String id, {bool done = true}) => (db.update(db.tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(
        status: Value(done ? 'done' : 'pending'),
        completedAt: Value(done ? clock.now() : null),
      ));

  Future<void> skipTask(String id) => (db.update(db.tasks)..where((t) => t.id.equals(id))).write(const TasksCompanion(status: Value('skipped')));

  Future<void> rescheduleTask(String id, DateTime day) =>
      (db.update(db.tasks)..where((t) => t.id.equals(id))).write(TasksCompanion(scheduledDate: Value(dateOnly(day)), status: const Value('pending')));

  Future<void> deleteTask(String id) => _softDelete(db.tasks, id);
  Future<void> restoreTask(String id) => _restore(db.tasks, id);

  // ───────────────────────── Exams ─────────────────────────

  Stream<List<ExamWithProgress>> watchExams({bool upcomingOnly = false}) {
    final q = db.select(db.exams)..where((e) => e.deletedAt.isNull());
    if (upcomingOnly) q.where((e) => e.isDone.equals(false) & e.at.isBiggerOrEqualValue(dateOnly(clock.now())));
    q.orderBy([(e) => OrderingTerm(expression: e.at)]);
    return db
        .tableUpdates(TableUpdateQuery.onAllTables([db.exams, db.examTopics, db.examChecklist, db.topics, db.subjects]))
        .asyncMap((_) => _examsWithProgress(q))
        .startWithFuture(_examsWithProgress(q));
  }

  Future<List<ExamWithProgress>> _examsWithProgress(SimpleSelectStatement<$ExamsTable, Exam> q) async {
    final exams = await q.get();
    if (exams.isEmpty) return const [];
    final ids = exams.map((e) => e.id).toList();
    final subjects = {for (final s in await db.select(db.subjects).get()) s.id: s};
    final topicRows = await (db.select(db.examTopics).join([innerJoin(db.topics, db.topics.id.equalsExp(db.examTopics.topicId))])
          ..where(db.examTopics.examId.isIn(ids) & db.topics.deletedAt.isNull()))
        .get();
    final checks = await (db.select(db.examChecklist)..where((c) => c.examId.isIn(ids))).get();
    return [
      for (final e in exams)
        ExamWithProgress(
          e,
          subjects[e.subjectId],
          topicsTotal: topicRows.where((r) => r.readTable(db.examTopics).examId == e.id).length,
          topicsDone: topicRows.where((r) => r.readTable(db.examTopics).examId == e.id && r.readTable(db.topics).status == 'done').length,
          checklistTotal: checks.where((c) => c.examId == e.id).length,
          checklistDone: checks.where((c) => c.examId == e.id && c.checked).length,
        ),
    ];
  }

  Future<Exam?> getExam(String id) => (db.select(db.exams)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<String> saveExam({String? id, required String subjectId, required String title, required DateTime at, String? notes, Set<String> topicIds = const {}}) async {
    final examId = id ?? newId();
    await db.transaction(() async {
      await db.into(db.exams).insertOnConflictUpdate(ExamsCompanion.insert(id: examId, subjectId: subjectId, title: title.trim(), at: at, notes: Value(notes)));
      await (db.delete(db.examTopics)..where((t) => t.examId.equals(examId))).go();
      for (final t in topicIds) {
        await db.into(db.examTopics).insert(ExamTopicsCompanion.insert(examId: examId, topicId: t));
      }
    });
    return examId;
  }

  Future<Set<String>> examTopicIds(String examId) async =>
      (await (db.select(db.examTopics)..where((t) => t.examId.equals(examId))).get()).map((t) => t.topicId).toSet();

  Future<void> markExamDone(String id, bool done) => (db.update(db.exams)..where((e) => e.id.equals(id))).write(ExamsCompanion(isDone: Value(done)));
  Future<void> deleteExam(String id) => _softDelete(db.exams, id);
  Future<void> restoreExam(String id) => _restore(db.exams, id);

  Stream<List<ChecklistItem>> watchChecklist(String examId) => (db.select(db.examChecklist)..where((c) => c.examId.equals(examId))).watch();
  Future<void> addChecklistItem(String examId, String label) => db.into(db.examChecklist).insert(ExamChecklistCompanion.insert(id: newId(), examId: examId, label: label.trim()));
  Future<void> toggleChecklistItem(String id, bool checked) => (db.update(db.examChecklist)..where((c) => c.id.equals(id))).write(ExamChecklistCompanion(checked: Value(checked)));
  Future<void> deleteChecklistItem(String id) => (db.delete(db.examChecklist)..where((c) => c.id.equals(id))).go();

  // ───────────────────────── Housekeeping ─────────────────────────

  /// Permanently removes rows soft-deleted more than [after] ago (undo window has long passed).
  Future<void> purgeDeleted({Duration after = const Duration(days: 7)}) async {
    final cutoff = clock.now().subtract(after);
    for (final t in <TableInfo<Table, dynamic>>[db.subjects, db.chapters, db.topics, db.tasks, db.exams, db.notes, db.decks, db.cards, db.quizzes]) {
      await db.customStatement('DELETE FROM ${t.actualTableName} WHERE deleted_at IS NOT NULL AND deleted_at < ?', [cutoff.millisecondsSinceEpoch ~/ 1000]);
    }
  }

  Future<int> _count(TableInfo<Table, dynamic> table, Expression<bool> where) async {
    final c = countAll();
    final q = db.selectOnly(table)
      ..addColumns([c])
      ..where(where);
    return (await q.getSingle()).read(c) ?? 0;
  }

  Future<void> _softDelete(TableInfo<Table, dynamic> table, String id) =>
      db.customUpdate('UPDATE ${table.actualTableName} SET deleted_at = ? WHERE id = ?', variables: [Variable.withDateTime(clock.now()), Variable.withString(id)], updates: {table});

  Future<void> _restore(TableInfo<Table, dynamic> table, String id) =>
      db.customUpdate('UPDATE ${table.actualTableName} SET deleted_at = NULL WHERE id = ?', variables: [Variable.withString(id)], updates: {table});
}

extension StartWith<T> on Stream<T> {
  /// Emits [first]'s result, then this stream's events.
  Stream<T> startWithFuture(Future<T> first) async* {
    yield await first;
    yield* this;
  }
}

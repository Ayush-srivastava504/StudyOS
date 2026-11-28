import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/ids.dart';
import '../../domain/engines/timetable_generator.dart';
import '../db/app_database.dart';

/// Pseudo-subject for tasks without a subject; stored as a null subject id.
const generalSubjectId = '_general';

class PlanBlockView {
  const PlanBlockView(this.block, this.subject, this.title);
  final PlanBlockRow block;
  final Subject? subject;

  /// Topic or task title (null for breaks and revision blocks).
  final String? title;
}

class PlannerRepository {
  PlannerRepository(this.db, {this.clock = const SystemClock()});
  final AppDatabase db;
  final Clock clock;

  Stream<List<PlanBlockView>> watchBlocks(DateTime from, DateTime to) {
    final q = db.select(db.planBlocks)
      ..where((b) => b.date.isBiggerOrEqualValue(dateOnly(from)) & b.date.isSmallerThanValue(dateOnly(to)))
      ..orderBy([(b) => OrderingTerm(expression: b.date), (b) => OrderingTerm(expression: b.startMin)]);
    return q.watch().asyncMap(_withDetails);
  }

  Future<List<PlanBlockView>> _withDetails(List<PlanBlockRow> blocks) async {
    if (blocks.isEmpty) return const [];
    final subjects = {for (final s in await db.select(db.subjects).get()) s.id: s};
    final topicIds = blocks.map((b) => b.topicId).whereType<String>().toSet();
    final taskIds = blocks.map((b) => b.taskId).whereType<String>().toSet();
    final topics = topicIds.isEmpty ? <String, String>{} : {for (final t in await (db.select(db.topics)..where((t) => t.id.isIn(topicIds))).get()) t.id: t.title};
    final tasks = taskIds.isEmpty ? <String, String>{} : {for (final t in await (db.select(db.tasks)..where((t) => t.id.isIn(taskIds))).get()) t.id: t.title};
    return [
      for (final b in blocks) PlanBlockView(b, subjects[b.subjectId], b.topicId != null ? topics[b.topicId] : b.taskId != null ? tasks[b.taskId] : null),
    ];
  }

  Future<void> setDone(String blockId, bool done) => (db.update(db.planBlocks)..where((b) => b.id.equals(blockId))).write(PlanBlocksCompanion(done: Value(done)));
  Future<void> setLocked(String blockId, bool locked) => (db.update(db.planBlocks)..where((b) => b.id.equals(blockId))).write(PlanBlocksCompanion(locked: Value(locked)));

  /// Moves a block (and pins it, so re-planning keeps the user's choice).
  Future<void> moveBlock(String blockId, {required DateTime date, required int startMin}) async {
    final b = await (db.select(db.planBlocks)..where((b) => b.id.equals(blockId))).getSingle();
    final len = b.endMin - b.startMin;
    await (db.update(db.planBlocks)..where((x) => x.id.equals(blockId))).write(PlanBlocksCompanion(
      date: Value(dateOnly(date)),
      startMin: Value(startMin),
      endMin: Value(startMin + len),
      locked: const Value(true),
    ));
  }

  /// Regenerates the plan from today onward. Past blocks are history and never change;
  /// locked and already-done blocks from today on are kept and planned around.
  Future<PlanResult> replan(PlanSettings settings) => db.transaction(() async {
    final today = dateOnly(clock.now());
    final gen = TimetableGenerator(clock);

    final subjects = await (db.select(db.subjects)..where((s) => s.deletedAt.isNull() & s.archived.equals(false))).get();
    final planSubjects = [
      for (final s in subjects) PlanSubject(id: s.id, name: s.name, difficulty: s.difficulty),
      const PlanSubject(id: generalSubjectId, name: 'Tasks'),
    ];
    final liveSubjectIds = subjects.map((s) => s.id).toSet();

    // Minutes already studied per topic/task in done blocks before today.
    final doneBefore = <String, int>{};
    for (final b in await (db.select(db.planBlocks)..where((b) => b.done.equals(true) & b.date.isSmallerThanValue(today))).get()) {
      final key = b.topicId != null ? 't:${b.topicId}' : b.taskId != null ? 'k:${b.taskId}' : null;
      if (key != null) doneBefore[key] = (doneBefore[key] ?? 0) + (b.endMin - b.startMin);
    }
    int left(String key, int est) {
      final l = est - (doneBefore[key] ?? 0);
      // Still not marked done: keep a short block so the item isn't silently dropped.
      return l > 0 ? l : 15;
    }

    final items = <PlanItem>[];
    final topicRows = await (db.select(db.topics).join([
      innerJoin(db.chapters, db.chapters.id.equalsExp(db.topics.chapterId)),
    ])
          ..where(db.topics.deletedAt.isNull() & db.chapters.deletedAt.isNull() & db.topics.status.isNotValue('done')))
        .get();
    for (final r in topicRows) {
      final t = r.readTable(db.topics);
      final sid = r.readTable(db.chapters).subjectId;
      if (!liveSubjectIds.contains(sid)) continue;
      items.add(PlanItem(id: 't:${t.id}', subjectId: sid, title: t.title, estMinutes: left('t:${t.id}', t.estMinutes), importance: t.importance));
    }
    for (final t in await (db.select(db.tasks)..where((t) => t.deletedAt.isNull() & t.status.equals('pending'))).get()) {
      final sid = t.subjectId != null && liveSubjectIds.contains(t.subjectId) ? t.subjectId! : generalSubjectId;
      items.add(PlanItem(id: 'k:${t.id}', subjectId: sid, title: t.title, estMinutes: left('k:${t.id}', t.estMinutes), importance: t.priority, dueDate: t.dueDate, isTask: true));
    }

    final exams = [
      for (final e in await (db.select(db.exams)..where((e) => e.deletedAt.isNull() & e.isDone.equals(false) & e.at.isBiggerOrEqualValue(today))).get())
        PlanExam(subjectId: e.subjectId, date: e.at, title: e.title),
    ];

    final kept = await (db.select(db.planBlocks)..where((b) => b.date.isBiggerOrEqualValue(today) & (b.locked.equals(true) | b.done.equals(true)))).get();
    final locked = [for (final b in kept) _toEngine(b)];

    final result = gen.generate(subjects: planSubjects, items: items, exams: exams, locked: locked, settings: settings);

    final version = (await db.customSelect('SELECT COALESCE(MAX(plan_version), 0) AS v FROM plan_blocks').getSingle()).read<int>('v') + 1;
    await (db.delete(db.planBlocks)..where((b) => b.date.isBiggerOrEqualValue(today) & b.locked.equals(false) & b.done.equals(false))).go();
    await db.batch((batch) {
      for (final b in result.blocks.where((b) => !b.locked)) {
        final itemId = b.itemId;
        batch.insert(db.planBlocks, PlanBlocksCompanion.insert(
          id: newId(),
          date: b.date,
          startMin: b.startMin,
          endMin: b.endMin,
          subjectId: Value(b.subjectId == generalSubjectId ? null : b.subjectId),
          topicId: Value(itemId != null && itemId.startsWith('t:') ? itemId.substring(2) : null),
          taskId: Value(itemId != null && itemId.startsWith('k:') ? itemId.substring(2) : null),
          kind: b.kind.name,
          reason: Value(b.reason),
          planVersion: Value(version),
        ));
      }
    });
    return result;
  });

  PlanBlock _toEngine(PlanBlockRow b) => PlanBlock(
    date: b.date,
    startMin: b.startMin,
    endMin: b.endMin,
    kind: BlockKind.values.byName(b.kind),
    subjectId: b.subjectId ?? generalSubjectId,
    itemId: b.topicId != null ? 't:${b.topicId}' : b.taskId != null ? 'k:${b.taskId}' : null,
    reason: b.reason,
    locked: true,
  );
}

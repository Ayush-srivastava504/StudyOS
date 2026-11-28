import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_database.dart';

class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// ZIP backup: manifest.json + data.json (every table) + prefs.json + pdfs/.
/// Restore validates everything before replacing anything.
class BackupService {
  BackupService(this.db, this.root, this.prefs);
  final AppDatabase db;
  final String root;
  final SharedPreferences prefs;

  static const format = 'studyos-backup';
  static const formatVersion = 1;

  /// Table order matters for restore (parents before children).
  List<TableInfo<Table, dynamic>> get _tables => [
    db.subjects, db.chapters, db.topics, db.tasks, db.planBlocks, db.studySessions, db.notes, db.decks, db.cards, db.reviews,
    db.quizzes, db.questions, db.quizAttempts, db.exams, db.examTopics, db.examChecklist, db.focusSessions, db.pdfDocs,
    db.pdfBookmarks, db.pdfPageTexts,
  ];

  static const _prefKeys = ['name', 'level', 'themeMode', 'dailyMinutes', 'sessionMin', 'breakMin', 'dayStartMin', 'dailyGoalMin', 'goals'];

  Future<File> createBackup(String outDir, {DateTime? now}) async {
    final data = <String, List<Map<String, Object?>>>{};
    for (final t in _tables) {
      final rows = await db.customSelect('SELECT * FROM ${t.actualTableName}').get();
      data[t.actualTableName] = rows.map((r) => r.data).toList();
    }
    final archive = Archive();
    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addText('manifest.json', jsonEncode({'format': format, 'version': formatVersion, 'schema': db.schemaVersion, 'createdAt': (now ?? DateTime.now()).toIso8601String()}));
    addText('data.json', jsonEncode(data));
    addText('prefs.json', jsonEncode({for (final k in _prefKeys) if (prefs.get(k) != null) k: prefs.get(k)}));
    for (final row in data['pdf_docs']!) {
      final rel = row['file_path'] as String;
      final f = File(p.join(root, rel));
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        archive.addFile(ArchiveFile('files/${rel.replaceAll('\\', '/')}', bytes.length, bytes));
      }
    }
    final stamp = (now ?? DateTime.now()).toIso8601String().substring(0, 16).replaceAll(':', '-');
    final out = File(p.join(outDir, 'StudyOS-backup-$stamp.zip'));
    await out.writeAsBytes(ZipEncoder().encode(archive));
    return out;
  }

  Future<void> restore(File zip) async {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
    } catch (_) {
      throw BackupException('This file isn\'t a StudyOS backup (could not open the ZIP).');
    }
    String? text(String name) {
      final f = archive.findFile(name);
      return f == null ? null : utf8.decode(f.content as List<int>);
    }

    final Map<String, dynamic> manifest;
    final Map<String, dynamic> data;
    try {
      manifest = jsonDecode(text('manifest.json') ?? '') as Map<String, dynamic>;
      data = jsonDecode(text('data.json') ?? '') as Map<String, dynamic>;
    } catch (_) {
      throw BackupException('This backup is damaged or isn\'t a StudyOS backup.');
    }
    if (manifest['format'] != format) throw BackupException('This file isn\'t a StudyOS backup.');
    if ((manifest['schema'] as int? ?? 0) > db.schemaVersion || (manifest['version'] as int? ?? 0) > formatVersion) {
      throw BackupException('This backup was made by a newer version of StudyOS. Update the app, then restore.');
    }

    await db.transaction(() async {
      await db.customStatement('PRAGMA defer_foreign_keys = ON');
      for (final t in _tables.reversed) {
        await db.customStatement('DELETE FROM ${t.actualTableName}');
      }
      for (final t in _tables) {
        final rows = (data[t.actualTableName] as List?) ?? const [];
        for (final r in rows.cast<Map<String, dynamic>>()) {
          if (r.isEmpty) continue;
          final cols = r.keys.toList();
          await db.customInsert(
            'INSERT INTO ${t.actualTableName} (${cols.map((c) => '"$c"').join(',')}) VALUES (${List.filled(cols.length, '?').join(',')})',
            variables: [for (final c in cols) _variable(r[c])],
            updates: {t},
          );
        }
      }
    });

    for (final f in archive.files.where((f) => f.isFile && f.name.startsWith('files/'))) {
      final rel = f.name.substring('files/'.length);
      if (rel.contains('..')) continue;
      final out = File(p.join(root, rel));
      await out.parent.create(recursive: true);
      await out.writeAsBytes(f.content as List<int>);
    }

    final prefsJson = text('prefs.json');
    if (prefsJson != null) {
      final m = jsonDecode(prefsJson) as Map<String, dynamic>;
      for (final e in m.entries) {
        final v = e.value;
        if (v is String) await prefs.setString(e.key, v);
        if (v is int) await prefs.setInt(e.key, v);
        if (v is bool) await prefs.setBool(e.key, v);
      }
    }
    await prefs.setBool('onboardingDone', true);
  }

  static Variable<Object> _variable(Object? v) => switch (v) {
    null => const Variable(null),
    int i => Variable.withInt(i),
    double d => Variable.withReal(d),
    bool b => Variable.withBool(b),
    String s => Variable.withString(s),
    _ => Variable.withString('$v'),
  };
}

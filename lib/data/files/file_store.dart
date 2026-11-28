import 'dart:io';

import 'package:path/path.dart' as p;

/// App-private files (imported PDFs). Paths stored in the DB are relative so backups are portable.
class FileStore {
  FileStore(this.root);
  final String root;

  static const maxPdfBytes = 50 * 1024 * 1024;

  String resolve(String relative) => p.join(root, relative);

  /// Copies an external file into app storage under [folder]; returns (relativePath, bytes).
  Future<(String, int)> importFile(String sourcePath, {required String folder, required String id}) async {
    final src = File(sourcePath);
    final size = await src.length();
    final ext = p.extension(sourcePath).toLowerCase();
    final rel = p.join(folder, '$id${ext.isEmpty ? '.pdf' : ext}');
    final dest = File(resolve(rel));
    await dest.parent.create(recursive: true);
    await src.copy(dest.path);
    return (rel, size);
  }

  Future<void> delete(String relative) async {
    final f = File(resolve(relative));
    if (await f.exists()) await f.delete();
  }
}

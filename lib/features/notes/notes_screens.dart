import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/learning_repository.dart';
import '../../shared/widgets.dart';

Future<void> createNote(BuildContext context, WidgetRef ref, {String? subjectId, String title = '', String text = ''}) async {
  final delta = text.isEmpty ? null : jsonEncode([{'insert': text.endsWith('\n') ? text : '$text\n'}]);
  final id = await ref.read(notesRepoProvider).create(subjectId: subjectId, title: title, plainText: text, deltaJson: delta);
  if (context.mounted) context.push('/notes/$id');
}

/// Notes for one subject (or all), newest first, favourites on top.
class NotesList extends ConsumerWidget {
  const NotesList({super.key, this.subjectId, this.filter});
  final String? subjectId;
  final NoteFilter? filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = filter ?? NoteFilter(subjectId: subjectId);
    return ref.watch(notesProvider(f)).build((notes) {
      if (notes.isEmpty) {
        return EmptyState(
          icon: f.query.isEmpty ? Icons.edit_note : Icons.search_off,
          title: f.query.isEmpty ? 'No notes yet' : 'No matching notes',
          message: f.query.isEmpty ? 'Tap + to write your first note. It saves automatically.' : 'Try a different word.',
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        itemCount: notes.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (_, i) => NoteCard(note: notes[i]),
      );
    });
  }
}

class NoteCard extends ConsumerWidget {
  const NoteCard({super.key, required this.note});
  final Note note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final repo = ref.read(notesRepoProvider);
    final preview = note.plainText.trim().replaceAll(RegExp(r'\s+'), ' ');
    return Card(
      child: InkWell(
        onTap: () => context.push('/notes/${note.id}'),
        onLongPress: () async {
          await repo.delete(note.id);
          if (context.mounted) showUndo(context, 'Note deleted', () => repo.restore(note.id));
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(note.title.isEmpty ? 'Untitled' : note.title, style: t.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (preview.isNotEmpty) Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
                    const SizedBox(height: 4),
                    Text(
                      [DateFormat.MMMd().add_jm().format(note.updatedAt), if (note.tags.isNotEmpty) note.tags.split(',').map((x) => '#$x').join(' ')].join('  ·  '),
                      style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => repo.setFavorite(note.id, !note.isFavorite),
                icon: Icon(note.isFavorite ? Icons.star : Icons.star_border),
                tooltip: note.isFavorite ? 'Remove from favourites' : 'Add to favourites',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AllNotesScreen extends ConsumerStatefulWidget {
  const AllNotesScreen({super.key});
  @override
  ConsumerState<AllNotesScreen> createState() => _AllNotesScreenState();
}

class _AllNotesScreenState extends ConsumerState<AllNotesScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool _favorites = false;
  String? _tag;
  List<String> _tags = const [];

  @override
  void initState() {
    super.initState();
    ref.read(notesRepoProvider).allTags().then((t) => mounted ? setState(() => _tags = t) : null);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notes')),
      floatingActionButton: FloatingActionButton(heroTag: null, onPressed: () => createNote(context, ref), tooltip: 'New note', child: const Icon(Icons.add)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search all notes',
                suffixIcon: _query.isEmpty ? null : IconButton(onPressed: () => setState(() {
                  _search.clear();
                  _query = '';
                }), icon: const Icon(Icons.clear), tooltip: 'Clear search'),
              ),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 250), () => setState(() => _query = v));
              },
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                FilterChip(label: const Text('Favourites'), selected: _favorites, onSelected: (v) => setState(() => _favorites = v)),
                for (final tag in _tags)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FilterChip(label: Text('#$tag'), selected: _tag == tag, onSelected: (v) => setState(() => _tag = v ? tag : null)),
                  ),
              ],
            ),
          ),
          Expanded(child: NotesList(filter: NoteFilter(query: _query, favoritesOnly: _favorites, tag: _tag))),
        ],
      ),
    );
  }
}

class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({super.key, required this.noteId});
  final String noteId;
  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen> with WidgetsBindingObserver {
  QuillController? _quill;
  final _title = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  Note? _note;
  Timer? _debounce;
  bool _dirty = false;
  bool _saving = false;
  StreamSubscription<DocChange>? _changes;
  late final NotesRepository _repo = ref.read(notesRepoProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    final n = await _repo.getNote(widget.noteId);
    if (!mounted || n == null) return;
    Document doc;
    try {
      doc = Document.fromJson(jsonDecode(n.deltaJson) as List);
    } catch (_) {
      // Corrupt delta: fall back to the plain text copy so no words are lost.
      doc = Document()..insert(0, n.plainText);
    }
    final q = QuillController(document: doc, selection: const TextSelection.collapsed(offset: 0));
    _changes = q.document.changes.listen((_) => _markDirty());
    _title.text = n.title;
    _title.addListener(_markDirty);
    setState(() {
      _note = n;
      _quill = q;
    });
  }

  void _markDirty() {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _save);
  }

  Future<void> _save() async {
    final q = _quill;
    if (!_dirty || q == null || _saving) return;
    _saving = true;
    _dirty = false;
    try {
      await _repo.save(
        widget.noteId,
        title: _title.text.trim(),
        deltaJson: jsonEncode(q.document.toDelta().toJson()),
        plainText: q.document.toPlainText(),
      );
    } finally {
      _saving = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) _save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _save();
    _changes?.cancel();
    _quill?.dispose();
    _title.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _editTags() async {
    final current = (await _repo.getNote(widget.noteId))?.tags ?? '';
    if (!mounted) return;
    final r = await promptText(context, title: 'Tags', initial: current.split(',').where((t) => t.isNotEmpty).join(', '), label: 'Comma-separated, e.g. exam, formulas', maxLength: 200);
    if (r == null) return;
    await _repo.save(widget.noteId, tags: r.split(','));
    final n = await _repo.getNote(widget.noteId);
    if (mounted) setState(() => _note = n);
  }

  Future<void> _pickSubject() async {
    final subjects = await ref.read(studyRepoProvider).watchSubjects().first;
    if (!mounted) return;
    final picked = await showDialog<(String?,)>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Subject'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(c, (null,)), child: const Text('No subject')),
          for (final s in subjects)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, (s.id,)),
              child: Row(children: [SubjectDot(s.color), const SizedBox(width: 12), Text(s.name)]),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await _repo.save(widget.noteId, subjectId: Value(picked.$1));
  }

  @override
  Widget build(BuildContext context) {
    final q = _quill;
    final note = _note;
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (note != null)
            IconButton(
              onPressed: () async {
                await _repo.setFavorite(note.id, !note.isFavorite);
                final n = await _repo.getNote(note.id);
                if (mounted) setState(() => _note = n);
              },
              icon: Icon(note.isFavorite ? Icons.star : Icons.star_border),
              tooltip: 'Favourite',
            ),
          IconButton(onPressed: _editTags, icon: const Icon(Icons.sell_outlined), tooltip: 'Tags'),
          PopupMenuButton<String>(
            tooltip: 'Note options',
            onSelected: (v) async {
              switch (v) {
                case 'subject':
                  await _pickSubject();
                case 'delete':
                  await _repo.delete(widget.noteId);
                  if (context.mounted) {
                    context.pop();
                    showUndo(context, 'Note deleted', () => _repo.restore(widget.noteId));
                  }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'subject', child: Text('Move to subject')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: q == null
          ? loader
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _title,
                    style: Theme.of(context).textTheme.headlineSmall,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(hintText: 'Title', filled: false, border: InputBorder.none),
                  ),
                ),
                if (note != null && note.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(alignment: Alignment.centerLeft, child: Text(note.tags.split(',').map((t) => '#$t').join('  '), style: Theme.of(context).textTheme.labelMedium)),
                  ),
                QuillSimpleToolbar(
                  controller: q,
                  config: const QuillSimpleToolbarConfig(
                    multiRowsDisplay: false,
                    showFontFamily: false,
                    showFontSize: false,
                    showSubscript: false,
                    showSuperscript: false,
                    showInlineCode: false,
                    showCodeBlock: false,
                    showLink: false,
                    showSearchButton: false,
                    showDirection: false,
                    showAlignmentButtons: false,
                    showColorButton: false,
                    showBackgroundColorButton: true,
                    showIndent: false,
                    showQuote: true,
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: QuillEditor(
                    controller: q,
                    focusNode: _focus,
                    scrollController: _scroll,
                    config: const QuillEditorConfig(placeholder: 'Start writing…', padding: EdgeInsets.fromLTRB(16, 12, 16, 48)),
                  ),
                ),
              ],
            ),
    );
  }
}

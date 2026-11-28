import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/ids.dart';
import '../../core/premium/entitlements.dart';
import '../../core/providers.dart';
import '../../data/db/app_database.dart';
import '../../data/files/file_store.dart';
import '../../domain/engines/extractive_summarizer.dart';
import '../../domain/engines/question_drafter.dart';
import '../../shared/widgets.dart';
import '../notes/notes_screens.dart' show createNote;

class PdfsTab extends ConsumerWidget {
  const PdfsTab({super.key, this.subjectId});
  final String? subjectId;

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(pdfRepoProvider);
    try {
      await repo.checkLimit();
    } on LimitReached catch (e) {
      if (context.mounted) showSnack(context, e.message);
      return;
    }
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    final file = picked.singleOrNull;
    if (file?.path == null) return;
    final pickedBytes = await file!.length() ?? 0;
    if (pickedBytes > FileStore.maxPdfBytes) {
      if (context.mounted) showSnack(context, 'That PDF is ${(pickedBytes / 1048576).toStringAsFixed(0)} MB. The limit is 50 MB.');
      return;
    }
    final id = newId();
    final (rel, size) = await ref.read(fileStoreProvider).importFile(file.path!, folder: 'pdfs', id: id);
    final title = file.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    await repo.add(id: id, title: title, filePath: rel, sizeBytes: size, subjectId: subjectId);
    if (context.mounted) context.push('/pdfs/$id');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _import(context, ref), icon: const Icon(Icons.upload_file), label: const Text('Import PDF')),
      body: ref.watch(pdfsProvider(subjectId)).build((pdfs) {
        if (pdfs.isEmpty) {
          return const EmptyState(icon: Icons.picture_as_pdf_outlined, title: 'No PDFs', message: 'Import lecture notes or textbooks. Search them, bookmark pages, pull out key sentences and draft flashcards.');
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          itemCount: pdfs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) => _PdfCard(pdf: pdfs[i]),
        );
      }),
    );
  }
}

class _PdfCard extends ConsumerWidget {
  const _PdfCard({required this.pdf});
  final PdfDoc pdf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(pdfRepoProvider);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf),
        title: Text(pdf.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text([
          if (pdf.pages > 0) 'page ${pdf.lastPage} of ${pdf.pages}',
          '${(pdf.sizeBytes / 1048576).toStringAsFixed(1)} MB',
          DateFormat.MMMd().format(pdf.importedAt),
        ].join(' · ')),
        onTap: () => context.push('/pdfs/${pdf.id}'),
        trailing: PopupMenuButton<String>(
          tooltip: 'PDF options',
          onSelected: (v) async {
            switch (v) {
              case 'rename':
                final t = await promptText(context, title: 'Rename', initial: pdf.title, maxLength: 160);
                if (t != null) await repo.rename(pdf.id, t);
              case 'delete':
                if (!await confirm(context, title: 'Delete "${pdf.title}"?', message: 'The file and its bookmarks are removed from StudyOS.')) return;
                final path = await repo.purge(pdf.id);
                if (path != null) await ref.read(fileStoreProvider).delete(path);
            }
          },
          itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
        ),
      ),
    );
  }
}

class PdfReaderScreen extends ConsumerStatefulWidget {
  const PdfReaderScreen({super.key, required this.pdfId});
  final String pdfId;
  @override
  ConsumerState<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends ConsumerState<PdfReaderScreen> {
  final _controller = PdfViewerController();
  late final PdfTextSearcher _searcher = PdfTextSearcher(_controller);
  VoidCallback? _unlisten;
  final _query = TextEditingController();
  PdfDoc? _pdf;
  PdfDocument? _document;
  int _page = 1;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _unlisten = _searcher.addListener(() => mounted ? setState(() {}) : null);
    ref.read(pdfRepoProvider).getPdf(widget.pdfId).then((p) => mounted ? setState(() {
      _pdf = p;
      _page = p?.lastPage ?? 1;
    }) : null);
  }

  @override
  void dispose() {
    _unlisten?.call();
    _searcher.dispose();
    _query.dispose();
    super.dispose();
  }

  /// Text of one page, extracted once then cached in the DB.
  Future<String> _pageText(int page) async {
    final repo = ref.read(pdfRepoProvider);
    final cached = await repo.cachedPageText(widget.pdfId, page);
    if (cached != null) return cached;
    final doc = _document;
    if (doc == null || page < 1 || page > doc.pages.length) return '';
    final raw = await doc.pages[page - 1].loadText();
    final text = raw?.fullText ?? '';
    await repo.cachePageText(widget.pdfId, page, text);
    return text;
  }

  /// Whole-document text, page by page, with progress (large PDFs stay responsive).
  Future<String?> _documentText() async {
    final doc = _document;
    if (doc == null) return null;
    final progress = ValueNotifier(0);
    var cancelled = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('Reading PDF…'),
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(value: doc.pages.isEmpty ? null : v / doc.pages.length),
            const SizedBox(height: 8),
            Text('Page $v of ${doc.pages.length}'),
          ]),
        ),
        actions: [TextButton(onPressed: () {
          cancelled = true;
          Navigator.pop(c);
        }, child: const Text('Cancel'))],
      ),
    );
    final buf = StringBuffer();
    for (var i = 1; i <= doc.pages.length && !cancelled; i++) {
      buf.writeln(await _pageText(i));
      buf.writeln();
      progress.value = i;
      await Future<void>.delayed(Duration.zero);
    }
    if (!cancelled && mounted) Navigator.of(context).pop();
    progress.dispose();
    return cancelled ? null : buf.toString();
  }

  Future<void> _tools() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.bookmark_add_outlined), title: Text('Bookmark page $_page'), onTap: () => Navigator.pop(c, 'bookmark')),
          ListTile(leading: const Icon(Icons.bookmarks_outlined), title: const Text('Bookmarks'), onTap: () => Navigator.pop(c, 'bookmarks')),
          ListTile(leading: const Icon(Icons.note_add_outlined), title: Text('Copy page $_page text to a note'), onTap: () => Navigator.pop(c, 'extract')),
          ListTile(leading: const Icon(Icons.format_list_bulleted), title: const Text('Key sentences: this page'), onTap: () => Navigator.pop(c, 'sum_page')),
          ListTile(leading: const Icon(Icons.summarize_outlined), title: const Text('Key sentences: whole PDF'), onTap: () => Navigator.pop(c, 'sum_doc')),
          ListTile(leading: const Icon(Icons.style_outlined), title: const Text('Draft flashcards from this page'), onTap: () => Navigator.pop(c, 'cards')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'bookmark':
        final text = await _pageText(_page);
        final snippet = text.trim().replaceAll(RegExp(r'\s+'), ' ');
        await ref.read(pdfRepoProvider).addBookmark(widget.pdfId, _page, snippet: snippet.isEmpty ? null : snippet.substring(0, snippet.length.clamp(0, 120)));
        if (mounted) showSnack(context, 'Page $_page bookmarked');
      case 'bookmarks':
        _bookmarks();
      case 'extract':
        final text = await _pageText(_page);
        if (!mounted) return;
        if (text.trim().isEmpty) return _noText();
        await createNote(context, ref, subjectId: _pdf?.subjectId, title: '${_pdf?.title ?? 'PDF'} · p.$_page', text: text.trim());
      case 'sum_page':
        final text = await _pageText(_page);
        if (mounted) _showSummary(text, 'Page $_page');
      case 'sum_doc':
        final text = await _documentText();
        if (text != null && mounted) _showSummary(text, 'Whole PDF');
      case 'cards':
        final text = await _pageText(_page);
        if (mounted) _draftCards(text);
    }
  }

  void _noText() => showSnack(context, 'No selectable text on this page (it may be a scanned image).');

  void _showSummary(String text, String scope) {
    final sents = const ExtractiveSummarizer().summarize(text);
    if (sents.isEmpty) return _noText();
    final summary = sents.map((s) => '• ${s.text}').join('\n');
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (c, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(ExtractiveSummarizer.label, style: Theme.of(c).textTheme.titleLarge),
            Text('$scope · picked from the text by word importance, not written by AI.', style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 12),
            for (final s in sents) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('• ${s.text}')),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(c);
                createNote(context, ref, subjectId: _pdf?.subjectId, title: 'Key sentences: ${_pdf?.title ?? 'PDF'}', text: summary);
              },
              icon: const Icon(Icons.note_add_outlined),
              label: const Text('Save as note'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _draftCards(String text) async {
    final drafts = const QuestionDrafter().draft(text, max: 10);
    if (drafts.isEmpty) return _noText();
    final decks = await ref.read(flashcardsRepoProvider).decks(subjectId: _pdf?.subjectId);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _DraftReviewScreen(drafts: drafts, decks: decks.map((d) => d.deck).toList(), subjectId: _pdf?.subjectId, sourceTitle: _pdf?.title ?? 'PDF')));
  }

  void _bookmarks() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => Consumer(
        builder: (c, ref, _) => ref.watch(bookmarksProvider(widget.pdfId)).build((list) => list.isEmpty
            ? const Padding(padding: EdgeInsets.all(32), child: Text('No bookmarks yet.'))
            : ListView(shrinkWrap: true, children: [
                for (final b in list)
                  ListTile(
                    leading: CircleAvatar(child: Text('${b.page}')),
                    title: Text(b.snippet ?? 'Page ${b.page}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.pop(c);
                      _controller.goToPage(pageNumber: b.page);
                    },
                    trailing: IconButton(onPressed: () => ref.read(pdfRepoProvider).deleteBookmark(b.id), icon: const Icon(Icons.delete_outline), tooltip: 'Delete bookmark'),
                  ),
              ])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pdf = _pdf;
    if (pdf == null) return Scaffold(appBar: AppBar(), body: loader);
    final path = ref.read(fileStoreProvider).resolve(pdf.filePath);
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(hintText: 'Search in PDF', filled: false, border: InputBorder.none),
                onSubmitted: (q) => q.trim().isEmpty ? null : _searcher.startTextSearch(q.trim(), caseInsensitive: true),
              )
            : Text(pdf.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_searching && _searcher.matches.isNotEmpty) ...[
            Center(child: Text('${(_searcher.currentIndex ?? 0) + 1}/${_searcher.matches.length}')),
            IconButton(onPressed: _searcher.goToPrevMatch, icon: const Icon(Icons.keyboard_arrow_up), tooltip: 'Previous match'),
            IconButton(onPressed: _searcher.goToNextMatch, icon: const Icon(Icons.keyboard_arrow_down), tooltip: 'Next match'),
          ],
          IconButton(
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _searcher.resetTextSearch();
                _query.clear();
              }
            }),
            icon: Icon(_searching ? Icons.close : Icons.search),
            tooltip: _searching ? 'Close search' : 'Search',
          ),
          if (!_searching) IconButton(onPressed: _document == null ? null : _tools, icon: const Icon(Icons.auto_fix_high), tooltip: 'Study tools'),
        ],
      ),
      body: Stack(
        children: [
          PdfViewer.file(
            path,
            controller: _controller,
            initialPageNumber: pdf.lastPage,
            params: PdfViewerParams(
              pagePaintCallbacks: [_searcher.pageTextMatchPaintCallback],
              onViewerReady: (doc, _) {
                setState(() => _document = doc);
                if (pdf.pages != doc.pages.length) ref.read(pdfRepoProvider).setPages(pdf.id, doc.pages.length);
              },
              onPageChanged: (p) {
                if (p == null || p == _page) return;
                setState(() => _page = p);
                ref.read(pdfRepoProvider).setLastPage(pdf.id, p);
              },
              errorBannerBuilder: (context, error, stack, ref) => EmptyState(icon: Icons.broken_image_outlined, title: 'Can\'t open this PDF', message: '$error'),
            ),
          ),
          if (_document != null)
            Positioned(
              right: 12,
              bottom: 12,
              child: Card(
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Text('$_page / ${_document!.pages.length}')),
              ),
            ),
        ],
      ),
    );
  }
}

/// Drafts are editable and only enter a deck after the student approves them.
class _DraftReviewScreen extends ConsumerStatefulWidget {
  const _DraftReviewScreen({required this.drafts, required this.decks, required this.subjectId, required this.sourceTitle});
  final List<CardDraft> drafts;
  final List<Deck> decks;
  final String? subjectId;
  final String sourceTitle;
  @override
  ConsumerState<_DraftReviewScreen> createState() => _DraftReviewScreenState();
}

class _DraftReviewScreenState extends ConsumerState<_DraftReviewScreen> {
  late final _fronts = [for (final d in widget.drafts) TextEditingController(text: d.front)];
  late final _backs = [for (final d in widget.drafts) TextEditingController(text: d.back)];
  late final _keep = List.filled(widget.drafts.length, true);
  String? _deckId;

  @override
  void initState() {
    super.initState();
    _deckId = widget.decks.firstOrNull?.id;
  }

  @override
  void dispose() {
    for (final c in [..._fronts, ..._backs]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final repo = ref.read(flashcardsRepoProvider);
    try {
      final deckId = _deckId ?? await repo.addDeck(widget.sourceTitle, subjectId: widget.subjectId);
      final cards = [
        for (var i = 0; i < _keep.length; i++)
          if (_keep[i] && _fronts[i].text.trim().isNotEmpty && _backs[i].text.trim().isNotEmpty) (_fronts[i].text, _backs[i].text),
      ];
      await repo.addCards(deckId, cards);
      if (mounted) {
        Navigator.pop(context);
        showSnack(context, '${cards.length} cards added');
      }
    } on LimitReached catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kept = _keep.where((k) => k).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Card drafts'), actions: [TextButton(onPressed: kept == 0 ? null : _save, child: Text('Add $kept'))]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Automatic drafts from the page text. Edit or untick any before adding.'),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _deckId,
            decoration: const InputDecoration(labelText: 'Add to deck'),
            items: [
              DropdownMenuItem(value: null, child: Text('New deck: ${widget.sourceTitle}')),
              for (final d in widget.decks) DropdownMenuItem(value: d.id, child: Text(d.name)),
            ],
            onChanged: (v) => setState(() => _deckId = v),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < widget.drafts.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Checkbox(value: _keep[i], onChanged: (v) => setState(() => _keep[i] = v ?? false), semanticLabel: 'Keep card ${i + 1}'),
                  Expanded(
                    child: Column(children: [
                      TextField(controller: _fronts[i], maxLines: null, decoration: const InputDecoration(labelText: 'Front')),
                      const SizedBox(height: 8),
                      TextField(controller: _backs[i], maxLines: null, decoration: const InputDecoration(labelText: 'Back')),
                    ]),
                  ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

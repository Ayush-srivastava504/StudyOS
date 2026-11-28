import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ads/ad_service.dart';
import '../../core/premium/entitlements.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/db/app_database.dart';
import '../../domain/engines/sm2_scheduler.dart';
import '../../shared/widgets.dart';

class DecksTab extends ConsumerWidget {
  const DecksTab({super.key, this.subjectId});
  final String? subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () async {
          final name = await promptText(context, title: 'New deck', label: 'Deck name', action: 'Create');
          if (name == null) return;
          try {
            final id = await ref.read(flashcardsRepoProvider).addDeck(name, subjectId: subjectId);
            if (context.mounted) context.push('/decks/$id');
          } on LimitReached catch (e) {
            if (context.mounted) showSnack(context, e.message);
          }
        },
        icon: const Icon(Icons.add),
        label: const Text('Deck'),
      ),
      body: ref.watch(decksProvider(subjectId)).build((decks) {
        if (decks.isEmpty) {
          return const EmptyState(icon: Icons.style_outlined, title: 'No flashcard decks', message: 'Create a deck and add cards. StudyOS schedules reviews so you see each card just before you\'d forget it.');
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          itemCount: decks.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, i) {
            final d = decks[i];
            return Card(
              child: ListTile(
                leading: const Icon(Icons.style),
                title: Text(d.deck.name),
                subtitle: Text('${d.total} cards · ${d.due} due${d.difficult > 0 ? ' · ${d.difficult} difficult' : ''}'),
                trailing: d.due > 0
                    ? FilledButton.tonal(onPressed: () => context.push('/decks/${d.deck.id}/review'), child: const Text('Review'))
                    : const Icon(Icons.chevron_right),
                onTap: () => context.push('/decks/${d.deck.id}'),
              ),
            );
          },
        );
      }),
    );
  }
}

class DeckScreen extends ConsumerStatefulWidget {
  const DeckScreen({super.key, required this.deckId});
  final String deckId;
  @override
  ConsumerState<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends ConsumerState<DeckScreen> {
  Deck? _deck;
  double? _accuracy;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final repo = ref.read(flashcardsRepoProvider);
    final d = await repo.getDeck(widget.deckId);
    final a = await repo.deckAccuracy(widget.deckId);
    if (!mounted) return;
    setState(() {
      _deck = d;
      _accuracy = a;
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(flashcardsRepoProvider);
    final cards = ref.watch(cardsProvider(widget.deckId));
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: Text(_deck?.name ?? 'Deck'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Deck options',
            onSelected: (v) async {
              switch (v) {
                case 'rename':
                  final n = await promptText(context, title: 'Rename deck', initial: _deck?.name ?? '');
                  if (n != null) {
                    await repo.renameDeck(widget.deckId, n);
                    _refresh();
                  }
                case 'cram':
                  if (context.mounted) context.push('/decks/${widget.deckId}/review?all=1');
                case 'delete':
                  await repo.deleteDeck(widget.deckId);
                  if (context.mounted) {
                    context.pop();
                    showUndo(context, 'Deck deleted', () => repo.restoreDeck(widget.deckId));
                  }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'cram', child: Text('Practise all cards')),
              PopupMenuItem(value: 'delete', child: Text('Delete deck')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(heroTag: null, onPressed: () => showCardDialog(context, ref, deckId: widget.deckId), tooltip: 'Add card', child: const Icon(Icons.add)),
      body: cards.build((list) {
        final due = list.where((c) => c.dueAt == null || !c.dueAt!.isAfter(now)).length;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('$due due now', style: Theme.of(context).textTheme.titleLarge),
                        Text('${list.length} cards${_accuracy != null && _accuracy! > 0 ? ' · ${(_accuracy! * 100).round()}% recall' : ''}'),
                      ]),
                    ),
                    FilledButton(onPressed: due == 0 ? null : () => context.push('/decks/${widget.deckId}/review').then((_) => _refresh()), child: const Text('Review')),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No cards yet. Tap + to add one.', textAlign: TextAlign.center)),
            for (final c in list)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  title: Text(c.front, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(c.back, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: _isDifficult(c) ? const Tooltip(message: 'Difficult card', child: Icon(Icons.warning_amber, color: AppColors.amber)) : null,
                  onTap: () => showCardDialog(context, ref, deckId: widget.deckId, card: c),
                  onLongPress: () async {
                    await repo.deleteCard(c.id);
                    if (context.mounted) showUndo(context, 'Card deleted', () => repo.restoreCard(c.id));
                  },
                ),
              ),
          ],
        );
      }),
    );
  }

  bool _isDifficult(Flashcard c) => c.lapses >= 3 || c.ease < 1.8;
}

Future<void> showCardDialog(BuildContext context, WidgetRef ref, {required String deckId, Flashcard? card}) async {
  final front = TextEditingController(text: card?.front ?? '');
  final back = TextEditingController(text: card?.back ?? '');
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(card == null ? 'New card' : 'Edit card'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: front, autofocus: true, maxLines: 3, minLines: 1, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Front (question)')),
          const SizedBox(height: 12),
          TextField(controller: back, maxLines: 5, minLines: 1, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Back (answer)')),
        ]),
      ),
      actions: [
        if (card != null)
          TextButton(
            onPressed: () async {
              await ref.read(flashcardsRepoProvider).deleteCard(card.id);
              if (c.mounted) Navigator.pop(c);
            },
            child: const Text('Delete'),
          ),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            if (front.text.trim().isEmpty || back.text.trim().isEmpty) return;
            final repo = ref.read(flashcardsRepoProvider);
            if (card == null) {
              await repo.addCard(deckId, front.text, back.text);
              front.clear();
              back.clear();
              if (c.mounted) showSnack(c, 'Card added. Add another or close.');
            } else {
              await repo.updateCard(card.id, front.text, back.text);
              if (c.mounted) Navigator.pop(c);
            }
          },
          child: Text(card == null ? 'Add' : 'Save'),
        ),
      ],
    ),
  );
}

class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key, required this.deckId, this.cram = false});
  final String deckId;
  final bool cram;
  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  List<Flashcard>? _queue;
  int _index = 0;
  bool _showBack = false;
  final _grades = <int>[];

  @override
  void initState() {
    super.initState();
    ref.read(flashcardsRepoProvider).reviewQueue(widget.deckId, all: widget.cram).then((q) => mounted ? setState(() => _queue = q..shuffle(math.Random())) : null);
  }

  Future<void> _grade(ReviewGrade g) async {
    final card = _queue![_index];
    // Practice-all mode doesn't disturb the spaced-repetition schedule.
    if (!widget.cram) await ref.read(flashcardsRepoProvider).review(card, g.quality);
    _grades.add(g.quality);
    if (!mounted) return;
    setState(() {
      _index++;
      _showBack = false;
    });
    if (_index >= _queue!.length) ref.read(adServiceProvider).maybeShowInterstitial(AdTrigger.reviewFinished);
  }

  @override
  Widget build(BuildContext context) {
    final q = _queue;
    final t = Theme.of(context);
    if (q == null) return Scaffold(appBar: AppBar(), body: loader);
    if (q.isEmpty) {
      return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.celebration_outlined, title: 'Nothing due', message: 'All caught up. Come back later, or practise all cards from the deck menu.'));
    }
    if (_index >= q.length) {
      final acc = Sm2Scheduler.accuracy(_grades);
      return Scaffold(
        appBar: AppBar(title: const Text('Review complete')),
        body: EmptyState(
          icon: Icons.emoji_events_outlined,
          title: '${_grades.length} cards reviewed',
          message: '${(acc * 100).round()}% recalled${widget.cram ? ' (practice: schedule unchanged)' : '. Cards you missed come back tomorrow.'}',
          action: FilledButton(onPressed: () => context.pop(), child: const Text('Done')),
        ),
      );
    }
    final card = q[_index];
    return Scaffold(
      appBar: AppBar(
        title: Text('${_index + 1} / ${q.length}${widget.cram ? ' · practice' : ''}'),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(4), child: LinearProgressIndicator(value: _index / q.length)),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _showBack = !_showBack),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: _showBack ? 1 : 0),
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeInOut,
                    builder: (context, v, _) {
                      final showingBack = v >= 0.5;
                      return Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.001)
                          ..rotateY(math.pi * v),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()..rotateY(showingBack ? math.pi : 0),
                          child: Card(
                            color: showingBack ? t.colorScheme.primaryContainer : null,
                            child: Semantics(
                              label: showingBack ? 'Answer' : 'Question. Tap to reveal the answer',
                              child: Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(showingBack ? card.back : card.front, textAlign: TextAlign.center, style: t.textTheme.headlineSmall),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (!_showBack)
                SizedBox(width: double.infinity, child: FilledButton(onPressed: () => setState(() => _showBack = true), child: const Text('Show answer')))
              else
                Row(
                  children: [
                    for (final (g, label, color) in [
                      (ReviewGrade.again, 'Again', AppColors.red),
                      (ReviewGrade.hard, 'Hard', AppColors.amber),
                      (ReviewGrade.good, 'Good', AppColors.green),
                      (ReviewGrade.easy, 'Easy', t.colorScheme.primary),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: color, padding: EdgeInsets.zero),
                            onPressed: () => _grade(g),
                            child: Text(label),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

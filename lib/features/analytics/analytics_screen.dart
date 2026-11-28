import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/ads/ad_service.dart';
import '../../core/providers.dart';
import '../../data/repositories/analytics_repository.dart';
import '../../shared/widgets.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  int _days = 7;
  late final AdService _ads = ref.read(adServiceProvider);

  @override
  void dispose() {
    _ads.maybeShowInterstitial(AdTrigger.leftAnalytics);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxDays = ref.watch(entitlementsProvider).analyticsDays;
    return Scaffold(
      appBar: AppBar(title: const Text('Progress')),
      bottomNavigationBar: _ads.banner(AdPlacement.analytics),
      body: ref.watch(analyticsProvider(_days)).build((a) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          SegmentedButton<int>(
            segments: [
              const ButtonSegment(value: 7, label: Text('7 days')),
              ButtonSegment(value: maxDays, label: Text('$maxDays days')),
            ],
            selected: {_days},
            onSelectionChanged: (s) => setState(() => _days = s.first),
          ),
          if (a.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: EmptyState(icon: Icons.insights_outlined, title: 'No study data yet', message: 'Finish a focus session, complete a task or review flashcards. Your real progress appears here.'),
            )
          else ...[
            const SizedBox(height: 12),
            _tiles(context, a),
            const SectionHeader('Study time'),
            _MinutesChart(data: a),
            if (a.subjectSplit.isNotEmpty) ...[
              const SectionHeader('By subject'),
              _SubjectSplit(data: a),
            ],
          ],
        ],
      )),
    );
  }

  Widget _tiles(BuildContext context, AnalyticsData a) {
    final tiles = [
      ('Total', formatMinutes(a.totalMinutes), Icons.schedule),
      ('Daily average', formatMinutes((a.totalMinutes / a.days).round()), Icons.today),
      ('Streak', '${a.streak.current} d (best ${a.streak.best})', Icons.local_fire_department),
      ('Consistency', '${(a.streak.consistency * 100).round()}% of 28 days', Icons.event_repeat),
      ('Flashcard recall', a.reviewsCount == 0 ? '—' : '${(a.flashcardAccuracy * 100).round()}% of ${a.reviewsCount}', Icons.style),
      ('Quiz average', a.quizAverage == null ? '—' : '${a.quizAverage!.round()}% (${a.quizAttempts})', Icons.quiz),
      ('Focus completed', a.focusStarted == 0 ? '—' : '${a.focusCompleted}/${a.focusStarted} sessions', Icons.timer),
      ('Tasks done', '${a.tasksCompleted}', Icons.task_alt),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 600 ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * 8) / cols;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, value, icon) in tiles)
            SizedBox(
              width: w,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 6),
                    Text(value, style: Theme.of(context).textTheme.titleMedium),
                    Text(label, style: Theme.of(context).textTheme.bodySmall),
                  ]),
                ),
              ),
            ),
        ],
      );
    });
  }
}

class _MinutesChart extends StatelessWidget {
  const _MinutesChart({required this.data});
  final AnalyticsData data;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final values = data.minutesByDay;
    final maxV = values.fold<int>(0, (m, v) => v > m ? v : m);
    final today = DateUtils.dateOnly(DateTime.now());
    final step = values.length <= 7 ? 1 : (values.length / 6).ceil();
    return Semantics(
      label: 'Study minutes per day. Total ${formatMinutes(data.totalMinutes)}, best day ${formatMinutes(maxV)}.',
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 16, 8),
          child: SizedBox(
            height: 200,
            child: BarChart(
              BarChartData(
                maxY: (maxV == 0 ? 60 : maxV * 1.15).toDouble(),
                gridData: FlGridData(drawVerticalLine: false, getDrawingHorizontalLine: (_) => FlLine(color: s.outlineVariant.withValues(alpha: 0.4), strokeWidth: 1)),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 36, getTitlesWidget: (v, m) => Text('${v.round()}', style: const TextStyle(fontSize: 10)))),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (v, m) {
                        final i = v.toInt();
                        if (i % step != 0 && i != values.length - 1) return const SizedBox.shrink();
                        final d = DateTime(today.year, today.month, today.day - (values.length - 1 - i));
                        return Padding(padding: const EdgeInsets.only(top: 4), child: Text(values.length <= 7 ? DateFormat.E().format(d) : DateFormat.Md().format(d), style: const TextStyle(fontSize: 10)));
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(getTooltipItem: (g, _, r, _) => BarTooltipItem(formatMinutes(r.toY.round()), TextStyle(color: s.onInverseSurface))),
                ),
                barGroups: [
                  for (var i = 0; i < values.length; i++)
                    BarChartGroupData(x: i, barRods: [
                      BarChartRodData(toY: values[i].toDouble(), color: s.primary, width: values.length <= 7 ? 18 : 6, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                    ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubjectSplit extends StatelessWidget {
  const _SubjectSplit({required this.data});
  final AnalyticsData data;

  @override
  Widget build(BuildContext context) {
    final total = data.subjectSplit.fold<int>(0, (a, s) => a + s.minutes);
    final outline = Theme.of(context).colorScheme.outline;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            for (final s in data.subjectSplit)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Semantics(
                  label: '${s.subject?.name ?? 'General'}: ${formatMinutes(s.minutes)}, ${(s.minutes * 100 / total).round()} percent',
                  excludeSemantics: true,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      SubjectDot(s.subject?.color),
                      const SizedBox(width: 8),
                      Expanded(child: Text(s.subject?.name ?? 'General')),
                      Text('${formatMinutes(s.minutes)} · ${(s.minutes * 100 / total).round()}%'),
                    ]),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: s.minutes / total,
                      color: s.subject == null ? outline : Color(s.subject!.color),
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/prefs/app_prefs.dart';
import '../../core/providers.dart';
import '../../data/backup/backup_service.dart';
import '../../shared/widgets.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPrefsProvider);
    final t = Theme.of(context);
    Widget link(IconData icon, String title, String route, {String? subtitle}) =>
        ListTile(leading: Icon(icon), title: Text(title), subtitle: subtitle == null ? null : Text(subtitle), trailing: const Icon(Icons.chevron_right), onTap: () => context.go(route));
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            leading: CircleAvatar(radius: 28, child: Text(prefs.name.trim().isEmpty ? '🙂' : prefs.name.trim()[0].toUpperCase(), style: t.textTheme.titleLarge)),
            title: Text(prefs.name.trim().isEmpty ? 'Student' : prefs.name, style: t.textTheme.titleLarge),
            subtitle: Text([prefs.level.label, if (prefs.goals.isNotEmpty) prefs.goals].join(' · ')),
            trailing: IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit name',
              onPressed: () async {
                final n = await promptText(context, title: 'Your name', initial: prefs.name, label: 'Name', maxLength: 40);
                if (n != null) await ref.read(appPrefsProvider.notifier).update((p) => p.copyWith(name: n));
              },
            ),
          ),
          const Divider(),
          link(Icons.insights_outlined, 'Progress & analytics', '/profile/analytics'),
          link(Icons.history, 'Focus history', '/focus/history'),
          link(Icons.event_note_outlined, 'Exams', '/home/exams'),
          const Divider(),
          link(Icons.tune, 'Study settings & appearance', '/profile/settings'),
          link(Icons.notifications_outlined, 'Notifications', '/profile/notifications'),
          link(Icons.backup_outlined, 'Backup & restore', '/profile/backup'),
          link(Icons.workspace_premium_outlined, 'Premium', '/profile/premium', subtitle: 'Coming later'),
          link(Icons.privacy_tip_outlined, 'Privacy', '/profile/privacy'),
          FutureBuilder(
            future: PackageInfo.fromPlatform(),
            builder: (_, s) => Padding(
              padding: const EdgeInsets.all(24),
              child: Text(s.hasData ? 'StudyOS ${s.data!.version} (${s.data!.buildNumber})' : 'StudyOS', textAlign: TextAlign.center, style: t.textTheme.bodySmall),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(appPrefsProvider);
    final n = ref.read(appPrefsProvider.notifier);
    Future<void> set(AppPrefs Function(AppPrefs) f, {bool replan = false}) async {
      await n.update(f);
      if (replan) await ref.read(replanProvider)();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const _Header('Appearance'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('System')),
                ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
              ],
              selected: {p.themeMode},
              onSelectionChanged: (s) => set((x) => x.copyWith(themeMode: s.first)),
            ),
          ),
          const _Header('Study plan'),
          ListTile(title: const Text('Daily study time'), subtitle: Text(formatMinutes(p.dailyMinutes))),
          Slider(
            value: p.dailyMinutes.toDouble(),
            min: 30,
            max: 600,
            divisions: 19,
            label: formatMinutes(p.dailyMinutes),
            onChanged: (v) => n.update((x) => x.copyWith(dailyMinutes: v.round())),
            onChangeEnd: (_) => ref.read(replanProvider)(),
          ),
          ListTile(title: const Text('Daily goal'), subtitle: Text(formatMinutes(p.dailyGoalMin))),
          Slider(value: p.dailyGoalMin.toDouble(), min: 15, max: 600, divisions: 39, label: formatMinutes(p.dailyGoalMin), onChanged: (v) => n.update((x) => x.copyWith(dailyGoalMin: v.round()))),
          ListTile(
            title: const Text('Session length'),
            trailing: DropdownButton<int>(
              value: [25, 30, 45, 50, 60, 90].contains(p.sessionMin) ? p.sessionMin : 45,
              items: [for (final m in [25, 30, 45, 50, 60, 90]) DropdownMenuItem(value: m, child: Text('$m min'))],
              onChanged: (v) => set((x) => x.copyWith(sessionMin: v), replan: true),
            ),
          ),
          ListTile(
            title: const Text('Break between sessions'),
            trailing: DropdownButton<int>(
              value: [5, 10, 15].contains(p.breakMin) ? p.breakMin : 10,
              items: [for (final m in [5, 10, 15]) DropdownMenuItem(value: m, child: Text('$m min'))],
              onChanged: (v) => set((x) => x.copyWith(breakMin: v), replan: true),
            ),
          ),
          ListTile(
            title: const Text('Study day starts at'),
            trailing: Text(formatClock(p.dayStartMin), style: Theme.of(context).textTheme.titleMedium),
            onTap: () async {
              final r = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p.dayStartMin ~/ 60, minute: p.dayStartMin % 60));
              if (r != null) await set((x) => x.copyWith(dayStartMin: r.hour * 60 + r.minute), replan: true);
            },
          ),
          const _Header('Timer'),
          SwitchListTile(
            title: const Text('Precise timer alarm'),
            subtitle: const Text('Uses an exact alarm if Android allows it. Otherwise the end alert may arrive up to a minute late. The timer itself is always exact.'),
            value: p.preciseTimer,
            onChanged: (v) => set((x) => x.copyWith(preciseTimer: v)),
          ),
          const _Header('Privacy & data'),
          FutureBuilder<bool>(
            future: ref.read(adServiceProvider).privacyOptionsRequired,
            builder: (_, s) => s.data == true
                ? ListTile(leading: const Icon(Icons.ads_click), title: const Text('Ad privacy choices'), onTap: () => ref.read(adServiceProvider).showPrivacyOptions())
                : const SizedBox.shrink(),
          ),
          ListTile(
            leading: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
            title: Text('Clear all data', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            subtitle: const Text('Deletes every subject, note, deck, quiz, PDF and setting on this phone.'),
            onTap: () async {
              if (!await confirm(context, title: 'Clear all data?', message: 'This cannot be undone. Make a backup first if you might want it back.', confirmLabel: 'Delete everything')) return;
              await _clearAll(ref);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _clearAll(WidgetRef ref) async {
    final db = ref.read(databaseProvider);
    await db.transaction(() async {
      await db.customStatement('PRAGMA defer_foreign_keys = ON');
      for (final t in db.allTables.toList().reversed) {
        await db.customStatement('DELETE FROM ${t.actualTableName}');
      }
    });
    final pdfDir = Directory(ref.read(fileStoreProvider).resolve('pdfs'));
    if (await pdfDir.exists()) await pdfDir.delete(recursive: true);
    final sp = ref.read(sharedPrefsProvider);
    await sp.clear();
    await ref.read(appPrefsProvider.notifier).update((_) => const AppPrefs());
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
  );
}

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(appPrefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Reminders are scheduled on your phone. Nothing is sent to a server.', style: Theme.of(context).textTheme.bodyMedium),
          ),
          for (final type in NotificationType.values)
            SwitchListTile(
              title: Text(type.label),
              value: p.notify(type),
              onChanged: (v) async {
                await ref.read(appPrefsProvider.notifier).update((x) => x.copyWith(notifications: {...x.notifications, type: v}));
                if (v) {
                  await ref.read(notificationsProvider).requestPermission();
                } else {
                  await ref.read(notificationsProvider).cancelType(type);
                }
              },
            ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Reminders arriving late?'),
            subtitle: const Text('Some phones (e.g. Xiaomi, Oppo, Vivo) stop background alarms. Allow "Autostart" and set battery to "No restrictions" for StudyOS in system settings.'),
          ),
        ],
      ),
    );
  }
}

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});
  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } on BackupException catch (e) {
      if (mounted) showSnack(context, e.message);
    } catch (e) {
      if (mounted) showSnack(context, 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = ref.read(backupServiceProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('StudyOS keeps everything on this phone. A backup is a single ZIP file with all your subjects, notes, flashcards, quizzes, PDFs and history. Save it to Google Drive, email or a computer.'),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final dir = await getTemporaryDirectory();
                    final file = await svc.createBackup(dir.path);
                    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], subject: 'StudyOS backup'));
                  }),
            icon: const Icon(Icons.ios_share),
            label: const Text('Create & share backup'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                    final path = picked.singleOrNull?.path;
                    if (path == null || !context.mounted) return;
                    if (!await confirm(context, title: 'Restore this backup?', message: 'Everything currently in StudyOS is replaced by the backup.', confirmLabel: 'Restore')) return;
                    await svc.restore(File(path));
                    ref.invalidate(appPrefsProvider);
                    await ref.read(replanProvider)();
                    if (context.mounted) showSnack(context, 'Backup restored.');
                  }),
            icon: const Icon(Icons.restore),
            label: const Text('Restore from backup'),
          ),
          if (_busy) const Padding(padding: EdgeInsets.all(24), child: loader),
        ],
      ),
    );
  }
}

class PremiumScreen extends ConsumerWidget {
  const PremiumScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(entitlementsProvider);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Premium')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Icon(Icons.workspace_premium, size: 56, color: t.colorScheme.primary),
          const SizedBox(height: 12),
          Text('StudyOS is free', style: t.textTheme.headlineSmall, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          const Text('Everything you need to plan and study is included. A paid upgrade may come later. It isn\'t available yet, and nothing in the app can be bought today.', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Free includes', style: t.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text('• Up to ${e.maxSubjects} subjects, ${e.maxDecks} flashcard decks and ${e.maxPdfs} PDFs\n• Smart planner, Pomodoro, notes, quizzes, exams\n• ${e.analyticsDays} days of analytics\n• Backup & restore'),
                const SizedBox(height: 16),
                Text('Planned for premium', style: t.textTheme.titleMedium),
                const SizedBox(height: 8),
                const Text('• Unlimited subjects, decks and PDFs\n• All-time analytics and study heatmap\n• Extra themes\n• No ads'),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy')),
    body: const SingleChildScrollView(
      padding: EdgeInsets.all(20),
      child: Text(
        'Your study data stays on your phone.\n\n'
        'StudyOS has no account and no server. Subjects, notes, flashcards, quizzes, PDFs, plans and statistics are stored only in the app\'s private storage. Nothing is uploaded.\n\n'
        'Ads: the free version shows ads from Google AdMob. Google may use your device\'s advertising ID to show and measure ads. In regions that require it you are asked for consent first, and you can change your choice under Settings → Ad privacy choices.\n\n'
        'Backups: a backup file is created only when you ask, and you choose where to save or send it.\n\n'
        'Notifications are scheduled locally on the device.\n\n'
        'Deleting data: use Settings → Clear all data, or uninstall the app.',
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' show FlutterQuillLocalizations;
import 'package:pdfrx/pdfrx.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/ads/ad_service.dart';
import 'core/prefs/app_prefs.dart';
import 'core/providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'data/db/app_database.dart';
import 'data/notifications/notification_scheduler.dart';
import 'data/repositories/study_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final sp = await SharedPreferences.getInstance();
  final docs = await getApplicationDocumentsDirectory();
  final db = AppDatabase();
  await pdfrxFlutterInitialize();

  final prefs = AppPrefs.read(sp);
  await prefs.copyWith(sessionsLaunched: prefs.sessionsLaunched + 1).write(sp);

  // Ads are optional: missing config, denied consent or init failure → NoopAdService.
  final adConfig = AdConfig.resolve();
  final AdService ads = adConfig == null ? const NoopAdService() : AdMobService(adConfig, firstSession: prefs.sessionsLaunched == 0);

  final notifications = LocalNotificationScheduler(enabled: (t) => AppPrefs.read(sp).notify(t));

  runApp(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(sp),
        databaseProvider.overrideWithValue(db),
        appDirProvider.overrideWithValue(docs.path),
        adServiceProvider.overrideWithValue(ads),
        notificationsProvider.overrideWithValue(notifications),
      ],
      child: const StudyOSApp(),
    ),
  );

  // Non-blocking startup chores.
  notifications.init();
  ads.init();
  StudyRepository(db).purgeDeleted();
}

class StudyOSApp extends ConsumerWidget {
  const StudyOSApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appPrefsProvider.select((p) => p.themeMode));
    return MaterialApp.router(
      title: 'StudyOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      routerConfig: ref.watch(routerProvider),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FlutterQuillLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
    );
  }
}

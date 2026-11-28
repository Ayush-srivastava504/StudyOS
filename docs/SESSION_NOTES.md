# StudyOS — session handoff (29 Nov 2026)

- Repo: github.com/Ayush-srivastava504/StudyOS (public). Build in the cloud: Actions → Build Android → Run workflow (tick "aab"). Secrets: KEYSTORE_BASE64, KEYSTORE_PASSWORD, KEY_PASSWORD, KEY_ALIAS.
- compileSdk set to 37 (flutter_local_notifications 23 needs it; `android.suppressUnsupportedCompileSdk=37`), targetSdk unchanged. R8 keep rules in android/app/proguard-rules.pro.
- Run 46199480604: signed APK + AAB in build/cloud/. Installed on phone RZGYC13J23J, launches with no crash. Manual feature test still to do.

---
# StudyOS — session handoff (21 Nov 2026)

## Status
v1.0 code is complete and verified on the desktop test runner: `flutter analyze` clean, **48 tests pass**
(32 engine, 13 repository, 3 widget smoke). Not yet run on a phone or emulator; no APK/AAB built yet.

## Done
- Flutter project (Android only, applicationId `com.studyos.studyos` — change before first Play upload).
- Engines `lib/domain/engines/`: timetable_generator, sm2_scheduler, pomodoro_machine, streak_calculator, quiz_scorer, extractive_summarizer, question_drafter.
- Core `lib/core/`: clock, ids, theme, prefs, ads (4 min / 4 per day, none in first session), entitlements (8 subjects / 20 decks / 10 PDFs), providers, go_router with 5-tab shell (Home, Planner, Subjects, Focus, Profile) + full-screen routes.
- Data `lib/data/`: Drift DB (FTS5 notes search, soft delete), repositories, notification scheduler, file store, ZIP backup/restore.
- Features `lib/features/`: onboarding, dashboard, subjects/syllabus, planner, notes (Quill), flashcards, quizzes, focus/Pomodoro, exams, PDF assistant (pdfrx), analytics (fl_chart), settings/profile/backup/premium/privacy.
- `test/widget/app_smoke_test.dart`: boots the real app on an in-memory DB; onboarding Skip → Home; every tab and profile page; every detail screen with seeded data (subject, exam, exam edit, note editor, deck, review, quiz editor, quiz play).

## Fixed 21 Nov
- `pdf_screens.dart`: file_picker 13 removed `PlatformFile.size`; now `await file.length()`.
- All `FloatingActionButton`s now use `heroTag: null`. Planner/Subjects/Exams FABs live in the same shell route, so opening any full-screen route threw "multiple heroes share the same tag".

## Done 27 Nov (release prep)
- Manifest: label "StudyOS", INTERNET/NETWORK_STATE/POST_NOTIFICATIONS/RECEIVE_BOOT_COMPLETED/SCHEDULE_EXACT_ALARM, AdMob APPLICATION_ID meta-data (was missing = crash on launch), flutter_local_notifications receivers.
- build.gradle.kts: key.properties signing (falls back to debug), `-PADMOB_APP_ID` placeholder (defaults to Google test ID), core library desugaring.
- Upload keystore: D:\keys\studyos-upload.jks, passwords in D:\keys\studyos-upload-PASSWORDS.txt, android/key.properties points at it. BACK THESE UP.
- First `flutter build apk --release` was killed by low system RAM before producing output. Not built yet.

## Next
1. Run on an emulator or phone (`flutter run`) and click through: notifications permission, PDF import + text extraction, Quill editor autosave, Pomodoro surviving app background/kill, backup export → restore.
2. App icon + splash, change applicationId, signing key (reuse the Outfitly keystore approach), AdMob IDs via `--dart-define`.
3. Release AAB (`flutter build appbundle`). Needs ~3 GB free RAM; close Chrome first.

## Gotchas
- Code-gen: `D:\flutter\bin\dart.bat run build_runner build`.
- Run one flutter test process at a time. RAM is tight (7.7 GB, often <0.5 GB free).
- Widget tests: don't use `tester.runAsync` with the in-memory drift DB (it hangs). Start the future, then pump frames until it finishes (see `detail screens` test). Don't use `pumpAndSettle` either (looping animations); the test's `settle()` pumps 10 fixed frames.

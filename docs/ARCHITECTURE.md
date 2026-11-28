# StudyOS — Architecture & Build Plan

**Smart Study Planner & Student Productivity Platform** · Flutter · Android-first · Offline-first · v1.0 plan
Prepared 19 Nov 2026 · Target toolchain: Flutter 3.47 stable, Android SDK 36 (both verified on the build machine)

---

## 1. Goals and hard constraints

| Constraint | How the design meets it |
|---|---|
| Zero recurring cost | No backend, no Firebase, no paid or cloud AI. |
| Offline-first | Drift/SQLite, local files and local notifications. Only ads need the network. |
| No login | One local student profile. |
| Honest features | No "AI doubt solver". A `StudyAssistant` interface exists for a future on-device model, but v1.0 ships only deterministic tools (extractive summary, question drafting). |
| Never lose student data | Autosave, soft delete, backup/restore and a persisted timer state. |
| No fake premium | The `Entitlements` interface returns *free* until Play Billing is integrated. |

---

## 2. Feature checklist

### 2.1 Must ship in v1.0
- [ ] Onboarding: name (optional), education level, subjects, exam dates, daily hours, preferred session length, goals; skippable
- [ ] Dashboard: greeting, today's schedule, goal progress ring, sessions done, pending tasks, next exams, streak, quick actions, motivational message (local list)
- [ ] Subjects → Chapters → Topics with color, difficulty, importance and completion %
- [ ] Tasks: deadline, priority, estimated minutes, complete, reschedule; day/week/month views
- [ ] **Timetable generator** with plain-language explanation; re-plans on completion or delay
- [ ] Notes: rich text (headings, lists, highlight), tags, favorites, full-text search, autosave
- [ ] Flashcards: decks, flip animation, **SM-2 spaced repetition**, review history, accuracy
- [ ] Quizzes: MCQ and true/false, user-authored, timed, scoring, explanations, review of mistakes, history
- [ ] Pomodoro: 25/5, 50/10 and custom presets, long breaks, pause/resume, survives backgrounding and process death, end notification
- [ ] Exams: countdown, syllabus completion (linked topics), revision checklist, reminders, history
- [ ] Analytics: real data only (hours, subject split, streak, flashcard accuracy, quiz scores, focus stats, consistency)
- [ ] PDF: import, view, text search, bookmarks, extract text to a note, extractive summary, draft questions from text
- [ ] Notifications: study, exam, deadline, daily, flashcard due; per-type toggles
- [ ] Settings: theme, backup/restore (ZIP), notification preferences, privacy, clear data
- [ ] AdMob + UMP consent, capped; never during focus, quiz or editing

### 2.2 Deferred to v1.1+
- OCR for scanned PDFs (ML Kit on-device text recognition is free but not open-source; add it as an opt-in module)
- PDF annotation highlights written into the file (v1.0 stores highlights as bookmarks with a text snippet)
- On-device LLM via the `StudyAssistant` interface
- Play Billing subscriptions, home-screen widgets, extra themes

---

## 3. High-level architecture

```
┌────────────────────────────── Presentation (features/*) ──────────────────────────────┐
│ Screens/widgets ──watch──▶ Riverpod Notifiers (UI state)                                 │
└──────────────────────────────────────────┬─────────────────────────────────────────────┘
┌──────────────────────────────── Domain (pure Dart) ──────────────────────────────────┐
│ Entities · Repository interfaces                                                        │
│ Engines: TimetableGenerator · Sm2Scheduler · QuizScorer · StreakCalculator             │
│          PomodoroStateMachine · ExtractiveSummarizer · QuestionDrafter                  │
└──────────────────────────────────────────┬─────────────────────────────────────────────┘
┌──────────────────────────────────── Data ────────────────────────────────────────────┐
│ Drift DB + DAOs + FTS5 search    FileStore (PDFs, note attachments)    PrefsStore         │
│ NotificationScheduler (flutter_local_notifications)   BackupService (ZIP)                │
└──────────────────────────────────────────────────────────────────────────────────────┘
 core/: router · theme · AdService · Entitlements · Clock (injectable for tests) · Result<T>
```

**Key principle:** every engine is pure Dart and takes an injectable `Clock`, so the planner, SM-2, streak and timer logic are deterministic in tests.

---

## 4. Folder structure

```
lib/
  main.dart  app.dart
  core/       router/ theme/ ads/ premium/ clock.dart result.dart logger.dart
  domain/
    entities/      Subject, Chapter, Topic, Task, StudySession, Note, Deck, Card, Review,
                   Quiz, Question, QuizAttempt, Exam, FocusSession, PdfDoc, Bookmark
    repositories/  (abstract)
    engines/       timetable_generator.dart  sm2_scheduler.dart  quiz_scorer.dart
                   streak_calculator.dart  pomodoro_machine.dart
                   extractive_summarizer.dart  question_drafter.dart
    assistant/     study_assistant.dart  (interface + NoopAssistant)
  data/
    db/ app_database.dart  tables/  daos/  migrations/
    repositories/  files/file_store.dart  backup/backup_service.dart
    notifications/notification_scheduler.dart
  features/
    onboarding/ dashboard/ planner/ subjects/ notes/ flashcards/ quizzes/
    pomodoro/ exams/ pdf_assistant/ analytics/ notifications/ premium/ ads/ settings/
  shared/widgets/  ProgressRing, EmptyState, ErrorView, SubjectChip, ConfirmDialog
test/  integration_test/
```

---

## 5. Navigation

| Tab | Root | Children |
|---|---|---|
| Home | `/home` | `/home/exams`, `/home/exams/:id` |
| Planner | `/planner` | `/planner/task/:id`, `/planner/generate` |
| Subjects | `/subjects` | `/subjects/:id`, `/notes/:id`, `/decks/:id`, `/decks/:id/review`, `/quizzes/:id`, `/quizzes/:id/play`, `/pdfs/:id` |
| Focus | `/focus` | `/focus/history` |
| Profile | `/profile` | `/profile/analytics`, `/profile/settings`, `/profile/backup`, `/profile/notifications`, `/profile/premium` |

The routes use `StatefulShellRoute.indexedStack`. Full-screen flows (review, quiz play, note editor) are pushed on the root navigator, which hides the nav bar and the banner. Leaving an in-progress quiz asks for confirmation.

---

## 6. Data model (Drift / SQLite)

```
subjects        id, name, color, difficulty(1-5), created_at, archived
chapters        id, subject_id FK, title, order
topics          id, chapter_id FK, title, importance(1-3), est_minutes, status(todo|learning|done), done_at
tasks           id, subject_id?, topic_id?, title, priority(1-3), due_date?, est_minutes,
                status(pending|done|skipped), scheduled_date?, completed_at?
plan_blocks     id, date, start_min, end_min, subject_id, topic_id?, task_id?, kind(study|break),
                plan_version, reason TEXT          -- explanation shown to the user
study_sessions  id, subject_id?, started_at, ended_at, minutes, source(pomodoro|manual)
notes           id, subject_id?, title, delta_json (Quill), plain_text, tags, is_favorite, updated_at
notes_fts       FTS5(title, plain_text) contentless, kept in sync by triggers
decks           id, subject_id?, name
cards           id, deck_id, front, back, ease REAL=2.5, interval_days INT=0, reps INT=0,
                lapses INT=0, due_at, last_reviewed_at?
reviews         id, card_id, reviewed_at, grade(0-5), prev_interval, new_interval
quizzes         id, subject_id?, title, time_limit_sec?
questions       id, quiz_id, type(mcq|tf), prompt, options_json, correct_index, explanation?
quiz_attempts   id, quiz_id, started_at, finished_at, score, total, answers_json
exams           id, subject_id, title, at DATETIME, notes?, is_done
exam_topics     exam_id, topic_id                  -- syllabus completion = done/total
exam_checklist  id, exam_id, text, checked
focus_sessions  id, preset, phase, planned_sec, actual_sec, started_at, ended_at, completed
pdf_docs        id, title, file_path, pages, imported_at, last_page
pdf_bookmarks   id, pdf_id, page, snippet?, note?
```

Every user-content table carries `deleted_at` for soft delete and undo. Indexes are on all foreign keys plus `tasks(scheduled_date,status)`, `cards(due_at)`, `study_sessions(started_at)` and `exams(at)`.

---

## 7. Engines

### 7.1 Timetable generator (deterministic, explainable)
**Inputs:** the next N days (default 7), daily available minutes (per weekday), preferred session length *S* (e.g. 45), break length *B* (e.g. 10), pending topics and tasks with estimates, subject difficulty *d*, topic importance *i*, exam dates, and fixed tasks with due dates.

**Algorithm**
1. **Demand per subject:** `remaining_minutes = Σ est_minutes of unfinished topics/tasks`.
2. **Priority weight per subject on day t:**
   `w = (1 + 0.25·(d−3)) × (1 + 0.3·(i_avg−2)) × urgency`, where
   `urgency = 1 + 6 / max(1, days_until_exam)` (grows as the exam approaches; it is 1 when there is no exam).
3. **Daily capacity:** `slots = floor(avail / (S + B))`. The final break is trimmed.
4. **Allocation:** fill slots by *largest weighted remaining demand*, with no more than 2 consecutive slots of the same subject (interleaving). Items with due dates are placed first, earliest deadline first.
5. **Exam guard:** the day before an exam, 50% of slots are reserved for that subject's unfinished topics, and the rest is revision.
6. **Feasibility:** if demand exceeds capacity before an exam, report it rather than overfill: *"Physics needs ~6 h more than you have before 12 Dec. Increase daily hours or mark lower-importance topics optional."*
7. **Output:** `plan_blocks` with a `reason` per block, e.g. *"Chemistry — exam in 3 days, difficulty 4/5."*
8. **Re-plan:** completing, skipping or delaying a task regenerates **from today onward only**. Past blocks are history and never change. Manual edits are pinned (`locked=true`) and the generator plans around them.

Overlap-free by construction: blocks are laid out sequentially from the day's start time.

### 7.2 SM-2 scheduler
```
grade q ∈ {0..5}  (UI: Again=1, Hard=3, Good=4, Easy=5)
if q < 3: reps=0; interval=1; lapses++
else:     reps++; interval = reps==1 ? 1 : reps==2 ? 6 : round(interval × ease)
ease = max(1.3, ease + 0.1 − (5−q)·(0.08 + (5−q)·0.02))
due_at = today + interval days
```
Every review writes a `reviews` row, and accuracy is the share of grades ≥ 3. The "difficult" flag is `lapses ≥ 3 || ease < 1.8`.

### 7.3 Pomodoro state machine (background-safe)
- States: `idle → focus → shortBreak|longBreak → focus … → done`, plus `paused`.
- **The timer is never kept as a ticking counter.** Persist `{phase, phaseEndsAt (wall-clock), pausedRemaining?}` to prefs on every transition. Remaining time is always `phaseEndsAt − now`.
- On start or resume, schedule a local notification at `phaseEndsAt`. Cancel it on pause or reset.
- On app resume or cold start, rehydrate. If `now ≥ phaseEndsAt`, the phase completed while away: log the session and advance.
- No foreground service is needed. That avoids Android 14 foreground-service type restrictions and battery-policy problems.

### 7.4 Streak and consistency
- A day counts if study minutes ≥ 15 or ≥ 1 task was completed. The streak is consecutive counted days ending today or yesterday.
- Consistency = counted days in the last 28 ÷ 28.

### 7.5 PDF assistant (local text processing)
- **Viewer and text:** `pdfrx` (PDFium-based, BSD) provides rendering, text extraction per page and search.
- **Extractive summary:** split into sentences, then score each with TF-IDF against the document, plus position (first sentences of sections) and length penalties. Pick the top *k* (default 5 or 10% of sentences) and return them in original order. It is clearly labeled *"Key sentences (automatic extract)"*, not an AI summary.
- **Question drafting:** cloze cards from sentences containing definitions (`X is …`, `X refers to …`) or high-TF-IDF terms. They become **editable drafts** the user approves before they enter a deck.
- Large PDFs: text is extracted lazily per page in an isolate, cached in the DB, and capped at 50 MB per import with a warning.

---

## 8. Notifications

- `flutter_local_notifications` + `timezone` (`flutter_timezone` for the device zone).
- Channels: Focus timer, Study reminders, Exams, Deadlines, Flashcards. The user toggles each in Settings.
- Android 13+: request `POST_NOTIFICATIONS` at the first meaningful moment (starting a timer or adding an exam), not on launch. If it's denied, the app still works and the timer still shows in-app.
- Use **inexact** scheduling (`AndroidScheduleMode.inexactAllowWhileIdle`) for reminders. The Pomodoro end alarm uses exact scheduling only if `SCHEDULE_EXACT_ALARM` is granted; otherwise it falls back to inexact, which is accurate to within about a minute. This avoids Play's exact-alarm policy review.
- Re-register all schedules after reboot (`RECEIVE_BOOT_COMPLETED`) and after a backup is restored.

---

## 9. Monetization architecture

**Ads** (`google_mobile_ads` + UMP consent), behind an `AdService` interface with a `NoopAdService` fallback:
- Banners: Dashboard bottom, Subjects list, Analytics, Exams list.
- Interstitials only after finishing a flashcard review or quiz result screen, or when leaving Analytics. Capped at 1 per 4 min and 4 per day, never in the first session.
- **Never** during an active focus phase, a quiz in progress, the note editor or the PDF reader.
- Debug uses Google test IDs. Release IDs are injected via `--dart-define`.

**Premium (future billing):** `FreeEntitlements` limits of 8 subjects, 20 decks, 10 PDFs and basic analytics (30 days). Premium adds unlimited content, advanced analytics (heatmap, all-time), extra themes and multi-exam revision planning. There is no purchase UI until `in_app_purchase` is wired up and tested.

---

## 10. Packages (free / OSS-compatible)

| Purpose | Package | License |
|---|---|---|
| State | `flutter_riverpod`, `riverpod_annotation`, `riverpod_generator` | MIT |
| Routing | `go_router` | BSD-3 |
| DB | `drift`, `drift_flutter`, `sqlite3_flutter_libs` (FTS5 included), `drift_dev` | MIT |
| Prefs | `shared_preferences` | BSD-3 |
| Rich text | `flutter_quill` | MIT |
| PDF | `pdfrx` | BSD-3 (PDFium: BSD/Apache) |
| Files | `file_picker`, `path_provider`, `archive`, `share_plus` | MIT / BSD |
| Notifications | `flutter_local_notifications`, `timezone`, `flutter_timezone` | BSD / MIT |
| Charts | `fl_chart` | MIT |
| Calendar | `table_calendar` | Apache-2.0 |
| Ads | `google_mobile_ads` | Apache-2.0 (SDK under Google terms) |
| Utils | `uuid`, `intl`, `collection`, `freezed` | MIT / BSD |
| Dev | `build_runner`, `flutter_launcher_icons`, `flutter_native_splash`, `mocktail` | MIT / BSD |

**Avoid:** `syncfusion_flutter_pdfviewer` (commercial license) and any package that calls a cloud AI.

---

## 11. UI/UX system

- **Look:** calm productivity. Soft off-white (#F7F7FB) and deep slate (#0F1117) backgrounds, with an indigo accent (#4F46E5). Subjects get colors from a curated 12-color palette checked for contrast in both themes.
- **Type:** *Inter* (bundled), large numerals for the timer and countdowns.
- **Signature components:** progress ring (goal and syllabus), timeline of today's blocks, flip card with a 3D rotation, exam countdown cards that turn amber within 7 days and red within 2.
- **Rules:** one primary action per screen, no more than 5 dashboard cards, and loading, empty and error states everywhere. Confirm before destructive actions, with 5 s undo for deletions.
- **Accessibility:** 48 dp targets, semantics on rings and charts (spoken values), text scaling to 200%, and the timer readable by TalkBack.

---

## 12. Permissions audit

| Permission | Purpose | When requested |
|---|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | Ads only | Install time (normal permissions) |
| `AD_ID` | Added by the Ads SDK | Declared in data safety |
| `POST_NOTIFICATIONS` (13+) | Reminders, timer end | In context, on first use |
| `RECEIVE_BOOT_COMPLETED` | Restore schedules | Normal permission |
| `SCHEDULE_EXACT_ALARM` | Optional, timer precision | Only if the user enables "precise timer"; has a fallback |
| Storage | Not needed | `file_picker` (SAF) copies PDFs into app storage |

---

## 13. Testing plan

| Area | Key cases |
|---|---|
| Timetable | Respects daily cap; no overlaps; exam proximity raises share; difficulty raises share; infeasible plan returns a warning; re-plan only touches future blocks; locked blocks are kept |
| SM-2 | Known sequences (q=5,5,5 → 1, 6, 15 days); lapse resets; ease floor of 1.3 |
| Quiz | Scoring, time-out auto-submit, review of wrong answers, history persisted |
| Pomodoro | Pause/resume math; background past end → auto-advance; cold-start rehydration; long break after 4 cycles (fake clock) |
| Streak | Gaps, timezone midnight edges, "yesterday" grace |
| Summarizer | Deterministic output; order preserved; empty and huge text |
| DB | CRUD, cascades, FTS sync, migrations |
| Notifications | Scheduler calls (mocked plugin), toggles respected, reschedule after restore |
| Backup | Round-trip equality incl. PDFs; corrupt or newer-schema files rejected with a clear message |
| Widget/Navigation | Onboarding skip, tab state, back from quiz confirms, empty states |
| Integration (emulator) | Onboard → add subject/topics → generate plan → complete a block via Pomodoro → dashboard updates → restart persists |

Exit criteria: all green, `flutter analyze` clean, no critical or high bugs, manual QA checklist signed off (dark mode, small screen, offline, permission denied, process kill mid-timer and mid-note).

---

## 14. Release pipeline

1. `applicationId com.<yourname>.studyos`, `minSdk 23`, `targetSdk` = the current Play requirement, `compileSdk 36`.
2. Upload keystore outside the repo; `key.properties` is git-ignored.
3. `flutter build appbundle --release --obfuscate --split-debug-info=build/symbols --dart-define=ADMOB_...`
4. Output: `build/app/outputs/bundle/release/app-release.aab`
5. Store: privacy policy, data safety (Ads device ID; study data stays on device), content rating (Everyone; target audience 13+ to avoid Families-policy ad restrictions; if you target under-13s you must use only certified ad networks with child-directed settings), screenshots, feature graphic.

> **Play Console:** new personal accounts need a **closed test with ≥ 12 testers for 14 days** before production. Start that clock as early as possible. It is a good fit for recruiting classmates.

---

## 15. One-day build schedule (10 h)

| Hour | Work | Done when |
|---|---|---|
| 1 | Project, packages, theme, router shell, full Drift schema | 5 tabs boot; DB opens |
| 2–3 | Subjects/chapters/topics, tasks, **TimetableGenerator** + tests, planner views | Plan generated with reasons |
| 4–5 | Notes (Quill + FTS), flashcards (SM-2 + tests), quizzes | Review and quiz loops complete |
| 6 | Pomodoro state machine + notifications, exams countdown | Timer survives kill/restart |
| 7 | PDF import/view/search/extract/summary, analytics charts | Real data charts |
| 8–9 | Backup, ads + consent, entitlements, test suite, emulator pass, fixes | All green |
| 10 | Icons, splash, signing, AAB, listing assets | AAB verified |

**Cut order if behind:** question drafting → PDF summary → monthly planner view → quiz timer → flashcard generation from notes. **Never cut** autosave, backup or timer persistence.

---

## 16. Risks

| Risk | Mitigation |
|---|---|
| Scope is roughly 2× Outfitly | Build StudyOS second, reusing Outfitly's core/ (theme, ads, entitlements, backup, Result) |
| OEM battery killers delay notifications | Timer correctness doesn't depend on notifications (wall-clock rehydration); in-app hint for Xiaomi/Oppo autostart |
| Quill delta corruption | Store `delta_json` plus `plain_text`; autosave debounced to 800 ms and on `AppLifecycleState.paused` |
| Large PDFs freeze the UI | Per-page lazy extraction in an isolate, size cap, progress UI |

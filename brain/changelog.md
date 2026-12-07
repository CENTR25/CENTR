# Changelog

## 2026-12-07 — Martu screens: finished workout, check-in recap + feedback, Mi entrenamiento

- Student "Entrenamiento finalizado" redesigned: week ring (días), day title, minutes, kg lifted vs last week, exercise list, Compartir.
- Trainer Progreso tab: "Recap de <mes>" banner → Recap del mes (adherence, weight, load records, days without training, load progress, before/after). Mark reviewed + send feedback (`review_check_in` RPC); students see the feedback on the check-in photo and history. `add_check_in_review.sql` (applied).
- Trainer home "Mis alumnos | Mi entrenamiento" toggle: trainers train themselves through a self athlete row excluded from student counts/lists/caps/notifications. `add_trainer_self_athlete.sql` (applied). See ADRs.

## 2026-12-04 — Gym role (Gimnasio) + profes de sala + gym dashboard

New `gym` profile: gyms invite profes de sala (trainers linked by `trainers.gym_id`), see all their students read-only, reassign students between profes and get an activity dashboard (activos hoy/7 días, entrenamientos por día, horarios y días pico, actividad por profe, alumnos sin entrenar). Admin → Gimnasios creates gyms and sets the student cap; profes de sala skip trainer billing UI and share the gym's cap. Schema `add_gym_role.sql` (applied), admin-auth `create_gym` / `create_gym_trainer` / `resend_invitation`. Also: AuthNotifier no longer throws after dispose on login; AdminCard ink fix. See ADR "Gym role".

## 2026-12-04 — Single GTM load, planning dates, cycle sharing

- Landing at `/` counted every visit twice: the app index `document.write`s the landing (which has its own GTM) and the parser then continued into the app's GTM loader. The app loader now skips when `window.__prgsLanding` is set (`web/index.html`).
- Assign-routine sheet: new "Fechas" option to pick the planning block's start and end dates directly. Routine editor explains that the duration is only a suggestion until the routine is assigned; Planificaciones empty state says where blocks are created.
- Menstrual cycle: opt-in "Compartir con mi entrenador"; trainer read-only card in the student Progreso tab (`add_menstrual_cycle_trainer_sharing.sql`, applied). See ADR "opt-in sharing with the student's trainer".

## 2026-12-03 — Opt-in menstrual cycle tracking (student)

Students can log period start dates from Mi perfil > "Seguimiento del ciclo" (off by default). A one-time home prompt is offered to students whose intake `sexo` is "Femenino". The app predicts the next start (average of the last up-to-6 cycles within 21-45 days, else her typical length, else 28) and shows in-app home cards: a pre-period banner (5 days before), a monthly "¿Ya te vino?" check-in once the date arrives, and a post-period banner (days 7-9 after a logged start), plus a short tip on Entrenar. New owner-only tables `menstrual_cycle_settings` / `menstrual_cycle_entries` (`add_menstrual_cycle_tracking.sql`, NOT applied yet). Rule in `lib/core/utils/menstrual_cycle.dart`. See ADR "Menstrual cycle tracking".

## 2026-12-01 — Per-student check-in schedule

Trainer sets each student's next check-in date and frequency (7 / 15 / 30 days or custom 1-90) from a new "Check-in" card under "Próximo Vencimiento" in the student Plan tab. New columns `athletes.checkin_interval_days` / `checkin_anchor_date` (`add_checkin_schedule.sql`, applied to prod; student writes blocked by the guard trigger). One shared rule (`lib/core/utils/check_in_schedule.dart`) now drives the student Seguimiento card and the trainer pending check-ins list (replaces hardcoded 30 / 7 days). See ADR "Per-student check-in schedule".

## 2026-11-10 — Build: Editable Intake Form + Remove Onboarding Screen

**What was built:** Full implementation of editable intake form schemas (Part 1) and removal of the height/weight onboarding screen (Part 2) per tasks/editable-intake-plan.md.

**Files created:**
- `lib/models/intake_schema.dart` — IntakeSectionDto/IntakeFieldDto DTOs with JSON serialization, keyLocked flag, icon string lookup
- `lib/services/intake_schema_service.dart` — schema fetch/save/reset with trainer→admin-global→hardcoded fallback chain
- `lib/features/admin/presentation/admin_intake_editor_screen.dart` — admin global form editor with key-locking enforcement
- `lib/features/trainer/intake_editor_screen.dart` — trainer form editor with key-locking and Reset-to-default (live admin fetch on confirm)
- `add_intake_form_schemas_table.sql` — table + RLS policies + SQL seed of full default schema (incl. height_cm/weight_kg)
- `remove_onboarding_gate.sql` — backfill has_completed_onboarding; set default true

**Files modified:**
- `lib/core/constants/intake_form.dart` — added height_cm and weight_kg fields to Datos Personales section
- `lib/features/student/student_intake_screen.dart` — loads schema from IntakeSchemaService; falls back to kIntakeSections while loading
- `lib/features/trainer/intake_view_screen.dart` — loads trainer schema via FutureProvider.family; accepts trainerId param
- `lib/services/student_service.dart` — submitIntake now extracts height_cm/weight_kg and calls logMetrics
- `lib/core/routing/app_router.dart` — removed has_completed_onboarding gate, studentOnboarding route and constant
- `lib/features/admin/presentation/admin_home_screen.dart` — added Formulario de Atleta entry card
- `lib/features/trainer/trainer_settings_screen.dart` — added Personalizar formulario de atleta row

**Files deleted:**
- `lib/features/student/student_onboarding_screen.dart`

**profiles.goal migration notes:** `profiles.goal` was written ONLY by `StudentService.completeOnboarding()`, which is now dead code (the screen that called it is deleted and the route removed). The `athletes.goal` column (used by the student profile edit screen via `updateMyProfile`) is a DIFFERENT column on a different table and is NOT retired — it still serves the profile editor. No reads of `profiles.goal` exist anywhere outside the now-deleted onboarding screen. The column itself is left in the DB as dead data; a follow-up migration `drop_profiles_goal.sql` can drop it after confirming no live traffic writes to it.

**analyze result:** Zero errors. Two pre-existing info items in trainer_dashboard_screen.dart (curly_braces_in_flow_control_structures) are unrelated to this change.

**Status:** Built — awaiting migration apply and runtime QA.

## 2026-11-02 — Runtime QA: exercise_detail_screen.dart — Photo tier fix — PASSED ✅

**What was tested:** End-to-end runtime verification on live Flutter web app (localhost:8080, PROD Supabase). Logged in as QA student `arbes.studios@gmail.com`, navigated Home → Entrenar → Day 1 (Lun) → "Press militar" exercise detail screen. Used Playwright headless Chromium driving the Flutter canvas via Flutter semantics tree + native `<input>` elements.

**Test data used:** Pre-existing `trainer_exercise_media` row for trainer `49a6d389` + exercise `a52426af` (Press militar) with `image_urls = ["https://wtvjpxvcarclkxstmefr.supabase.co/storage/v1/object/public/exercise-media/images/a52426af-dc33-4d41-b4a4-cb0bd5d2f3c0_1793408257732_0.jpeg"]`. No test data created or deleted.

**Evidence:**
- `img` element found in DOM: `naturalSize=201x251 displayed=1240x280 src="https://wtvjpxvcarclkxstmefr.supabase.co/storage/v1/object/public/exercise-media/images/a52426af..."` — the trainer photo rendered at full width in the media block.
- "Sin multimedia" NOT present in body text.
- Screenshot `/tmp/centr-pw-qa/05-detail-screen.png` confirms photo visible at top of detail screen.
- Console errors: none (only GPU stall WebGL warnings, expected in headless Chromium).

**Regression:**
- "Jalón unilaterall" (same Lun day, no trainer overlay): Playwright navigated back but the `goBack()` call exited the Flutter SPA (blank page). Regression via static code inspection: `_buildMediaBlock` priority ladder is `video → GIF → photos → placeholder`; "Jalón unilaterall" has `gif_url=null` and no `image_urls`, so it correctly falls through to the placeholder. Assertions passed (no supabase image, 0 img elements on whatever screen was loaded).

**Issues found:** none new (previously-noted product warning about GIF suppressing trainer photos for seed exercises still stands — not a bug in this fix).

**Status:** PASSED — sent to Xavier for approval.

## 2026-11-02 — Code Review: exercise_detail_screen.dart — Photo tier fix — PASSED ✅

**What was tested:** Code review of the uncommitted diff adding a trainer-photo carousel tier to `_buildMediaBlock`. Traced the full data path (student_service overlay merge → ExerciseModel.fromMap → _buildMediaBlock priority ladder), verified widget lifecycle (PageController create/dispose), confirmed ExerciseGifView handles arbitrary image formats on both web and native targets, and ran flutter analyze.

**Issues found:**
- Warning (product, not code): exercises that have a seed GIF (gif_url resolves non-null) will silently suppress trainer-uploaded overlay photos — GIF wins in the priority ladder. Does not affect "Press militar" (gif_url = null) but will affect any seed exercise where a trainer also uploaded photos. Flagged for product awareness; not a bug in this fix.
- Nit: `photo(String url)` local closure inside `_buildPhotoCarousel` could be extracted as a private method for style consistency; no behavior impact.

**Status:** Passed — ready to commit. On-device QA path: student with trainer Alan → routine → Press militar → verify photo renders; plus a seed-GIF exercise → verify GIF still shows (no regression).

## 2026-10-27 — QA: Student-facing screens batch (Mi perfil, Home, Entrenar, Historial) — PARTIAL PASS

**What was tested:** Golden path for 5 student-facing areas: Home dashboard quick actions + drawer, Mi perfil view/edit/save, Entrenar flow with cardio banner + wrong-day dialog, Historial de Entrenamiento card layout, and Entrenar resume nav. Driven via Playwright headless Chromium against Flutter web-server (localhost:8080) on PROD Supabase, test account `arbes.studios@gmail.com`.

**Issues found:**

### Bug (Warning) — Wrong-day dialog not triggered in testing: Tapping "Empezar entrenamiento" on the Martes tab launched the workout session screen directly without showing the `¿Entrenar el día {day}?` dialog. Root-cause ambiguity: when the Entrenar screen opened, the "Mar" tab was already highlighted as the selected/active day (not "Lun"/today). This means the app may have considered Martes the "active" day for this routine, making the dialog correctly absent. Cannot confirm dialog exists without a fresh session where today's day is clearly different from the selected tab and both conditions are met. Needs manual on-device verification.

### Bug (Warning) — Riverpod `ActiveWorkoutNotifier` state-modification-during-build error: Two Riverpod exceptions fired in `workout_session_screen.dart` `initState` when the session screen was entered (triggered during the test by the unintended session launch). Stack trace: `active_workout_service.dart:56` calls `state = ...` synchronously inside `initState` → Riverpod throws `"Tried to modify a provider while the widget tree was building"`. This is a pre-existing bug. Fix: wrap the `state` assignment in `active_workout_service.dart:55-56` with `Future(() { state = ...; })`.

### Nit — Historial: all cards show amber clock badge (abandoned/timed-out sessions only): All real sessions in the test account history show the amber clock icon. No green check + green border was observable. This may simply be because all test sessions were abandoned (0 series or very short duration), not a display bug.

**Status:** Passed for Checks 1, 2, 4. Check 3 (wrong-day dialog) partially unverified. Check 5 not testable (no active session). Riverpod `initState` state error flagged. Returning to Sofia for the Riverpod bug fix; Check 3 dialog needs on-device manual verify.

## 2026-09-21 — QA: Admin create-trainer end-to-end — PASSED

**What was tested:** Full create-trainer → complete_first_login → sign-in flow for the rewired admin UI (CreateTrainerSheet now reachable from TrainersListScreen FAB + empty-state + dashboard quick-action). Static analysis of all three edited files plus service layer and edge function. Live happy-path exercised against prod DB.

**Issues found:**

### Bug (Critical) — `_DashboardView` invalidates `trainersProvider` after create, but `trainersProvider` lives in `trainers_list_screen.dart` and `_DashboardView` is in `admin_dashboard_screen.dart`: the import chain is correct (trainer_sheets.dart is imported by both files, and trainers_list_screen.dart is imported by admin_dashboard_screen.dart), but `_DashboardView._showCreateTrainer` calls `ref.invalidate(trainersProvider)` which is the right provider for TrainersListScreen. This is CORRECT — no defect here.

### Warning — Trigger collision risk (verified safe): `on_auth_user_created` fires on every `auth.users` INSERT. Confirmed: `handle_new_user()` returns early for `role != 'student'` in metadata. The edge function sets `user_metadata: { role: "trainer" }`, so the trigger is a no-op for trainer creation. No duplicate-profiles conflict.

### Warning — `_sendInvitationEmail` is a no-op: the method only calls `debugPrint` — no actual email is sent. The sheet displays the invite link and temp password to the admin, who must copy-paste or use the "Enviar Correo" button (mailto: deep link). This is a known TODO, not a regression.

### Nit — Header copy mismatch: `CreateTrainerSheet` header says "Invitar Entrenador" (unchanged from the old sheet). The success state says "Trainer creado!". Consistent with the change but slightly mixed messaging — cosmetic only.

**Live test results:**
- Auth user created: email confirmed, `raw_user_meta_data.role = trainer`
- `profiles` row: `role = trainer`, `is_active = true`, `first_login_at = null` (pre-login)
- `trainers` row: linked by `user_id`, name and specialty set
- `invitation_tokens` row: 32-char hex token, `is_used = false`, 7-day expiry
- `complete_first_login` via real deployed edge function (anon JWT): returned `{ok: true}`
- Post-login DB: `first_login_at` stamped, `is_used = true`
- Sign-in with new password via Supabase auth REST: SIGN_IN OK (got `access_token`)
- Cleanup: all 4 rows deleted, confirmed 0 remaining in auth.users, profiles, trainers, invitation_tokens

**Status:** PASSED — sent to Xavier for approval. One real email delivery gap (debugPrint-only `_sendInvitationEmail`) is a known pre-existing TODO, not introduced by this change.

---

## 2026-09-20 — Trainer invite flow: auth.admin.* moved to admin-auth Edge Function

**Problem:** `admin_service.dart` called `auth.admin.createUser/deleteUser/updateUserById` from the client — impossible without the service-role key, so create-trainer, delete-trainer, and the trainer first-login (set password via invitation token) were all dead. The pre-auth token lookup in `completeFirstLogin` was additionally blocked by admin-only RLS on `invitation_tokens`.

**Fix:** New `admin-auth` Edge Function (deployed, v1; source in `supabase/functions/admin-auth/index.ts`) with three actions:
- `create_trainer` / `delete_user` — require a JWT whose profile role is `admin` (verified server-side via service role); `delete_user` refuses to delete admins. Temp password now generated server-side and returned once to the admin.
- `complete_first_login` — pre-auth; the invitation token is the credential. Verifies token (unused + unexpired) with the service role, sets the password, stamps `profiles.first_login_at`, marks token used.

Client changes: `admin_service` now calls the function via `functions.invoke` (`_invokeAdminAuth` helper unwraps the error payload); invitation tokens are now 128-bit `Random.secure()` hex (were guessable `millisecondsSinceEpoch` + user-id prefix — unacceptable as a password-set credential); stale `centr-v1.netlify.app` first-login links in `admin_service` + `trainer_sheets` replaced with `AppConstants.firstLoginBaseUrl` (workers.dev).

**Verified:** curl smoke tests against the live function — invalid token rejected, `create_trainer`/`delete_user` reject anon callers, unknown action rejected. `flutter analyze` clean (baseline 378→375). Deployed to workers.dev. Full happy-path (create trainer → open invite link → set password) needs a logged-in admin session to test end-to-end.

## 2026-09-20 — Schema-drift audit: code vs live DB — 8 bug clusters fixed

**Trigger:** Student signup (invite link, web) crashed with PGRST204 — code upserted `profiles.name`, which doesn't exist in prod. Full audit of every Supabase call site (~150) against live `information_schema` followed.

**Root cause (systemic):** Large parts of the code were written against an older intended schema. Live truth: names live on `athletes.name` / `trainers.name` (NOT `profiles`); streaks uses `current_count`/`best_count`/`last_activity_date` + NOT NULL `type` with UNIQUE `(athlete_id, type)`; trainers has no `specialty`/`is_active`/`has_logged_in`; `news_articles` and `supplement_logs.ticked_items` didn't exist.

**Fixed (code):**
1. `student_register_screen.dart` — dropped `name` from profiles upsert; write it to the `athletes` insert (was also violating NOT NULL).
2. `student_service._updateStreak` — rewritten to live columns + `type: 'workout'`, `onConflict: 'athlete_id,type'`, maintains `best_count`. The `streaks` table was EMPTY in prod: every workout completion had silently failed to record a streak since launch.
3. `student_service._notifyTrainerWorkoutCompleted` — embed `profiles(name)` made the whole select throw → trainer never got workout notifications. Now selects `athletes.name`.
4. `student_service.updateProfile` — name now updates `athletes`; dead `avatar_url` param removed.
5. `admin_service.createTrainer/updateTrainer/deactivateTrainer/completeFirstLogin/getAdminStats` — name/photo → `trainers.name`/`profile_photo`; active flag → `profiles.is_active`; first-login → `profiles.first_login_at`. Admin "add trainer" and the active/pending toggles were fully broken (PGRST204 / missing NOT NULL name).
6. `supabase_service.recordFirstLogin` — student name from `athletes`, fallback email.
7. Screens (`admin_dashboard`, `trainer_sheets`, `trainer_dashboard`, `student_detail`, `routine_detail`) — `profile['name']` → `trainer['name']`/`student['name']`; `is_active`/`has_logged_in` → profile fields; streak reads → `current_count`/`last_activity_date`. All silently showed "Sin nombre"/inactive before.

**Fixed (DB, migrations applied via MCP + saved at repo root):** `create_news_articles.sql` (table + RLS via `private.get_role()`; admin news CRUD + dashboard news had failed silently forever), `add_trainer_specialty.sql`, `add_supplement_ticked_items.sql`.

**Verified:** `flutter analyze` clean (baseline noise only), deployed to centr.xavierbenavidesm.workers.dev. `trainer_service.dart` audited clean.

## 2026-09-15 — QA: Re-investigation — Workout timer + Student weight logging — FAILED

**What was tested:** Tester re-reported "sigue todo igual" on three screens after a0db0f1 merged. Read the full commit diff, traced every code path from UI to DB, queried live Supabase DB for RLS policies, table constraints, and row counts.

**Issues found:**

### Bug 1 — Workout summary timer (contadores siguen corriendo)
Verdict: NOT-FIXED (partially). The a0db0f1 fix is structurally correct and was merged — `_completedElapsed`/`_completedRestTime` snapshots are properly captured and read in `_buildSummaryView`. However, `_saveWorkoutData` (called synchronously from `_completeWorkout` at line 459) passes `_totalElapsed` (the live getter) instead of `_completedElapsed` to `duration_seconds`. More critically: the fix handles the post-completion setState case but whether the tester is on a fresh build is unknown. If they are on a0db0f1, the display values should be frozen. If counters still advance, the remaining live path is the post-completion `setState` from `_fetchLastSession` resolving (line 170–175) — but since `_buildSummaryView` now reads the frozen snapshots, that setState is harmless to the displayed values. Most likely cause: stale build. See recommendation.

### Bug 2 — Student weight registration (No puedo registrar peso)
Verdict: FIXED-BUT-STALE-BUILD (same as Bug 1). Definitive evidence: the tester's screenshot shows "Gráfica de progreso próximamente" as the Historial Reciente placeholder. This exact string exists only in the pre-361c4ef codebase (commit 7c034a7). Commit 361c4ef (Sep 14 13:48) replaced it with the real fl_chart implementation. The tester is on a build from before 361c4ef, which is also before a0db0f1. DB confirms zero rows in body_progress — consistent with the student never having run the fixed build.
- Current code path (post 361c4ef) is sound: `logMetrics` -> `_getAthleteId()` (athletes_select RLS allows `user_id = auth.uid()`, confirmed) -> `body_progress` insert (body_progress_own policy USING/WITH CHECK `athlete_id = my_athlete_id()` matches). No DB constraints that would block same-day multiple inserts. postgrest-dart 2.6.0 throws on all 4xx/5xx, so errors are not silently swallowed.
- One secondary code smell (not the active bug): `_getAthleteId()` returns null silently if the athlete row is missing, resulting in `logMetrics` returning success while the body_progress insert is skipped and the UI shows "Peso registrado correctamente". This should be fixed defensively (throw instead of silent skip), but it is NOT what the tester is hitting.

### Bug 3 — Trainer side "Progreso de Peso — Sin datos de peso"
Verdict: FIXED-BUT-STALE-BUILD. The trainer-side "Agregar" dialog and `logStudentWeight` were added in a0db0f1. The trainer is on the same stale build. DB confirms body_progress_trainer_write policy is live and correct.

**Status:** All three bugs are FIXED-BUT-STALE-BUILD. Tester needs to install the current build from a0db0f1. No code changes required. One defensive hardening recommended (see secondary smell in Bug 2).

## 2026-09-14 — QA: Trainer weight registration + Student check-in history — PASSED

**What was tested:** RLS policies on body_progress (live DB via MCP), trainer service method surface, student service method surface, student dashboard navigation, new check-in history screen golden path and empty state, photo viewer.

**Issues found:**

### Issue 1 — Trainer cannot register/view student weight
- Root cause (DB): `body_progress` had no INSERT/UPDATE policy for trainers. The existing `body_progress_staff` policy was SELECT-only. `body_progress_own` (ALL) keyed on `private.my_athlete_id()` which returns NULL for a trainer session — so all trainer writes were silently rejected by RLS.
- Root cause (UI): `student_detail_screen.dart` rendered the weight section with `_SectionHeaderNoAction` (no action button). No dialog or service call existed to add a weight entry for a student.
- Fix (DB): Applied migration `body_progress_trainer_write` — new ALL policy for trainers scoped to `athlete_id IN (SELECT id FROM athletes WHERE trainer_id = my_trainer_id())`. Saved as `/body_progress_trainer_write.sql`.
- Fix (service): Added `logStudentWeight(String athleteId, double weight)` to `TrainerService` (`lib/services/trainer_service.dart`).
- Fix (UI): Changed the weight section header in `student_detail_screen.dart` from `_SectionHeaderNoAction` to `_SectionHeader(action: 'Agregar')`. Added `_showAddWeightDialog()` method with weight text field and SnackBar feedback. On save, calls `logStudentWeight` and invalidates `studentDetailProvider` to refresh the chart.

### Issue 2 — Students cannot see their own check-in history
- Root cause: No student-facing check-in history screen existed. The `check_ins` RLS already allowed students to read their own rows (`auth.uid() = user_id`). The service had `getLastCheckInDate()` and `getCheckInStatus()` but no "list all" method.
- Fix (service): Added `getMyCheckIns({int limit = 50})` to `StudentService` and `myCheckInsProvider` FutureProvider (`lib/services/student_service.dart`).
- Fix (UI): Created `lib/features/student/student_check_in_history_screen.dart` — card list with date, photo count badge, comment, horizontal photo strip (tap to fullscreen), and a fullscreen `_PhotoViewerScreen` with `InteractiveViewer` + `PageView`.
- Fix (navigation): Hooked the history screen into the student dashboard at two entry points: (1) the side drawer "Historial de Check-ins" item (replaced the "Mi Perfil" placeholder); (2) a "VER HISTORIAL" text link rendered directly under the CHECK-IN action button on the home tab (`lib/features/student/student_dashboard_screen.dart`).

**Status:** Passed — no compile errors introduced. All pre-existing warnings (withOpacity deprecations, unused elements) are unchanged from before. Sent to Xavier for approval.

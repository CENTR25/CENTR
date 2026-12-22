# Decision Log

## 2026-11-10 — Trainer payment tracker (Finanzas screen)

**Status:** Accepted

**Context:** Trainer needed to record per-student monthly cuota payments and see a monthly earnings total. Payments are strictly trainer-internal — students must never read them.

**Decision:**
- `athletes.monthly_fee numeric(12,2)` stores the recurring fee per student; set by the trainer via "Editar cuota" in the Finanzas screen.
- New `student_payments` table (trainer_id, athlete_id, amount, paid_on date, note, created_at timestamptz) with RLS policy using `private.my_trainer_id()` and `private.get_role()` helpers — same pattern as the rest of the app. No student policy whatsoever.
- `recordPayment()` in TrainerService inserts a payment row then auto-advances `next_renewal_date` +1 month (from existing future date or today, whichever is later); delegates the write to the existing `updateStudentRenewalDate()`.
- `getStudentsFinance()` extended with a second Supabase query for the current-month payments; merges `monthly_fee`, `paid_this_month` (bool), and `paid_amount_this_month` (num) into each athlete map — no breaking change to existing keys.
- Monthly earnings total is **summed in the UI** via a `fold` over the rows; no separate `currentMonthEarnings()` service method.
- Currency formatted as es-AR `$X.XXX` (thousands-dot, no decimal cents) — same algorithm as `adminFormatCurrency()` in admin_common.dart, copied locally to avoid a cross-feature import.

**Consequences:** Migration `add_student_payments.sql` applied to prod 2026-11-10. `flutter analyze` clean (0 issues on changed files; 2 pre-existing infos in trainer_dashboard_screen.dart untouched). Commit: `9122dc8`.

## 2026-11-10 — Editable Intake Form + Remove Onboarding Screen

**Status:** Accepted

**Context:** Alan requested that the "Formulario para conocer al Atleta" be customizable per trainer (and globally by admin), and that the separate height/weight onboarding screen be removed since those values can be captured inside the intake form.

**Decision:**
- Intake form schemas stored in `intake_form_schemas` table (owner_type, trainer_id unique key, sections jsonb). One admin-global row; one row per trainer who customises. Resolution chain: trainer-specific then admin-global then hardcoded fallback.
- `IntakeSectionDto` / `IntakeFieldDto` are runtime-serializable DTOs that parallel the existing const types. Icon stored as a string name. `keyLocked` is UI-only (never persisted).
- Key-locking policy: once any athlete has submitted a response for a field, that field key becomes immutable. Label stays editable; removal shows a warning dialog.
- `profiles.goal` (written only by the now-dead `completeOnboarding`) is retired. The `athletes.goal` column used by the student profile edit screen is NOT touched.
- Reset-to-default for trainer pulls the CURRENT admin schema live at reset time.
- Admin global schema is seeded via SQL in the migration (kIntakeSections with height_cm/weight_kg).
- Students mid-onboarding land directly on the intake form; no special case needed.

**Consequences:**
- Two new migrations to apply: `add_intake_form_schemas_table.sql`, `remove_onboarding_gate.sql`.
- `student_onboarding_screen.dart` deleted; `AppRoutes.studentOnboarding` removed.
- `flutter analyze` passes with zero errors (2 pre-existing info items in trainer_dashboard_screen.dart unrelated to this change).

## 2026-10-27 — Trainer Perfil flow: _ProfileView rebuild + MiSuscripcionScreen + ElegirPlanScreen

**Status:** Accepted

**Context:** Figma redesign specified a new Perfil screen (navy/mint PRGS tokens), a Mi Suscripcion detail screen, and an Elegir Plan picker screen with Mensual/Anual toggle.

**Decision:**
- Rebuilt `_ProfileView` (in `trainer_dashboard_screen.dart`) entirely using PRGS tokens. New layout: back-arrow AppBar + centered avatar (teal-ringed, initial fallback) + name/email + plan card (plan name, "Mejorar" outlined button, alumnos progress bar) + menu card (Mi suscripcion, Estadisticas stub, Configuracion stub, Ayuda stub, chevron rows with dividers) + danger-red "Cerrar sesion" TextButton (sign-out preserved verbatim).
- Created `mi_suscripcion_screen.dart` → `MiSuscripcionScreen`: reads `myTrainerSubscriptionProvider` + `myStudentsProvider`; shows plan card with "Activo" green pill + price + next-billing date (intl DateFormat dd/MM/yyyy); usage section with teal progress bar; payment section with "Método de pago no configurado" (no fake card number) + Cambiar stub + Historial chevron row stub; Cancel dialog → Próximamente toast.
- Created `elegir_plan_screen.dart` → `ElegirPlanScreen`: reads `subscriptionPlansProvider` + `myTrainerSubscriptionProvider`; Mensual/Anual animated toggle (20% anual discount, badge); plan cards from provider with features list (max_students, support, analytics, custom_branding), "Recomendado" badge on Profesional, "Tu plan" badge on current plan, tap-to-select, selected indicator; bottom CTA "Pasar a <plan>" → Próximamente toast stub.

**Key choices:**
- `_ProfileView` drops the old "Beneficios" menu row — not in the Figma spec for the new profile. `trainer_benefits_screen.dart` import removed (TrainerBenefitsScreen is still accessible from other entry points if re-added; the file is not deleted).
- `maxStudents` defaults to 10 when no active subscription (per spec: Básico free default).
- All payment/upgrade/cancel actions are UI stubs. No stored card number shown — "Método de pago no configurado" neutral copy per spec guidance.
- `_selectedPlanName` in `ElegirPlanScreen` defaults to Profesional on first load; safe `??=` assignment inside `when(data:)` callback avoids a duplicate `setState`.

**Consequences:** `flutter analyze` clean (0 issues) on all three files and full project.

## 2026-10-27 — Planes tab rebuild: unified Rutinas/Alimentacion screen

**Status:** Accepted

**Context:** The old Planes tab was a two-card landing that pushed into separate full-screen `_RoutinesView` and `_MealPlansView` Scaffolds. Figma redesign collapses this into one inline screen: segmented toggle + search + create button + list.

**Decision:**
- Converted `_PlanesView` from `ConsumerWidget` to `ConsumerStatefulWidget` with `_PlanesTab` enum state + `TextEditingController` for search.
- Added `_TabSegment` (reusable animated toggle half), `_PlanRow` (shared text-only row for both lists), `_PlanesEmptyState`.
- Rutinas list reads `myRoutinesProvider`; subtitle = `days_per_week ?? objective ?? 'Sin objetivo'`. Taps to `RoutineDetailScreen`.
- Alimentacion list reads `myMealPlansProvider`; subtitle = `"$kcal kcal / Sin calorías - N días"` computed from `target_calories` + `days` + distinct `day_number` count in items. Taps to `MealPlanDetailScreen`.
- Create button: rutinas opens `_CreateRoutineSheet` (preserved); alimentacion pushes `NuevoPlanScreen`.
- Deleted dead code: `_RoutinesView`, `_MealPlansView`, `_PlanesEntryCard`, `_LibraryCard`, `_LibraryEmpty`.
- `_CreateRoutineSheet` kept — still used by `_PlanesView` and `_FirstStepsChecklist`.
- `ExerciseLibraryScreen` import kept — `_HomeView._SecondaryActionButton` and `_FirstStepsChecklist` both reference it.
- `nuevo_plan_screen.dart` import was already present.

**Consequences:** `flutter analyze` clean (0 issues) on file and full project.

## 2026-10-27 — Plan Review: NuevoPlanScreen + meal_times detail fix — APPROVED ✅

**Status:** Accepted

**Decision:** Implemented NuevoPlanScreen (full-screen creation flow), wired both entry points (trainer dashboard FAB + cambiar_plan_screen "+ Crear plan nuevo" button), and made MealPlanDetailScreen._DayContent respect plan['meal_times'] when set.

**Key choices:**
- `NuevoPlanScreen._momentosKeys` stores internal keys (`breakfast`, `lunch`, `afternoon_snack`, `dinner`) — NOT Spanish labels. These are written verbatim to `meal_plans.meal_times` so `_DayContent._resolveSlots()` and `_NuevaComidaSheet._timeSlots` line up exactly.
- `_DayContent._resolveSlots()` reads `plan['meal_times']` (a `List`), filters to valid `kMealTimeOrder` keys, sorts by `kMealTimeOrder`, falls back to `_defaultSlots` if absent/empty. Legacy items in slots outside the plan's list are still rendered in overflow (unchanged behavior).
- `create_meal_plan_sheet.dart` remains in the codebase but its import was removed from both callers; the sheet itself is dead code (no analyzer warning on the sheet's file itself).
- `_showCreateMealPlan` in `_MealPlansView` converted from `showModalBottomSheet` to `Navigator.push`.

**Issues flagged:** None. `flutter analyze` clean (0 issues) on all four touched files.

**Open questions:** None.

## 2026-10-27 — Alimentacion module: IMPLEMENTED

**Status:** Accepted

**Context:** Trainer Alimentación (meal-plan) module reskin and new surrounding screens. Full PRGS redesign tokens; backend unchanged.

**Decision:**

New files:
- `lib/features/trainer/alimentacion_sheet.dart` — gradient bottom sheet opened from Plan tab; shows active plan card + Editar/Cambiar/Quitar action rows (or Asignar CTA when empty).
- `lib/features/trainer/cambiar_plan_screen.dart` — full-screen plan picker with search + keyword-heuristic category filter pills (Todos/Déficit/Volumen/Manten.) + radio list + Asignar button.
- `lib/features/trainer/banco_alimentos_screen.dart` — full-screen `default_meals` browser; taps return the chosen meal map to the caller.

Modified files:
- `lib/features/trainer/meal_plan_detail_screen.dart` — full redesign: PRGS tokens throughout; day pills (Día N, scrollable horizontal list); per-day sections grouped by time_of_day (Desayuno/Almuerzo/Merienda/Cena + overflow); expandable `_OptionCard` with "Op N" badge + Editar/delete actions; `_NuevaComidaSheet` (gradient, banco CTA, photo upload via `uploadMealImageBytes`, time pills, add/edit mode); `_WhereToApplySheet` (copy-on-edit decision); `athleteId`/`studentName` context params; info banner when `cloned_from != null`. Removed old `_AddMealSheet`, `_FoodBankSearchSheet`, `_EditMealPlanSheet`. Preserved `mealPlanDetailProvider`.
- `lib/features/trainer/student_detail_screen.dart` — added `alimentacion_sheet.dart` import; `_showAssignMealPlanSheet` now opens `AlimentacionSheet` with active meal plan context.

**Simplifications flagged:**
1. No `category` column on `meal_plans` — category filter in `CambiarPlanScreen` is a best-effort keyword match on title + description. Todos always shows all plans. A real `category` enum column would improve this.
2. `_WhereToApplySheet` shows "todos los alumnos que lo usan" without an actual count — counting N athletes using the template would require an extra query not currently in the service.
3. `_WhereToApplySheet` `onPersonalize` flow: after calling `personalizeMealPlanForStudent`, the screen re-renders on the copy and the edit action is re-triggered by the caller automatically (the edit gate sees `_activePlanId != widget.planId` and allows through). This is safe but the user must tap "Editar" again after the sheet. Acceptable complexity trade-off.

**Consequences:** `flutter analyze` clean (0 issues). No schema changes. No service changes. Nav graph documented below.

## 2026-09-27 — Client Changes: Supplements plain text + Check-in grid/compare

**Status:** Accepted

**Context:** Two Alan voice-note requests: (1) supplements should be plain informational text, not a daily checklist; (2) check-in photos should have an "Expandir" button showing a grid where the user can select two to compare.

**Decision:**

Item 1 — Supplements:
- Storage unchanged: `daily_supplements` + `chemical_supplements` text columns on `athletes` already existed and already hold free text. No migration needed.
- Student side: replaced `_SupplementChecklistModal` (a `ConsumerStatefulWidget` with `initState`/`_loadProgress`/`_toggleItem`/`_buildCheckItem` and a write path to `supplement_logs`) with a pure `_SupplementInfoModal` (a plain `StatelessWidget`). The modal shows the two text blocks in read-only containers with section headers. The `_showSupplementChecklist` helper renamed `_showSupplementInfo`; call site updated. `mySupplementsProvider` still used (read-only fetch). `getTodaySupplementLog`/`logSupplements` methods left in the service — the `supplement_logs` table may still be used for streaks; removing service methods would be a wider change with possible side-effects.
- Trainer side: `_showEditSupplementsDialog` and `updateAthleteSupplements` were already using multiline `TextField` — no change needed.

Item 2 — Check-in grid + select-to-compare:
- Added `CheckInGridSheet` (a `StatefulWidget`) to `check_in_comparison_screen.dart` alongside `CheckInComparisonScreen`. The sheet shows all check-ins in a 3-column `GridView`. Selection logic: first tap with no selection = open full-screen viewer; long-press or tap-while-selecting = select for compare. Selecting two activates an "Comparar fotos" button that pops the sheet and pushes `CheckInComparisonScreen` with the two chosen indices.
- Extended `CheckInComparisonScreen` with optional `initialLeft`/`initialRight` parameters so the grid can pre-load the chosen pair.
- Trainer `student_detail_screen.dart`: check-in section header changed from a conditional "Comparar" (only visible when ≥2 check-ins) to "Expandir" (visible when ≥1 check-in), which opens `CheckInGridSheet`. The old direct-push to `CheckInComparisonScreen` from the section header is replaced; compare is now reached through the grid.
- Student `student_check_in_history_screen.dart`: added an `IconButton` (grid icon) to the AppBar that opens `CheckInGridSheet` when check-ins are loaded. Student's check-in list shape matches the trainer's (`photo_urls`/`photo_url`/`assigned_date`/`created_at`).
- Added `cached_network_image` import to `check_in_comparison_screen.dart` (already a project dependency).

**Consequences:** `flutter analyze` clean (0 issues). No schema changes. On-device QA needed: (a) tap SUPLEMENTOS from student dashboard — should show read-only text, no checkboxes; (b) trainer opens student with check-ins → Expandir → grid appears, select two → Comparar → comparison screen with the right pair; (c) student → Mis Check-ins → grid icon in AppBar → same flow.

## 2026-09-26 — Bug Fix: Manual Register Exercise Order

**Status:** Accepted

**Context:** Client (Alan) reported that exercises in "Registro manual" appeared mirrored compared to the routine. The postgrest Dart client's `.order()` method defaults to `ascending: false` (descending). Both `getSessionExercises` and `getAthleteProgress` called `.order('order_index')` without the `ascending: true` parameter, so they returned exercises in reverse order. The student-facing paths (`WorkoutSessionScreen`, `StudentRoutineScreen`) compensate by doing a client-side `.sort()` ascending after receiving data from the Supabase nested join, so students never see the bug. The trainer's `SessionDetailScreen` does not re-sort — it renders the list as returned.

**Decision:** Added `ascending: true` to both `.order('order_index')` calls in `trainer_service.dart` (lines 1162 and 1262). Explicit is better than relying on a default.

**Consequences:** Manual register and progress chart exercise names now match the routine's displayed order. No schema changes needed. `flutter analyze` clean.

## 2026-09-26 — Alan QA Batch: Implementation complete

**Status:** Accepted

**Decision:** Full implementation of 8 bugs + 5 feature areas. `flutter analyze` clean (0 issues).

**Key architectural choices:**
- `check_in_photos` child table: `performCheckInFromUrls` now inserts photo rows after the parent insert; `getMyCheckIns` and `getStudentDetails` JOIN and normalise `photo_urls` from the child table. `CheckInPhotoViewerScreen` made public (renamed from `_PhotoViewerScreen`) so trainer gallery can reuse it.
- `set_logs`/`reps_logs` keying: no change needed — both student writer (`workout_session_screen`) and trainer reader (`session_detail_screen`) already key by integer list-position index. Bug 2 was assessed as a data-model question; the existing code is self-consistent (index = position in the `getSessionExercises` ORDER BY `order_index` result).
- `benefit_description` column: added to model, service `_columns`, create/update calls, admin form, and `BenefitsContent` card display.
- Instagram: normalised to full URL on save (`_normalizeInstagram`), displayed via new `instagramDisplayUrl` getter; admin form now accepts bare handle.
- Reorder: `ReorderableListView.builder` with `onReorderItem` (non-deprecated API); `reorderBrands` service method writes `display_order` per row.
- PRGS WhatsApp CTA: `AppConstants.prgsBrandsWhatsappUrl` placeholder constant, editable.
- `assigned_date`: `setCheckInAssignedDate` service method, long-press on gallery tile opens `showDatePicker`, shown in student history, comparison screen, and gallery overlay.
- Spacing bugs 7+8: removed orphan `SizedBox(height:24)` before optional consumers; spacing folded into card methods via `Padding(top:20)`.

**Issues flagged:** None — all items resolved.

**Open questions:** none.

---

## 2026-09-26 — Bug Investigation: Alan QA batch (7 bugs + 4 feature pointers)

**Status:** Accepted

**Decision:** Read-only investigation completed. All 7 bugs have exact file:line attribution and a root-cause hypothesis. 4 feature pointer locations identified. No code changes made.

**Issues flagged:** See full report in conversation output above (2026-09-26 Alex QA investigation).

## 2026-09-25 — Bug Fixes: Brand logo upload, admin exercise search & edit/delete

**Status:** Accepted

**Context:** Three admin-app issues reported by client: (1) brand logo gallery upload button does nothing, (2) admin exercise list has no search, (3) admin cannot edit or delete exercises.

**Issue 1 — Brand logo upload root cause:**
The Dart code in `_BrandSheetState._pickLogo()` (admin_dashboard_screen.dart) is logically correct: `readAsBytes()` + `uploadBrandLogoBytes()` + `setState(() => _logoController.text = url)`. The runtime failure is a **Supabase Storage policy gap**: the `exercise-media` bucket had no INSERT/UPDATE policy for `role='admin'`, so every upload attempt threw a 403 and the catch block reset state silently. Fix: SQL migration `add_admin_exercise_edit_delete.sql` adds `admin upload exercise-media` and `admin update exercise-media` storage policies, and ensures the bucket is public.

**Issue 2 — Admin exercise search:**
`AdminExercisesView` was a `ConsumerWidget` with no local state. Fix: converted to `ConsumerStatefulWidget`, added a `TextField` with `_searchQuery` state, filtered using the shared `foldSearch()` helper from `core/utils/string_utils.dart` (same pattern as trainer exercise search and editor search box).

**Issue 3 — Admin exercise edit/delete:**
The existing `add_admin_exercise_rls.sql` trigger `exercises_admin_global_addonly` raised an exception if an admin tried to update any field other than `is_hidden`. No DELETE policy existed. Fix: SQL migration updates the trigger to allow admin full-field edits on global exercises; adds `exercises_admin_delete` policy; adds `updateGlobalExercise()` and `deleteGlobalExercise()` methods to `AdminService`; replaces the `_CreateExerciseSheet` in `admin_exercises_screen.dart` with a self-contained `_AdminExerciseSheet` that uses both methods; adds edit and delete actions to the per-row `PopupMenuButton`.

**Consequences:** All three `flutter analyze` checks pass clean. SQL migration must be applied to the live Supabase project. The trainer `_CreateExerciseSheet` is deliberately NOT reused for admin edits because it calls `trainerServiceProvider` (wrong service) and was blocked by the trigger anyway.

---

## 2026-09-21 — Bug Fix: TypeError on exercise list in Agregar Ejercicio sheet

**Status:** Accepted

**Context:** Trainer "Agregar Ejercicio" bottom sheet threw a red error widget on every seed row after the first trainer row rendered fine. Error: `type 'List<dynamic>' is not a subtype of type 'String?'`. The seed import from PRGS xlsx stored `equipment` as a `text[]` Postgres array; trainer rows had `null`.

**Root cause:** `ExerciseModel.fromMap` cast `map['equipment']` as `String?`. For seed rows with `["Barra"]` etc. the runtime cast from `List<dynamic>` to `String?` throws immediately. The live DB schema confirms `equipment` column is `ARRAY` (`_text`/`text[]`), not `text`.

**Decision:** Changed `equipment` field in `ExerciseModel` from `String?` to `List<String>` (default `const []`). Updated `fromMap` to use the existing `asList()` helper: `equipment: asList(map['equipment'] ?? i18n['equipment'])`. Updated the one display callsite in `exercise_detail_screen.dart` to iterate the list: `ex.equipment.map(_translateEquipment).join(' / ')`. No migration needed — column type was already correct in prod; the model was wrong.

**Consequences:** All rows (seed and trainer) parse without throwing. `exercise_detail_screen` renders a joined string for multi-item equipment lists. `toMap` already wrote the list correctly. `flutter analyze` clean. Layout change from earlier session (keyboard inset fix) is unrelated and correct — kept as-is.

## 2026-09-21 — Bug Fix: Add Exercise sheet grey box / no results on typing

**Status:** Accepted

**Context:** Client reported that typing in the "Buscar Ejercicio" search field in the Add Exercise sheet showed a big empty grey box with no results. Reproduced path: trainer opens routine → taps "Agregar Ejercicio" → types "na" → exercise list area appears empty.

**Investigation:** RLS verified correct (168 rows visible to authenticated trainer). Dart filter logic confirmed correct via isolated repro script — `contains('na')` matches 20+ Spanish exercise names. DB query as authenticated role returns all expected rows. No autoDispose providers. No parsing errors in `ExerciseModel.fromMap`.

**Root cause:** Layout bug in `_AddExerciseSheetState.build()`. The outer `Container(height: 90% of screen)` applied `padding: EdgeInsets.only(bottom: viewInsets.bottom)`. When the user taps the search `TextField` and the keyboard opens (~346px on iOS, ~300–380px on Android), this padding squeezes the `Expanded` viewport inside the Column. On small phones (740px logical height), the `Container(height: 220)` holding the exercise list is pushed partially or fully below the visible area of the `SingleChildScrollView`. The user sees nothing where results should be — they would have to scroll down past the keyboard to find them, but the UX gives no indication of this.

**Decision:** Remove `viewInsets.bottom` from the outer Container padding. Instead add a `SizedBox(height: keyboardHeight)` at the bottom of the scrollable Column content. This keeps the `Expanded` viewport at full size while still allowing the `SingleChildScrollView` to scroll to reveal content that would otherwise sit behind the keyboard.

**Consequences:** The exercise list stays visible when the keyboard opens on all tested phone sizes. The search bar and filter chips remain accessible. One-line diff per concern, `flutter analyze` clean.

## 2026-09-20 — QA: Exercise Library (Global Catalog + Copy-on-Edit) — NEEDS FIXES ❌

**Decision:** Feature is structurally sound and the RLS is solid, but two real bugs block approval: (1) the edit/copy button is live while `myTrainerIdProvider` is still loading, causing an accidental duplicate of an owned exercise on a fast tap (WARNING severity); (2) clearing the YouTube URL field during a duplicate-creation does not clear `video_url` in the DB because `createExercise` already persisted it before the form is submitted (Bug severity). Both are fixable with small targeted changes.

**Issues flagged:**
- Bug: Clearing YouTube URL during duplicate doesn't clear `video_url` — `createExercise` stores the source URL before the user's form choices are applied. (`exercise_library_screen.dart:1143–1213`)
- Warning: Race condition on edit/copy button — while `myTrainerIdProvider` is loading (`valueOrNull = null`), all exercises show as not-owned, so the button is live and shows the copy icon; a fast tap on an owned exercise creates an unwanted duplicate. (`exercise_library_screen.dart:516–577`)

**Open questions:** None — both bugs have clear fixes documented in the QA report.

**Resolution (2026-09-21):** Both fixed. Edit/copy button now disabled while `myTrainerIdProvider` is loading; video/images resolved from final form state (not passed to `createExercise`) so a cleared field clears. `flutter analyze` clean. Feature approved.

## 2026-09-14 — Plan Review: APPROVED (QA fixes, no plan to review)

**Decision:** Two targeted bug fixes applied directly (no plan phase needed — both are well-scoped incremental changes to existing patterns).

**Issues flagged:** See changelog entry 2026-09-14 for full root cause analysis.

**Open questions:** None — both fixes are self-contained and verified clean against the live DB and flutter analyze.

## 2026-09-14 — Bug Fix: Workout summary timer advancing after completion

**Status:** Accepted

**Context:** After febcecb introduced `_backgroundTime` (a mutable `Duration` accumulator) and replaced `_totalStopwatch.elapsed` with the live getter `_totalElapsed = _totalStopwatch.elapsed + _backgroundTime` throughout the screen, the "¡Entrenamiento Completado!" summary card showed advancing numbers. Tester observed Tiempo Total ≠ Ejercicio + Descansos (1-second gap), consistent with the total still ticking after completion.

**Root cause (three layered issues):**
1. `_buildSummaryView` read `_totalElapsed` — a live computed getter — on every rebuild. While `_totalStopwatch` IS stopped by `_completeWorkout()`, any `setState` call after completion (e.g. from `_fetchLastSession` completing) caused a rebuild that re-evaluated the getter. Pre-febcecb, `_totalStopwatch.elapsed` on a stopped stopwatch returned a frozen value — safe. But with `_backgroundTime` added, any background→foreground lifecycle transition while on the summary screen could (theoretically) increment `_backgroundTime` if not guarded, and trigger another `setState`.
2. `didChangeAppLifecycleState` had no `_isCompleted` guard: it would set `_backgroundEnterTime` and on `resumed` enter the resume branch. The `_totalStopwatch.isRunning` check at line 138 blocked `_backgroundTime` accumulation, but the code still ran unnecessarily.
3. `_completeWorkout()` was called INSIDE a `setState()` callback in `_endRest()`, creating a setState-within-setState pattern; timer cancellation happened synchronously but the values read by `_buildSummaryView` could differ across nested build cycles.

**Decision:** Snapshot `_totalElapsed` and `_totalRestTime` into `_completedElapsed` and `_completedRestTime` fields at the top of `_completeWorkout()`, before any `cancel()`/`stop()` calls. `_buildSummaryView` reads these frozen values (with `??` fallback to the live getter for safety). Add `if (_isCompleted) return;` guard at the top of `didChangeAppLifecycleState`. No changes to the febcecb background-time logic for active workouts.

**Consequences:**
- Summary card stats are fully frozen at the exact moment of completion — no further setState triggers can change them.
- The background-freeze fix from febcecb (crediting OS-suspended time during active workout) is fully preserved.
- `_saveWorkoutData` continues to read `_totalElapsed` which at call time equals `frozenTotal` (stopwatch stopped, backgroundTime frozen).
- File changed: `lib/features/student/workout_session_screen.dart`

## ADR-001: Modelo de autorizacion via RLS con helpers SECURITY DEFINER

**Status:** Accepted (2026-09-09)

**Context:** Supabase flageo 6 tablas (`profiles`, `athletes`, `invitations`, `invitation_tokens`, `trainer_subscriptions`, `supplement_logs`) con RLS deshabilitado — cualquiera con la anon key podia leer/escribir todo. La app no tiene backend propio: el cliente Flutter habla directo con PostgREST, asi que RLS es la unica capa de autorizacion.

**Decision:** Habilitar RLS en las 6 tablas con politicas por rol (`profiles.role`), usando funciones `SECURITY DEFINER` en schema `private` (`get_role()`, `my_trainer_id()`, `my_athlete_id()`) para evitar recursion en politicas de `profiles` y subconsultas por fila. `invitation_tokens` queda solo-admin. Migracion: `enable_rls_policies.sql`.

**Consequences:**
- Escalada de privilegios bloqueada (un usuario no puede auto-asignarse rol admin en insert/update de su perfil).
- El flujo first-login por token queda pendiente de migrar a Edge Function: ya estaba roto porque `admin_service.dart` llama `auth.admin.updateUserById`/`deleteUser` desde el cliente (requiere service key, 403 con anon key).
- Cualquier tabla nueva debe crearse con RLS habilitado + politicas desde el dia uno.

## 2026-09-24 — Plan Review: QA Batch — APPROVED ✅

**Decision:** All seven client-requested features in this batch are approved. One Nit-level code smell and one Warning-level logic fragility are documented below but do not block the commit.

**Issues flagged:**

- Nit: `student_dashboard_screen.dart:619` — the `reading!.accepted` null-bang is theoretically safe (the `content == null` short-circuit on line 617 guarantees `reading` is non-null by the time `!` fires, because `content` is derived from `reading?.content`), but it is needlessly surprising. A cleaner expression is `(reading?.accepted ?? false)` which is self-documenting and avoids the bang entirely.
- Warning: `student_history_screen.dart` — `_exerciseChart` builds `bars` from its own locally-recomputed `sortedSets`; `_setSelector` uses `_seriesOf()` which also recomputes from `_recent(points)`. Both are pure functions of the same `points` list so they are always consistent. However `_selectedSet` is validated against the chart-local `sortedSets` (not the chip list's series) at line 562, so a stale `_selectedSet` from a previous exercise silently falls back to "all series" — this is the correct and safe behavior, but there is no visual feedback to the user that their selection was reset. Acceptable for now.
- No issues: required_reading_accepted_at RLS is covered by the existing `athletes_update` policy (`user_id = auth.uid()`), which correctly scopes the student to their own row only. The `acceptRequiredReading()` method filters by `user_id` — row ownership is correctly enforced at both the app layer and the DB layer.
- No issues: `trainerRequiredReadingProvider` record-type refactor — all three consumers (required_reading_screen, student_dashboard home banner, student_dashboard drawer) correctly access `.content` and `.accepted`. No dangling old `String?` usage found.
- No issues: `BenefitsContent` extraction is clean — `_BenefitsContent` fully removed from student_dashboard, unused imports (`url_launcher`, `affiliated_brand_service`, `affiliated_brand_model`) removed, `BenefitsContent` imported from widgets. TrainerBenefitsScreen wraps correctly.
- No issues: Check-in comparison screen handles legacy `photo_url` / new `photo_urls` array correctly, with empty-state guard and full-screen interactive viewer. Entry point gated on `checkIns.length >= 2`.
- No credentials found in any changed file.

**Open questions sent back to Marco:** None.

## 2026-09-27 — Alan QA Batch #2 (WhatsApp feedback, 25–27/09) — SHIPPED

Read the client WhatsApp thread (Arc + WhatsApp Web DOM extraction) from 25/09 6:22pm → 27/09. 8 bugs + 11 features + 3 voice-note items. `flutter analyze` clean. 5 additive migrations applied to live Supabase and saved at repo root.

### ADR-002: Trainer write-access to workout_logs & check_ins via additive RLS
**Status:** Accepted (2026-09-27)
**Context:** "Registrar en persona" (trainer logs an in-person session) silently failed — `workout_logs_own` (ALL) gated on `athlete_id = private.my_athlete_id()`, which is NULL for trainers, so every trainer INSERT was dropped by RLS. Same shape blocked trainers setting a manual check-in date.
**Decision:** Add scoped trainer policies (INSERT/UPDATE) gated on `athlete_id/user_id ∈ (athletes WHERE trainer_id = private.my_trainer_id()) OR get_role()='admin'`. Files: `add_workout_logs_trainer_insert.sql`, `add_check_in_assigned_date.sql` (+ `assigned_date date` col), `add_notifications_delete_policy.sql` (owner DELETE), `add_check_in_photos_multi_support.sql` (trainer SELECT on check_in_photos + athlete storage UPDATE), `add_affiliated_brands_benefit.sql` (`benefit_description` col; `display_order` already existed).
**Consequences:** Trainers can log/correct sessions and assign check-in dates for their own athletes only. Security advisor: no new issues. Client now writes/reads multi-photo check-ins via the canonical `check_in_photos` table (was saving only `check_ins.photo_url`).

### ADR-003: postgrest-dart `.order()` defaults to DESCENDING
**Status:** Accepted (2026-09-27)
**Context:** "ejercicios espejados a la rutina" — manual-register exercise list showed reversed order. Root cause: `.order('order_index')` without `ascending:` returns rows DESC in postgrest-dart; student screens were unaffected because they client-side `.sort()`, but `SessionDetailScreen` used the list raw.
**Decision:** Always pass `ascending: true` explicitly on order-sensitive queries. Fixed `getSessionExercises` + `getAthleteProgress` (trainer_service.dart).
**Consequences:** Reusable lesson — never rely on the default sort direction in postgrest-dart.

### Decisions taken (Xavier said "fix everything")
- Supplements: **removed the daily checkbox** → plain read-only multiline text (data already in `athletes.daily_supplements`/`chemical_supplements`; no migration). Reverses the earlier "keep checkbox" call per Alan's voice note.
- PRGS brands CTA number = editable const `prgsBrandsWhatsappUrl` placeholder (TODO real number).
- Brand "Beneficio" = new `benefit_description` column.
- All user-facing "CENTR" wordmark/strings → **PRGS** (login, admin app-bar, invite email, footer). External display name left as "Progress" (Android/iOS/web).

### Pending (need Xavier)
- Real PRGS WhatsApp number.
- Skip-exercise reorder: skip currently sends exercise to END; Alan leans toward skip→NEXT position but is confirming with designer + another trainer. NOT built.

## 2026-11-07 — November QA Batch (Alan, 6/11) — Group A/C/D + chat hardening

Alan's "Noviembre observaciones" (14 items). Shipped all non-MP, non-design-blocked items on branch `feat/nov-qa-batch`. `flutter analyze` clean (2 pre-existing infos only). MP (#7) deferred as its own milestone; loading-screen (#13) needs the Figma frame; #2/#5 need an Alan screenshot.

### ADR-004: Previous-sets for legacy sessions — read-side same-day fallback, no data migration
**Status:** Accepted (2026-11-07)
**Context:** Trainer "registro manual" showed no "anterior:" hint (#3). `set_logs`/`reps_logs` were re-keyed from positional index → `exercise_id` UUID in `5ad162e`; sessions written before it are integer-keyed, so the UUID lookup in `SessionDetailScreen._prevLabel` always missed for athletes whose history predates the change.
**Decision:** Non-destructive read-side fallback instead of a one-time data migration (Supabase MCP was not connected this session to validate a migration; routine exercise order can drift, making a blind index→UUID backfill unsafe). `getPreviousSession` now also returns `day_number`; `_prevLabel(exerciseId, exIndex, setNumber)` tries the UUID key first, then falls back to the positional-index key **only when the previous session's `day_number` == the current day** — same day ⇒ same `order_index` ordering ⇒ index lines up. A numeric key can never collide with a UUID key, so new sessions are unaffected; the same-day guard prevents cross-day false matches.
**Consequences:** Legacy same-day history shows again with zero data mutation. Legacy *different-day* history still won't show (acceptable — safe over wrong). If a global backfill is later wanted, do it in SQL mapping `routine_exercises(routine_id, day_number, order_index)` with the MCP connected. Student-side history (`workout_session_screen` / history screen) has the same legacy-key limitation but was out of scope (#3 is trainer-only).

### Notes
- #9 (per-day titles) shipped in `c369d06` — likely a stale PWA cache on Alan's device; needs a hard refresh to confirm before treating as a bug.
- #6/#14 (chat): code is sound (ChatScreen already handles loading/error/empty/send-failure; RLS + realtime declared in `create_messages.sql`). Hardened the one silent path (student chat button when athleteId null).
  - **Prod DB audit 2026-11-08 (via SQL editor — Supabase MCP was down) — ALL GREEN, chat is NOT a DB problem:** `messages` RLS enabled=true; all 3 `messages_*_participant` policies (SELECT/INSERT/UPDATE) live; `messages` IS in the `supabase_realtime` publication; `total_messages`=6 (INSERT path works); `orphan_athletes`=1/21 but that orphan has **never chatted** (`orphan_athletes_that_chatted`=none) → every real conversation is visible to its trainer via RLS. Both DB hypotheses (config gap, orphaned students) RULED OUT.
  - **Remaining cause is CLIENT/RUNTIME.** Likely order: (1) stale PWA / old build on Alan's device (same suspicion as #9); (2) realtime websocket not streaming on the deployed Flutter-web build — messages still appear on open via the `.stream()` initial REST fetch but don't update live → reads as "no funciona bien"; (3) a specific UX symptom. Next step: run the web build against prod on the QA student account, open chat, watch console/network for the realtime wss connection + the `.stream()` snapshot. Need Alan's exact symptom (won't open / won't send / won't update live).

## 2026-11-12 — ADR: Client timestamps are UTC on write, local on read
**Status:** Accepted
**Context:** Services wrote `DateTime.now().toIso8601String()` (offset-less local) into `timestamptz` columns, storing every client timestamp 3h early (UTC-3). Trainer feed showed 09:55 for a workout finished at 12:55. Separately, bare postgrest `.order()` calls defaulted to DESC.
**Decision:** All client writes to `timestamptz` use `.toUtc().toIso8601String()`; `created_at` is left to the DB default where one exists. `notifications.created_at` is server-owned via a BEFORE INSERT trigger (`fix_notifications_local_time_offset.sql`) so stale app builds can't reintroduce the bug; existing client-written notifications backfilled +3h. Readers call `.toLocal()` before display/day math. `date` columns keep local calendar dates. Every `.order()` passes `ascending:` explicitly.
**Consequences:** Feed/session times now agree. Historical non-notification rows (check_ins.created_at, athletes.last_check_in_at, etc.) remain 3h early — accepted (≤3h effect on day-granular logic). New code must follow the rule; review should flag bare `.order()` and offset-less timestamps.

## 2026-11-13 — ADR-005: Editable meal slots, day labels and plan note
**Status:** Accepted
**Context:** meal_plan_items.time_of_day is CHECK-constrained to 6 fixed keys and rendered via static kMealTime* maps; days are "Día N". Alan needs weekday/custom day names (e.g. "Semana"/"Fin de semana"), renameable and addable meal moments (5 meals, or 4 + snack), and a plan-level note.
**Decision:** Additive, non-destructive. `meal_plans.meal_slots jsonb` = ordered array of `{key,label}`; legacy plans (null) fall back to the 6 static keys/labels, so no backfill is required. New custom slot keys are `slot_<8 hex>`; `time_of_day` stays the slot key (items stay joined by stable key, never by label). Drop the closed-set CHECK on time_of_day and replace with a format check (`^[a-z0-9_]{1,40}$`). Order = position in meal_slots; unknown keys sort last. `meal_plans.day_labels jsonb` = array of strings (index i = day_number i+1; null → "Día N"; weekday presets offered in UI). day_number CHECK 1..7 retained. `meal_plans.note text` shown at top of trainer and student views. meal_completions keys on meal_plan_item_id so completions are unaffected by renames.
**Consequences:** Renaming a slot/day never orphans items. Old app builds still read time_of_day safely (unknown keys fall to 'meal' group). Max 7 days stays.

## 2026-11-13 — ADR-006: Ingredient-level `foods` table separate from default_meals
**Status:** Accepted
**Context:** The existing "Banco de alimentos" is `default_meals` (prepared meals with description/kcal/macros jsonb), not per-100g foods. Alan's food DB (500-1000 items by category/state, per 100 g) has a different shape.
**Decision:** New `public.foods` table (name, category, state, calories, protein, carbs, fat, fiber, serving_size, serving_unit, source, verified, created_by_trainer null=global, timestamps; unique on lower(name)+state+owner). RLS: SELECT any authenticated; INSERT/UPDATE/DELETE admin (globals) or owning trainer (own rows). Banco screen gets tabs Ingredientes (foods) / Comidas (default_meals, now editable with the same ownership model). Bulk import = CSV paste, dedupe on name+state.
**Consequences:** No overloading of default_meals; future micronutrients/brand/barcode can be added as columns.

## ADR-007: Muscle-group catalog table (admin global + trainer own)

**Status:** Accepted (2026-11-12)

**Context:** Muscle groups were implicit: filter chips and the create-exercise picker used hardcoded lists (`Pecho/Espalda/Piernas/…`), while `exercises.muscle_group` / `exercises.category` hold free text (live: 11 distinct canonical values plus a few legacy ones like `chest`, `quadriceps`, `Biceps`). Alan asked for trainers and admin to edit the groups (legs, arms, chest…).

**Decision:** New table `muscle_groups` (id, name, display_order, is_active, created_by_trainer null = global, timestamps) with a case-insensitive unique index per scope, seeded from the distinct live values. RLS: everyone related can read (globals, own, own trainer's for athletes, admin all); writes only admin on globals (`private.get_role()='admin'`) or trainer on own rows (`private.my_trainer_id()`). Exercises keep their TEXT value (join by name stays the contract, so no existing row breaks). Rename goes through the SECURITY DEFINER RPC `rename_muscle_group(id, name)`, which updates the group and the `muscle_group`/`category` text of matching exercises the actor may edit (admin on a global: all matching; trainer on own: only that trainer's exercises) so nothing is orphaned. No hard delete: groups are deactivated (hidden from chips/pickers, exercises untouched). Chips and pickers read `muscleGroupNamesProvider` (active, deduped, ordered), falling back to distinct exercise values if the table is empty/unreadable. Editor UI: `MuscleGroupsEditorScreen` (trainer from the exercise library header, admin from Contenido > Ejercicios).

**Consequences:** One source for chips/pickers; renames propagate safely. Trade-offs: a trainer renaming their own group does not touch global exercises (they keep the old text); alias-based matching in `ExerciseCategory` still applies for the legacy Spanish names, so renaming a built-in group like "Piernas" drops it out of its alias set (falls back to exact name match). Free-text divergence is still possible because exercises are not FK-bound to the table (deliberate, to avoid a risky data migration).

## ADR-0XX: Student access block + trainer-connected Mercado Pago billing

**Status:** Accepted (2026-11-25). Migrations applied and functions deployed; trainer MP connect waits on MP_CLIENT_SECRET.

**Context:** Trainers need to cut off students who do not renew, and bill students through the trainer's own Mercado Pago account. PRGS already bills trainers via its own MP account (`mp-*` functions, `trainer_subscriptions`).

**Decision:**
- Block = `athletes.access_blocked` (manual) OR auto cutoff (`trainers.auto_block_enabled`, default OFF, `auto_block_grace_days` default 3, rule evaluated in DB function `my_access_status()`). Students see a suspended screen via `StudentAccessGate`; fails open on network errors. A trigger stops students changing billing columns.
- Each trainer connects their own MP account via OAuth (`mp-connect`, `mp-oauth-callback`); tokens stored AES-GCM encrypted in `trainer_mp_accounts` (RLS on, no policies).
- Students are billed with auto-recurring preapprovals created on the trainer's account (`mp-student-subscribe`), amount = `athletes.monthly_fee`. The existing `mp-webhook` routes notifications whose `user_id` matches a connected trainer to `student_billing.ts`, which re-fetches from MP, records `student_payments` (idempotent by MP payment id), moves `next_renewal_date`, lifts the block.
- No PRGS commission.

**Consequences:** Block is enforced by the app gate AND restrictive RLS on 33 student data tables and storage.objects. Real MP webhooks for connected (OAuth) sellers are unproven until tested end to end. Needs secrets MP_CLIENT_ID / MP_CLIENT_SECRET / MP_OAUTH_REDIRECT_URI / MP_TOKEN_ENC_KEY.

## ADR-0XX: Per-student check-in schedule (anchor + interval)

**Status:** Accepted (2026-12-01). Migration `add_checkin_schedule.sql` applied to prod.

**Context:** The next check-in was not stored anywhere. The student dashboard derived it as last check-in + 30 days, while the trainer "pending check-ins" list used a different hardcoded 7 days, so both sides disagreed. Alan asked for the trainer to set each student's check-in date and frequency (7 / 15 / 30 days or custom).

**Decision:**
- Model it as a schedule, not a roll-forward: `athletes.checkin_interval_days int NOT NULL DEFAULT 30 CHECK (1..90)` and `athletes.checkin_anchor_date date NULL` (NULL = registration date `athletes.created_at`). Due dates are `anchor + k * interval`.
- One pure Dart rule, `computeCheckInSchedule` / `checkInScheduleForAthlete` in `lib/core/utils/check_in_schedule.dart`, used by the student Seguimiento card, the trainer pending list/stat and the new trainer card. The latest due date D on/before today is "done" if a check-in was submitted on/after `max(anchor, D - interval/2)` (half-interval early grace; check-ins before a re-anchor don't count); otherwise it is pending/overdue.
- Trainer sets the date -> `checkin_anchor_date` = that date (re-anchors the whole cycle). Changing only the interval keeps the anchor. No DB trigger on check_ins.
- `private.guard_athlete_billing_columns` extended so students cannot write the two new columns (RLS already scopes trainer writes to their own students).
- Reminder is only the student home Seguimiento card (no push/email).

**Consequences:** Student and trainer now agree on who is due. Existing students keep a 30-day interval but are now anchored on their registration date instead of their last check-in, so some due dates shift once. The trainer pending list no longer flags 15/30-day students weekly. The rule runs client-side (no server-side "overdue" query); if a server job ever needs it, port the same rule to SQL.

## ADR-0XX: Menstrual cycle tracking (student-only, owner-only data)

**Status:** Proposed (2026-12-03). Migration `add_menstrual_cycle_tracking.sql` written, NOT applied; awaiting review.

**Context:** Client wants students (mainly women) to log their period so the app warns them before the next one and suggests lowering training intensity. This is sensitive health data, and trainers can read most student tables (athletes, athlete_intake, check-ins).

**Decision:**
- Two new tables, `menstrual_cycle_settings` (enabled, typical_cycle_length, prompt_answered_at) and `menstrual_cycle_entries` (period_start `date`), keyed by `user_id` -> auth.users. RLS: one policy per command, `user_id = auth.uid()`, nothing else; no trainer/admin policy, view, definer function, trigger or notification. Even the opt-in flag lives off `athletes` so staff cannot infer it.
- Opt-in only: profile toggle, plus a one-time home prompt for students whose intake `sexo` is "Femenino" (read-only from her own `athlete_intake`). The answer is stored server-side so it never re-asks on another device.
- Prediction is a pure client rule (`lib/core/utils/menstrual_cycle.dart`): average of the last up-to-6 plausible cycles (21-45 days), else typical length, else 28. Cards: pre-period banner (0-5 days before), monthly check-in once the date arrives with nothing logged within ±7 days ("Todavía no" snoozes 2 days), post-period banner days 7-9 after a logged start, Entrenar tip during the pre window. In-app only (no push).
- Banner dismissals and the check-in snooze are session-local (in-memory Riverpod state in the user-keyed root scope). No cycle data in local storage.

**Consequences:** Trainers get no visibility, by design; the service role (dashboard/SQL editor) still bypasses RLS. Students whose intake has no `sexo` (older intakes, custom schemas that removed the field) never see the prompt but can still opt in from Mi perfil. Dismissals reappear on a fresh app load. Prediction is a simple average, not medical advice; copy says so.

## ADR-0XX: Menstrual cycle — opt-in sharing with the student's trainer

**Status:** Accepted (2026-12-04). Supersedes the "trainers get no visibility" consequence of ADR "Menstrual cycle tracking (student-only, owner-only data)" for reads only. Migration `add_menstrual_cycle_trainer_sharing.sql` applied to prod.

**Context:** Alan (client) asked to see, from the student's profile, what she logged. The data is sensitive health data, so visibility must stay under the student's control.

**Decision:**
- New column `menstrual_cycle_settings.share_with_trainer` (default false). Student turns it on with "Compartir con mi entrenador" on the cycle screen (shown only while tracking is on).
- Two SELECT-only policies: her own trainer (`athletes.trainer_id = private.my_trainer_id()`) reads settings and entries while `enabled AND share_with_trainer`. No trainer insert/update/delete, no admin access.
- Trainer sees a read-only "Ciclo menstrual" card in the student Progreso tab (last period, estimated next, average length, recent starts); nothing renders when not shared.

**Consequences:** RLS-tested on prod in a rolled-back transaction: own trainer 0 rows with sharing off / 1+1 with sharing on / UPDATE affects 0 rows; another trainer 0 rows. Turning sharing or tracking off hides the data immediately. Changing trainer moves visibility to the new trainer (follows `athletes.trainer_id`).

## ADR-0XX: Gym role ("Gimnasio") and profes de sala

**Status:** Accepted (2026-12-04). Schema `add_gym_role.sql` applied to prod; admin-auth redeployed; app on branch `feat/gym-role`.

**Context:** The client wants gyms as a third staff profile: a gym invites its floor trainers ("profes de sala") who manage the gym's students, oversees routines/exercises and gets an activity dashboard. Until now every staff path was student → `athletes.trainer_id` → trainer; no org concept existed.

**Decision:**
- New role `gym` (`profiles_role_check`), table `gyms` (owner `user_id`, name, phone, `max_students`), link `trainers.gym_id`. A trainer belongs to at most one gym; "trainer_gym" is derived (`gym_id is not null`), no extra tag column.
- Gym access is READ-ONLY via separate permissive `*_gym_read` SELECT policies (athletes, routines + exercises/day titles, athlete_routines, planning_reviews, private exercises + trainer media, workout_sessions, check_ins, streaks, daily_steps, body_progress, athlete_intake) using `private.my_gym_id / gym_trains_athlete / gym_has_trainer`. Existing policies untouched. No access to messages, meal plans or billing.
- Gym writes only through SECURITY DEFINER RPCs `gym_reassign_student` and `gym_remove_trainer` (0 students; deactivates the profile), plus its own name/phone. Guard triggers: trainers cannot change their `gym_id`; gyms cannot change their cap/owner.
- Billing: profes de sala share the gym cap (`gyms.max_students`, null = unlimited, set by admin), enforced gym-wide in `private.enforce_max_students`; trainer subscriptions don't apply to them. Mercado Pago gym plans are future work.
- Provisioning is server-side in admin-auth (`create_gym` admin, `create_gym_trainer` gym caller with the gym taken from the JWT, `resend_invitation`); failed provisioning deletes the auth user.
- Dashboard data comes from `gym_dashboard_metrics()` (Argentina local time): active students, sessions per day/hour/weekday, per-profe activity, inactive students (90-day window).

**Consequences:** RLS tested in rolled-back transactions on prod (own gym vs other gym vs trainer; no writes; cross-gym RPC rejection; cap). A trainer moved into a gym exposes their students to that gym and switches to the gym cap; only admins can link/unlink. Students and trainers see no gym-specific UI beyond the profe's "Profe de sala · gym" card. The gym cannot see chats by design.

## ADR-0XX: Scheduled planning blocks (phases by week)

**Status:** Accepted (2026-12-04). Migration `add_scheduled_planning_blocks.sql` applied to prod (pg_cron `activate-scheduled-plannings`, 00:05 Argentina).

**Context:** Alan asked to change the routine by week within a plan (e.g. weeks 1–4 at 10–12 reps, weeks 5–8 at 6–8 reps). A planning block was one `athlete_routines` row pointing at one routine, and assigning always deactivated the previous block, so phases had to be swapped by hand on the day.

**Decision:**
- Phases are chained blocks: the trainer assigns the next routine with a FUTURE start date ("Programar siguiente bloque" on the planning screen, or any future start in the assign sheet). No per-week overrides on `routine_exercises` (option C, deferred).
- `is_active` now means "current OR scheduled". The current block is the newest active block whose start date has passed (`currentBlock()` in `lib/core/utils/planning.dart`); the student app already selected it that way, so the switch happens on the start date itself.
- Assigning with a start of today or earlier deactivates only started blocks (scheduled ones survive). Assigning with a future start deactivates scheduled blocks starting on/after it and trims overlapping current blocks to end the day before.
- Daily SECURITY DEFINER job `activate_scheduled_plannings()` deactivates older active blocks once a newer one has started, so history stays clean. Scheduled blocks can be cancelled (deleted) before they start.

**Consequences:** Every reader of the "active routine" must use `currentBlock()` / `start_date <= today` (student detail, gym detail, trainer stats, in-person session picker); `routine_detail_screen` still counts scheduled students as assigned. When a phase was pre-scheduled, the old block is deactivated at 00:05 before the 08:00 "planificación finalizada" job runs, so no end-of-phase notification is sent for it (the next phase is already planned).

## ADR-0XX: Trainer self-training via a self athlete row

**Status:** Accepted (2026-12-07). Migration `add_trainer_self_athlete.sql` applied to prod.

**Context:** Martu's redesign adds a "Mis alumnos | Mi entrenamiento" toggle to the trainer home; "Mi entrenamiento" is the student home for the trainer themself. Trainers had no athlete row, so they could not own routines, workouts, check-ins or weight logs.

**Decision:**
- Each trainer gets at most one `athletes` row with `is_self = true`, `user_id` = the trainer's auth user, `trainer_id` = their own trainer id (partial unique index). Created lazily by the SECURITY DEFINER RPC `ensure_my_self_athlete()` (caller identity only).
- The whole student flow is reused unchanged: student-own RLS keys on `private.my_athlete_id()` (role-agnostic) and trainer writes on `trains_athlete`, so no policy changes were needed.
- Guard trigger `guard_athlete_is_self`: `is_self` only valid when the row's user is that trainer's user, immutable, and the self row cannot change trainer (stops hiding real students from the cap).
- The self row is excluded from everything that counts, lists or notifies students: plan/gym caps (`enforce_max_students`), workout-completed and planning-finished notifications, gym read access (`gym_trains_athlete`), gym/admin metrics, `trainer_stats`/`athlete_rankings`, client student lists/stats/finance/plannings, `mp-subscribe` roster check, and `admin-auth delete_student` refuses it.
- The trainer assigns themself routines and meal plans from the Mi entrenamiento tab through the existing assign sheets.

**Consequences:** Any new query over a trainer's students must filter `is_self = false`. A user cannot be both a trainer and another trainer's student (athletes.user_id is unique).

## ADR-0XX: Check-in review and trainer feedback

**Status:** Accepted (2026-12-07). Migration `add_check_in_review.sql` applied to prod.

**Context:** Martu's "Recap del mes" screen lets the trainer mark a check-in reviewed and send feedback; Alan wants the student to see that feedback when opening the check-in photo.

**Decision:**
- New `check_ins` columns `reviewed_at`, `reviewed_by`, `trainer_feedback`, `feedback_at`, written only by the SECURITY DEFINER RPC `review_check_in(id, feedback)` (owning trainer or admin; feedback trimmed, max 2000 chars; notifies the student in the same transaction).
- Table-level INSERT/UPDATE on `check_ins` was revoked from `authenticated`/`anon` and re-granted on the 7 pre-existing columns only, because the student policy is FOR ALL and students and trainers share a DB role.
- Existing check-ins were backfilled as reviewed. "Por revisar" now also counts a latest check-in with `reviewed_at` null.
- The recap covers the period between the previous and the latest check-in (computed client-side in `lib/core/utils/check_in_recap.dart`).

**Consequences:** Any future client-writable `check_ins` column needs an explicit column grant.

## 2026-12-22 — Trainer lead form ("Formulario de solicitud") via a public Edge Function

**Status:** Accepted

**Context:** Coaches (Alan first) link a Google Form in their Instagram bio so prospects can leave their details. Alan wants that inside PRGS: each trainer builds their own form, and leads arrive in the app with a notification.

**Decision:**
- One `lead_forms` row per trainer (slug, title, description, `fields` jsonb in the same shape as intake form DTOs, `is_active`). Submissions go to `leads` (raw `responses`, plus `name/email/phone/instagram` copied out of the responses and a triage `status`).
- The public page is a static HTML file (`web/s/index.html`, served at `prgs.app/s/<slug>` by a `_redirects` rule), not a Flutter route. It loads instantly in Instagram's in-app browser.
- anon never touches the tables. The public Edge Function `lead-form` (verify_jwt off) serves `get` and `submit` with the service role. It validates against the stored schema, drops unknown keys, caps lengths, uses a honeypot, and rate-limits by hashed IP (5/h) and per form (200/day) through `lead_submit_attempts`. On each new lead it writes a `new_lead` notification and emails the trainer through Resend.
- Trainers manage their own form under RLS (`private.my_trainer_id()`). On `leads` they can only read, delete, and update `status` (column grant). There is no client INSERT. Profes de sala (gym trainers) don't see the feature.
- "Invitar como alumno" reuses the trainer's existing signup link, sent by WhatsApp or email.

**Consequences:** Lead field keys are the contract with past leads, so the editor never lets a trainer edit them. A new public field type has to be supported in three places: the page, `_shared/lead.ts`, and the editor. Deploy the function with `deno bundle` + MCP (the CLI gets 403 on this project).

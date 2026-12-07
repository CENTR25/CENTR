import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/utils/menstrual_cycle.dart';
import '../models/menstrual_cycle_entry.dart';
import '../models/menstrual_cycle_log.dart';
import '../models/menstrual_cycle_settings.dart';
import 'auth_service.dart';
import 'student_service.dart';
import 'supabase_service.dart';

/// Student-owned, opt-in menstrual cycle tracking. Sensitive health data:
/// RLS restricts writes to `user_id = auth.uid()`; her own trainer can only
/// READ, and only while she has turned on `share_with_trainer` (see
/// add_menstrual_cycle_tracking.sql + add_menstrual_cycle_trainer_sharing.sql). Nothing here is persisted on the device;
/// the providers below live in the user-keyed root ProviderScope (main.dart),
/// so they are discarded on logout / user switch.
///
/// Reads throw on failure (e.g. table missing) so the UI hides every cycle
/// card instead of offering a prompt it cannot save.
class MenstrualCycleService {
  final SupabaseClient _client;

  MenstrualCycleService(this._client);

  String get _uid {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw StateError('Not signed in');
    return id;
  }

  Future<MenstrualCycleSettings> getSettings() async {
    final row = await _client
        .from('menstrual_cycle_settings')
        .select(
            'enabled, typical_cycle_length, prompt_answered_at, share_with_trainer')
        .eq('user_id', _uid)
        .maybeSingle();
    return row == null
        ? MenstrualCycleSettings.off
        : MenstrualCycleSettings.fromJson(row);
  }

  Future<List<MenstrualCycleEntry>> getEntries() async {
    final rows = await _client
        .from('menstrual_cycle_entries')
        .select('id, period_start')
        .eq('user_id', _uid)
        .order('period_start', ascending: false);
    return (rows as List)
        .map((r) => MenstrualCycleEntry.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  // Upsert only writes the columns in the payload, so each setter leaves the
  // other settings untouched.
  Future<void> _upsertSettings(Map<String, dynamic> values) async {
    await _client.from('menstrual_cycle_settings').upsert({
      'user_id': _uid,
      ...values,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id');
  }

  /// Turning tracking on/off from the screen also counts as answering the
  /// one-time prompt, so it never shows after she has decided.
  Future<void> setEnabled(bool enabled) => _upsertSettings({
        'enabled': enabled,
        'prompt_answered_at': DateTime.now().toUtc().toIso8601String(),
      });

  /// One-time home prompt: "Sí" enables tracking, "Ahora no" only records the
  /// answer. Either way it never re-asks.
  Future<void> answerPrompt({required bool enable}) => _upsertSettings({
        if (enable) 'enabled': true,
        'prompt_answered_at': DateTime.now().toUtc().toIso8601String(),
      });

  Future<void> setShareWithTrainer(bool share) =>
      _upsertSettings({'share_with_trainer': share});

  /// Trainer view of a student's cycle. Null unless she tracks AND shares:
  /// RLS returns no settings row otherwise.
  Future<({MenstrualCycleSettings settings, List<MenstrualCycleEntry> entries})?>
      getSharedCycle(String studentUserId) async {
    final row = await _client
        .from('menstrual_cycle_settings')
        .select('enabled, typical_cycle_length, share_with_trainer')
        .eq('user_id', studentUserId)
        .maybeSingle();
    if (row == null) return null;
    final rows = await _client
        .from('menstrual_cycle_entries')
        .select('id, period_start')
        .eq('user_id', studentUserId)
        .order('period_start', ascending: false);
    return (
      settings: MenstrualCycleSettings.fromJson(row),
      entries: (rows as List)
          .map((r) => MenstrualCycleEntry.fromJson(r as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<void> setTypicalCycleLength(int? days) =>
      _upsertSettings({'typical_cycle_length': days});

  Future<void> addEntry(DateTime periodStart) async {
    await _client.from('menstrual_cycle_entries').insert({
      'user_id': _uid,
      'period_start': toDateColumn(periodStart),
    });
  }

  Future<void> updateEntry(String id, DateTime periodStart) async {
    await _client
        .from('menstrual_cycle_entries')
        .update({'period_start': toDateColumn(periodStart)})
        .eq('id', id)
        .eq('user_id', _uid);
  }

  // ── Contraceptive method + daily mood/symptoms (owner-only tables, never
  // shared with trainers: add_menstrual_cycle_health_logs.sql) ──────────────

  Future<String?> getContraceptiveMethod() async {
    final row = await _client
        .from('menstrual_cycle_health')
        .select('contraceptive_method')
        .eq('user_id', _uid)
        .maybeSingle();
    return row?['contraceptive_method'] as String?;
  }

  Future<void> setContraceptiveMethod(String? method) async {
    await _client.from('menstrual_cycle_health').upsert({
      'user_id': _uid,
      'contraceptive_method': method,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id');
  }

  /// Most recent logs first.
  Future<List<MenstrualCycleLog>> getRecentLogs({int limit = 14}) async {
    final rows = await _client
        .from('menstrual_cycle_daily_logs')
        .select('log_date, mood, symptoms')
        .eq('user_id', _uid)
        .order('log_date', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((r) => MenstrualCycleLog.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// One row per day; saving again replaces that day's mood/symptoms.
  Future<void> saveLog(
    DateTime date, {
    String? mood,
    required List<String> symptoms,
  }) async {
    await _client.from('menstrual_cycle_daily_logs').upsert({
      'user_id': _uid,
      'log_date': toDateColumn(date),
      'mood': mood,
      'symptoms': symptoms,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id,log_date');
  }

  Future<void> deleteLog(DateTime date) async {
    await _client
        .from('menstrual_cycle_daily_logs')
        .delete()
        .eq('user_id', _uid)
        .eq('log_date', toDateColumn(date));
  }

  /// Turns tracking off and erases everything she has logged: period dates,
  /// daily mood/symptoms and contraceptive method. Sharing is switched off
  /// too, so nothing stays visible to the trainer.
  Future<void> disableAndDeleteAll() async {
    final uid = _uid;
    await _client.from('menstrual_cycle_entries').delete().eq('user_id', uid);
    await _client
        .from('menstrual_cycle_daily_logs')
        .delete()
        .eq('user_id', uid);
    await _client.from('menstrual_cycle_health').delete().eq('user_id', uid);
    await _upsertSettings({
      'enabled': false,
      'share_with_trainer': false,
      'prompt_answered_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> deleteEntry(String id) async {
    await _client
        .from('menstrual_cycle_entries')
        .delete()
        .eq('id', id)
        .eq('user_id', _uid);
  }
}

final menstrualCycleServiceProvider = Provider<MenstrualCycleService>((ref) {
  return MenstrualCycleService(ref.watch(supabaseClientProvider));
});

final menstrualCycleSettingsProvider =
    FutureProvider.autoDispose<MenstrualCycleSettings>((ref) {
  return ref.read(menstrualCycleServiceProvider).getSettings();
});

final menstrualCycleEntriesProvider =
    FutureProvider.autoDispose<List<MenstrualCycleEntry>>((ref) {
  return ref.read(menstrualCycleServiceProvider).getEntries();
});

final menstrualContraceptiveProvider =
    FutureProvider.autoDispose<String?>((ref) {
  return ref.read(menstrualCycleServiceProvider).getContraceptiveMethod();
});

final menstrualCycleLogsProvider =
    FutureProvider.autoDispose<List<MenstrualCycleLog>>((ref) {
  return ref.read(menstrualCycleServiceProvider).getRecentLogs();
});

/// Trainer: a student's shared cycle (keyed by the student's auth user id).
final sharedMenstrualCycleProvider = FutureProvider.autoDispose.family<
    ({MenstrualCycleSettings settings, List<MenstrualCycleEntry> entries})?,
    String>((ref, studentUserId) {
  return ref
      .read(menstrualCycleServiceProvider)
      .getSharedCycle(studentUserId);
});

/// Which cycle cards apply today; null when tracking is off. Entries are only
/// fetched once she has opted in.
final menstrualCycleHomeStateProvider =
    FutureProvider.autoDispose<CycleHomeState?>((ref) async {
  final settings = await ref.watch(menstrualCycleSettingsProvider.future);
  if (!settings.enabled) return null;
  final entries = await ref.watch(menstrualCycleEntriesProvider.future);
  return cycleHomeState(
    starts: entries.map((e) => e.periodStart).toList(),
    typicalLength: settings.typicalCycleLength,
    today: DateTime.now(),
  );
});

/// True when the one-time "¿Querés registrar tu ciclo menstrual?" card should
/// show: intake completed, intake `sexo` = Femenino (read-only from her own
/// athlete_intake row), not answered yet, not already tracking.
final menstrualCyclePromptProvider =
    FutureProvider.autoDispose<bool>((ref) async {
  final settings = await ref.watch(menstrualCycleSettingsProvider.future);
  if (settings.enabled || settings.promptAnsweredAt != null) return false;
  final user = ref.watch(currentUserProvider);
  if (user == null || !user.hasCompletedIntake) return false;
  final intake = await ref.read(studentServiceProvider).getMyIntake();
  final responses = intake?['responses'];
  return shouldOfferCyclePrompt(
    intakeSexo: responses is Map ? responses['sexo'] : null,
    intakeCompleted: true,
    alreadyAnswered: false,
    enabled: false,
  );
});

/// True when the student's own intake says `sexo` = Masculino. Used to hide
/// the cycle-tracking entry point; unknown / not answered -> false (shown).
final studentIsMaleProvider = FutureProvider.autoDispose<bool>((ref) async {
  final intake = await ref.read(studentServiceProvider).getMyIntake();
  final responses = intake?['responses'];
  return isExplicitlyMale(responses is Map ? responses['sexo'] : null);
});

/// Session-local banner dismissals (keys like `pre:2026-12-08`). In memory
/// only; the user-keyed root scope drops it on logout / user switch.
final menstrualCycleDismissedProvider =
    StateProvider<Set<String>>((ref) => const {});

/// Session-local "Todavía no" snooze for the monthly check-in card.
final menstrualCycleCheckInSnoozeProvider =
    StateProvider<DateTime?>((ref) => null);

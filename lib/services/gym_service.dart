import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/gym_metrics.dart';
import 'supabase_service.dart';

/// Data access for the gym role. Everything here is READ-ONLY through RLS
/// (`*_gym_read` policies in add_gym_role.sql) except: the gym's own profile
/// row, the two RPCs (reassign student, remove profe) and profe provisioning
/// through the admin-auth Edge Function. Providers live in the user-keyed
/// root ProviderScope, so they reset on logout / user switch.
class GymService {
  final SupabaseClient _client;

  GymService(this._client);

  String get _uid {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw StateError('Not signed in');
    return id;
  }

  Future<Map<String, dynamic>?> getMyGym() async {
    final row = await _client
        .from('gyms')
        .select('id, name, logo_url, phone, max_students')
        .eq('user_id', _uid)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  Future<void> updateMyGym({required String name, String? phone}) async {
    await _client.from('gyms').update({
      'name': name.trim(),
      'phone': (phone ?? '').trim().isEmpty ? null : phone!.trim(),
    }).eq('user_id', _uid);
  }

  Future<GymMetrics?> getMetrics({int days = 30}) async {
    final res =
        await _client.rpc('gym_dashboard_metrics', params: {'p_days': days});
    if (res is! Map) return null;
    return GymMetrics.fromJson(Map<String, dynamic>.from(res));
  }

  /// The gym's profes with login state and student count.
  Future<List<Map<String, dynamic>>> getTrainers(String gymId) async {
    final rows = await _client
        .from('trainers')
        .select('id, user_id, name, specialty, profile_photo, created_at, '
            'profiles!inner(email, first_login_at, is_active)')
        .eq('gym_id', gymId)
        .order('name', ascending: true);
    final trainers = [for (final r in rows) Map<String, dynamic>.from(r)];
    if (trainers.isEmpty) return trainers;
    final athletes = await _client
        .from('athletes')
        .select('trainer_id')
        .eq('is_self', false)
        .inFilter('trainer_id', [for (final t in trainers) t['id']]);
    final counts = <String, int>{};
    for (final a in athletes) {
      final tid = a['trainer_id']?.toString();
      if (tid != null) counts[tid] = (counts[tid] ?? 0) + 1;
    }
    for (final t in trainers) {
      t['students_count'] = counts[t['id']] ?? 0;
    }
    return trainers;
  }

  /// Every student of the gym's profes.
  Future<List<Map<String, dynamic>>> getStudents(String gymId) async {
    final rows = await _client
        .from('athletes')
        .select('id, user_id, name, avatar_url, trainer_id, created_at, '
            'access_blocked, trainers!inner(name, gym_id)')
        .eq('trainers.gym_id', gymId)
        .eq('is_self', false)
        .order('name', ascending: true);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  /// Read-only student overview: profile, active routine/planning, recent
  /// completed sessions and check-in count.
  Future<Map<String, dynamic>?> getStudentDetail(String athleteId) async {
    final row = await _client
        .from('athletes')
        .select('id, user_id, name, avatar_url, trainer_id, created_at, '
            'goal, training_level, phone, access_blocked, '
            'trainers(name), '
            'athlete_routines(id, routine_id, start_date, end_date, '
            'is_active, routines(title, days_per_week))')
        .eq('id', athleteId)
        .maybeSingle();
    if (row == null) return null;
    final detail = Map<String, dynamic>.from(row);
    final sessions = await _client
        .from('workout_sessions')
        .select('id, started_at, duration_seconds, sets_completed, '
            'routines(title)')
        .eq('athlete_id', athleteId)
        .eq('is_completed', true)
        .order('started_at', ascending: false)
        .limit(20);
    detail['sessions'] = [for (final s in sessions) Map<String, dynamic>.from(s)];
    final userId = detail['user_id']?.toString();
    if (userId != null) {
      final checkIns = await _client
          .from('check_ins')
          .select('created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .limit(1);
      detail['last_check_in'] =
          checkIns.isEmpty ? null : checkIns.first['created_at'];
    }
    return detail;
  }

  Future<List<Map<String, dynamic>>> getTrainerRoutines(
      String trainerId) async {
    final rows = await _client
        .from('routines')
        .select('id, title, objective, level, days_per_week, created_at')
        .eq('trainer_id', trainerId)
        .order('created_at', ascending: false);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  /// Routine with its day titles and exercises (ordered by day, position).
  Future<Map<String, dynamic>?> getRoutine(String routineId) async {
    final row = await _client
        .from('routines')
        .select('id, title, objective, level, days_per_week, week_days, '
            'description, '
            'routine_day_titles(day_number, title), '
            'routine_exercises(id, day_number, order_index, sets, '
            'reps_target, weight_target, rest_seconds, comment, '
            'dropset_set, dropset_drops, dropset_sets, '
            'exercises(name, muscle_group))')
        .eq('id', routineId)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  Future<void> reassignStudent(String athleteId, String trainerId) =>
      _client.rpc('gym_reassign_student',
          params: {'p_athlete_id': athleteId, 'p_trainer_id': trainerId});

  Future<void> removeTrainer(String trainerId) =>
      _client.rpc('gym_remove_trainer', params: {'p_trainer_id': trainerId});

  /// Creates the profe account + invitation server-side. Returns the
  /// invitation link, temp password and whether the email went out.
  Future<({String link, String tempPassword, bool emailSent})> inviteTrainer({
    required String email,
    required String name,
    String? specialty,
  }) async {
    final res = await _invoke({
      'action': 'create_gym_trainer',
      'email': email,
      'name': name,
      if (specialty != null && specialty.trim().isNotEmpty)
        'specialty': specialty.trim(),
    });
    return (
      link: res['link']?.toString() ?? '',
      tempPassword: res['temp_password']?.toString() ?? '',
      emailSent: res['sent'] == true,
    );
  }

  Future<({String link, bool emailSent})> resendInvitation(
      String userId) async {
    final res = await _invoke({'action': 'resend_invitation', 'user_id': userId});
    return (link: res['link']?.toString() ?? '', emailSent: res['sent'] == true);
  }

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    try {
      final res = await _client.functions.invoke('admin-auth', body: body);
      return Map<String, dynamic>.from(res.data as Map);
    } on FunctionException catch (e) {
      final details = e.details;
      final message = details is Map ? details['error']?.toString() : null;
      throw Exception(message ?? 'Operación fallida (${e.status})');
    }
  }
}

final gymServiceProvider = Provider<GymService>((ref) {
  return GymService(ref.watch(supabaseClientProvider));
});

final myGymProvider = FutureProvider<Map<String, dynamic>?>((ref) {
  return ref.watch(gymServiceProvider).getMyGym();
});

/// For a signed-in TRAINER: their gym (`{id, name, max_students}`) when they
/// are a profe de sala, null for an independent trainer. Profes skip the
/// per-trainer subscription UI; the gym's cap applies server-side.
final myTrainerGymProvider =
    FutureProvider<Map<String, dynamic>?>((ref) async {
  final client = ref.watch(supabaseClientProvider);
  final uid = client.auth.currentUser?.id;
  if (uid == null) return null;
  final row = await client
      .from('trainers')
      .select('gym_id, gyms(id, name, max_students)')
      .eq('user_id', uid)
      .maybeSingle();
  final gym = row?['gyms'];
  return gym is Map ? Map<String, dynamic>.from(gym) : null;
});

final gymMetricsProvider = FutureProvider.autoDispose<GymMetrics?>((ref) {
  return ref.watch(gymServiceProvider).getMetrics();
});

final gymTrainersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final gym = await ref.watch(myGymProvider.future);
  if (gym == null) return const [];
  return ref.watch(gymServiceProvider).getTrainers(gym['id'].toString());
});

final gymStudentsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final gym = await ref.watch(myGymProvider.future);
  if (gym == null) return const [];
  return ref.watch(gymServiceProvider).getStudents(gym['id'].toString());
});

final gymStudentDetailProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>?, String>((ref, athleteId) {
  return ref.watch(gymServiceProvider).getStudentDetail(athleteId);
});

final gymTrainerRoutinesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, trainerId) {
  return ref.watch(gymServiceProvider).getTrainerRoutines(trainerId);
});

final gymRoutineProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>?, String>((ref, routineId) {
  return ref.watch(gymServiceProvider).getRoutine(routineId);
});

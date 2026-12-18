import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/analytics/analytics.dart';
import '../core/utils/cardio_format.dart';
import '../core/utils/billing_format.dart' show asStr;
import 'supabase_service.dart';
import 'storage_service.dart';
import 'exercise_import.dart';
import '../core/constants/app_constants.dart';
import '../models/trainer_task_model.dart';
import '../models/athlete_schedule_slot.dart';
import '../models/plan_folder.dart';

/// Service for trainer-specific operations
class TrainerService {
  final SupabaseClient _client;

  TrainerService(this._client);

  String? get currentUserId => _client.auth.currentUser?.id;

  /// Get trainer ID from trainers table (not user_id)
  Future<String?> _getTrainerId() async {
    final userId = currentUserId;
    if (userId == null) {
      debugPrint('🔴 _getTrainerId: No user logged in');
      return null;
    }

    debugPrint('🔍 _getTrainerId: Buscando trainer para user_id: $userId');

    final result = await _client
        .from('trainers')
        .select('id')
        .eq('user_id', userId)
        .maybeSingle();

    final trainerId = result?['id'] as String?;
    debugPrint('🔍 _getTrainerId: trainer_id encontrado: $trainerId');

    return trainerId;
  }

  /// Public accessor for the current trainer's `trainers.id` (UI ownership checks).
  Future<String?> getTrainerId() => _getTrainerId();

  /// The trainer's own "Mi entrenamiento" athlete id (athletes.is_self row).
  /// Created lazily server-side by the SECURITY DEFINER RPC
  /// ensure_my_self_athlete (see add_trainer_self_athlete.sql).
  Future<String> ensureMySelfAthlete() async {
    final id = await _client.rpc('ensure_my_self_athlete');
    return id as String;
  }

  // ==================== PREFERENCES ====================

  /// Get the current trainer's default rest (seconds) for new exercises.
  /// Falls back to 60 if no trainer row / value is found.
  Future<int> getDefaultRestSeconds() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return 60;

    final result = await _client
        .from('trainers')
        .select('default_rest_seconds')
        .eq('id', trainerId)
        .maybeSingle();

    return (result?['default_rest_seconds'] as int?) ?? 60;
  }

  /// Update the current trainer's default rest (seconds) for new exercises.
  Future<void> updateDefaultRestSeconds(int seconds) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return;

    await _client
        .from('trainers')
        .update({'default_rest_seconds': seconds})
        .eq('id', trainerId);
  }

  /// Get the current trainer's "Lectura Obligatoria" text (null if unset).
  Future<String?> getRequiredReading() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return null;

    final result = await _client
        .from('trainers')
        .select('required_reading')
        .eq('id', trainerId)
        .maybeSingle();

    return result?['required_reading'] as String?;
  }

  /// Save the current trainer's "Lectura Obligatoria" text. Empty clears it.
  Future<void> updateRequiredReading(String text) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return;

    final trimmed = text.trim();
    await _client
        .from('trainers')
        .update({'required_reading': trimmed.isEmpty ? null : trimmed})
        .eq('id', trainerId);
  }

  // ==================== NOTIFICATION PREFERENCES ====================

  /// Default notification toggles when the trainer has no stored row yet.
  static const Map<String, bool> defaultNotificationPrefs = {
    'workout_completed': true,
    'inactive_7d': false,
    'student_message': true,
    'prgs_news': false,
  };

  /// Read the current trainer's notification toggles, falling back to defaults.
  Future<Map<String, bool>> getNotificationPrefs() async {
    final userId = currentUserId;
    if (userId == null) return Map.of(defaultNotificationPrefs);

    final row = await _client
        .from('trainer_notification_prefs')
        .select()
        .eq('user_id', userId)
        .maybeSingle();

    if (row == null) return Map.of(defaultNotificationPrefs);

    return {
      for (final key in defaultNotificationPrefs.keys)
        key: (row[key] as bool?) ?? defaultNotificationPrefs[key]!,
    };
  }

  /// Upsert a single notification toggle for the current trainer.
  Future<void> updateNotificationPref(String key, bool value) async {
    final userId = currentUserId;
    if (userId == null) return;

    await _client.from('trainer_notification_prefs').upsert({
      'user_id': userId,
      key: value,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  // ==================== STUDENTS ====================

  /// Get all students for current trainer
  Future<List<Map<String, dynamic>>> getMyStudents() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) {
      debugPrint('🔴 getMyStudents: No trainer_id, returning empty list');
      return [];
    }

    debugPrint(
      '🔍 getMyStudents: Buscando alumnos para trainer_id: $trainerId',
    );

    // Use left join instead of inner to see all athletes
    final response = await _client
        .from('athletes')
        .select('*, profiles(*), streaks(*)')
        .eq('trainer_id', trainerId)
        // The trainer's own "Mi entrenamiento" row is not a student.
        .eq('is_self', false)
        .order('created_at', ascending: false);

    debugPrint('📦 getMyStudents RAW response: $response');
    debugPrint('✅ getMyStudents: Encontrados ${response.length} alumnos');

    final students = List<Map<String, dynamic>>.from(response);
    await _attachLatestCheckInReview(students);
    return students;
  }

  /// Adds `latest_check_in_id` / `latest_check_in_reviewed_at` to each student
  /// so the dashboard can flag "latest check-in not reviewed yet". check_ins
  /// keys on the profile user_id (not athlete_id) so it is a separate read,
  /// limited to the last 60 days (older check-ins never count as pending).
  /// Best-effort: on failure students simply keep the schedule-only rule.
  Future<void> _attachLatestCheckInReview(
    List<Map<String, dynamic>> students,
  ) async {
    final userIds = students
        .map((s) => s['user_id'] as String?)
        .whereType<String>()
        .toList();
    if (userIds.isEmpty) return;
    try {
      final since = DateTime.now()
          .toUtc()
          .subtract(const Duration(days: 60))
          .toIso8601String();
      final rows = await _client
          .from('check_ins')
          .select('id, user_id, created_at, reviewed_at')
          .inFilter('user_id', userIds)
          .gte('created_at', since)
          .order('created_at', ascending: false)
          .limit(5000);
      final latestByUser = <String, Map<String, dynamic>>{};
      for (final r in rows as List) {
        final m = Map<String, dynamic>.from(r as Map);
        // Newest first: first row seen per user is their latest check-in.
        latestByUser.putIfAbsent(m['user_id'] as String, () => m);
      }
      for (final s in students) {
        final latest = latestByUser[s['user_id']];
        if (latest == null) continue;
        s['latest_check_in_id'] = latest['id'];
        s['latest_check_in_reviewed_at'] = latest['reviewed_at'];
      }
    } catch (e) {
      debugPrint('⚠️ _attachLatestCheckInReview failed: $e');
    }
  }

  /// Fires the one-time `first_student` marketing event.
  ///
  /// Students join on their own device via the invite link, so the trainer's
  /// app only learns about them when it loads the list. [studentCount] comes
  /// from that server read. The event is claimed with an atomic guarded update
  /// of trainers.analytics_first_student_at (see
  /// add_trainer_first_student_flag.sql), so it fires once per trainer even
  /// across devices. Any failure (e.g. migration not applied) is swallowed.
  Future<void> reportFirstStudentIfNew(int studentCount) async {
    if (studentCount < 1) return;
    try {
      final trainerId = await _getTrainerId();
      if (trainerId == null) return;
      final claimed = await _client
          .from('trainers')
          .update({
            'analytics_first_student_at':
                DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', trainerId)
          .isFilter('analytics_first_student_at', null)
          .select('id');
      if ((claimed as List).isNotEmpty) Analytics.firstStudent();
    } catch (e) {
      debugPrint('reportFirstStudentIfNew: ignored: $e');
    }
  }

  /// Get student count for current trainer
  Future<int> getStudentCount() async {
    final students = await getMyStudents();
    return students.length;
  }

  /// Get unique invite link for current trainer
  /// This link can be shared via WhatsApp, email, or any medium
  Future<String> getMyInviteLink() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    // Generate a shareable link with trainer ID encoded
    return '${AppConstants.inviteBaseUrl}?trainer=$trainerId';
  }

  /// Get student details with progress
  /// Resolve an athlete row id (athletes.id) from a student's auth user_id.
  /// Used to open the student detail from notifications that only carry the
  /// student's user_id (e.g. legacy firstLogin) instead of athlete_id.
  Future<String?> athleteIdForUser(String userId) async {
    final row = await _client
        .from('athletes')
        .select('id')
        .eq('user_id', userId)
        .maybeSingle();
    return row?['id'] as String?;
  }

  Future<Map<String, dynamic>?> getStudentDetails(String studentId) async {
    final response = await _client
        .from('athletes')
        .select('''
          *,
          profiles(*),
          athlete_routines(*, routines(*)),
          athlete_meal_plans(*, meal_plans(*)),
          workout_sessions(*),
          body_progress(*),
          streaks(*),
          daily_steps(*)
        ''')
        .eq('id', studentId)
        .maybeSingle();

    if (response == null) return null;

    // check_ins keys on the profile user_id, not athlete_id, so it can't be
    // embedded in the query above. Also join check_in_photos for full URLs.
    final userId = response['user_id'] as String?;
    if (userId != null) {
      final checkIns = await _client
          .from('check_ins')
          .select(
            'id, created_at, photo_url, photo_urls, comment, assigned_date, '
            'reviewed_at, trainer_feedback, feedback_at, '
            'check_in_photos(id, photo_url, order_index)',
          )
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .limit(20);
      // Normalise photo_urls from check_in_photos when available.
      final normalised = (checkIns as List).map((raw) {
        final ci = Map<String, dynamic>.from(raw as Map);
        final photos = ci['check_in_photos'] as List?;
        if (photos != null && photos.isNotEmpty) {
          final sorted = List<Map<String, dynamic>>.from(photos)
            ..sort((a, b) =>
                ((a['order_index'] as int?) ?? 0)
                    .compareTo((b['order_index'] as int?) ?? 0));
          ci['photo_urls'] =
              sorted.map((p) => p['photo_url'] as String).toList();
        }
        return ci;
      }).toList();
      response['check_ins'] = normalised;
    }

    return response;
  }

  /// Log a weight entry for a student (trainer-initiated)
  Future<void> logStudentWeight(String athleteId, double weight) async {
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    await _client.from('body_progress').insert({
      'athlete_id': athleteId,
      'date': dateStr,
      'body_weight': weight,
    });
  }

  /// Remove one of a student's weight entries (see StudentService
  /// .clearBodyWeight: clears the value, keeps the body_progress row).
  Future<void> clearBodyWeight(String bodyProgressId) async {
    await _client
        .from('body_progress')
        .update({'body_weight': null})
        .eq('id', bodyProgressId);
  }

  /// Permanently delete one of the trainer's students. Removes the auth user,
  /// which cascades to their profile and athlete rows. Server verifies the
  /// caller owns the athlete.
  Future<void> deleteStudent(String athleteId) async {
    try {
      await _client.functions.invoke(
        'admin-auth',
        body: {'action': 'delete_student', 'athlete_id': athleteId},
      );
    } on FunctionException catch (e) {
      final details = e.details;
      final message = details is Map ? details['error']?.toString() : null;
      throw Exception(message ?? 'No se pudo eliminar el alumno (${e.status})');
    }
  }

  /// Update athlete supplements
  Future<void> updateAthleteSupplements(
    String athleteId,
    String daily,
    String chemical,
  ) async {
    await _client
        .from('athletes')
        .update({'daily_supplements': daily, 'chemical_supplements': chemical})
        .eq('id', athleteId);
  }

  /// Update athlete cardio configuration
  Future<void> updateAthleteCardio(
    String athleteId,
    String description,
    List<int> days,
  ) async {
    debugPrint(
      '🏃 updateAthleteCardio: $athleteId, desc: $description, days: $days',
    );

    try {
      await _client
          .from('athletes')
          .update({'cardio_description': description, 'cardio_days': days})
          .eq('id', athleteId);
      debugPrint('✅ updateAthleteCardio success');
    } catch (e) {
      debugPrint('⚠️ updateAthleteCardio failed with standard list: $e');
      debugPrint('🔄 Retrying with Postgres array string format...');

      // Fallback: Try sending as Postgres array string format "{1,2,3}"
      // This is sometimes needed if the column is strict integer[] and JSON parsing fails
      final pgArrayString = '{${days.join(',')}}';

      try {
        await _client
            .from('athletes')
            .update({
              'cardio_description': description,
              'cardio_days': pgArrayString,
            })
            .eq('id', athleteId);
        debugPrint('✅ updateAthleteCardio success with PG string');
      } catch (retryError) {
        debugPrint('❌ updateAthleteCardio retry failed: $retryError');
        rethrow;
      }
    }
  }

  /// Structured cardio update (activity/duration/level/note + days). Also
  /// writes a derived cardio_description for backward-compatible displays.
  Future<void> updateAthleteCardioFull(
    String athleteId, {
    String? activity,
    String? duration,
    String? level,
    String? note,
    String? timing,
    required List<int> days,
  }) async {
    final desc = cardioSummary(
      activity: activity,
      duration: duration,
      level: level,
    );

    final updates = <String, dynamic>{
      'cardio_activity': activity,
      'cardio_duration': duration,
      'cardio_level': level,
      'cardio_note': note,
      'cardio_timing': timing,
      'cardio_description': desc.isEmpty ? null : desc,
      'cardio_days': days,
    };

    try {
      await _client.from('athletes').update(updates).eq('id', athleteId);
    } catch (_) {
      // Fallback for strict integer[] columns.
      await _client
          .from('athletes')
          .update({...updates, 'cardio_days': '{${days.join(',')}}'})
          .eq('id', athleteId);
    }
  }

  // ==================== STRUCTURED SUPPLEMENTS ====================

  /// All structured supplements for an athlete, grouped-friendly order.
  Future<List<Map<String, dynamic>>> getAthleteSupplements(
    String athleteId,
  ) async {
    final res = await _client
        .from('athlete_supplements')
        .select()
        .eq('athlete_id', athleteId)
        .order('category', ascending: true)
        .order('order_index', ascending: true);
    return List<Map<String, dynamic>>.from(res);
  }

  /// Insert (no id) or update (with id) one structured supplement.
  /// Returns the saved row.
  Future<Map<String, dynamic>> upsertAthleteSupplement(
    Map<String, dynamic> data,
  ) async {
    final res =
        await _client.from('athlete_supplements').upsert(data).select().single();
    return res;
  }

  Future<void> deleteAthleteSupplement(String id) async {
    await _client.from('athlete_supplements').delete().eq('id', id);
  }

  // ==================== EXERCISES ====================

  /// Get all exercises (global library)
  /// Optionally filter by category, muscleGroup, equipment, target, source.
  Future<List<Map<String, dynamic>>> getExercises({
    String? category,
    String? muscleGroup,
    String? equipment,
    String? target,
    String? source,
    String? search,
  }) async {
    var query = _client.from('exercises').select();

    if (category != null) {
      query = query.eq('category', category);
    }
    if (muscleGroup != null) {
      query = query.eq('muscle_group', muscleGroup);
    }
    if (equipment != null) {
      query = query.eq('equipment', equipment);
    }
    if (target != null) {
      query = query.eq('target', target);
    }
    if (source != null) {
      query = query.eq('source', source);
    }
    if (search != null && search.trim().isNotEmpty) {
      query = query.ilike('name', '%${search.trim()}%');
    }

    final response = await query.order('name', ascending: true);
    // Hidden rows (soft-deleted because a routine still uses them) stay
    // reachable through routines but never show in the library/pickers.
    // RLS already drops hidden globals for non-admins; this also covers the
    // trainer's own hidden rows and admins browsing as trainer.
    final exercises = List<Map<String, dynamic>>.from(response)
        .where((e) => e['is_hidden'] != true)
        .toList();

    // Merge trainer's own media overlay rows so the exercise library
    // shows the trainer's uploaded video/photos on global/seed exercises.
    final trainerId = await _getTrainerId();
    if (trainerId == null || exercises.isEmpty) return exercises;

    final exerciseIds =
        exercises.map((e) => e['id']?.toString()).whereType<String>().toList();

    final overlayRows = await _client
        .from('trainer_exercise_media')
        .select('exercise_id, video_url, image_urls')
        .eq('trainer_id', trainerId)
        .inFilter('exercise_id', exerciseIds);

    if (overlayRows.isEmpty) return exercises;

    final overlayByExercise = <String, Map<String, dynamic>>{};
    for (final row in overlayRows) {
      final eid = row['exercise_id'] as String?;
      if (eid != null) overlayByExercise[eid] = row;
    }

    return exercises.map((ex) {
      final eid = ex['id']?.toString() ?? '';
      final overlay = overlayByExercise[eid];
      if (overlay == null) return ex;

      final updated = Map<String, dynamic>.from(ex);
      final ov = overlay['video_url'] as String?;
      final oi = overlay['image_urls'];
      if (ov != null && ov.isNotEmpty) updated['video_url'] = ov;
      if (oi is List && oi.isNotEmpty) updated['image_urls'] = oi;
      return updated;
    }).toList();
  }

  /// Get single exercise by id (with all seed fields).
  Future<Map<String, dynamic>?> getExercise(String exerciseId) async {
    final response = await _client
        .from('exercises')
        .select()
        .eq('id', exerciseId)
        .maybeSingle();
    return response;
  }

  /// Get exercise categories (distinct, non-null)
  Future<List<String>> getExerciseCategories() async {
    final response = await _client
        .from('exercises')
        .select('category')
        .not('category', 'is', null);

    final categories = response
        .map((e) => e['category'] as String?)
        .where((c) => c != null && c.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();

    return categories;
  }

  /// Get distinct equipment values.
  Future<List<String>> getExerciseEquipments() async {
    final response = await _client
        .from('exercises')
        .select('equipment')
        .not('equipment', 'is', null);

    // equipment is a _text[] column — each row is a List, not a String.
    final result = <String>{};
    for (final row in response) {
      final v = row['equipment'];
      if (v is List) {
        for (final item in v) {
          final s = item?.toString().trim() ?? '';
          if (s.isNotEmpty) result.add(s);
        }
      } else if (v is String && v.isNotEmpty) {
        result.add(v);
      }
    }
    return result.toList();
  }

  /// Get distinct target values.
  Future<List<String>> getExerciseTargets() async {
    final response = await _client
        .from('exercises')
        .select('target')
        .not('target', 'is', null);

    return response
        .map((e) => e['target'] as String?)
        .where((c) => c != null && c.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
  }

  /// Get muscle groups
  Future<List<String>> getMuscleGroups() async {
    final response = await _client
        .from('exercises')
        .select('muscle_group')
        .not('muscle_group', 'is', null);

    final groups = response
        .map((e) => e['muscle_group'] as String?)
        .where((g) => g != null)
        .cast<String>()
        .toSet()
        .toList();

    return groups;
  }

  /// Create custom exercise (private to the current trainer).
  /// The optional fields let a trainer duplicate a global/other exercise into
  /// their own private list (copy-on-edit) carrying over category/equipment/media.
  Future<Map<String, dynamic>> createExercise({
    required String name,
    required String muscleGroup,
    String? instructions,
    String? category,
    List<String>? equipment,
    String? gifUrl,
    String? mediaId,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    final response = await _client
        .from('exercises')
        .insert({
          'name': name,
          'muscle_group': muscleGroup,
          'instructions': instructions,
          if (category != null) 'category': category,
          if (equipment != null && equipment.isNotEmpty) 'equipment': equipment,
          if (gifUrl != null) 'gif_url': gifUrl,
          if (mediaId != null) 'media_id': mediaId,
          'created_by_trainer': trainerId,
          'is_public': false,
          'source': 'trainer',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        })
        .select()
        .single();

    return response;
  }

  /// Delete own exercises. Ones still used by a routine are HIDDEN instead
  /// (routine_exercises cascades on delete). Owner-only server-side.
  Future<DeleteOrHideResult> deleteExercises(List<String> ids) =>
      deleteOrHideExercises(_client, ids);

  /// Single delete — same delete-or-hide rule as the bulk path.
  Future<DeleteOrHideResult> deleteExercise(String exerciseId) =>
      deleteExercises([exerciseId]);

  /// Update exercise media URLs after upload
  Future<void> updateExerciseMedia(
    String exerciseId, {
    required String? videoUrl,
    required List<String> imageUrls,
  }) async {
    // Writes both columns unconditionally: a null video / empty list is how
    // the editor persists a removal.
    await _client.from('exercises').update({
      'video_url': videoUrl,
      'image_urls': imageUrls,
    }).eq('id', exerciseId);
  }

  /// Fetch an existing trainer_exercise_media row for a given trainer+exercise.
  /// Returns null if no overlay exists yet.
  Future<Map<String, dynamic>?> getOverlayRow(
    String trainerId,
    String exerciseId,
  ) async {
    final result = await _client
        .from('trainer_exercise_media')
        .select('video_url, image_urls')
        .eq('trainer_id', trainerId)
        .eq('exercise_id', exerciseId)
        .maybeSingle();
    return result;
  }

  /// Upsert a trainer's media overlay for a global/seed exercise.
  /// Use this instead of duplicating the exercise row when the trainer wants
  /// to attach their own video or photos to a shared exercise.
  /// For trainer-owned exercises (source='trainer') the caller should still
  /// use [updateExerciseMedia] which writes directly to the exercises row.
  Future<void> upsertTrainerExerciseMedia(
    String exerciseId, {
    required String? videoUrl,
    required List<String> imageUrls,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    await _client.from('trainer_exercise_media').upsert(
      {
        'trainer_id': trainerId,
        'exercise_id': exerciseId,
        'video_url': videoUrl,
        'image_urls': imageUrls,
      },
      onConflict: 'trainer_id,exercise_id',
    );
  }

  /// Update exercise basic info
  Future<void> updateExercise(
    String exerciseId, {
    String? name,
    String? muscleGroup,
    String? instructions,
  }) async {
    final updates = <String, dynamic>{};

    if (name != null) {
      updates['name'] = name;
    }

    if (muscleGroup != null) {
      updates['muscle_group'] = muscleGroup;
    }

    if (instructions != null) {
      updates['instructions'] = instructions;
    }

    if (updates.isNotEmpty) {
      await _client.from('exercises').update(updates).eq('id', exerciseId);
    }
  }

  // ==================== ROUTINES ====================

  /// Get all routines created by current trainer
  Future<List<Map<String, dynamic>>> getMyRoutines() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return [];

    final response = await _client
        .from('routines')
        .select(
          '*, routine_exercises(*, exercises(*)), '
          'routine_day_titles(day_number, title)',
        )
        .eq('trainer_id', trainerId)
        .order('created_at', ascending: false);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Get routine by ID
  Future<Map<String, dynamic>?> getRoutine(String routineId) async {
    final response = await _client
        .from('routines')
        .select(
          '*, routine_exercises(*, exercises(*)), '
          'routine_day_titles(day_number, title), '
          'athlete_routines(is_active, athletes(name))',
        )
        .eq('id', routineId)
        .maybeSingle();

    return response;
  }

  /// Set (or clear) the muscle-group title for a routine day. A blank title
  /// deletes the row so days revert to showing only the weekday.
  Future<void> setDayTitle(
    String routineId,
    int dayNumber,
    String title,
  ) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      await _client
          .from('routine_day_titles')
          .delete()
          .eq('routine_id', routineId)
          .eq('day_number', dayNumber);
      return;
    }
    await _client.from('routine_day_titles').upsert({
      'routine_id': routineId,
      'day_number': dayNumber,
      'title': trimmed,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'routine_id,day_number');
  }

  /// Create a new routine
  Future<Map<String, dynamic>> createRoutine({
    required String name,
    String? description,
    String? objective,
    String level = 'beginner',
    int daysPerWeek = 3,
    List<int> weekDays = const [1, 2, 3],
    int? defaultDurationWeeks,
    File? imageFile,
    String? imageUrl, // NEW: Allow passing URL directly
    required StorageService storageService,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) {
      throw Exception('No trainer record found for this user');
    }

    String? finalImageUrl = imageUrl; // Use the provided imageUrl if available

    if (imageFile != null) {
      // If an image file is provided, upload it
      final userId = currentUserId;
      if (userId != null) {
        final uploadedUrl = await storageService.uploadRoutineImage(
          imageFile,
          userId,
        ); // Corrected typo
        finalImageUrl =
            uploadedUrl; // Update finalImageUrl with the uploaded URL
      }
    }

    // Schema uses 'title' not 'name'
    final data = <String, dynamic>{
      'trainer_id': trainerId,
      'title': name, // Column is 'title' in schema
      'objective': objective,
      'level': level,
      'week_days': weekDays,
      'days_per_week': daysPerWeek,
      'default_duration_weeks': defaultDurationWeeks,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      if (finalImageUrl != null) 'image_url': finalImageUrl,
    };

    final response = await _client
        .from('routines')
        .insert(data)
        .select()
        .single();

    return response;
  }

  /// Update routine
  Future<void> updateRoutine(
    String routineId,
    Map<String, dynamic> updates,
  ) async {
    await _client.from('routines').update(updates).eq('id', routineId);
  }

  /// Delete routine
  Future<void> deleteRoutine(String routineId) async {
    await _client.from('routines').delete().eq('id', routineId);
  }

  /// Add exercise to routine
  Future<void> addExerciseToRoutine({
    required String routineId,
    required String exerciseId,
    required int dayNumber,
    int sets = 3,
    String? reps,
    String? restTime,
    int orderIndex = -1,
    String? notes,
    int? dropsetSet,
    int? dropsetDrops,
  }) async {
    // Parse rest time to seconds
    int restSeconds = 60;
    if (restTime != null) {
      restSeconds = int.tryParse(restTime.replaceAll('s', '')) ?? 60;
    }

    // If no explicit order given, append at the end of this day's list
    if (orderIndex < 0) {
      final existing = await _client
          .from('routine_exercises')
          .select('id')
          .eq('routine_id', routineId)
          .eq('day_number', dayNumber);
      orderIndex = (existing as List).length;
    }

    await _client.from('routine_exercises').insert({
      'routine_id': routineId,
      'exercise_id': exerciseId,
      'day_number': dayNumber,
      'sets': sets,
      'reps_target': reps ?? '10-12', // Schema uses reps_target
      'rest_seconds': restSeconds, // Schema uses rest_seconds (integer)
      'order_index': orderIndex,
      'comment': notes, // Schema uses comment, not notes
      // Only sent when set so non-dropset inserts work before the migration.
      if (dropsetSet != null && dropsetDrops != null) ...{
        'dropset_set': dropsetSet,
        'dropset_drops': dropsetDrops,
      },
    });
  }

  /// Remove exercise from routine
  Future<void> removeExerciseFromRoutine(String routineExerciseId) async {
    await _client
        .from('routine_exercises')
        .delete()
        .eq('id', routineExerciseId);
  }

  /// Update routine exercise details (sets, reps, order, comment)
  Future<void> updateRoutineExercise(
    String routineExerciseId,
    Map<String, dynamic> updates,
  ) async {
    await _client
        .from('routine_exercises')
        .update(updates)
        .eq('id', routineExerciseId);
  }

  /// Check if routine name exists
  Future<bool> checkRoutineNameExists(String name) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return false;

    final response = await _client
        .from('routines')
        .select('id')
        .eq('trainer_id', trainerId)
        .eq('title', name)
        .maybeSingle();

    return response != null;
  }

  /// Assign the trainer's routine template to a student.
  ///
  /// Routines are shared templates. The athlete_routines row is the only
  /// student-specific record, so later edits to the template are visible to
  /// every assigned student.
  Future<void> assignRoutineToStudent({
    required String athleteId,
    required String routineId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    final start = startDate ?? DateTime.now();
    if (endDate != null && endDate.isBefore(start)) {
      throw Exception(
        'La fecha final no puede ser anterior a la fecha inicial',
      );
    }

    // Validate both the routine owner and the relationship before changing
    // the athlete's active assignment.
    final routine = await _client
        .from('routines')
        .select('id')
        .eq('id', routineId)
        .eq('trainer_id', trainerId)
        .maybeSingle();
    if (routine == null) throw Exception('Routine not found');

    final athlete = await _client
        .from('athletes')
        .select('id')
        .eq('id', athleteId)
        .eq('trainer_id', trainerId)
        .maybeSingle();
    if (athlete == null) throw Exception('Student not found');

    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final today = day(DateTime.now());
    final startDay = day(start);

    if (startDay.compareTo(today) <= 0) {
      // 1a. Starts now: replaces the current block. Deactivate every active
      // block that has started (kept as history); scheduled future blocks
      // stay as they are.
      await _client
          .from('athlete_routines')
          .update({'is_active': false})
          .eq('athlete_id', athleteId)
          .eq('is_active', true)
          .lte('start_date', today);
    } else {
      // 1b. Future start: a SCHEDULED next phase. The current block keeps
      // running until then (the student app switches on the start date; the
      // daily activate-scheduled-plannings job then deactivates the old one).
      // A scheduled block starting on/after this one is superseded.
      await _client
          .from('athlete_routines')
          .update({'is_active': false})
          .eq('athlete_id', athleteId)
          .eq('is_active', true)
          .gte('start_date', startDay);
      // Blocks still running past the new start end the day before it.
      final dayBefore = day(start.subtract(const Duration(days: 1)));
      await _client
          .from('athlete_routines')
          .update({'end_date': dayBefore, 'end_notified_at': null})
          .eq('athlete_id', athleteId)
          .eq('is_active', true)
          .gt('end_date', dayBefore);
    }

    // 2. Each assignment is a new block (never overwrite a past one).
    await _client.from('athlete_routines').insert({
      'athlete_id': athleteId,
      'routine_id': routineId,
      'start_date': day(start),
      'end_date': endDate == null ? null : day(endDate),
      'is_active': true,
    });
    Analytics.routineAssigned();
  }

  // ==================== PLANNING BLOCKS ====================

  /// Local calendar day as YYYY-MM-DD (athlete_routines.start_date format).
  static String _todayYmd() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static const _planningSelect =
      'id, athlete_id, routine_id, start_date, end_date, is_active, '
      'reviewed_at, created_at, '
      'routines(title, week_days, days_per_week), planning_reviews(note)';

  /// Flatten the trainer-only planning_reviews embed into `review_note`.
  /// The note lives in its own table because students can read their own
  /// athlete_routines rows; RLS hides planning_reviews from them.
  static List<Map<String, dynamic>> _withReviewNote(List rows) => [
        for (final r in rows)
          () {
            final m = Map<String, dynamic>.from(r as Map);
            final pr = m.remove('planning_reviews');
            final rev = pr is List ? (pr.isEmpty ? null : pr.first) : pr;
            m['review_note'] = rev is Map ? rev['note'] as String? : null;
            return m;
          }(),
      ];

  /// Completed sessions (routine_id + started_at) of [athleteIds] since
  /// [since], for week-by-week completion of planning blocks.
  Future<List<Map<String, dynamic>>> _sessionsSince(
      List<String> athleteIds, String since) async {
    if (athleteIds.isEmpty) return const [];
    final res = await _client
        .from('workout_sessions')
        .select('athlete_id, routine_id, started_at')
        .inFilter('athlete_id', athleteIds)
        .eq('is_completed', true)
        .gte('started_at', since)
        .order('started_at', ascending: true);
    return List<Map<String, dynamic>>.from(res);
  }

  /// One student's planning blocks (newest first) + their completed sessions.
  Future<Map<String, List<Map<String, dynamic>>>> getAthletePlannings(
      String athleteId) async {
    final blocks = _withReviewNote(await _client
        .from('athlete_routines')
        .select(_planningSelect)
        .eq('athlete_id', athleteId)
        .order('start_date', ascending: false)
        .order('created_at', ascending: false));
    final since = blocks.isEmpty
        ? null
        : blocks.map((b) => b['start_date'] as String).reduce(
            (a, b) => a.compareTo(b) <= 0 ? a : b);
    final sessions =
        since == null ? <Map<String, dynamic>>[] : await _sessionsSince([athleteId], since);
    return {'blocks': blocks, 'sessions': sessions};
  }

  /// Every dated planning block (end_date set) of this trainer's students,
  /// with the student name, + the sessions needed to compute completion.
  /// [allTrainers]: admin overview across every trainer (RLS only lets
  /// admins read other trainers' blocks).
  Future<Map<String, List<Map<String, dynamic>>>> getTrainerPlannings(
      {bool allTrainers = false}) async {
    var query = _client
        .from('athlete_routines')
        .select('$_planningSelect, athletes!inner(name, trainer_id)');
    if (!allTrainers) {
      final trainerId = await _getTrainerId();
      if (trainerId == null) return {'blocks': [], 'sessions': []};
      query = query.eq('athletes.trainer_id', trainerId);
    }
    // Never list the trainer's own self athlete as a student's planning.
    query = query.eq('athletes.is_self', false);
    final blocks = _withReviewNote(await query
        .not('end_date', 'is', null)
        .order('end_date', ascending: true));
    if (blocks.isEmpty) return {'blocks': blocks, 'sessions': []};
    final ids = {for (final b in blocks) b['athlete_id'] as String}.toList();
    final since = blocks
        .map((b) => b['start_date'] as String)
        .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    return {'blocks': blocks, 'sessions': await _sessionsSince(ids, since)};
  }

  /// Change a block's dates (end null = open-ended). Re-arms the end
  /// notification when the end moves.
  Future<void> updatePlanningDates(
      String athleteRoutineId, DateTime start, DateTime? end) async {
    if (end != null && end.isBefore(start)) {
      throw Exception('La fecha final no puede ser anterior a la inicial');
    }
    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    await _client.from('athlete_routines').update({
      'start_date': day(start),
      'end_date': end == null ? null : day(end),
      'end_notified_at': null,
    }).eq('id', athleteRoutineId);
  }

  /// Remove a scheduled (not yet started) block. Started blocks are history
  /// and are never deleted here.
  Future<void> cancelScheduledBlock(String athleteRoutineId) async {
    await _client
        .from('athlete_routines')
        .delete()
        .eq('id', athleteRoutineId)
        .gt('start_date', _todayYmd());
  }

  /// Trainer's end-of-block review (empty note still marks it reviewed).
  Future<void> reviewPlanning(String athleteRoutineId, String note) async {
    final trimmed = note.trim();
    final now = DateTime.now().toUtc().toIso8601String();
    if (trimmed.isEmpty) {
      await _client
          .from('planning_reviews')
          .delete()
          .eq('athlete_routine_id', athleteRoutineId);
    } else {
      await _client.from('planning_reviews').upsert({
        'athlete_routine_id': athleteRoutineId,
        'note': trimmed,
        'updated_at': now,
      });
    }
    await _client
        .from('athlete_routines')
        .update({'reviewed_at': now}).eq('id', athleteRoutineId);
  }

  /// Assign routine to multiple students (Batch)
  Future<void> assignRoutineToMultipleStudents({
    required List<String> athleteIds,
    required String routineId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    // Run sequentially to avoid overwhelming the DB connection if many students
    for (final athleteId in athleteIds) {
      await assignRoutineToStudent(
        athleteId: athleteId,
        routineId: routineId,
        startDate: startDate,
        endDate: endDate,
      );
    }
  }

  /// Save an existing routine (e.g. from a student) as a new template
  /// ("Duplicar rutina"). Copies settings, day titles, cardio and exercises.
  Future<void> saveRoutineAsTemplate({
    required String sourceRoutineId,
    required String newTitle,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    final sourceRoutine = await getRoutine(sourceRoutineId);
    if (sourceRoutine == null) throw Exception('Source routine not found');

    final newRoutine = await _client
        .from('routines')
        .insert({
          ..._copyableRoutineFields(sourceRoutine),
          'trainer_id': trainerId,
          'title': newTitle,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        })
        .select('id')
        .single();

    await _copyRoutineChildren(sourceRoutine, newRoutine['id'] as String);
  }

  /// Clone a routine and assign the copy to one student, so the trainer can
  /// edit it without touching the shared/base routine.
  /// Returns the new routine id.
  Future<String> personalizeRoutineForStudent({
    required String athleteId,
    required String routineId,
    String? newTitle,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    final source = await getRoutine(routineId);
    if (source == null) throw Exception('Routine not found');

    final newRoutine = await _client
        .from('routines')
        .insert({
          ..._copyableRoutineFields(source),
          'trainer_id': trainerId,
          'title': newTitle ?? source['title'],
          'is_template': false,
        })
        .select('id')
        .single();
    final newRoutineId = newRoutine['id'] as String;

    await _copyRoutineChildren(source, newRoutineId);

    await assignRoutineToStudent(athleteId: athleteId, routineId: newRoutineId);
    return newRoutineId;
  }

  /// Routine columns carried over when duplicating (everything except
  /// identity/ownership/timestamps, which the caller sets).
  Map<String, dynamic> _copyableRoutineFields(Map<String, dynamic> source) => {
        'objective': source['objective'],
        'level': source['level'],
        'days_per_week': source['days_per_week'],
        'week_days': source['week_days'],
        'description': source['description'],
        'image_url': source['image_url'],
        'cardio_days': source['cardio_days'] ?? <int>[],
        'cardio_notes': source['cardio_notes'] ?? <String, dynamic>{},
      };

  /// Copy a routine's exercises and per-day titles onto [newRoutineId],
  /// each in a single batch insert.
  Future<void> _copyRoutineChildren(
    Map<String, dynamic> source,
    String newRoutineId,
  ) async {
    final exercises = (source['routine_exercises'] as List? ?? []);
    if (exercises.isNotEmpty) {
      await _client.from('routine_exercises').insert([
        for (final ex in exercises)
          {
            'routine_id': newRoutineId,
            'exercise_id': ex['exercise_id'],
            'day_number': ex['day_number'],
            'order_index': ex['order_index'],
            'sets': ex['sets'],
            'reps_target': ex['reps_target'],
            'rest_seconds': ex['rest_seconds'],
            'superset_group': ex['superset_group'],
            'comment': ex['comment'],
            'weight_target': ex['weight_target'],
            if (ex['dropset_set'] != null && ex['dropset_drops'] != null) ...{
              'dropset_set': ex['dropset_set'],
              'dropset_drops': ex['dropset_drops'],
            },
          },
      ]);
    }

    final titles = (source['routine_day_titles'] as List? ?? []);
    if (titles.isNotEmpty) {
      await _client.from('routine_day_titles').insert([
        for (final t in titles)
          {
            'routine_id': newRoutineId,
            'day_number': t['day_number'],
            'title': t['title'],
          },
      ]);
    }
  }

  // ==================== PLAN FOLDERS ====================

  /// The trainer's library folders of [kind] ('routine' | 'meal_plan'),
  /// sorted by name. Returns null when folders are unavailable (e.g. the
  /// `plan_folders` migration isn't applied yet) so the UI can hide them.
  Future<List<PlanFolder>?> getMyPlanFolders(String kind) async {
    try {
      final trainerId = await _getTrainerId();
      if (trainerId == null) return null;
      final rows = await _client
          .from('plan_folders')
          .select('id, name, kind')
          .eq('trainer_id', trainerId)
          .eq('kind', kind)
          .order('name');
      return [
        for (final r in rows) PlanFolder.fromJson(Map<String, dynamic>.from(r)),
      ];
    } catch (e) {
      debugPrint('getMyPlanFolders($kind) unavailable: $e');
      return null;
    }
  }

  /// Creates a folder and returns its id.
  Future<String> createPlanFolder(String kind, String name) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No se encontró el entrenador');
    final row = await _client
        .from('plan_folders')
        .insert({'trainer_id': trainerId, 'kind': kind, 'name': name.trim()})
        .select('id')
        .single();
    return asStr(row['id']) ?? '';
  }

  Future<void> renamePlanFolder(String folderId, String name) async {
    await _client
        .from('plan_folders')
        .update({'name': name.trim()})
        .eq('id', folderId);
  }

  /// Deletes the folder; its routines/plans are un-filed (ON DELETE SET NULL).
  Future<void> deletePlanFolder(String folderId) async {
    await _client.from('plan_folders').delete().eq('id', folderId);
  }

  /// Files a routine (`table` = 'routines') or meal plan ('meal_plans') into
  /// [folderId], or un-files it when null.
  Future<void> setPlanFolder(String table, String id, String? folderId) async {
    await _client.from(table).update({'folder_id': folderId}).eq('id', id);
  }

  // ==================== MEAL PLANS ====================

  /// Get all meal plans created by current trainer
  Future<List<Map<String, dynamic>>> getMyMealPlans() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return [];

    final response = await _client
        .from('meal_plans')
        .select('*, meal_plan_items(*)')
        .eq('trainer_id', trainerId)
        .order('created_at', ascending: false);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Get meal plan by ID
  Future<Map<String, dynamic>?> getMealPlan(String mealPlanId) async {
    final response = await _client
        .from('meal_plans')
        .select('*, meal_plan_items(*)')
        .eq('id', mealPlanId)
        .maybeSingle();

    return response;
  }

  /// Create a meal plan
  Future<Map<String, dynamic>> createMealPlan({
    required String title,
    String? description,
    int? targetCalories,
    String? objective,
    int? days,
    List<String>? mealTimes,
    List<Map<String, String>>? mealSlots,
    List<String>? dayLabels,
    String? note,
    File? imageFile,
    String? imageUrl, // web-safe: pass a pre-uploaded URL instead of a File
    StorageService? storageService,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    String? finalImageUrl = imageUrl;
    if (imageFile != null && storageService != null) {
      finalImageUrl =
          await storageService.uploadMealPlanCover(imageFile, trainerId);
    }

    final response = await _client
        .from('meal_plans')
        .insert({
          'trainer_id': trainerId,
          'title': title,
          'description': description,
          'target_calories': targetCalories,
          if (objective != null) 'objective': objective,
          if (days != null) 'days': days,
          if (mealTimes != null) 'meal_times': mealTimes,
          if (mealSlots != null) 'meal_slots': mealSlots,
          if (dayLabels != null) 'day_labels': dayLabels,
          if (note != null && note.isNotEmpty) 'note': note,
          if (finalImageUrl != null) 'image_url': finalImageUrl,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        })
        .select()
        .single();

    return response;
  }

  /// Patch only the image_url of an existing meal plan (web-safe upload flow).
  Future<void> updateMealPlanImageUrl(String planId, String imageUrl) async {
    await _client
        .from('meal_plans')
        .update({'image_url': imageUrl})
        .eq('id', planId);
  }

  /// Edit a plan's full definition (title, objective, kcal, days, slots,
  /// day labels, note, optional cover). Null label/slot lists clear the column.
  Future<void> updateMealPlanDetails({
    required String planId,
    required String title,
    String? objective,
    int? targetCalories,
    required int days,
    required List<Map<String, String>> mealSlots,
    List<String>? dayLabels,
    String? note,
    String? imageUrl,
  }) async {
    await _client.from('meal_plans').update({
      'title': title,
      'objective': objective,
      'target_calories': targetCalories,
      'days': days,
      'meal_slots': mealSlots,
      'meal_times': [for (final s in mealSlots) s['key']],
      'day_labels': dayLabels,
      'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
      if (imageUrl != null) 'image_url': imageUrl,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', planId);
  }

  /// Update a meal plan
  Future<void> updateMealPlan({
    required String planId,
    required String title,
    String? description,
    int? targetCalories,
    File? imageFile,
    required StorageService storageService,
  }) async {
    final updates = {
      'title': title,
      'description': description,
      'target_calories': targetCalories,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    if (imageFile != null) {
      final trainerId = await _getTrainerId();
      if (trainerId != null) {
        final imageUrl = await storageService.uploadMealPlanCover(
          imageFile,
          trainerId,
        );
        updates['image_url'] = imageUrl;
      }
    }

    await _client.from('meal_plans').update(updates).eq('id', planId);
  }

  /// Delete meal plan
  Future<void> deleteMealPlan(String mealPlanId) async {
    await _client.from('meal_plans').delete().eq('id', mealPlanId);
  }

  /// Add item to meal plan
  Future<void> addMealPlanItem({
    required String mealPlanId,
    required int dayNumber,
    required String timeOfDay, // breakfast, lunch, dinner, snack
    required String name,
    String? description,
    int? calories,
    Map<String, dynamic>? macros, // {protein: 30, carbs: 50, fat: 20}
    File? imageFile,
    String? imageUrl, // web-safe: pass a pre-uploaded URL instead of a File
    StorageService? storageService,
  }) async {
    String? finalImageUrl = imageUrl;

    if (imageFile != null && storageService != null) {
      finalImageUrl = await storageService.uploadMealImage(imageFile, mealPlanId);
    }

    await _client.from('meal_plan_items').insert({
      'meal_plan_id': mealPlanId,
      'day_number': dayNumber,
      'time_of_day': timeOfDay,
      'meal_title': name,
      'meal_description': description,
      'calories': calories,
      'macros': macros,
      if (finalImageUrl != null) 'image_url': finalImageUrl,
    });
  }

  // ==================== FAVORITE MEALS ====================

  /// The trainer's saved favorite meal options, newest first.
  Future<List<Map<String, dynamic>>> getFavoriteMeals() async {
    final res = await _client
        .from('favorite_meals')
        .select('id, title, description, calories, macros, image_url')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  /// Snapshot a meal_plan_items row as a reusable favorite.
  Future<void> addFavoriteMeal(Map<String, dynamic> item) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No se encontró el entrenador');
    await _client.from('favorite_meals').insert({
      'trainer_id': trainerId,
      'title': (item['meal_title'] as String?)?.trim().isNotEmpty == true
          ? item['meal_title']
          : 'Comida',
      'description': item['meal_description'],
      'calories': item['calories'],
      'macros': item['macros'],
      'image_url': item['image_url'],
    });
  }

  Future<void> deleteFavoriteMeal(String id) async {
    await _client.from('favorite_meals').delete().eq('id', id);
  }

  /// Update one meal item (generic field map).
  Future<void> updateMealPlanItem(
    String itemId,
    Map<String, dynamic> updates,
  ) async {
    await _client.from('meal_plan_items').update(updates).eq('id', itemId);
  }

  /// Copy one meal option into the same slot of each day in [targetDays].
  /// The copies are independent rows, so editing one never touches the others.
  Future<void> copyMealPlanItemToDays(
    Map<String, dynamic> item,
    List<int> targetDays,
  ) async {
    if (targetDays.isEmpty) return;
    await _client.from('meal_plan_items').insert([
      for (final day in targetDays)
        {
          'meal_plan_id': item['meal_plan_id'],
          'day_number': day,
          'time_of_day': item['time_of_day'],
          'meal_title': item['meal_title'],
          'meal_description': item['meal_description'],
          'calories': item['calories'],
          'macros': item['macros'],
          'image_url': item['image_url'],
          'order_index': item['order_index'],
          'sort_order': item['sort_order'],
        },
    ]);
  }

  /// Persist how many days a plan spans (the editor's "+" pill). Only grows or
  /// sets the column; it never deletes meals. RLS limits it to the owner.
  Future<void> setMealPlanDays(String planId, int days) async {
    await _client.from('meal_plans').update({
      'days': days,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', planId);
  }

  /// Delete the meal options of one plan — only [dayNumber] when given,
  /// otherwise every day — keeping the plan, its days and slots. Scoped by
  /// meal_plan_id; RLS (owns_meal_plan) additionally restricts it to the
  /// caller's own plans. Returns how many rows went away.
  Future<int> clearMealPlanItems(String planId, {int? dayNumber}) async {
    var q = _client.from('meal_plan_items').delete().eq('meal_plan_id', planId);
    if (dayNumber != null) q = q.eq('day_number', dayNumber);
    final res = await q.select('id');
    return (res as List).length;
  }

  /// Remove item from meal plan
  Future<void> removeMealPlanItem(String itemId) async {
    await _client.from('meal_plan_items').delete().eq('id', itemId);
  }

  /// "Quitar plan" — deactivate the athlete's active meal plan assignment.
  Future<void> unassignMealPlanFromStudent(String athleteId) async {
    await _client
        .from('athlete_meal_plans')
        .update({'is_active': false})
        .eq('athlete_id', athleteId)
        .eq('is_active', true);
  }

  /// "Banco de alimentos" — reusable meals from the default_meals table.
  Future<List<Map<String, dynamic>>> getDefaultMeals() async {
    final res = await _client
        .from('default_meals')
        .select()
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  // ==================== SUBSCRIPTION ====================

  /// All active, listed subscription tiers (Básico / Profesional / Empresarial).
  /// Hidden plans are link-only (landing checkout) and never offered here.
  Future<List<Map<String, dynamic>>> getSubscriptionPlans() async {
    final res = await _client
        .from('subscription_plans')
        .select()
        .eq('is_active', true)
        .eq('is_hidden', false)
        .order('price', ascending: true);
    return List<Map<String, dynamic>>.from(res);
  }

  /// The current trainer's active subscription (with its plan), or null.
  Future<Map<String, dynamic>?> getMyTrainerSubscription() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return null;
    final res = await _client
        .from('trainer_subscriptions')
        .select('*, subscription_plans(*)')
        .eq('trainer_id', trainerId)
        .eq('is_active', true)
        .order('starts_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return res;
  }

  /// Assign meal plan to student
  Future<void> assignMealPlanToStudent({
    required String athleteId,
    required String mealPlanId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final trainerId = currentUserId;
    if (trainerId == null) throw Exception('No authenticated user');

    // Deactivate current meal plans
    await _client
        .from('athlete_meal_plans')
        .update({'is_active': false})
        .eq('athlete_id', athleteId)
        .eq('is_active', true);

    // Assign new meal plan
    await _client.from('athlete_meal_plans').insert({
      'athlete_id': athleteId,
      'meal_plan_id': mealPlanId,
      'start_date': (startDate ?? DateTime.now()).toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'is_active': true,
    });
  }

  /// Clone a meal plan and assign the copy to one student, so the trainer
  /// can edit it without touching the shared/base plan.
  /// Returns the new meal plan id.
  Future<String> personalizeMealPlanForStudent({
    required String athleteId,
    required String mealPlanId,
    String? newTitle,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('No trainer record found');

    final source = await getMealPlan(mealPlanId);
    if (source == null) throw Exception('Meal plan not found');

    final newPlan = await _client
        .from('meal_plans')
        .insert({
          'trainer_id': trainerId,
          'title': newTitle ?? source['title'],
          'description': source['description'],
          'target_calories': source['target_calories'],
          'target_macros': source['target_macros'],
          'image_url': source['image_url'],
          'objective': source['objective'],
          'days': source['days'],
          'meal_times': source['meal_times'],
          'meal_slots': source['meal_slots'],
          'day_labels': source['day_labels'],
          'note': source['note'],
          'is_template': false,
          'cloned_from': mealPlanId,
        })
        .select()
        .single();
    final newPlanId = newPlan['id'] as String;

    final items = (source['meal_plan_items'] as List? ?? []);
    if (items.isNotEmpty) {
      await _client.from('meal_plan_items').insert([
        for (final item in items)
          {
            'meal_plan_id': newPlanId,
            'meal_title': item['meal_title'],
            'meal_description': item['meal_description'],
            'time_of_day': item['time_of_day'],
            'day_number': item['day_number'],
            'calories': item['calories'],
            'macros': item['macros'],
            'order_index': item['order_index'],
            'image_url': item['image_url'],
            'sort_order': item['sort_order'],
            'cloned_from_item': item['id'],
          },
      ]);
    }

    await assignMealPlanToStudent(athleteId: athleteId, mealPlanId: newPlanId);
    return newPlanId;
  }

  // ==================== STATS ====================

  /// Get trainer stats
  /// Onboarding "Primeros pasos" progress: has the trainer done each first step?
  /// Lightweight existence checks (limit 1) — cheap enough for the home screen.
  Future<({
  bool hasStudent,
  bool hasRoutine,
  bool hasMealPlan,
  bool hasIntake,
  bool hasReading,
  bool hasVideo,
})>
  getFirstSteps() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) {
      return (
        hasStudent: false,
        hasRoutine: false,
        hasMealPlan: false,
        hasIntake: false,
        hasReading: false,
        hasVideo: false,
      );
    }

    final students = await _client
        .from('athletes')
        .select('id')
        .eq('trainer_id', trainerId)
        .eq('is_self', false)
        .limit(1);
    final routines = await _client
        .from('routines')
        .select('id')
        .eq('trainer_id', trainerId)
        .limit(1);
    final mealPlans = await _client
        .from('meal_plans')
        .select('id')
        .eq('trainer_id', trainerId)
        .limit(1);
    // The trainer's own intake-form row only exists once they saved the editor.
    final intake = await _client
        .from('intake_form_schemas')
        .select('trainer_id')
        .eq('owner_type', 'trainer')
        .eq('trainer_id', trainerId)
        .limit(1);
    final reading = await _client
        .from('trainers')
        .select('required_reading')
        .eq('id', trainerId)
        .maybeSingle();
    final videos = await _client
        .from('exercises')
        .select('id')
        .eq('created_by_trainer', trainerId)
        .not('video_url', 'is', null)
        .limit(1);

    return (
      hasStudent: students.isNotEmpty,
      hasRoutine: routines.isNotEmpty,
      hasMealPlan: mealPlans.isNotEmpty,
      hasIntake: intake.isNotEmpty,
      hasReading: (reading?['required_reading'] as String?)?.trim().isNotEmpty ??
          false,
      hasVideo: videos.isNotEmpty,
    );
  }

  Future<Map<String, dynamic>> getTrainerStats() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return {};

    final students = await getMyStudents();
    final routines = await getMyRoutines();
    final mealPlans = await getMyMealPlans();

    // Count active students (those who logged in this week)
    final oneWeekAgo = DateTime.now().subtract(const Duration(days: 7));
    int activeStudents = 0;
    for (final student in students) {
      final profile = student['profiles'] as Map<String, dynamic>?;
      if (profile != null && profile['last_login_at'] != null) {
        final lastLogin = DateTime.parse(profile['last_login_at']);
        if (lastLogin.isAfter(oneWeekAgo)) {
          activeStudents++;
        }
      }
    }

    return {
      'total_students': students.length,
      'active_students': activeStudents,
      'total_routines': routines.length,
      'total_meal_plans': mealPlans.length,
    };
  }

  /// Aggregated adherence for the Estadísticas screen over the last [days].
  ///
  /// Adherence = completed sessions ÷ expected sessions, where expected is
  /// derived from each athlete's active routine `days_per_week` × weeks in the
  /// window. Athletes with no active routine are excluded from the denominator.
  /// Returns overall adherence, the delta vs the previous equal window, total
  /// completed count, a per-student breakdown, and an "attention" sublist.
  Future<Map<String, dynamic>> getAdherenceStats(int days) async {
    Map<String, dynamic> empty() => {
          'adherence': 0.0,
          'adherence_delta': 0.0,
          'completed': 0,
          'per_student': <Map<String, dynamic>>[],
          'attention': <Map<String, dynamic>>[],
        };

    final trainerId = await _getTrainerId();
    if (trainerId == null) return empty();

    final students = await getMyStudents();
    if (students.isEmpty) return empty();

    final athleteIds = students.map((s) => s['id'] as String).toList();

    final now = DateTime.now();
    final currentStart = now.subtract(Duration(days: days));
    final prevStart = now.subtract(Duration(days: days * 2));

    // Active routine (days_per_week) per athlete.
    final routineRows = await _client
        .from('athlete_routines')
        .select('athlete_id, routines(days_per_week)')
        .inFilter('athlete_id', athleteIds)
        .eq('is_active', true)
        .lte('start_date', _todayYmd())
        .order('start_date', ascending: true);
    final daysPerWeek = <String, int>{};
    for (final r in List<Map<String, dynamic>>.from(routineRows)) {
      final aid = r['athlete_id'] as String?;
      final routine = r['routines'] as Map<String, dynamic>?;
      final dpw = (routine?['days_per_week'] as num?)?.toInt();
      if (aid != null && dpw != null && dpw > 0) {
        daysPerWeek[aid] = dpw; // last active routine wins
      }
    }

    // Completed sessions across both windows (current + previous).
    final sessionRows = await _client
        .from('workout_sessions')
        .select('athlete_id, started_at')
        .inFilter('athlete_id', athleteIds)
        .eq('is_completed', true)
        .gte('started_at', prevStart.toUtc().toIso8601String());

    final currentCompleted = <String, int>{};
    final prevCompleted = <String, int>{};
    final lastSession = <String, DateTime>{};
    for (final s in List<Map<String, dynamic>>.from(sessionRows)) {
      final aid = s['athlete_id'] as String?;
      final started =
          DateTime.tryParse(s['started_at']?.toString() ?? '')?.toLocal();
      if (aid == null || started == null) continue;
      if (started.isAfter(currentStart)) {
        currentCompleted[aid] = (currentCompleted[aid] ?? 0) + 1;
      } else {
        prevCompleted[aid] = (prevCompleted[aid] ?? 0) + 1;
      }
      final prevLast = lastSession[aid];
      if (prevLast == null || started.isAfter(prevLast)) {
        lastSession[aid] = started;
      }
    }

    final weeks = days / 7.0;

    double overallAdherence(Map<String, int> completedMap) {
      double totalCompleted = 0, totalExpected = 0;
      for (final aid in athleteIds) {
        final dpw = daysPerWeek[aid];
        if (dpw == null) continue; // no active routine → excluded
        totalExpected += dpw * weeks;
        totalCompleted += (completedMap[aid] ?? 0).toDouble();
      }
      if (totalExpected <= 0) return 0;
      return (totalCompleted / totalExpected).clamp(0.0, 1.0);
    }

    final currentAdh = overallAdherence(currentCompleted);
    final prevAdh = overallAdherence(prevCompleted);

    final perStudent = <Map<String, dynamic>>[];
    for (final s in students) {
      final aid = s['id'] as String;
      final dpw = daysPerWeek[aid];
      final completed = currentCompleted[aid] ?? 0;
      final profile = s['profiles'] as Map<String, dynamic>?;
      double? adh;
      if (dpw != null && dpw > 0) {
        final expected = dpw * weeks;
        adh = expected > 0 ? (completed / expected).clamp(0.0, 1.0) : null;
      }
      perStudent.add({
        'id': aid,
        'name': (s['name'] ?? 'Alumno').toString(),
        'avatar_url':
            (s['avatar_url'] as String?) ?? (profile?['avatar_url'] as String?),
        'adherence': adh,
        'completed': completed,
        'last_session': lastSession[aid]?.toIso8601String(),
      });
    }

    // Sort by adherence desc, nulls (no routine) last.
    perStudent.sort((a, b) {
      final aa = a['adherence'] as double?;
      final bb = b['adherence'] as double?;
      if (aa == null && bb == null) return 0;
      if (aa == null) return 1;
      if (bb == null) return -1;
      return bb.compareTo(aa);
    });

    // Attention: never trained, inactive 7+ days, or adherence < 50%.
    final attention = <Map<String, dynamic>>[];
    for (final s in perStudent) {
      final last = s['last_session'] != null
          ? DateTime.tryParse(s['last_session'] as String)
          : null;
      final adh = s['adherence'] as double?;
      String? reason;
      if (last == null) {
        reason = 'Sin entrenar aún';
      } else {
        final daysSince = now.difference(last).inDays;
        if (daysSince >= 7) {
          reason = 'Sin entrenar hace $daysSince días';
        } else if (adh != null && adh < 0.5) {
          reason = 'Adherencia ${(adh * 100).round()}%';
        }
      }
      if (reason != null) attention.add({...s, 'reason': reason});
    }

    final totalCompletedCount =
        currentCompleted.values.fold<int>(0, (p, c) => p + c);

    return {
      'adherence': currentAdh,
      'adherence_delta': currentAdh - prevAdh,
      'completed': totalCompletedCount,
      'per_student': perStudent,
      'attention': attention,
    };
  }

  /// Get student history (completed workout sessions — the table the
  /// student app actually writes; workout_logs is never populated)
  Future<List<Map<String, dynamic>>> getStudentHistory(String studentId) async {
    final response = await _client
        .from('workout_sessions')
        .select('*, routines(title)')
        .eq('athlete_id', studentId)
        .eq('is_completed', true)
        .order('created_at', ascending: false);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Aggregated progress for the trainer dashboard: summary counts plus, per
  /// exercise, the top weight lifted in each completed session over time.
  ///
  /// Weight per exercise per session = max value across that exercise's sets
  /// in set_logs (the "top set"). Exercise names come from routine_exercises,
  /// mapped by the set_logs position index (routine_id + day_number).
  Future<Map<String, dynamic>> getAthleteProgress(String athleteId) async {
    final sessions = await _client
        .from('workout_sessions')
        .select('routine_id, day_number, started_at, created_at, set_logs')
        .eq('athlete_id', athleteId)
        .eq('is_completed', true)
        // postgrest defaults to DESC — everything below assumes chronological.
        .order('started_at', ascending: true);
    final rows = List<Map<String, dynamic>>.from(sessions);

    // (routine_id|day_number) -> ordered exercise names
    final routineIds = rows
        .map((s) => s['routine_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();
    final namesByKey = <String, List<String>>{};
    // exercise_id (UUID) -> exercise name. set_logs are keyed by exercise_id,
    // so this is the primary lookup; namesByKey is only a legacy fallback for
    // old sessions that were keyed by positional index.
    final nameById = <String, String>{};
    if (routineIds.isNotEmpty) {
      final re = await _client
          .from('routine_exercises')
          .select('routine_id, day_number, order_index, exercise_id, exercises(name)')
          .inFilter('routine_id', routineIds)
          .order('order_index', ascending: true);
      for (final r in re as List) {
        final key = '${r['routine_id']}|${r['day_number']}';
        final name = (r['exercises']?['name'] as String?) ?? 'Ejercicio';
        (namesByKey[key] ??= []).add(name);
        final exId = r['exercise_id'] as String?;
        if (exId != null) nameById[exId] = name;
      }
    }

    // exerciseName -> list of {date, weight} across sessions
    final progress = <String, List<Map<String, dynamic>>>{};
    var thisMonth = 0;
    final now = DateTime.now();
    String? lastDate;

    for (final s in rows) {
      final startedAt = (s['started_at'] ?? s['created_at']) as String?;
      if (startedAt != null) {
        lastDate = startedAt; // rows are ascending, so last wins
        final d = DateTime.tryParse(startedAt)?.toLocal();
        if (d != null && d.year == now.year && d.month == now.month) {
          thisMonth++;
        }
      }
      final names = namesByKey['${s['routine_id']}|${s['day_number']}'] ?? [];
      final setLogs = s['set_logs'] as Map<String, dynamic>?;
      if (setLogs == null) continue;
      setLogs.forEach((exKey, setsRaw) {
        // Modern sessions key set_logs by exercise_id (UUID); legacy sessions
        // key by positional index into the routine's exercise list.
        String? exName = nameById[exKey];
        if (exName == null) {
          final exIdx = int.tryParse(exKey);
          if (exIdx != null && exIdx < names.length) exName = names[exIdx];
        }
        if (exName == null) return;
        final sets = setsRaw as Map<String, dynamic>?;
        if (sets == null) return;
        // Keep the weight of each individual set so the chart can show one line
        // per serie over time. setNumber (as string) -> weight.
        final perSet = <String, num>{};
        sets.forEach((setStr, v) {
          if (v is num && v > 0) perSet[setStr] = v;
        });
        if (perSet.isEmpty) return;
        (progress[exName] ??= []).add({
          'date': startedAt,
          'sets': perSet,
        });
      });
    }

    return {
      'total_sessions': rows.length,
      'this_month': thisMonth,
      'last_date': lastDate,
      'exercises': progress,
    };
  }

  /// The athlete's active routine plus the day numbers that have exercises,
  /// used by the trainer's "log an in-person session" picker.
  Future<Map<String, dynamic>?> getActiveRoutineForAthlete(
    String athleteId,
  ) async {
    final ar = await _client
        .from('athlete_routines')
        .select('routine_id, routines(title)')
        .eq('athlete_id', athleteId)
        .eq('is_active', true)
        .lte('start_date', _todayYmd())
        .order('start_date', ascending: false)
        .limit(1)
        .maybeSingle();
    if (ar == null) return null;

    final routineId = ar['routine_id'] as String;
    final rows = await _client
        .from('routine_exercises')
        .select('day_number')
        .eq('routine_id', routineId);
    final days =
        (rows as List)
            .map((e) => e['day_number'] as int?)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort();

    final titleRows = await _client
        .from('routine_day_titles')
        .select('day_number, title')
        .eq('routine_id', routineId);
    final dayTitles = <int, String>{
      for (final t in titleRows as List)
        if (t['day_number'] is int &&
            (t['title'] as String?)?.trim().isNotEmpty == true)
          t['day_number'] as int: (t['title'] as String).trim(),
    };

    return {
      'routine_id': routineId,
      'title': ar['routines']?['title'] ?? 'Rutina',
      'days': days,
      'day_titles': dayTitles,
    };
  }

  /// Ordered exercises for a routine day (index in this list is the key used
  /// by workout_sessions.set_logs / reps_logs). Includes the exercise name.
  Future<List<Map<String, dynamic>>> getSessionExercises(
    String routineId,
    int dayNumber,
  ) async {
    final response = await _client
        .from('routine_exercises')
        .select('id, exercise_id, sets, reps_target, order_index, exercises(name)')
        .eq('routine_id', routineId)
        .eq('day_number', dayNumber)
        .order('order_index', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  /// The athlete's recent completed sessions for the same routine (any day),
  /// newest first, so the "anterior:" hint can fall back per exercise_id to
  /// the latest session that actually logged that exercise (the single latest
  /// session may be a different day that doesn't include it).
  Future<List<Map<String, dynamic>>> getRecentSessions({
    required String athleteId,
    required String routineId,
    required String beforeStartedAt,
    String? excludeSessionId,
    int limit = 20,
  }) async {
    var query = _client
        .from('workout_sessions')
        .select('set_logs, reps_logs, started_at, day_number')
        .eq('athlete_id', athleteId)
        .eq('routine_id', routineId)
        .eq('is_completed', true)
        .lt('started_at', beforeStartedAt);
    if (excludeSessionId != null) {
      query = query.neq('id', excludeSessionId);
    }
    final response = await query
        .order('started_at', ascending: false)
        .limit(limit);
    return List<Map<String, dynamic>>.from(response);
  }

  /// Trainer override of a session's recorded weights/reps.
  Future<void> updateSessionLogs({
    required String sessionId,
    required Map<String, Map<String, num>> setLogs,
    required Map<String, Map<String, num>> repsLogs,
    required int setsCompleted,
  }) async {
    await _client
        .from('workout_sessions')
        .update({
          'set_logs': setLogs,
          'reps_logs': repsLogs,
          'sets_completed': setsCompleted,
          'is_completed': true,
        })
        .eq('id', sessionId);
  }

  /// Assign (or update) the manual date for a student's check-in.
  Future<void> setCheckInAssignedDate(
    String checkInId,
    String dateStr, // yyyy-MM-dd
  ) async {
    await _client
        .from('check_ins')
        .update({'assigned_date': dateStr})
        .eq('id', checkInId);
  }

  /// Mark a check-in as reviewed (idempotent). Goes through the
  /// review_check_in RPC: reviewed_* columns are not client-writable.
  Future<void> markCheckInReviewed(String checkInId) async {
    await _client.rpc('review_check_in', params: {
      'p_check_in_id': checkInId,
      'p_feedback': null,
    });
  }

  /// Save feedback the student sees on this check-in. Also marks it reviewed
  /// and notifies the student (all done server-side by the RPC).
  Future<void> sendCheckInFeedback(String checkInId, String feedback) async {
    await _client.rpc('review_check_in', params: {
      'p_check_in_id': checkInId,
      'p_feedback': feedback,
    });
  }

  /// exercise_id -> name for the recap's load rows.
  Future<Map<String, String>> getExerciseNames(List<String> ids) async {
    if (ids.isEmpty) return {};
    final rows = await _client
        .from('exercises')
        .select('id, name')
        .inFilter('id', ids);
    return {
      for (final r in rows as List)
        r['id'] as String: (r['name'] as String?) ?? 'Ejercicio',
    };
  }

  /// Log an in-person session the athlete didn't record.
  Future<void> createInPersonSession({
    required String athleteId,
    required String routineId,
    required int dayNumber,
    required Map<String, Map<String, num>> setLogs,
    required Map<String, Map<String, num>> repsLogs,
    required int setsCompleted,
  }) async {
    await _client.from('workout_sessions').insert({
      'athlete_id': athleteId,
      'routine_id': routineId,
      'day_number': dayNumber,
      'started_at': DateTime.now().toUtc().toIso8601String(),
      'set_logs': setLogs,
      'reps_logs': repsLogs,
      'sets_completed': setsCompleted,
      'duration_seconds': 0,
      'is_completed': true,
    });
  }

  /// Read an athlete's intake questionnaire responses (trainer/admin only via
  /// RLS). Returns null if the athlete hasn't filled it yet.
  Future<Map<String, dynamic>?> getAthleteIntake(String athleteId) async {
    return await _client
        .from('athlete_intake')
        .select()
        .eq('athlete_id', athleteId)
        .maybeSingle();
  }

  /// Search food bank (Internal Database)
  Future<List<Map<String, dynamic>>> searchFoodBank(String query) async {
    if (query.length < 2) return [];

    final response = await _client
        .from('default_meals')
        .select()
        .or('meal_title.ilike.%$query%,meal_description.ilike.%$query%')
        .limit(20);

    return List<Map<String, dynamic>>.from(response);
  }

  // ==================== CHECK-IN FORMS ====================

  /// Get my check-in form (or null if none)
  Future<Map<String, dynamic>?> getMyCheckInForm() async {
    // check_in_forms.trainer_id references profiles.id, which is the same
    // UUID as the authenticated user. It is not trainers.id.
    final trainerUserId = currentUserId;
    if (trainerUserId == null) return null;

    return await _client
        .from('check_in_forms')
        .select()
        .eq('trainer_id', trainerUserId)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
  }

  /// Save (upsert) check-in form
  Future<void> saveCheckInForm({
    required String title,
    String? description,
    required List<Map<String, dynamic>> questions,
    bool isActive = true,
  }) async {
    // The form belongs to the trainer's profile/auth user, not the row id
    // from the trainers table.
    final trainerUserId = currentUserId;
    if (trainerUserId == null) throw Exception('No authenticated trainer');

    final data = <String, dynamic>{
      'trainer_id': trainerUserId,
      'title': title,
      'description': description,
      'questions': questions,
      'is_active': isActive,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    // Check if form already exists
    final existing = await _client
        .from('check_in_forms')
        .select('id')
        .eq('trainer_id', trainerUserId)
        .maybeSingle();

    if (existing != null) {
      await _client
          .from('check_in_forms')
          .update(data)
          .eq('id', existing['id']);
    } else {
      data['created_at'] = DateTime.now().toUtc().toIso8601String();
      await _client.from('check_in_forms').insert(data);
    }
  }

  /// Toggle form active state
  Future<void> toggleFormActive(String formId, bool isActive) async {
    await _client
        .from('check_in_forms')
        .update({
          'is_active': isActive,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', formId);
  }

  // ==================== CUOTAS / VENCIMIENTOS ====================

  /// Update the renewal date for a student (trainer-initiated).
  Future<void> updateStudentRenewalDate(String athleteId, DateTime date) async {
    final dateStr =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    await _client
        .from('athletes')
        .update({'next_renewal_date': dateStr})
        .eq('id', athleteId);
  }

  /// Set a student's check-in schedule (trainer-initiated). A non-null
  /// [anchorDate] re-anchors the cycle (next check-in on that date, then every
  /// [intervalDays]); null keeps the current anchor and only changes the
  /// interval. Students are blocked from these columns by the
  /// guard_athlete_billing_columns trigger.
  Future<void> updateStudentCheckInSchedule(
    String athleteId, {
    DateTime? anchorDate,
    required int intervalDays,
  }) async {
    await _client
        .from('athletes')
        .update({
          'checkin_interval_days': intervalDays,
          if (anchorDate != null)
            'checkin_anchor_date':
                '${anchorDate.year}-${anchorDate.month.toString().padLeft(2, '0')}-${anchorDate.day.toString().padLeft(2, '0')}',
        })
        .eq('id', athleteId);
  }

  /// All of the trainer's athletes with the fields the finances dashboard
  /// needs: renewal date, monthly fee, and whether the student has paid in the
  /// current calendar month. Ordered by name.
  Future<List<Map<String, dynamic>>> getStudentsFinance() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return [];

    // 1. Athlete rows with the new monthly_fee column.
    final athletes = await _client
        .from('athletes')
        .select('id, name, next_renewal_date, last_fee_notified_at, monthly_fee')
        .eq('trainer_id', trainerId)
        .eq('is_self', false)
        .order('name', ascending: true);

    // 2. Payments recorded in the current calendar month for this trainer.
    final now = DateTime.now();
    final firstOfMonth =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final payments = await _client
        .from('student_payments')
        .select('athlete_id, amount')
        .eq('trainer_id', trainerId)
        .gte('paid_on', firstOfMonth);

    // Build a map: athleteId → total paid this month.
    final Map<String, double> paidMap = {};
    for (final p in payments) {
      final aid = p['athlete_id'] as String;
      final amount = (p['amount'] as num?)?.toDouble() ?? 0.0;
      paidMap[aid] = (paidMap[aid] ?? 0.0) + amount;
    }

    // Merge payment info into the athlete rows.
    final result = athletes.map<Map<String, dynamic>>((a) {
      final aid = a['id'] as String;
      final paidAmount = paidMap[aid] ?? 0.0;
      return {
        ...Map<String, dynamic>.from(a),
        'paid_this_month': paidAmount > 0,
        'paid_amount_this_month': paidAmount,
      };
    }).toList();

    return result;
  }

  /// Set (or clear) the stored monthly fee for a student.
  Future<void> setMonthlyFee(String athleteId, double? fee) async {
    await _client
        .from('athletes')
        .update({'monthly_fee': fee})
        .eq('id', athleteId);
  }

  /// Record a payment for a student, then advance their next_renewal_date by
  /// +1 month (from existing date if still in the future, else from today).
  Future<void> recordPayment({
    required String athleteId,
    required double amount,
    DateTime? paidOn,
    String? note,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('Trainer no encontrado');

    // Format paid_on as a plain date string (local calendar date).
    final d = paidOn ?? DateTime.now();
    final paidOnStr =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    // Insert the payment row.
    await _client.from('student_payments').insert({
      'trainer_id': trainerId,
      'athlete_id': athleteId,
      'amount': amount,
      'paid_on': paidOnStr,
      if (note != null && note.isNotEmpty) 'note': note,
    });

    // Advance renewal date: base = existing future date OR today.
    final athleteRow = await _client
        .from('athletes')
        .select('next_renewal_date')
        .eq('id', athleteId)
        .maybeSingle();

    final existing = athleteRow?['next_renewal_date'] as String?;
    final today = DateTime.now();
    DateTime base;
    if (existing != null) {
      final parsed = DateTime.tryParse(existing);
      base = (parsed != null && parsed.isAfter(today)) ? parsed : today;
    } else {
      base = today;
    }

    // Add exactly one month (clamp to end-of-month if the day overflows).
    final newMonth = base.month + 1;
    final newYear = base.year + (newMonth > 12 ? 1 : 0);
    final adjustedMonth = newMonth > 12 ? newMonth - 12 : newMonth;
    final maxDay = DateTime(newYear, adjustedMonth + 1, 0).day;
    final newDay = base.day > maxDay ? maxDay : base.day;
    final newDate = DateTime(newYear, adjustedMonth, newDay);

    await updateStudentRenewalDate(athleteId, newDate);
    // A recorded payment lifts any block (manual or automatic).
    await setStudentAccessBlocked(athleteId, blocked: false);
  }

  /// Block / unblock a student's access without deleting anything.
  Future<void> setStudentAccessBlocked(
    String athleteId, {
    required bool blocked,
    String? reason,
  }) async {
    await _client.from('athletes').update({
      'access_blocked': blocked,
      'blocked_at':
          blocked ? DateTime.now().toUtc().toIso8601String() : null,
      'block_reason':
          blocked && (reason?.trim().isNotEmpty ?? false) ? reason!.trim() : null,
    }).eq('id', athleteId);
  }

  /// Trainer's automatic-cutoff settings (off by default, 3 grace days).
  Future<({bool enabled, int graceDays})> getAutoBlockSettings() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return (enabled: false, graceDays: 3);
    final row = await _client
        .from('trainers')
        .select('auto_block_enabled, auto_block_grace_days')
        .eq('id', trainerId)
        .maybeSingle();
    return (
      enabled: row?['auto_block_enabled'] as bool? ?? false,
      graceDays: row?['auto_block_grace_days'] as int? ?? 3,
    );
  }

  Future<void> setAutoBlockSettings({
    required bool enabled,
    required int graceDays,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) throw Exception('Trainer no encontrado');
    await _client.from('trainers').update({
      'auto_block_enabled': enabled,
      'auto_block_grace_days': graceDays.clamp(0, 30),
    }).eq('id', trainerId);
  }

  /// Returns athletes belonging to this trainer whose next_renewal_date falls
  /// within [withinDays] days from today (inclusive).
  /// Returns only columns needed for the home widget — no heavy joins.
  Future<List<Map<String, dynamic>>> getUpcomingRenewals({
    int withinDays = 5,
    int pastDays = 0, // include recently-expired plans (lower bound today-pastDays)
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return [];

    final today = DateTime.now();
    final from = today.subtract(Duration(days: pastDays));
    final todayStr =
        '${from.year}-${from.month.toString().padLeft(2, '0')}-${from.day.toString().padLeft(2, '0')}';
    final limit = today.add(Duration(days: withinDays));
    final limitStr =
        '${limit.year}-${limit.month.toString().padLeft(2, '0')}-${limit.day.toString().padLeft(2, '0')}';

    final response = await _client
        .from('athletes')
        .select('id, name, next_renewal_date, last_fee_notified_at, user_id')
        .eq('trainer_id', trainerId)
        .eq('is_self', false)
        .not('next_renewal_date', 'is', null)
        .gte('next_renewal_date', todayStr)
        .lte('next_renewal_date', limitStr)
        .order('next_renewal_date', ascending: true);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Checks for upcoming renewals and, for each athlete not yet notified today,
  /// creates an in-app notification for the trainer AND the student, then stamps
  /// last_fee_notified_at to prevent duplicates for the rest of the day.
  ///
  /// Fire-and-forget from the trainer home — errors are logged but not rethrown.
  Future<void> checkAndNotifyUpcomingRenewals(
    SupabaseService supabaseService,
  ) async {
    try {
      final trainerId = await _getTrainerId();
      if (trainerId == null) return;

      final trainerUserId = currentUserId;
      if (trainerUserId == null) return;

      final athletes = await getUpcomingRenewals(withinDays: 5);
      if (athletes.isEmpty) return;

      final today = DateTime.now();
      final todayStr =
          '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

      for (final athlete in athletes) {
        final athleteId = athlete['id'] as String;
        final athleteUserId = athlete['user_id'] as String?;
        final athleteName = athlete['name'] as String? ?? 'Alumno';
        final renewalDateStr = athlete['next_renewal_date'] as String;
        final lastNotified = athlete['last_fee_notified_at'] as String?;

        // Skip if already notified today
        if (lastNotified == todayStr) continue;

        // Compute days remaining for the message
        final renewalDate = DateTime.tryParse(renewalDateStr);
        if (renewalDate == null) continue;
        final daysLeft = renewalDate.difference(today).inDays;
        final dateLabel =
            '${renewalDate.day.toString().padLeft(2, '0')}/${renewalDate.month.toString().padLeft(2, '0')}/${renewalDate.year}';

        // Notify trainer
        await supabaseService.createNotification(
          userId: trainerUserId,
          type: 'subscriptionExpiring',
          title: 'Vencimiento próximo',
          message:
              'La cuota de $athleteName vence en $daysLeft día${daysLeft == 1 ? '' : 's'} ($dateLabel).',
          data: {'athlete_id': athleteId},
        );

        // Notify the student (if their user_id is known)
        if (athleteUserId != null) {
          await supabaseService.createNotification(
            userId: athleteUserId,
            type: 'subscriptionExpiring',
            title: 'Tu cuota está por vencer',
            message:
                'Tu cuota vence en $daysLeft día${daysLeft == 1 ? '' : 's'} ($dateLabel). Comunícate con tu entrenador.',
            data: {'athlete_id': athleteId},
          );
        }

        // Stamp today so we don't re-notify on next app open
        await _client
            .from('athletes')
            .update({'last_fee_notified_at': todayStr})
            .eq('id', athleteId);
      }
    } catch (e) {
      debugPrint('⚠️ checkAndNotifyUpcomingRenewals error: $e');
    }
  }

  // ==================== AGENDA: TASKS ====================

  /// All of the current trainer's tasks, soonest due first (nulls last),
  /// completed items last. Joins athlete name for display.
  Future<List<TrainerTask>> getTasks() async {
    final response = await _client
        .from('trainer_tasks')
        .select('*, athletes(name)')
        .order('is_done', ascending: true)
        .order('due_date', ascending: true, nullsFirst: false)
        .order('created_at', ascending: true);
    return List<Map<String, dynamic>>.from(response)
        .map(TrainerTask.fromJson)
        .toList();
  }

  Future<void> createTask({
    required String title,
    String? notes,
    DateTime? dueDate,
    String? athleteId,
  }) async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return;
    await _client.from('trainer_tasks').insert({
      'trainer_id': trainerId,
      'title': title,
      'notes': notes,
      'due_date': dueDate != null ? _dateStr(dueDate) : null,
      'athlete_id': athleteId,
    });
  }

  Future<void> updateTask({
    required String id,
    required String title,
    String? notes,
    DateTime? dueDate,
    String? athleteId,
  }) async {
    await _client.from('trainer_tasks').update({
      'title': title,
      'notes': notes,
      'due_date': dueDate != null ? _dateStr(dueDate) : null,
      'athlete_id': athleteId,
    }).eq('id', id);
  }

  Future<void> setTaskDone(String id, bool isDone) async {
    await _client.from('trainer_tasks').update({'is_done': isDone}).eq('id', id);
  }

  Future<void> deleteTask(String id) async {
    await _client.from('trainer_tasks').delete().eq('id', id);
  }

  // ==================== AGENDA: WEEKLY SCHEDULE ====================

  /// All recurring training slots for the current trainer's athletes.
  Future<List<AthleteScheduleSlot>> getScheduleSlots() async {
    final trainerId = await _getTrainerId();
    if (trainerId == null) return [];
    // Filter athletes by trainer via the FK relationship; RLS also enforces it.
    final response = await _client
        .from('athlete_training_schedule')
        .select('*, athletes!inner(name, trainer_id)')
        .eq('athletes.trainer_id', trainerId)
        .order('day_of_week', ascending: true)
        .order('start_time', ascending: true);
    return List<Map<String, dynamic>>.from(response)
        .map(AthleteScheduleSlot.fromJson)
        .toList();
  }

  Future<void> createScheduleSlot({
    required String athleteId,
    required int dayOfWeek,
    required String startTime, // "HH:mm"
    String? notes,
  }) async {
    await _client.from('athlete_training_schedule').insert({
      'athlete_id': athleteId,
      'day_of_week': dayOfWeek,
      'start_time': startTime,
      'notes': notes,
    });
  }

  Future<void> deleteScheduleSlot(String id) async {
    await _client.from('athlete_training_schedule').delete().eq('id', id);
  }

  String _dateStr(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Provider for TrainerService
final trainerServiceProvider = Provider<TrainerService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return TrainerService(client);
});

/// Provider for trainer's students
/// Current trainer's favorite meals (RLS-scoped to the trainer).
final favoriteMealsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  return ref.watch(trainerServiceProvider).getFavoriteMeals();
});

final myStudentsProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final service = ref.watch(trainerServiceProvider);
  final students = await service.getMyStudents();
  // Fire-and-forget: marketing event, must never delay or break the list.
  unawaited(service.reportFirstStudentIfNew(students.length));
  return students;
});

/// Provider for the trainer's own "Lectura Obligatoria" text.
final myRequiredReadingProvider = FutureProvider<String?>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getRequiredReading();
});

/// Provider for trainer's routines
final athletePlanningsProvider = FutureProvider.autoDispose.family<
    Map<String, List<Map<String, dynamic>>>, String>((ref, athleteId) {
  return ref.watch(trainerServiceProvider).getAthletePlannings(athleteId);
});

/// Arg: allTrainers (true = admin overview of every trainer's blocks).
final trainerPlanningsProvider = FutureProvider.autoDispose
    .family<Map<String, List<Map<String, dynamic>>>, bool>((ref, allTrainers) {
  return ref
      .watch(trainerServiceProvider)
      .getTrainerPlannings(allTrainers: allTrainers);
});

final myRoutinesProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getMyRoutines();
});

/// Provider for trainer's meal plans
final myMealPlansProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getMyMealPlans();
});

/// Trainer library folders by kind ('routine' | 'meal_plan'); null when the
/// folders feature is unavailable.
final myPlanFoldersProvider =
    FutureProvider.family<List<PlanFolder>?, String>((ref, kind) {
  return ref.watch(trainerServiceProvider).getMyPlanFolders(kind);
});

/// Provider for exercises library
final exercisesProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getExercises();
});

/// Current trainer's `trainers.id` — used by the library UI to decide whether
/// an exercise is owned (edit in place) or global/foreign (duplicate-then-edit).
final myTrainerIdProvider = FutureProvider<String?>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getTrainerId();
});

/// Provider for exercises library with filters
final exercisesFilterProvider =
    FutureProvider.family<List<Map<String, dynamic>>, Map<String, String?>>((
      ref,
      filters,
    ) async {
      final service = ref.watch(trainerServiceProvider);
      return service.getExercises(
        category: filters['category'],
        muscleGroup: filters['muscleGroup'],
        equipment: filters['equipment'],
        target: filters['target'],
        source: filters['source'],
        search: filters['search'],
      );
    });

/// Provider for distinct categories
final exerciseCategoriesProvider = FutureProvider<List<String>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getExerciseCategories();
});

/// Provider for distinct equipment values
final exerciseEquipmentsProvider = FutureProvider<List<String>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getExerciseEquipments();
});

/// Provider for distinct target values
final exerciseTargetsProvider = FutureProvider<List<String>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getExerciseTargets();
});

/// Provider for athletes whose renewal date is within the next 5 days.
final upcomingRenewalsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getUpcomingRenewals(withinDays: 5);
});

/// Expanded "Ver todos" list: next 30 days + plans that lapsed in the last 7.
final expandedRenewalsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getUpcomingRenewals(withinDays: 30, pastDays: 7);
});

/// Every student's renewal/cuota status for the finances dashboard.
final studentsFinanceProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getStudentsFinance();
});

/// Provider for trainer's check-in form
final myCheckInFormProvider = FutureProvider<Map<String, dynamic>?>((
  ref,
) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getMyCheckInForm();
});

/// Provider for trainer stats
final trainerStatsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getTrainerStats();
});

/// Provider for the "Primeros pasos" onboarding checklist.
final trainerFirstStepsProvider = FutureProvider<
    ({
      bool hasStudent,
      bool hasRoutine,
      bool hasMealPlan,
      bool hasIntake,
      bool hasReading,
      bool hasVideo,
    })>((ref) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getFirstSteps();
});

/// Trainer agenda — dated to-do tasks.
final trainerTasksProvider = FutureProvider<List<TrainerTask>>((ref) async {
  return ref.watch(trainerServiceProvider).getTasks();
});

/// Trainer agenda — weekly recurring athlete training slots.
final trainerScheduleProvider =
    FutureProvider<List<AthleteScheduleSlot>>((ref) async {
  return ref.watch(trainerServiceProvider).getScheduleSlots();
});

/// Structured supplements for one athlete.
final athleteSupplementsProvider =
    FutureProvider.family<List<Map<String, dynamic>>, String>(
        (ref, athleteId) async {
  return ref.watch(trainerServiceProvider).getAthleteSupplements(athleteId);
});

/// "Banco de alimentos" — reusable default meals.
final defaultMealsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  return ref.watch(trainerServiceProvider).getDefaultMeals();
});

/// Subscription tiers for the "Elegí tu plan" screen.
final subscriptionPlansProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  return ref.watch(trainerServiceProvider).getSubscriptionPlans();
});

/// The current trainer's active subscription (with plan), or null.
final myTrainerSubscriptionProvider =
    FutureProvider<Map<String, dynamic>?>((ref) async {
  return ref.watch(trainerServiceProvider).getMyTrainerSubscription();
});

/// Trainer's automatic-cutoff settings.
final autoBlockSettingsProvider =
    FutureProvider<({bool enabled, int graceDays})>((ref) async {
  return ref.read(trainerServiceProvider).getAutoBlockSettings();
});

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:north_star/core/utils/billing_format.dart' show asInt, asStr;
import 'package:north_star/core/utils/cardio_format.dart';
import 'package:north_star/core/utils/check_in_schedule.dart';
import 'package:north_star/services/supabase_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/analytics/analytics.dart';
import 'storage_service.dart';

/// Service for student-specific operations
class StudentService {
  final SupabaseClient _client;

  StudentService(this._client);

  String? get currentUserId => _client.auth.currentUser?.id;

  /// Get athlete_id for current user
  Future<String?> _getAthleteId() async {
    final userId = currentUserId;
    if (userId == null) {
      debugPrint('🔴 _getAthleteId: No userId');
      return null;
    }

    debugPrint('🔍 _getAthleteId: Looking for athlete with user_id: $userId');

    final athlete = await _client
        .from('athletes')
        .select('id')
        .eq('user_id', userId)
        .maybeSingle();

    debugPrint('🔍 _getAthleteId: Result: $athlete');

    return athlete?['id'] as String?;
  }

  /// Get the "Lectura Obligatoria" text set by the student's trainer plus
  /// whether this student has already acknowledged it.
  Future<({String? content, bool accepted})> getTrainerRequiredReading() async {
    final userId = currentUserId;
    if (userId == null) return (content: null, accepted: false);

    final athlete = await _client
        .from('athletes')
        .select('trainer_id, required_reading_accepted_at')
        .eq('user_id', userId)
        .maybeSingle();

    final trainerId = athlete?['trainer_id'] as String?;
    final accepted = athlete?['required_reading_accepted_at'] != null;
    if (trainerId == null) return (content: null, accepted: accepted);

    final trainer = await _client
        .from('trainers')
        .select('required_reading')
        .eq('id', trainerId)
        .maybeSingle();

    return (content: trainer?['required_reading'] as String?, accepted: accepted);
  }

  /// Mark the trainer's "Lectura Obligatoria" as read by this student.
  Future<void> acceptRequiredReading() async {
    final userId = currentUserId;
    if (userId == null) return;
    await _client
        .from('athletes')
        .update({
          'required_reading_accepted_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('user_id', userId);
  }

  /// Get the active check-in form assigned by the student's trainer.
  ///
  /// The student-to-trainer relationship is stored in `athletes.trainer_id`
  /// and points to `trainers.id`. Check-in forms, however, are owned by the
  /// trainer's profile/auth user (`check_in_forms.trainer_id` references
  /// `profiles.id`). Keep that distinction here so the UI does not query a
  /// column that does not exist on `profiles`.
  Future<Map<String, dynamic>?> getActiveCoachCheckInForm() async {
    final userId = currentUserId;
    if (userId == null) return null;

    final athlete = await _client
        .from('athletes')
        .select('trainer_id')
        .eq('user_id', userId)
        .maybeSingle();

    final trainerRecordId = athlete?['trainer_id'] as String?;
    if (trainerRecordId == null) return null;

    // In the current schema athletes.trainer_id is trainers.id. Resolve the
    // trainer's auth/profile id before reading check_in_forms.
    final trainer = await _client
        .from('trainers')
        .select('user_id')
        .eq('id', trainerRecordId)
        .maybeSingle();
    final trainerUserId = trainer?['user_id'] as String? ?? trainerRecordId;

    return _client
        .from('check_in_forms')
        .select()
        .eq('trainer_id', trainerUserId)
        .eq('is_active', true)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
  }

  /// Get active meal plan for current student
  Future<Map<String, dynamic>?> getMyActiveMealPlan() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;

    // Get active assignment
    final assignment = await _client
        .from('athlete_meal_plans')
        .select('meal_plan_id')
        .eq('athlete_id', athleteId)
        .eq('is_active', true)
        .maybeSingle();

    if (assignment == null) return null;

    final mealPlanId = assignment['meal_plan_id'];

    // Get full meal plan details
    final response = await _client
        .from('meal_plans')
        .select('*, meal_plan_items(*)')
        .eq('id', mealPlanId)
        .maybeSingle();

    return response;
  }

  /// Get streak for current student
  Future<Map<String, dynamic>?> getMyStreak() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;

    final response = await _client
        .from('streaks')
        .select()
        .eq('athlete_id', athleteId)
        .maybeSingle();

    if (response == null) {
      return {'current_count': 0, 'last_activity_date': null};
    }

    // Live calculation to check if streak is still valid
    final lastWorkoutStr = response['last_activity_date'] as String?;
    if (lastWorkoutStr == null) return response;

    final lastWorkoutDate = DateTime.parse(lastWorkoutStr);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final workoutDate = DateTime(
      lastWorkoutDate.year,
      lastWorkoutDate.month,
      lastWorkoutDate.day,
    );

    if (workoutDate.isBefore(yesterday) && workoutDate != today) {
      // Streak lost in real-time display
      return {...response, 'current_count': 0};
    }

    return response;
  }

  /// Get active routine for current student
  Future<Map<String, dynamic>?> getMyActiveRoutine() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;

    final now = DateTime.now();
    final assignments = await _client
        .from('athlete_routines')
        .select('routine_id, start_date, end_date')
        .eq('athlete_id', athleteId)
        .eq('is_active', true)
        .lte('start_date', now.toIso8601String())
        .order('start_date', ascending: false)
        .limit(20);

    // The newest active assignment that has started. An end_date is the end
    // of a planning block, NOT an expiry: the student keeps training the same
    // routine until the trainer reviews the block and assigns the next one.
    final assignment = assignments.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(assignments.first);

    if (assignment.isEmpty) return null;

    final routineId = assignment['routine_id'];

    // Get full routine details
    final response = await _client
        .from('routines')
        .select(
          '*, routine_exercises(*, exercises(*)), '
          'routine_day_titles(day_number, title)',
        )
        .eq('id', routineId)
        .maybeSingle();

    if (response == null) return null;

    // Merge any trainer media overlay rows into their exercise maps.
    // trainer_exercise_media rows are keyed by (trainer_id, exercise_id).
    // RLS on that table already restricts the student to only see rows whose
    // trainer_id matches their own trainer — so this fetch is safe.
    final trainerId = response['trainer_id'] as String?;
    if (trainerId != null) {
      final routineExercises =
          (response['routine_exercises'] as List?) ?? const [];

      final exerciseIds = routineExercises
          .map((re) {
            final ex = re['exercises'];
            if (ex is Map) return ex['id']?.toString();
            return null;
          })
          .whereType<String>()
          .toSet()
          .toList();

      if (exerciseIds.isNotEmpty) {
        final overlayRows = await _client
            .from('trainer_exercise_media')
            .select('exercise_id, video_url, image_urls')
            .eq('trainer_id', trainerId)
            .inFilter('exercise_id', exerciseIds);

        // Build a lookup map: exercise_id -> overlay
        final overlayByExercise = <String, Map<String, dynamic>>{};
        for (final row in overlayRows) {
          final eid = row['exercise_id'] as String?;
          if (eid != null) overlayByExercise[eid] = row;
        }

        if (overlayByExercise.isNotEmpty) {
          // Re-build the routine_exercises list with overlays merged in.
          final merged = routineExercises.map((re) {
            final rawEx = re['exercises'];
            if (rawEx is! Map) return re;
            final exId = rawEx['id']?.toString() ?? '';
            final overlay = overlayByExercise[exId];
            if (overlay == null) return re;

            // Deep-copy the exercise map and overlay trainer media fields.
            final updatedEx = Map<String, dynamic>.from(
              rawEx as Map<String, dynamic>,
            );
            final overlayVideo = overlay['video_url'] as String?;
            final overlayImages = overlay['image_urls'];
            if (overlayVideo != null && overlayVideo.isNotEmpty) {
              updatedEx['video_url'] = overlayVideo;
            }
            if (overlayImages is List && overlayImages.isNotEmpty) {
              updatedEx['image_urls'] = overlayImages;
            }

            return Map<String, dynamic>.from(re as Map<String, dynamic>)
              ..['exercises'] = updatedEx;
          }).toList();

          return Map<String, dynamic>.from(response)
            ..['routine_exercises'] = merged;
        }
      }
    }

    return response;
  }

  /// Complete onboarding: update profile with metrics and goal
  Future<void> completeOnboarding({
    required double weight,
    required double height,
    String? goal,
  }) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');

    // Update profiles table with all onboarding data
    await _client
        .from('profiles')
        .update({
          'has_completed_onboarding': true,
          'current_weight': weight,
          'current_height': height,
          if (goal != null) 'goal': goal,
        })
        .eq('id', userId);
  }

  /// Submit the one-time athlete intake questionnaire. Upserts the responses
  /// (keyed by intake_form.dart field keys), flips the profile gate, and
  /// writes height/weight to profiles + body_progress if provided.
  Future<void> submitIntake(Map<String, dynamic> responses) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');
    final athleteId = await _getAthleteId();
    if (athleteId == null) throw Exception('No se encontró el perfil de atleta');

    final now = DateTime.now().toUtc().toIso8601String();
    await _client.from('athlete_intake').upsert({
      'athlete_id': athleteId,
      'responses': responses,
      'completed_at': now,
      'updated_at': now,
    }, onConflict: 'athlete_id');

    await _client
        .from('profiles')
        .update({'has_completed_intake': true})
        .eq('id', userId);

    // Write height/weight captured in the intake form to profiles/body_progress.
    final heightCm =
        double.tryParse(responses['height_cm']?.toString() ?? '');
    final weightKg =
        double.tryParse(responses['weight_kg']?.toString() ?? '');
    if (heightCm != null || weightKg != null) {
      await logMetrics(weight: weightKg, height: heightCm);
    }
  }

  /// The current student's intake responses (or null if not filled yet).
  Future<Map<String, dynamic>?> getMyIntake() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;
    return _client
        .from('athlete_intake')
        .select()
        .eq('athlete_id', athleteId)
        .maybeSingle();
  }

  /// Log weight and height (updates profiles table)
  Future<void> logMetrics({double? weight, double? height}) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');

    final updateData = <String, dynamic>{};
    if (weight != null) updateData['current_weight'] = weight;
    if (height != null) updateData['current_height'] = height;

    if (updateData.isNotEmpty) {
      await _client.from('profiles').update(updateData).eq('id', userId);
    }

    // Persist weight history so charts (student + trainer) have data
    if (weight != null) {
      final athleteId = await _getAthleteId();
      if (athleteId != null) {
        final now = DateTime.now();
        await _client.from('body_progress').insert({
          'athlete_id': athleteId,
          'date':
              '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
          'body_weight': weight,
        });
        // Surface the new weight in the trainer's Novedades feed.
        final w = weight % 1 == 0 ? weight.toInt().toString() : weight.toString();
        await _notifyTrainerOfActivity(
          athleteId: athleteId,
          type: 'weightLogged',
          title: 'Nuevo peso registrado',
          buildMessage: (name) => '$name registró su peso: $w kg',
        );
      }
    }
  }

  /// Weight history for the current athlete (oldest first)
  Future<List<Map<String, dynamic>>> getMyWeightHistory({int limit = 30}) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return [];

    final response = await _client
        .from('body_progress')
        .select('id, date, body_weight, created_at')
        .eq('athlete_id', athleteId)
        .not('body_weight', 'is', null)
        .order('created_at', ascending: false)
        .limit(limit);

    return List<Map<String, dynamic>>.from(response).reversed.toList();
  }

  /// Remove one weight entry. Clears body_weight rather than deleting the row
  /// so any photo/measurements logged on the same body_progress row survive;
  /// every weight read filters `body_weight is not null`.
  Future<void> clearBodyWeight(String bodyProgressId) async {
    await _client
        .from('body_progress')
        .update({'body_weight': null})
        .eq('id', bodyProgressId);
  }

  /// Returns the athlete's next renewal date, or null if not set.
  Future<DateTime?> getMyRenewalDate() async {
    final userId = currentUserId;
    if (userId == null) return null;

    final row = await _client
        .from('athletes')
        .select('next_renewal_date')
        .eq('user_id', userId)
        .maybeSingle();

    final raw = row?['next_renewal_date'] as String?;
    return raw != null ? DateTime.tryParse(raw) : null;
  }

  /// Update profile info (display name lives on athletes, not profiles)
  Future<void> updateProfile({String? name}) async {
    final userId = currentUserId;
    if (userId == null || name == null) return;

    await _client.from('athletes').update({'name': name}).eq('user_id', userId);
  }

  /// The athlete's own profile ("Mi perfil"): editable fields on the athletes
  /// row plus the latest tracked weight and the trainer's name.
  Future<Map<String, dynamic>?> getMyProfile() async {
    final userId = currentUserId;
    if (userId == null) return null;

    final athlete = await _client
        .from('athletes')
        .select(
            'id, name, height_cm, goal, age, training_level, injuries, phone, avatar_url, trainer_id')
        .eq('user_id', userId)
        .maybeSingle();
    if (athlete == null) return null;

    // Latest recorded body weight (Peso) — tracked in body_progress.
    final weightRow = await _client
        .from('body_progress')
        .select('body_weight')
        .eq('athlete_id', athlete['id'])
        .not('body_weight', 'is', null)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    // Trainer name for the "Mi entrenador" section.
    String? trainerName;
    final trainerId = athlete['trainer_id'] as String?;
    if (trainerId != null) {
      final trainer = await _client
          .from('trainers')
          .select('name')
          .eq('id', trainerId)
          .maybeSingle();
      trainerName = trainer?['name'] as String?;
    }

    return {
      ...athlete,
      'weight': (weightRow?['body_weight'] as num?)?.toDouble(),
      'trainer_name': trainerName,
    };
  }

  /// Update the athlete's own profile. Weight is routed through [logMetrics] so
  /// it stays the single source of truth (body_progress history + chart).
  Future<void> updateMyProfile({
    String? name,
    double? heightCm,
    int? age,
    String? goal,
    String? trainingLevel,
    String? injuries,
    String? phone,
    String? avatarUrl,
    double? weight,
  }) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');

    final update = <String, dynamic>{};
    if (name != null) update['name'] = name;
    if (heightCm != null) update['height_cm'] = heightCm;
    if (age != null) update['age'] = age;
    if (goal != null) update['goal'] = goal;
    if (trainingLevel != null) update['training_level'] = trainingLevel;
    if (injuries != null) update['injuries'] = injuries;
    if (phone != null) update['phone'] = phone;
    if (avatarUrl != null) update['avatar_url'] = avatarUrl;

    if (update.isNotEmpty) {
      update['updated_at'] = DateTime.now().toUtc().toIso8601String();
      await _client.from('athletes').update(update).eq('user_id', userId);
    }

    if (weight != null) {
      await logMetrics(weight: weight);
    }
  }

  /// Perform a check-in
  Future<void> performCheckIn({
    required File photo,
    String? comment,
    required StorageService storageService,
  }) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');

    // Upload photo
    final photoUrl = await storageService.uploadCheckInPhoto(photo, userId);

    // Insert Check-in
    await _client.from('check_ins').insert({
      'user_id': userId, // or athlete_id depending on schema
      'photo_url': photoUrl,
      'photo_urls': [photoUrl],
      'comment': comment,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    // Update athletes.last_check_in_at
    final athleteId = await _getAthleteId();
    if (athleteId != null) {
      await _client
          .from('athletes')
          .update({'last_check_in_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', athleteId);
      await _updateStreak(athleteId);
      await _notifyTrainerCheckIn(athleteId);
    }
  }

  /// Perform a check-in with multiple photos and optional form responses
  Future<void> performMultiCheckIn({
    required List<File> photos,
    String? comment,
    required StorageService storageService,
    String? formId,
    Map<String, dynamic>? formResponses,
  }) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');
    if (photos.isEmpty) throw Exception('Se requiere al menos una foto');

    // Upload all photos
    final photoUrls = <String>[];
    for (final photo in photos) {
      final url = await storageService.uploadCheckInPhoto(photo, userId);
      photoUrls.add(url);
    }

    final athleteId = await _getAthleteId();
    final now = DateTime.now().toUtc().toIso8601String();

    // Insert check-in with all photos
    final checkInRow = await _client
        .from('check_ins')
        .insert({
          'user_id': userId,
          'photo_url': photoUrls.first, // retrocompat
          'photo_urls': photoUrls,
          'comment': comment,
          'created_at': now,
        })
        .select()
        .single();

    // Update athletes.last_check_in_at
    if (athleteId != null) {
      await _client
          .from('athletes')
          .update({'last_check_in_at': now})
          .eq('id', athleteId);
      await _updateStreak(athleteId);
      await _notifyTrainerCheckIn(athleteId);
    }

    // Save form responses if provided
    if (formId != null && formResponses != null && formResponses.isNotEmpty) {
      await _client.from('check_in_form_responses').insert({
        'check_in_id': checkInRow['id'],
        'athlete_id': athleteId,
        'form_id': formId,
        'responses': formResponses,
        'created_at': now,
      });
    }
  }

  /// Perform a check-in with pre-uploaded photo URLs (web-compatible)
  Future<void> performCheckInFromUrls({
    required List<String> photoUrls,
    String? comment,
    String? formId,
    Map<String, dynamic>? formResponses,
  }) async {
    final userId = currentUserId;
    if (userId == null) throw Exception('No user logged in');
    if (photoUrls.isEmpty) throw Exception('Se requiere al menos una foto');

    final athleteId = await _getAthleteId();
    final now = DateTime.now().toUtc().toIso8601String();

    final checkInRow = await _client
        .from('check_ins')
        .insert({
          'user_id': userId,
          'photo_url': photoUrls.first, // backward-compat NOT NULL column
          'photo_urls': photoUrls,
          'comment': comment,
          'created_at': now,
        })
        .select()
        .single();

    final checkInId = checkInRow['id'] as String;

    // Write all photos to the canonical check_in_photos child table.
    for (var i = 0; i < photoUrls.length; i++) {
      await _client.from('check_in_photos').insert({
        'check_in_id': checkInId,
        'photo_url': photoUrls[i],
        'order_index': i,
        'created_at': now,
      });
    }

    if (athleteId != null) {
      await _client
          .from('athletes')
          .update({'last_check_in_at': now})
          .eq('id', athleteId);
      await _updateStreak(athleteId);
      await _notifyTrainerCheckIn(athleteId);
    }

    if (formId != null && formResponses != null && formResponses.isNotEmpty) {
      await _client.from('check_in_form_responses').insert({
        'check_in_id': checkInId,
        'athlete_id': athleteId,
        'form_id': formId,
        'responses': formResponses,
        'created_at': now,
      });
    }
  }

  /// Get all check-ins for the current student (newest first).
  /// Also joins check_in_photos child rows (ordered by order_index) so callers
  /// always have the full canonical photo list.
  Future<List<Map<String, dynamic>>> getMyCheckIns({int limit = 50}) async {
    final userId = currentUserId;
    if (userId == null) return [];

    final response = await _client
        .from('check_ins')
        .select(
          'id, created_at, photo_url, photo_urls, comment, assigned_date, '
          'trainer_feedback, feedback_at, '
          'check_in_photos(id, photo_url, order_index)',
        )
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(limit);

    // Normalise: if check_in_photos rows exist, overwrite photo_urls from them
    // (ordered) so the UI has one consistent array regardless of write path.
    final rows = List<Map<String, dynamic>>.from(response);
    for (var i = 0; i < rows.length; i++) {
      final photos = rows[i]['check_in_photos'] as List?;
      if (photos != null && photos.isNotEmpty) {
        final sorted = List<Map<String, dynamic>>.from(photos)
          ..sort((a, b) =>
              ((a['order_index'] as int?) ?? 0)
                  .compareTo((b['order_index'] as int?) ?? 0));
        rows[i] = {
          ...rows[i],
          'photo_urls': sorted.map((p) => p['photo_url'] as String).toList(),
        };
      }
    }
    return rows;
  }

  /// Own data for the read-only "Recap del mes", shaped like the trainer's
  /// getStudentDetails so computeCheckInRecap works unchanged. Only the columns
  /// the recap reads are selected; check_ins limited to latest + previous.
  Future<Map<String, dynamic>?> getMyRecapData() async {
    final userId = currentUserId;
    if (userId == null) return null;

    final athlete = await _client
        .from('athletes')
        .select(
          'id, created_at, '
          'athlete_routines(is_active, start_date, routines(days_per_week)), '
          'workout_sessions(started_at, created_at, is_completed, set_logs), '
          'body_progress(date, body_weight)',
        )
        .eq('user_id', userId)
        .maybeSingle();
    if (athlete == null) return null;

    final checkIns = await _client
        .from('check_ins')
        .select(
          'id, created_at, photo_url, photo_urls, reviewed_at, '
          'trainer_feedback, check_in_photos(photo_url, order_index)',
        )
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(2);

    final rows = [
      for (final raw in checkIns as List) Map<String, dynamic>.from(raw as Map),
    ];
    for (final ci in rows) {
      final photos = ci['check_in_photos'];
      if (photos is List && photos.isNotEmpty) {
        final sorted = [for (final p in photos) if (p is Map) p]
          ..sort((a, b) => (asInt(a['order_index']) ?? 0)
              .compareTo(asInt(b['order_index']) ?? 0));
        ci['photo_urls'] = [
          for (final p in sorted)
            if (asStr(p['photo_url']) != null) asStr(p['photo_url'])!,
        ];
      }
    }
    return {...athlete, 'check_ins': rows};
  }

  /// exercise_id -> name. RLS limits rows to global + own-trainer exercises;
  /// unreadable ids are simply missing (the recap falls back to "Ejercicio").
  Future<Map<String, String>> getExerciseNames(List<String> ids) async {
    if (ids.isEmpty) return {};
    final rows = await _client
        .from('exercises')
        .select('id, name')
        .inFilter('id', ids);
    return {
      for (final r in rows as List)
        if (asStr(r['id']) != null)
          asStr(r['id'])!: asStr(r['name']) ?? 'Ejercicio',
    };
  }

  /// Get last check-in date for current user
  Future<DateTime?> getLastCheckInDate() async {
    final userId = currentUserId;
    if (userId == null) return null;

    final response = await _client
        .from('check_ins')
        .select('created_at')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    if (response == null) return null;
    final created = response['created_at'] as String?;
    if (created == null) return null;
    return DateTime.tryParse(created)?.toLocal();
  }

  /// Compute pending check-in status: due date + is pending
  Future<
    ({
      DateTime? lastDate,
      DateTime? dueDate,
      bool isPending,
      bool isFirstCheckIn,
      int daysOverdue,
    })
  >
  getCheckInStatus() async {
    final userId = currentUserId;
    final lastDate = await getLastCheckInDate();
    final isFirstCheckIn = lastDate == null;

    // The first check-in is an onboarding action, not an overdue check-in.
    if (userId == null || isFirstCheckIn) {
      return (
        lastDate: lastDate,
        dueDate: null,
        isPending: false,
        isFirstCheckIn: isFirstCheckIn,
        daysOverdue: 0,
      );
    }

    // Trainer-set schedule (interval + anchor); see check_in_schedule.dart.
    final athlete = await _client
        .from('athletes')
        .select('created_at, checkin_interval_days, checkin_anchor_date')
        .eq('user_id', userId)
        .maybeSingle();
    final schedule = checkInScheduleForAthlete(
      athlete ?? const {},
      lastCheckIn: lastDate,
      today: DateTime.now(),
    );

    return (
      lastDate: lastDate,
      dueDate: schedule.dueDate,
      isPending: schedule.isPending,
      isFirstCheckIn: false,
      daysOverdue: schedule.daysOverdue,
    );
  }

  /// Internal method to update streak
  Future<void> _updateStreak(String athleteId) async {
    final now = DateTime.now();
    final todayStr = now.toIso8601String().split('T')[0];

    // 1. Get current streak record. Filter by type too — streaks are keyed on
    // (athlete_id, type), so without it maybeSingle() would throw once an
    // athlete has more than one streak row.
    final currentRecord = await _client
        .from('streaks')
        .select()
        .eq('athlete_id', athleteId)
        .eq('type', 'workout')
        .maybeSingle();

    int newStreak = 1;

    if (currentRecord != null) {
      final lastWorkoutStr = currentRecord['last_activity_date'] as String?;
      if (lastWorkoutStr == todayStr) {
        // Already updated today
        return;
      }

      if (lastWorkoutStr != null) {
        final lastWorkoutDate = DateTime.parse(lastWorkoutStr);
        final yesterday = DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(const Duration(days: 1));
        final workoutDay = DateTime(
          lastWorkoutDate.year,
          lastWorkoutDate.month,
          lastWorkoutDate.day,
        );

        if (workoutDay == yesterday) {
          // Continuous streak
          newStreak = (currentRecord['current_count'] as int? ?? 0) + 1;
        } else {
          // Skipped one or more days, start over
          newStreak = 1;
        }
      }
    }

    // 2. Upsert (streaks is keyed by athlete_id + type)
    final bestCount = currentRecord?['best_count'] as int? ?? 0;
    await _client.from('streaks').upsert({
      'athlete_id': athleteId,
      'type': 'workout',
      'current_count': newStreak,
      'best_count': newStreak > bestCount ? newStreak : bestCount,
      'last_activity_date': todayStr,
      'updated_at': now.toUtc().toIso8601String(),
    }, onConflict: 'athlete_id,type');

    debugPrint(
      '🔥 Streak updated for $athleteId: $newStreak (last: $todayStr)',
    );
  }

  /// Save workout session log
  Future<void> saveWorkoutSession(Map<String, dynamic> logData) async {
    debugPrint('📊 Saving workout session log: $logData');

    try {
      final athleteId = await _getAthleteId();
      await _client.from('workout_sessions').insert({
        'athlete_id': athleteId,
        'routine_id': logData['routine_id'],
        'day_number': logData['day_number'],
        'started_at': logData['started_at'],
        'duration_seconds': logData['duration_seconds'],
        'sets_completed': logData['sets_completed'],
        'is_completed': logData['is_completed'],
        'set_logs':
            logData['set_logs'], // Stores the recorded weights per exercise/set
        'reps_logs':
            logData['reps_logs'], // Stores the recorded reps per exercise/set
        // Optional per-set notes; only sent when present so saves keep
        // working before the set_notes migration.
        if (logData['set_notes'] is Map &&
            (logData['set_notes'] as Map).isNotEmpty)
          'set_notes': logData['set_notes'],
      });
      debugPrint('✅ Workout session log saved successfully');
      if (logData['is_completed'] == true) Analytics.studentSession();

      // Update Streak on successful completion
      if (logData['is_completed'] == true) {
        if (athleteId != null) {
          // The trainer's "workoutCompleted" notification is created by the
          // workout_sessions_notify_trainer DB trigger (see
          // notify_trainer_on_workout_completed.sql), so it can't be lost if
          // the app is closed right after finishing.
          await _updateStreak(athleteId);
        }
      }
    } catch (e) {
      debugPrint('❌ Error saving workout session: $e');
      // Rethrow if needed, or handle gracefully
    }
  }

  /// Resolve the athlete's trainer user_id and insert a trainer-facing
  /// notification so student activity shows up in the trainer "Novedades" feed.
  /// No-op (and never throws) if the athlete has no trainer — notifications are
  /// non-critical side effects.
  Future<void> _notifyTrainerOfActivity({
    required String athleteId,
    required String type,
    required String title,
    required String Function(String studentName) buildMessage,
  }) async {
    try {
      final athlete = await _client
          .from('athletes')
          .select('user_id, trainer_id, name, is_self')
          .eq('id', athleteId)
          .maybeSingle();
      if (athlete == null) return;
      // A trainer training themself ("Mi entrenamiento") is not notified.
      if (athlete['is_self'] == true) return;

      final trainerRecordId = athlete['trainer_id'] as String?;
      if (trainerRecordId == null) return;

      final trainer = await _client
          .from('trainers')
          .select('user_id')
          .eq('id', trainerRecordId)
          .maybeSingle();
      final trainerUserId = trainer?['user_id'] as String?;
      if (trainerUserId == null) return;

      final studentName = athlete['name'] as String? ?? 'Alumno';
      final studentUserId = athlete['user_id'] as String? ?? athleteId;

      await _client.from('notifications').insert({
        'user_id': trainerUserId,
        'type': type,
        'title': title,
        'message': buildMessage(studentName),
        'data': {'student_id': studentUserId, 'athlete_id': athleteId},
        'is_read': false,
      });
    } catch (e) {
      debugPrint('⚠️ Error notifying trainer of activity: $e');
      // Non-critical, don't throw
    }
  }

  /// Notify the trainer that the student submitted a new check-in.
  Future<void> _notifyTrainerCheckIn(String athleteId) =>
      _notifyTrainerOfActivity(
        athleteId: athleteId,
        type: 'checkInSubmitted',
        title: 'Nuevo check-in',
        buildMessage: (name) => '$name subió un nuevo check-in',
      );

  /// Get the last completed workout session for a routine, specific to a day
  Future<Map<String, dynamic>?> getLastWorkoutSession(
    String routineId,
    int dayNumber,
  ) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;

    final response = await _client
        .from('workout_sessions')
        .select()
        .eq('athlete_id', athleteId)
        .eq('routine_id', routineId)
        .eq('day_number', dayNumber)
        .eq('is_completed', true)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    return response;
  }

  /// Read-only context for the workout-finished summary: the routine days
  /// already completed since [weekStart] (local Monday) and the previous
  /// completed session of the same routine day that started before
  /// [before] (null if none).
  Future<({List<int> weekDays, Map<String, dynamic>? previous})>
      getWorkoutSummaryContext({
    required String routineId,
    required int dayNumber,
    required DateTime weekStart,
    required DateTime before,
  }) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return (weekDays: <int>[], previous: null);

    final week = await _client
        .from('workout_sessions')
        .select('day_number')
        .eq('athlete_id', athleteId)
        .eq('routine_id', routineId)
        .eq('is_completed', true)
        .gte('started_at', weekStart.toUtc().toIso8601String())
        .order('started_at', ascending: false)
        .limit(50);
    final prev = await _client
        .from('workout_sessions')
        .select('set_logs, started_at')
        .eq('athlete_id', athleteId)
        .eq('routine_id', routineId)
        .eq('day_number', dayNumber)
        .eq('is_completed', true)
        .lt('started_at', before.toUtc().toIso8601String())
        .order('started_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return (
      weekDays: [
        for (final r in week)
          if (r['day_number'] is num) (r['day_number'] as num).toInt(),
      ],
      previous: prev,
    );
  }

  /// Get the last N completed workout sessions for a routine across ALL days.
  /// History is keyed by exercise_id in set_logs/reps_logs, so the caller can
  /// look up any exercise regardless of which day it appeared on.
  Future<List<Map<String, dynamic>>> getRecentWorkoutSessions(
    String routineId, {
    int limit = 4,
  }) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return [];

    final response = await _client
        .from('workout_sessions')
        .select()
        .eq('athlete_id', athleteId)
        .eq('routine_id', routineId)
        .eq('is_completed', true)
        .order('created_at', ascending: false)
        .limit(limit);

    return List<Map<String, dynamic>>.from(response);
  }

  /// All completed sessions for the current student, most recent first.
  /// Joins routine title for the history list. Used by the workout-history
  /// screen (student drawer → "Historial de Entrenamientos").
  Future<List<Map<String, dynamic>>> getMyWorkoutSessions({
    int limit = 100,
  }) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return [];

    // Includes incomplete (abandoned) sessions so the history screen can flag
    // them — this is the only consumer of this method.
    final response = await _client
        .from('workout_sessions')
        .select('*, routines(title)')
        .eq('athlete_id', athleteId)
        .order('started_at', ascending: false)
        .limit(limit);

    return List<Map<String, dynamic>>.from(response);
  }

  /// Ordered exercises (name + target sets) for a routine's day — used to label
  /// a session's recorded series in the read-only history view.
  Future<List<Map<String, dynamic>>> getSessionExercises(
    String routineId,
    int dayNumber,
  ) async {
    final response = await _client
        .from('routine_exercises')
        .select('exercise_id, sets, order_index, exercises(name)')
        .eq('routine_id', routineId)
        .eq('day_number', dayNumber)
        .order('order_index', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  // ==================== MEAL COMPLETIONS ====================

  String get _todayDateStr {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /// Meals the athlete ticked today: meal_plan_item id -> the food lines they
  /// adjusted after ticking (meal_completions.items), or null when they ate
  /// the option as planned.
  Future<Map<String, List<Map<String, dynamic>>?>>
      getTodayMealCompletions() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return {};

    final response = await _client
        .from('meal_completions')
        .select('meal_plan_item_id, items')
        .eq('athlete_id', athleteId)
        .eq('completed_on', _todayDateStr);

    return {
      for (final row in response)
        row['meal_plan_item_id'] as String: row['items'] is List
            ? [
                for (final l in row['items'] as List)
                  if (l is Map) Map<String, dynamic>.from(l),
              ]
            : null,
    };
  }

  /// Save the quantities the student actually ate for a meal ticked today.
  Future<void> setMealCompletionItems(
    String mealPlanItemId,
    List<Map<String, dynamic>> items,
  ) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) throw Exception('No athlete record');
    await _client
        .from('meal_completions')
        .update({'items': items})
        .eq('athlete_id', athleteId)
        .eq('meal_plan_item_id', mealPlanItemId)
        .eq('completed_on', _todayDateStr);
  }

  /// Tick or untick a meal for today. When ticking, [exclusiveWith] lists the
  /// other options of the same meal slot: their ticks for today are removed so
  /// only one option per slot counts (radio behaviour).
  Future<void> toggleMealCompletion(
    String mealPlanItemId,
    bool completed, {
    List<String> exclusiveWith = const [],
  }) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) throw Exception('No athlete record');

    if (completed) {
      if (exclusiveWith.isNotEmpty) {
        await _client
            .from('meal_completions')
            .delete()
            .eq('athlete_id', athleteId)
            .eq('completed_on', _todayDateStr)
            .inFilter('meal_plan_item_id', exclusiveWith);
      }
      await _client.from('meal_completions').upsert({
        'athlete_id': athleteId,
        'meal_plan_item_id': mealPlanItemId,
        'completed_on': _todayDateStr,
      }, onConflict: 'athlete_id,meal_plan_item_id,completed_on');
    } else {
      await _client
          .from('meal_completions')
          .delete()
          .eq('athlete_id', athleteId)
          .eq('meal_plan_item_id', mealPlanItemId)
          .eq('completed_on', _todayDateStr);
    }
  }

  // ==================== SUPPLEMENTS ====================

  /// Get my assigned supplements (configuration)
  Future<Map<String, String>> getMySupplements() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return {'daily': '', 'chemical': ''};

    final response = await _client
        .from('athletes')
        .select('daily_supplements, chemical_supplements')
        .eq('id', athleteId)
        .maybeSingle();

    if (response == null) return {'daily': '', 'chemical': ''};

    return {
      'daily': response['daily_supplements'] as String? ?? '',
      'chemical': response['chemical_supplements'] as String? ?? '',
    };
  }

  /// Get my cardio configuration
  Future<Map<String, dynamic>> getMyCardio() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return {'description': '', 'days': <int>[]};

    final response = await _client
        .from('athletes')
        .select(
            'cardio_description, cardio_days, cardio_note, cardio_activity, '
            'cardio_duration, cardio_level, cardio_timing')
        .eq('id', athleteId)
        .maybeSingle();

    if (response == null) {
      return {'description': '', 'days': <int>[], 'note': ''};
    }

    List<int> days = [];
    if (response['cardio_days'] != null) {
      days = List<int>.from(response['cardio_days'] as List);
    }

    // Rebuild the summary from the structured fields so the duration always
    // carries its unit ("11" -> "11 min"); legacy rows fall back to the
    // stored description.
    final summary = cardioSummary(
      activity: asStr(response['cardio_activity']),
      duration: asStr(response['cardio_duration']),
      level: asStr(response['cardio_level']),
    );
    return {
      'description': summary.isNotEmpty
          ? summary
          : (asStr(response['cardio_description']) ?? ''),
      'days': days,
      'note': asStr(response['cardio_note']) ?? '',
      'timing': CardioTiming.label(asStr(response['cardio_timing'])) ?? '',
    };
  }

  /// Structured supplements the trainer assigned (athlete_supplements table).
  /// RLS lets the athlete read their own rows.
  Future<List<Map<String, dynamic>>> getMyStructuredSupplements() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return [];
    final res = await _client
        .from('athlete_supplements')
        .select()
        .eq('athlete_id', athleteId)
        .order('category', ascending: true)
        .order('order_index', ascending: true);
    return List<Map<String, dynamic>>.from(res);
  }

  /// Get today's supplement log to check status
  Future<Map<String, dynamic>?> getTodaySupplementLog() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return null;

    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    final response = await _client
        .from('supplement_logs')
        .select()
        .eq('athlete_id', athleteId)
        .eq('date', todayStr)
        .maybeSingle();

    return response;
  }

  /// Log or toggle supplement intake for today
  Future<void> logSupplementIntake({
    bool? dailyTaken,
    bool? chemicalTaken,
  }) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return;

    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    // Upsert needs key columns to match uniqueness constraint (athlete_id, date)
    final data = <String, dynamic>{
      'athlete_id': athleteId,
      'date': todayStr,
      if (dailyTaken != null) 'daily_taken': dailyTaken,
      if (chemicalTaken != null) 'chemical_taken': chemicalTaken,
    };

    // We use upsert to handle both insert (first check of day) and update (toggling)
    await _client
        .from('supplement_logs')
        .upsert(data, onConflict: 'athlete_id, date');
  }

  /// Log detailed ticked items for supplements
  Future<void> logSupplements({required List<String> tickedItems}) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return;

    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    final data = <String, dynamic>{
      'athlete_id': athleteId,
      'date': todayStr,
      'ticked_items': tickedItems,
    };

    await _client
        .from('supplement_logs')
        .upsert(data, onConflict: 'athlete_id, date');
  }

  // ==================== DAILY STEPS ====================

  /// Get today's step count and goal
  Future<Map<String, dynamic>> getDailySteps() async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) {
      return {'steps': 0, 'goal': 10000, 'updatedToday': false};
    }

    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    final response = await _client
        .from('daily_steps')
        .select()
        .eq('athlete_id', athleteId)
        .eq('date', todayStr)
        .maybeSingle();

    if (response == null) {
      // Get goal from the daily_steps table default or athletes table
      final athlete = await _client
          .from('athletes')
          .select('daily_steps_goal')
          .eq('id', athleteId)
          .maybeSingle();

      final goal = athlete?['daily_steps_goal'] as int? ?? 10000;
      return {'steps': 0, 'goal': goal, 'updatedToday': false};
    }

    return {
      'steps': response['step_count'] as int? ?? 0,
      'goal': response['goal'] as int? ?? 10000,
      'updatedToday': true,
    };
  }

  /// Update today's step count
  Future<void> updateDailySteps(int steps) async {
    final athleteId = await _getAthleteId();
    if (athleteId == null) return;

    final todayStr = DateTime.now().toIso8601String().split('T')[0];

    // Get goal from athletes table
    final athlete = await _client
        .from('athletes')
        .select('daily_steps_goal')
        .eq('id', athleteId)
        .maybeSingle();

    final goal = athlete?['daily_steps_goal'] as int? ?? 10000;

    await _client.from('daily_steps').upsert({
      'athlete_id': athleteId,
      'date': todayStr,
      'step_count': steps,
      'goal': goal,
      'source': 'manual',
      'synced_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'athlete_id, date');

    debugPrint('👟 Daily steps updated: $steps / $goal');
  }
}

/// Provider for StudentService
final studentServiceProvider = Provider<StudentService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return StudentService(client);
});

final activeMealPlanProvider = FutureProvider<Map<String, dynamic>?>((
  ref,
) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyActiveMealPlan();
});

/// True when the signed-in student's trainer is a profe de sala (belongs to a
/// gym). Gym students get a training-only app: no Nutrición tab or Recetario.
final studentInGymProvider = FutureProvider<bool>((ref) async {
  final client = ref.watch(supabaseClientProvider);
  final uid = client.auth.currentUser?.id;
  if (uid == null) return false;
  final athlete = await client
      .from('athletes')
      .select('trainers(gym_id)')
      .eq('user_id', uid)
      .maybeSingle();
  final trainer = athlete?['trainers'];
  return trainer is Map && trainer['gym_id'] != null;
});

/// Provider for the "Lectura Obligatoria" text set by the student's trainer,
/// along with whether the student has already acknowledged it.
final trainerRequiredReadingProvider =
    FutureProvider<({String? content, bool accepted})>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getTrainerRequiredReading();
});

/// Provider for the athlete's own profile ("Mi perfil").
final myAthleteProfileProvider =
    FutureProvider.autoDispose<Map<String, dynamic>?>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyProfile();
});

/// Provider for student's active routine
final activeRoutineProvider = FutureProvider<Map<String, dynamic>?>((
  ref,
) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyActiveRoutine();
});

/// Provider for student's streak
final streakProvider = FutureProvider<Map<String, dynamic>?>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyStreak();
});

/// Provider for student's supplements configuration (legacy free-text)
final mySupplementsProvider = FutureProvider<Map<String, String>>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMySupplements();
});

/// Provider for student's structured supplements (athlete_supplements table)
final myStructuredSupplementsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyStructuredSupplements();
});

/// Provider for student's cardio configuration
final myCardioProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyCardio();
});

/// Provider for today's supplement log (Status)
final todaySupplementLogProvider = FutureProvider<Map<String, dynamic>?>((
  ref,
) async {
  final service = ref.read(studentServiceProvider);
  return service.getTodaySupplementLog();
});

/// Provider for last workout session for a specific day
final lastSessionProvider =
    FutureProvider.family<
      Map<String, dynamic>?,
      ({String routineId, int dayNumber})
    >((ref, arg) async {
      final service = ref.read(studentServiceProvider);
      return service.getLastWorkoutSession(arg.routineId, arg.dayNumber);
    });

/// Provider for daily steps (with auto-refresh capability)
final dailyStepsProvider =
    StateNotifierProvider<DailyStepsNotifier, AsyncValue<Map<String, dynamic>>>(
      (ref) {
        final service = ref.watch(studentServiceProvider);
        return DailyStepsNotifier(service);
      },
    );

class DailyStepsNotifier
    extends StateNotifier<AsyncValue<Map<String, dynamic>>> {
  final StudentService _service;

  DailyStepsNotifier(this._service) : super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await _service.getDailySteps();
      state = AsyncValue.data(data);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> updateSteps(int steps) async {
    try {
      await _service.updateDailySteps(steps);
      await _load(); // Refresh after update
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  void refresh() => _load();
}

/// Provider for check-in status (last date, due date, is pending, days overdue)
/// Aparece como banner/notificación cuando está vencido.
typedef CheckInStatus = ({
  DateTime? lastDate,
  DateTime? dueDate,
  bool isPending,
  bool isFirstCheckIn,
  int daysOverdue,
});

final checkInStatusProvider = FutureProvider<CheckInStatus>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getCheckInStatus();
});

/// Provider for the meals the athlete already ticked today
final todayMealCompletionsProvider =
    FutureProvider<Map<String, List<Map<String, dynamic>>?>>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getTodayMealCompletions();
});

/// Provider for the athlete's weight history (body_progress, oldest first)
final myWeightHistoryProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
      final service = ref.read(studentServiceProvider);
      return service.getMyWeightHistory();
    });

/// Provider for the student's full check-in history (newest first)
final myCheckInsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
      final service = ref.read(studentServiceProvider);
      return service.getMyCheckIns();
    });

/// Provider for last N workout sessions of an athlete for a given routine
/// across all days (used to show history in exercise screen).
final recentSessionsProvider =
    FutureProvider.family<
      List<Map<String, dynamic>>,
      ({String routineId, int limit})
    >((ref, arg) async {
      final service = ref.read(studentServiceProvider);
      return service.getRecentWorkoutSessions(
        arg.routineId,
        limit: arg.limit,
      );
    });

/// Provider for the student's next renewal date.
final myRenewalDateProvider = FutureProvider<DateTime?>((ref) async {
  final service = ref.read(studentServiceProvider);
  return service.getMyRenewalDate();
});

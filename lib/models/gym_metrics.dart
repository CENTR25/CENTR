import '../core/utils/billing_format.dart';

/// Activity snapshot for a gym (`gym_dashboard_metrics` RPC). All counts are
/// completed workout sessions of the gym's students, in Argentina local time.
class GymMetrics {
  final String gymName;
  final int? maxStudents;
  final int days;
  final int profes;
  final int students;
  final int activeToday;
  final int active7d;
  final int active30d;
  final int sessionsToday;
  final int sessions7d;
  final int sessionsPeriod;
  final int newStudents30d;
  final int checkins30d;

  /// One entry per day of the period, oldest first.
  final List<({DateTime day, int count})> perDay;

  /// 24 entries, hour 0..23.
  final List<int> byHour;

  /// 7 entries, Monday..Sunday.
  final List<int> byWeekday;
  final List<GymTrainerActivity> perTrainer;
  final List<GymInactiveStudent> inactive;

  const GymMetrics({
    required this.gymName,
    required this.maxStudents,
    required this.days,
    required this.profes,
    required this.students,
    required this.activeToday,
    required this.active7d,
    required this.active30d,
    required this.sessionsToday,
    required this.sessions7d,
    required this.sessionsPeriod,
    required this.newStudents30d,
    required this.checkins30d,
    required this.perDay,
    required this.byHour,
    required this.byWeekday,
    required this.perTrainer,
    required this.inactive,
  });

  static List _list(Object? v) => v is List ? v : const [];

  /// Fixed-length series indexed by [key] (0-based after [offset]).
  static List<int> _indexed(Object? v, String key, int length, int offset) {
    final out = List<int>.filled(length, 0);
    for (final e in _list(v)) {
      if (e is! Map) continue;
      final i = (asInt(e[key]) ?? -1) - offset;
      if (i >= 0 && i < length) out[i] = asInt(e['n']) ?? 0;
    }
    return out;
  }

  factory GymMetrics.fromJson(Map<String, dynamic> j) {
    int n(String k) => asInt(j[k]) ?? 0;
    return GymMetrics(
      gymName: asStr(j['gym_name']) ?? '',
      maxStudents: asInt(j['max_students']),
      days: asInt(j['days']) ?? 30,
      profes: n('profes'),
      students: n('students'),
      activeToday: n('active_today'),
      active7d: n('active_7d'),
      active30d: n('active_30d'),
      sessionsToday: n('sessions_today'),
      sessions7d: n('sessions_7d'),
      sessionsPeriod: n('sessions_period'),
      newStudents30d: n('new_students_30d'),
      checkins30d: n('checkins_30d'),
      perDay: [
        for (final e in _list(j['per_day']))
          if (e is Map && DateTime.tryParse(asStr(e['d']) ?? '') != null)
            (
              day: DateTime.parse(asStr(e['d'])!),
              count: asInt(e['n']) ?? 0,
            ),
      ],
      byHour: _indexed(j['by_hour'], 'h', 24, 0),
      byWeekday: _indexed(j['by_weekday'], 'w', 7, 1),
      perTrainer: [
        for (final e in _list(j['per_trainer']))
          if (e is Map) GymTrainerActivity.fromJson(Map<String, dynamic>.from(e)),
      ],
      inactive: [
        for (final e in _list(j['inactive']))
          if (e is Map) GymInactiveStudent.fromJson(Map<String, dynamic>.from(e)),
      ],
    );
  }

  /// Peak hour (0..23) or null when there is no activity.
  int? get peakHour => _argMax(byHour);

  /// Peak weekday index (0 = Monday) or null when there is no activity.
  int? get peakWeekday => _argMax(byWeekday);

  static int? _argMax(List<int> v) {
    var best = -1;
    var bestN = 0;
    for (var i = 0; i < v.length; i++) {
      if (v[i] > bestN) {
        bestN = v[i];
        best = i;
      }
    }
    return best < 0 ? null : best;
  }
}

class GymTrainerActivity {
  final String trainerId;
  final String name;
  final int students;
  final int active7d;
  final int sessions7d;

  const GymTrainerActivity({
    required this.trainerId,
    required this.name,
    required this.students,
    required this.active7d,
    required this.sessions7d,
  });

  factory GymTrainerActivity.fromJson(Map<String, dynamic> j) =>
      GymTrainerActivity(
        trainerId: asStr(j['trainer_id']) ?? '',
        name: asStr(j['name']) ?? 'Profe',
        students: asInt(j['students']) ?? 0,
        active7d: asInt(j['active_7d']) ?? 0,
        sessions7d: asInt(j['sessions_7d']) ?? 0,
      );
}

class GymInactiveStudent {
  final String athleteId;
  final String name;
  final String trainerName;

  /// Last completed session (local wall time), null = never trained.
  final DateTime? lastSession;

  const GymInactiveStudent({
    required this.athleteId,
    required this.name,
    required this.trainerName,
    required this.lastSession,
  });

  factory GymInactiveStudent.fromJson(Map<String, dynamic> j) =>
      GymInactiveStudent(
        athleteId: asStr(j['athlete_id']) ?? '',
        name: asStr(j['name']) ?? 'Alumno',
        trainerName: asStr(j['trainer_name']) ?? '',
        // The RPC already converted to Argentina wall time (no offset).
        lastSession: DateTime.tryParse(asStr(j['last_session']) ?? ''),
      );
}

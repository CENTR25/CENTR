import 'billing_format.dart' show asDouble, asInt;

/// Pure helpers for the "Entrenamiento finalizado" summary screen.

/// Monday 00:00 (local) of the week containing [now].
DateTime weekStartLocal(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  return day.subtract(Duration(days: day.weekday - DateTime.monday));
}

/// Number of training days per week for a routine: explicit `week_days` when
/// set, otherwise `days_per_week` (legacy routines), defaulting to 3.
int trainingDaysPerWeek(Map<String, dynamic> routine) {
  final raw = routine['week_days'];
  if (raw is List) {
    final days = {
      for (final d in raw)
        if (asInt(d) != null && asInt(d)! >= 1 && asInt(d)! <= 7) asInt(d)!,
    };
    if (days.isNotEmpty) return days.length;
  }
  return (asInt(routine['days_per_week']) ?? 3).clamp(1, 7);
}

/// Distinct routine days completed this week, including [todayDay] (today's
/// session may not be visible in the DB yet because it is saved
/// fire-and-forget). Capped at [perWeek].
int daysCompletedThisWeek(
  Iterable<int> completedDayNumbers,
  int todayDay,
  int perWeek,
) {
  final done = {...completedDayNumbers, todayDay};
  return done.length.clamp(0, perWeek < 1 ? 1 : perWeek);
}

/// Highest weight in a `{set: kg}` map from set_logs (values may arrive as
/// strings or numbers). Null when empty.
double? topWeight(Object? sets) {
  if (sets is! Map) return null;
  double? top;
  for (final v in sets.values) {
    final w = asDouble(v);
    if (w != null && (top == null || w > top)) top = w;
  }
  return top;
}

/// Sum over exercises present in BOTH sessions of (today top - previous top).
/// [today] is `{exerciseId: top kg}`; [previousSetLogs] is the previous
/// session's `set_logs` (`{exerciseId: {set: kg}}`). Matching is by id only.
double liftedDelta(Map<String, double> today, Object? previousSetLogs) {
  if (previousSetLogs is! Map) return 0;
  var delta = 0.0;
  today.forEach((id, top) {
    final prev = topWeight(previousSetLogs[id]);
    if (prev != null) delta += top - prev;
  });
  return delta;
}

/// 40 -> "40", 2.5 -> "2,5" (Spanish decimal comma).
String fmtKgEs(num w) {
  final r = (w * 100).round() / 100;
  final s = r % 1 == 0 ? r.toInt().toString() : r.toString();
  return s.replaceAll('.', ',');
}

/// Most common value (first-seen wins ties); null when empty.
int? modeReps(Iterable<int> reps) {
  final counts = <int, int>{};
  for (final r in reps) {
    counts[r] = (counts[r] ?? 0) + 1;
  }
  int? best;
  var bestCount = 0;
  counts.forEach((r, c) {
    if (c > bestCount) {
      best = r;
      bestCount = c;
    }
  });
  return best;
}

/// Whole minutes, rounded.
int minutesOf(Duration d) => (d.inSeconds / 60).round();

import 'billing_format.dart';
import 'planning.dart' show currentBlock;

// Pure computation of the trainer's "Recap del mes" for a student's latest
// check-in. No Flutter / Supabase dependency so it is unit-testable. Inputs are
// the maps returned by TrainerService.getStudentDetails (athletes row with
// embedded workout_sessions, body_progress, athlete_routines(routines) and the
// separately-loaded check_ins list).
//
// Period = previous check-in .. latest check-in (by created_at). With a single
// check-in it runs from the student's first recorded activity to that check-in.
// With no check-in at all the recap still works: the period ends today and
// starts at the student's first activity (capped to the last 30 days).

const _monthsEs = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];
const _monthsEsShort = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];

String monthNameEs(int month) => _monthsEs[month - 1];

/// "17 ago"
String shortDateEs(DateTime d) => '${d.day} ${_monthsEsShort[d.month - 1]}';

/// 92.5 -> "92,5", 85 -> "85" (es-AR decimal comma, no trailing zero).
String formatKgNumber(double v) {
  final rounded = (v * 10).round() / 10;
  final s = rounded == rounded.truncateToDouble()
      ? rounded.toStringAsFixed(0)
      : rounded.toStringAsFixed(1);
  return s.replaceAll('.', ',');
}

/// Signed delta: 7.5 -> "+7,5 kg", -1.2 -> "-1,2 kg", 0 -> "0 kg".
String formatKgDelta(double v) {
  final body = formatKgNumber(v.abs());
  if (body == '0') return '0 kg';
  return '${v < 0 ? '-' : '+'}$body kg';
}

class LoadGain {
  final String exerciseId;
  final double from;
  final double to;
  const LoadGain(this.exerciseId, this.from, this.to);
  double get delta => to - from;
}

class CheckInRecap {
  /// Empty when the student has no check-in yet (recap of activity only).
  final String checkInId;
  final DateTime periodStart;
  final DateTime periodEnd;
  final DateTime latestCheckInAt;
  final bool isReviewed;
  final String? feedback;

  final int sessionsDone;
  final int sessionsPlanned; // 0 = unknown (no routine / days_per_week)
  final int? adherencePct; // null when planned is unknown

  final double? weightDelta; // null when fewer than 2 data points
  final double? weightNow; // latest recorded weight overall

  final int loadRecords;
  final int? daysSinceLastWorkout; // null = never trained
  final List<LoadGain> topGains; // up to 3, biggest first

  final String? beforePhotoUrl;
  final DateTime? beforeDate;
  final String? afterPhotoUrl;
  final DateTime? afterDate;

  const CheckInRecap({
    required this.checkInId,
    required this.periodStart,
    required this.periodEnd,
    required this.latestCheckInAt,
    required this.isReviewed,
    required this.feedback,
    required this.sessionsDone,
    required this.sessionsPlanned,
    required this.adherencePct,
    required this.weightDelta,
    required this.weightNow,
    required this.loadRecords,
    required this.daysSinceLastWorkout,
    required this.topGains,
    required this.beforePhotoUrl,
    required this.beforeDate,
    required this.afterPhotoUrl,
    required this.afterDate,
  });

  bool get hasCheckIn => checkInId.isNotEmpty;

  /// "septiembre" — month of the latest check-in (or of today without one).
  String get monthName => monthNameEs(latestCheckInAt.month);
}

String? _firstPhoto(Map<String, dynamic> ci) {
  final urls = ci['photo_urls'];
  if (urls is List) {
    for (final u in urls) {
      final s = asStr(u);
      if (s != null && s.isNotEmpty) return s;
    }
  }
  final single = asStr(ci['photo_url']);
  return (single != null && single.isNotEmpty) ? single : null;
}

/// set_logs {exerciseId: {setNo: weight}} -> {exerciseId: max weight}.
/// Legacy sessions keyed by positional index (non-UUID keys) are ignored: they
/// can't be tied to a stable exercise.
Map<String, double> _maxByExercise(Object? setLogs) {
  final out = <String, double>{};
  if (setLogs is! Map) return out;
  setLogs.forEach((k, v) {
    final key = k.toString();
    if (key.length != 36 || !key.contains('-')) return;
    if (v is! Map) return;
    double? best;
    for (final w in v.values) {
      final d = asDouble(w);
      if (d != null && d > 0 && (best == null || d > best)) best = d;
    }
    if (best != null) out[key] = best;
  });
  return out;
}

CheckInRecap computeCheckInRecap(
  Map<String, dynamic> student, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now();

  // Check-ins newest first by created_at (caller order is not trusted).
  final checkIns = [
    for (final c in (student['check_ins'] as List? ?? const []))
      if (c is Map && asDate(c['created_at']) != null)
        Map<String, dynamic>.from(c),
  ]..sort((a, b) =>
      asDate(b['created_at'])!.compareTo(asDate(a['created_at'])!));
  final latest = checkIns.isEmpty ? null : checkIns.first;
  final prev = checkIns.length > 1 ? checkIns[1] : null;
  final end = latest == null ? today : asDate(latest['created_at'])!;

  // Completed sessions with a usable timestamp, ascending.
  final sessions = [
    for (final s in (student['workout_sessions'] as List? ?? const []))
      if (s is Map &&
          asBool(s['is_completed']) &&
          asDate(s['started_at'] ?? s['created_at']) != null)
        Map<String, dynamic>.from(s),
  ]..sort((a, b) => asDate(a['started_at'] ?? a['created_at'])!
      .compareTo(asDate(b['started_at'] ?? b['created_at'])!));
  DateTime sAt(Map<String, dynamic> s) =>
      asDate(s['started_at'] ?? s['created_at'])!;

  // Body weights with a value, ascending by date.
  final weights = [
    for (final w in (student['body_progress'] as List? ?? const []))
      if (w is Map && asDouble(w['body_weight']) != null && asDate(w['date']) != null)
        (date: asDate(w['date'])!, kg: asDouble(w['body_weight'])!),
  ]..sort((a, b) => a.date.compareTo(b.date));

  // ---- period start ----
  DateTime start;
  if (prev != null) {
    start = asDate(prev['created_at'])!;
  } else {
    final candidates = <DateTime>[
      if (sessions.isNotEmpty) sAt(sessions.first),
      if (weights.isNotEmpty) weights.first.date,
      if (asDate(student['created_at']) != null) asDate(student['created_at'])!,
    ]..sort();
    start = candidates.isNotEmpty && candidates.first.isBefore(end)
        ? candidates.first
        : end.subtract(const Duration(days: 30));
    // No check-in: a monthly recap, not an all-time one.
    final monthAgo = end.subtract(const Duration(days: 30));
    if (latest == null && start.isBefore(monthAgo)) start = monthAgo;
  }

  bool inPeriod(DateTime t) => t.isAfter(start) && !t.isAfter(end);

  // ---- adherence ----
  final inPeriodSessions = sessions.where((s) => inPeriod(sAt(s))).toList();
  final routines = (student['athlete_routines'] as List? ?? const [])
      .whereType<Map>();
  final block = currentBlock(routines);
  final routine = block?['routines'];
  final perWeek = routine is Map ? asInt(routine['days_per_week']) ?? 0 : 0;
  final weeks = end.difference(start).inHours / (24 * 7);
  final planned = perWeek > 0 ? (perWeek * weeks).round() : 0;
  final done = inPeriodSessions.length;
  final adherence = planned > 0 ? ((done / planned) * 100).round() : null;

  // ---- weight ----
  double? delta;
  final inW = weights.where((w) => !w.date.isBefore(_day(start)) && !w.date.isAfter(end)).toList();
  final beforeW = weights.where((w) => w.date.isBefore(_day(start))).toList();
  if (inW.isNotEmpty) {
    final last = inW.last.kg;
    final baseline = beforeW.isNotEmpty
        ? beforeW.last.kg
        : (inW.length > 1 ? inW.first.kg : null);
    if (baseline != null) delta = last - baseline;
  }
  final weightNow = weights.isNotEmpty ? weights.last.kg : null;

  // ---- loads ----
  final maxBefore = <String, double>{};
  final firstInPeriod = <String, double>{};
  final maxInPeriod = <String, double>{};
  for (final s in sessions) {
    final t = sAt(s);
    if (t.isAfter(end)) break;
    final perEx = _maxByExercise(s['set_logs']);
    if (!t.isAfter(start)) {
      perEx.forEach((id, w) {
        if (w > (maxBefore[id] ?? 0)) maxBefore[id] = w;
      });
    } else {
      perEx.forEach((id, w) {
        firstInPeriod.putIfAbsent(id, () => w);
        if (w > (maxInPeriod[id] ?? 0)) maxInPeriod[id] = w;
      });
    }
  }
  var records = 0;
  final gains = <LoadGain>[];
  maxInPeriod.forEach((id, top) {
    final prior = maxBefore[id];
    if (prior != null && top > prior) records++;
    final base = prior ?? firstInPeriod[id]!;
    if (top > base) gains.add(LoadGain(id, base, top));
  });
  gains.sort((a, b) => b.delta.compareTo(a.delta));

  // ---- days since last workout ----
  int? since;
  if (sessions.isNotEmpty) {
    since = _day(today).difference(_day(sAt(sessions.last))).inDays;
    if (since < 0) since = 0;
  }

  return CheckInRecap(
    checkInId: latest == null ? '' : asStr(latest['id']) ?? '',
    periodStart: start,
    periodEnd: end,
    latestCheckInAt: end,
    isReviewed: latest != null && latest['reviewed_at'] != null,
    feedback: latest == null ? null : asStr(latest['trainer_feedback']),
    sessionsDone: done,
    sessionsPlanned: planned,
    adherencePct: adherence,
    weightDelta: delta,
    weightNow: weightNow,
    loadRecords: records,
    daysSinceLastWorkout: since,
    topGains: gains.take(3).toList(),
    beforePhotoUrl: prev == null ? null : _firstPhoto(prev),
    beforeDate: prev == null ? null : asDate(prev['created_at']),
    afterPhotoUrl: latest == null ? null : _firstPhoto(latest),
    afterDate: latest == null ? null : end,
  );
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

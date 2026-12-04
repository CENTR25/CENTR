/// Routine planning blocks ("planificaciones"): one athlete_routines row with a
/// start_date and (optionally) an end_date, tracked week by week.
///
/// Weeks are counted from the block's start date (week 1 = start .. start+6),
/// not calendar weeks. A week's EXPECTED sessions are the routine's training
/// weekdays that fall inside the block; DONE is the completed workout
/// sessions whose local start date falls in that week.
library;

/// Preset durations offered in the UI (weeks). null = open-ended.
const planningPresets = <(String, int?)>[
  ('Sin fin', null),
  ('Semanal', 1),
  ('Mensual', 4),
  ('Bimestral', 8),
  ('Trimestral', 12),
];

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Last day of a block of [weeks] weeks starting on [start] (inclusive).
DateTime planningEnd(DateTime start, int weeks) =>
    dateOnly(start).add(Duration(days: weeks * 7 - 1));

/// Whole weeks covered by [start]..[end] (inclusive), rounded up.
int planningWeeks(DateTime start, DateTime end) {
  final days = dateOnly(end).difference(dateOnly(start)).inDays + 1;
  return days <= 0 ? 0 : (days + 6) ~/ 7;
}

/// "8 semanas", "1 semana".
String weeksLabel(int w) => '$w ${w == 1 ? 'semana' : 'semanas'}';

class PlanningWeek {
  final int number; // 1-based
  final DateTime start;
  final DateTime end; // inclusive, clipped to the block end
  final int expected;
  final int done;

  const PlanningWeek({
    required this.number,
    required this.start,
    required this.end,
    required this.expected,
    required this.done,
  });

  double get ratio =>
      expected <= 0 ? (done > 0 ? 1 : 0) : (done / expected).clamp(0, 1);
}

enum PlanningStatus { upcoming, inProgress, pendingReview, reviewed, openEnded }

class PlanningSummary {
  final List<PlanningWeek> weeks;
  final PlanningStatus status;

  /// 1-based week containing [today], or null outside the block.
  final int? currentWeek;
  final int expected;
  final int done;

  const PlanningSummary({
    required this.weeks,
    required this.status,
    required this.currentWeek,
    required this.expected,
    required this.done,
  });

  double get ratio =>
      expected <= 0 ? 0 : (done / expected).clamp(0, 1).toDouble();
  int get percent => (ratio * 100).round();
}

/// Builds the week-by-week view of one block.
///
/// [trainingWeekdays]: routine week_days (1=Mon..7=Sun). [sessionDates]:
/// LOCAL start dates of the student's completed sessions of this routine.
/// Weeks after [today] count as expected only for the full-block total once
/// the block has ended; while in progress, totals cover weeks up to today so
/// the percentage isn't dragged down by the future.
PlanningSummary summarizePlanning({
  required DateTime start,
  required DateTime? end,
  required List<int> trainingWeekdays,
  required List<DateTime> sessionDates,
  required DateTime today,
  bool reviewed = false,
}) {
  final s = dateOnly(start);
  final t = dateOnly(today);
  final days = trainingWeekdays.toSet();

  if (end == null) {
    return PlanningSummary(
      weeks: const [],
      status: PlanningStatus.openEnded,
      currentWeek: t.isBefore(s) ? null : t.difference(s).inDays ~/ 7 + 1,
      expected: 0,
      done: 0,
    );
  }

  final e = dateOnly(end);
  final count = planningWeeks(s, e);
  final weeks = <PlanningWeek>[];
  var expected = 0;
  var done = 0;
  for (var i = 0; i < count; i++) {
    final ws = s.add(Duration(days: i * 7));
    var we = ws.add(const Duration(days: 6));
    if (we.isAfter(e)) we = e;
    var exp = 0;
    for (var d = ws; !d.isAfter(we); d = d.add(const Duration(days: 1))) {
      if (days.contains(d.weekday)) exp++;
    }
    final dn = sessionDates.where((x) {
      final dx = dateOnly(x);
      return !dx.isBefore(ws) && !dx.isAfter(we);
    }).length;
    weeks.add(PlanningWeek(
        number: i + 1, start: ws, end: we, expected: exp, done: dn));
    // Running totals: only weeks that have started.
    if (!ws.isAfter(t)) {
      expected += exp;
      done += dn;
    }
  }

  final PlanningStatus status;
  if (t.isBefore(s)) {
    status = PlanningStatus.upcoming;
  } else if (!t.isAfter(e)) {
    status = PlanningStatus.inProgress;
  } else {
    status = reviewed ? PlanningStatus.reviewed : PlanningStatus.pendingReview;
  }
  final current = (t.isBefore(s) || t.isAfter(e))
      ? null
      : t.difference(s).inDays ~/ 7 + 1;

  return PlanningSummary(
    weeks: weeks,
    status: status,
    currentWeek: current,
    expected: expected,
    done: done,
  );
}

String planningStatusLabel(PlanningStatus s) => switch (s) {
      PlanningStatus.upcoming => 'Por comenzar',
      PlanningStatus.inProgress => 'En curso',
      PlanningStatus.pendingReview => 'Finalizada · pendiente de revisión',
      PlanningStatus.reviewed => 'Revisada',
      PlanningStatus.openEnded => 'Sin fecha de fin',
    };

/// [summarizePlanning] for one athlete_routines row (with `routines` joined:
/// week_days / days_per_week) against the athlete's completed sessions
/// (rows with athlete_id, routine_id, started_at).
PlanningSummary summarizeBlock(
  Map<String, dynamic> block,
  List<Map<String, dynamic>> sessions, {
  DateTime? today,
}) {
  final start = DateTime.parse(block['start_date'] as String);
  final endRaw = block['end_date'] as String?;
  final routine = block['routines'];
  var weekdays = <int>[];
  if (routine is Map && routine['week_days'] is List) {
    weekdays = [for (final d in routine['week_days'] as List) (d as num).toInt()];
  }
  if (weekdays.isEmpty && routine is Map) {
    // Legacy routines without week_days: first N weekdays.
    final n = (routine['days_per_week'] as num?)?.toInt() ?? 3;
    weekdays = [for (var i = 1; i <= n.clamp(1, 7); i++) i];
  }
  final dates = [
    for (final s in sessions)
      if (s['athlete_id'] == block['athlete_id'] &&
          s['routine_id'] == block['routine_id'])
        DateTime.parse(s['started_at'] as String).toLocal(),
  ];
  return summarizePlanning(
    start: start,
    end: endRaw == null ? null : DateTime.parse(endRaw),
    trainingWeekdays: weekdays,
    sessionDates: dates,
    today: today ?? DateTime.now(),
    reviewed: block['reviewed_at'] != null,
  );
}

/// "3 nov" style short date.
const _monthsShort = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];
String shortDate(DateTime d) => '${d.day} ${_monthsShort[d.month - 1]}';

// ── Current vs. scheduled blocks ────────────────────────────────────────────
// is_active means "current OR scheduled": a trainer chains phases by assigning
// the next routine with a future start date. The CURRENT block is the newest
// active one that has started; active blocks starting later are scheduled.
// (A daily job, add_scheduled_planning_blocks.sql, deactivates the old block
// once the next one starts.)

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// True for an active block whose start date is after [today].
bool isScheduledBlock(Map block, {DateTime? today}) =>
    block['is_active'] == true &&
    (block['start_date'] as String? ?? '')
            .compareTo(_ymd(today ?? DateTime.now())) >
        0;

/// The block in effect on [today]: newest active block that has started.
T? currentBlock<T extends Map>(Iterable<T> blocks, {DateTime? today}) {
  final day = _ymd(today ?? DateTime.now());
  T? best;
  for (final b in blocks) {
    if (b['is_active'] != true) continue;
    final s = b['start_date'] as String? ?? '';
    if (s.compareTo(day) > 0) continue;
    if (best == null || s.compareTo(best['start_date'] as String? ?? '') > 0) {
      best = b;
    }
  }
  return best;
}

/// Active blocks starting after [today], soonest first.
List<T> scheduledBlocks<T extends Map>(Iterable<T> blocks, {DateTime? today}) =>
    blocks.where((b) => isScheduledBlock(b, today: today)).toList()
      ..sort((a, b) =>
          (a['start_date'] as String).compareTo(b['start_date'] as String));

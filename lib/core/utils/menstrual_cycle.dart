// Menstrual cycle prediction + home-card rules. Pure (no Flutter / Supabase)
// so the home cards, the Entrenar tip and the cycle screen share ONE
// definition and it is trivially unit-testable. Pass local calendar dates.

/// Fallback cycle length when there is no history and no typical length set.
const int kDefaultCycleLength = 28;

/// Logged cycle lengths outside this range (a forgotten month, a typo) are
/// ignored when averaging.
const int kMinPlausibleCycle = 21;
const int kMaxPlausibleCycle = 45;

/// How many of the most recent plausible cycle lengths are averaged.
const int kCyclesAveraged = 6;

/// Allowed manual "typical length" (mirrors the DB CHECK).
const int kMinTypicalCycle = 15;
const int kMaxTypicalCycle = 60;

/// Pre-period warning: from this many days before the predicted start until
/// the predicted start (inclusive).
const int kPrePeriodWarningDays = 5;

/// Post-period banner: from [kPostPeriodStartDay] days after a LOGGED start,
/// for [kPostPeriodShowDays] days.
const int kPostPeriodStartDay = 7;
const int kPostPeriodShowDays = 3;

/// The "¿Ya te vino?" check-in is satisfied by any logged start within this
/// many days of the predicted start.
const int kCheckInToleranceDays = 7;

/// "Todavía no" on the check-in card re-asks after this many days.
const int kCheckInSnoozeDays = 2;

typedef CyclePrediction = ({
  DateTime nextStart,
  int cycleLength,
  int daysUntil,
});

typedef CycleHomeState = ({
  CyclePrediction? prediction,

  /// 0..5 days before the predicted start.
  bool preWarning,

  /// Predicted start reached and nothing logged within ±7 days of it.
  bool needsCheckIn,

  /// Latest logged start whose post-period banner is due today, else null.
  DateTime? postPeriodStart,
});

// Date arithmetic in UTC (no DST gaps); results go back out as local dates.
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
DateTime _local(DateTime d) => DateTime(d.year, d.month, d.day);

/// "YYYY-MM-DD" for a Postgres `date` column, from the LOCAL calendar day
/// (never via toUtc, which can shift the day).
String toDateColumn(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Rounded average of the most recent (up to [kCyclesAveraged]) plausible
/// cycle lengths, i.e. gaps between consecutive logged starts within
/// [kMinPlausibleCycle]..[kMaxPlausibleCycle]. Null when there is none.
int? averageCycleLength(List<DateTime> starts) {
  final days = starts.map(_day).toSet().toList()..sort();
  final gaps = <int>[
    for (var i = 1; i < days.length; i++) days[i].difference(days[i - 1]).inDays,
  ].where((g) => g >= kMinPlausibleCycle && g <= kMaxPlausibleCycle).toList();
  if (gaps.isEmpty) return null;
  final recent = gaps.length > kCyclesAveraged
      ? gaps.sublist(gaps.length - kCyclesAveraged)
      : gaps;
  return (recent.reduce((a, b) => a + b) / recent.length).round();
}

/// [averageCycleLength] when available; otherwise [typicalLength] when it is
/// in range; otherwise [kDefaultCycleLength].
int predictedCycleLength(List<DateTime> starts, {int? typicalLength}) {
  final average = averageCycleLength(starts);
  if (average != null) return average;
  if (typicalLength != null &&
      typicalLength >= kMinTypicalCycle &&
      typicalLength <= kMaxTypicalCycle) {
    return typicalLength;
  }
  return kDefaultCycleLength;
}

/// Next period = latest logged start + predicted cycle length. Null when
/// nothing has been logged.
CyclePrediction? predictNextPeriod({
  required List<DateTime> starts,
  int? typicalLength,
  required DateTime today,
}) {
  if (starts.isEmpty) return null;
  final length = predictedCycleLength(starts, typicalLength: typicalLength);
  final last = starts.map(_day).reduce((a, b) => a.isAfter(b) ? a : b);
  final next = last.add(Duration(days: length));
  return (
    nextStart: _local(next),
    cycleLength: length,
    daysUntil: next.difference(_day(today)).inDays,
  );
}

/// Which home cards apply today (before session-local dismissals/snoozes).
CycleHomeState cycleHomeState({
  required List<DateTime> starts,
  int? typicalLength,
  required DateTime today,
}) {
  final t = _day(today);
  final prediction = predictNextPeriod(
      starts: starts, typicalLength: typicalLength, today: today);

  var needsCheckIn = false;
  if (prediction != null && prediction.daysUntil <= 0) {
    final predicted = _day(prediction.nextStart);
    needsCheckIn = !starts.any((s) =>
        _day(s).difference(predicted).inDays.abs() <= kCheckInToleranceDays);
  }

  DateTime? postStart;
  if (starts.isNotEmpty) {
    final last = starts.map(_day).reduce((a, b) => a.isAfter(b) ? a : b);
    final since = t.difference(last).inDays;
    if (since >= kPostPeriodStartDay &&
        since < kPostPeriodStartDay + kPostPeriodShowDays) {
      postStart = _local(last);
    }
  }

  return (
    prediction: prediction,
    preWarning: prediction != null &&
        prediction.daysUntil >= 0 &&
        prediction.daysUntil <= kPrePeriodWarningDays,
    needsCheckIn: needsCheckIn,
    postPeriodStart: postStart,
  );
}

/// One-time opt-in prompt: only for a student whose intake says "Femenino"
/// (case/space-insensitive), who has not answered it yet and is not already
/// tracking. Any other / missing value -> no prompt (profile toggle only).
bool shouldOfferCyclePrompt({
  required Object? intakeSexo,
  required bool intakeCompleted,
  required bool alreadyAnswered,
  required bool enabled,
}) {
  if (!intakeCompleted || alreadyAnswered || enabled) return false;
  return intakeSexo?.toString().trim().toLowerCase() == 'femenino';
}

/// True only when the intake explicitly says "Masculino" (case/space
/// insensitive). Missing / other values are not male, so the cycle entry
/// point stays visible for them.
bool isExplicitlyMale(Object? intakeSexo) =>
    intakeSexo?.toString().trim().toLowerCase() == 'masculino';

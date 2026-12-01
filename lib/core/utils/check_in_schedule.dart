// Per-student check-in schedule rule. Pure (no Flutter / Supabase) so the
// student dashboard and the trainer pending list share ONE definition and it
// is trivially unit-testable.

import 'billing_format.dart';

/// Default interval for athletes without an explicit schedule (DB default).
const int kDefaultCheckInIntervalDays = 30;

/// Allowed range for a custom interval (mirrors the DB CHECK constraint).
const int kMinCheckInIntervalDays = 1;
const int kMaxCheckInIntervalDays = 90;

typedef CheckInScheduleState = ({
  /// The date to show: the outstanding due date when pending, otherwise the
  /// next upcoming one.
  DateTime dueDate,
  bool isPending,
  int daysOverdue,
});

// Date arithmetic in UTC (no DST gaps); results go back out as local dates.
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
DateTime _local(DateTime d) => DateTime(d.year, d.month, d.day);

/// Due dates are `anchor + k * intervalDays` (k >= 0).
///
/// Let D be the latest due date on/before [today]. D counts as done when a
/// check-in was submitted on/after its window start: half an interval before
/// D (so checking in a little early counts), but never before the anchor (so
/// re-anchoring the cycle ignores older check-ins). If D is done, the next
/// due date is D + interval; otherwise D is pending/overdue. Before the anchor
/// the anchor itself is the next due date.
///
/// All inputs are compared as calendar dates; pass local dates.
CheckInScheduleState computeCheckInSchedule({
  required DateTime anchor,
  required int intervalDays,
  required DateTime? lastCheckIn,
  required DateTime today,
}) {
  final interval = intervalDays < kMinCheckInIntervalDays
      ? kDefaultCheckInIntervalDays
      : intervalDays;
  final a = _day(anchor);
  final t = _day(today);

  if (t.isBefore(a)) {
    return (dueDate: _local(a), isPending: false, daysOverdue: 0);
  }

  final k = t.difference(a).inDays ~/ interval;
  final current = a.add(Duration(days: k * interval));
  final halfBefore = current.subtract(Duration(days: interval ~/ 2));
  final windowStart = halfBefore.isBefore(a) ? a : halfBefore;

  final last = lastCheckIn == null ? null : _day(lastCheckIn);
  final done = last != null && !last.isBefore(windowStart);

  if (done) {
    return (
      dueDate: _local(current.add(Duration(days: interval))),
      isPending: false,
      daysOverdue: 0,
    );
  }
  return (
    dueDate: _local(current),
    isPending: true,
    daysOverdue: t.difference(current).inDays,
  );
}

/// Reads the schedule columns from an `athletes` row (web-safe coercion).
/// Anchor falls back to the registration date (`created_at`), then [today].
CheckInScheduleState checkInScheduleForAthlete(
  Map<String, dynamic> athlete, {
  required DateTime? lastCheckIn,
  required DateTime today,
}) {
  final anchor = asDate(athlete['checkin_anchor_date']) ??
      asDate(athlete['created_at']) ??
      today;
  return computeCheckInSchedule(
    anchor: anchor,
    intervalDays: asInt(athlete['checkin_interval_days']) ??
        kDefaultCheckInIntervalDays,
    lastCheckIn: lastCheckIn,
    today: today,
  );
}

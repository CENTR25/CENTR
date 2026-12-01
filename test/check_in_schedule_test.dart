import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/check_in_schedule.dart';

DateTime d(int m, int day, [int y = 2026]) => DateTime(y, m, day);

CheckInScheduleState run({
  required DateTime anchor,
  int interval = 30,
  DateTime? last,
  required DateTime today,
}) =>
    computeCheckInSchedule(
      anchor: anchor,
      intervalDays: interval,
      lastCheckIn: last,
      today: today,
    );

void main() {
  group('computeCheckInSchedule', () {
    test('anchor in the future -> anchor is next due, not pending', () {
      final s = run(anchor: d(12, 10), last: d(11, 1), today: d(12, 1));
      expect(s.dueDate, d(12, 10));
      expect(s.isPending, isFalse);
      expect(s.daysOverdue, 0);
    });

    test('due today with no check-in -> pending, 0 days overdue', () {
      final s = run(anchor: d(11, 1), last: null, today: d(12, 1));
      expect(s.dueDate, d(12, 1));
      expect(s.isPending, isTrue);
      expect(s.daysOverdue, 0);
    });

    test('overdue counts days since the missed due date', () {
      final s = run(anchor: d(11, 1), last: d(11, 2), today: d(12, 5));
      expect(s.dueDate, d(12, 1));
      expect(s.isPending, isTrue);
      expect(s.daysOverdue, 4);
    });

    test('check-in after the due date covers it -> next due', () {
      final s = run(anchor: d(11, 1), last: d(12, 3), today: d(12, 5));
      expect(s.dueDate, d(12, 31));
      expect(s.isPending, isFalse);
    });

    test('check-in a little early (within half interval) covers the due', () {
      final s = run(anchor: d(11, 1), last: d(11, 28), today: d(12, 2));
      expect(s.dueDate, d(12, 31));
      expect(s.isPending, isFalse);
    });

    test('check-in before the anchor does not count after re-anchoring', () {
      final s = run(anchor: d(12, 1), last: d(11, 30), today: d(12, 1));
      expect(s.dueDate, d(12, 1));
      expect(s.isPending, isTrue);
    });

    test('interval 7: late check-in for previous due does not cover next', () {
      // Dues: 11/1, 11/8, 11/15. Check-in 11/9 covered 11/8, not 11/15.
      final s =
          run(anchor: d(11, 1), interval: 7, last: d(11, 9), today: d(11, 16));
      expect(s.dueDate, d(11, 15));
      expect(s.isPending, isTrue);
      expect(s.daysOverdue, 1);
    });

    test('interval 7: covered -> next due is +7', () {
      final s =
          run(anchor: d(11, 1), interval: 7, last: d(11, 14), today: d(11, 16));
      expect(s.dueDate, d(11, 22));
      expect(s.isPending, isFalse);
    });

    test('interval 15 across a month boundary', () {
      // Dues: 11/20, 12/5, 12/20.
      final s = run(
          anchor: d(11, 20), interval: 15, last: d(12, 4), today: d(12, 10));
      expect(s.dueDate, d(12, 20));
      expect(s.isPending, isFalse);
    });

    test('interval 30 across a year boundary', () {
      final s = run(anchor: d(12, 15), last: d(1, 14, 2027), today: d(1, 20, 2027));
      expect(s.dueDate, d(2, 13, 2027));
      expect(s.isPending, isFalse);
    });

    test('time of day is ignored', () {
      final s = run(
        anchor: DateTime(2026, 11, 1, 23, 59),
        last: DateTime(2026, 12, 1, 0, 1),
        today: DateTime(2026, 12, 1, 23, 0),
      );
      expect(s.dueDate, d(12, 31));
      expect(s.isPending, isFalse);
    });

    test('invalid interval falls back to the 30-day default', () {
      final s = run(anchor: d(11, 1), interval: 0, today: d(11, 15));
      expect(s.dueDate, d(11, 1));
      expect(s.isPending, isTrue);
    });
  });

  group('checkInScheduleForAthlete', () {
    test('null anchor falls back to registration date (created_at)', () {
      final s = checkInScheduleForAthlete(
        {
          'created_at': '2026-11-01T12:00:00+00:00',
          'checkin_interval_days': 15,
          'checkin_anchor_date': null,
        },
        lastCheckIn: d(11, 14),
        today: d(11, 20),
      );
      expect(s.dueDate, d(12, 1));
      expect(s.isPending, isFalse);
    });

    test('explicit anchor wins over created_at; interval as string', () {
      final s = checkInScheduleForAthlete(
        {
          'created_at': '2026-01-01T12:00:00+00:00',
          'checkin_interval_days': '7',
          'checkin_anchor_date': '2026-12-03',
        },
        lastCheckIn: d(11, 30),
        today: d(12, 1),
      );
      expect(s.dueDate, d(12, 3));
      expect(s.isPending, isFalse);
    });
  });
}

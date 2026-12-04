import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/planning.dart';

void main() {
  // Monday 2026-11-02.
  final start = DateTime(2026, 11, 2);
  const monWedFri = [1, 3, 5];

  test('planningEnd / planningWeeks', () {
    expect(planningEnd(start, 4), DateTime(2026, 11, 29));
    expect(planningWeeks(start, DateTime(2026, 11, 29)), 4);
    expect(planningWeeks(start, DateTime(2026, 11, 30)), 5); // partial week
    expect(planningWeeks(start, DateTime(2026, 11, 1)), 0);
  });

  test('weeks are dated from the start, with expected + done', () {
    final s = summarizePlanning(
      start: start,
      end: planningEnd(start, 2),
      trainingWeekdays: monWedFri,
      sessionDates: [
        DateTime(2026, 11, 2, 18), DateTime(2026, 11, 4, 9), // week 1: 2
        DateTime(2026, 11, 10, 7), // week 2: 1
        DateTime(2026, 11, 20), // after the block: ignored
      ],
      today: DateTime(2026, 12, 1),
    );
    expect(s.weeks.length, 2);
    expect(s.weeks[0].start, DateTime(2026, 11, 2));
    expect(s.weeks[0].end, DateTime(2026, 11, 8));
    expect(s.weeks[0].expected, 3);
    expect(s.weeks[0].done, 2);
    expect(s.weeks[1].done, 1);
    expect(s.expected, 6);
    expect(s.done, 3);
    expect(s.percent, 50);
    expect(s.status, PlanningStatus.pendingReview);
    expect(s.currentWeek, isNull);
  });

  test('in progress: totals only cover weeks that have started', () {
    final s = summarizePlanning(
      start: start,
      end: planningEnd(start, 8),
      trainingWeekdays: monWedFri,
      sessionDates: [DateTime(2026, 11, 2), DateTime(2026, 11, 4)],
      today: DateTime(2026, 11, 5), // Thursday of week 1
    );
    expect(s.status, PlanningStatus.inProgress);
    expect(s.currentWeek, 1);
    expect(s.weeks.length, 8);
    expect(s.expected, 3);
    expect(s.done, 2);
  });

  test('partial last week only expects the days inside the block', () {
    final s = summarizePlanning(
      start: start,
      end: DateTime(2026, 11, 11), // Wed of week 2
      trainingWeekdays: monWedFri,
      sessionDates: const [],
      today: DateTime(2026, 11, 3),
    );
    expect(s.weeks[1].expected, 2); // Mon 9 + Wed 11
  });

  test('statuses', () {
    PlanningStatus st(DateTime today, {bool reviewed = false}) =>
        summarizePlanning(
          start: start,
          end: planningEnd(start, 1),
          trainingWeekdays: monWedFri,
          sessionDates: const [],
          today: today,
          reviewed: reviewed,
        ).status;
    expect(st(DateTime(2026, 11, 1)), PlanningStatus.upcoming);
    expect(st(DateTime(2026, 11, 8)), PlanningStatus.inProgress);
    expect(st(DateTime(2026, 11, 9)), PlanningStatus.pendingReview);
    expect(st(DateTime(2026, 11, 9), reviewed: true), PlanningStatus.reviewed);
    expect(
      summarizePlanning(
        start: start,
        end: null,
        trainingWeekdays: monWedFri,
        sessionDates: const [],
        today: DateTime(2026, 11, 20),
      ).status,
      PlanningStatus.openEnded,
    );
  });

  test('summarizeBlock matches sessions by athlete + routine', () {
    final block = {
      'athlete_id': 'a1',
      'routine_id': 'r1',
      'start_date': '2026-11-02',
      'end_date': '2026-11-15',
      'reviewed_at': null,
      'routines': {'week_days': [1, 3, 5]},
    };
    final s = summarizeBlock(block, [
      {'athlete_id': 'a1', 'routine_id': 'r1', 'started_at': '2026-11-02T20:00:00+00:00'},
      {'athlete_id': 'a1', 'routine_id': 'OTHER', 'started_at': '2026-11-03T20:00:00+00:00'},
      {'athlete_id': 'a2', 'routine_id': 'r1', 'started_at': '2026-11-04T20:00:00+00:00'},
    ], today: DateTime(2026, 11, 20));
    expect(s.done, 1);
    expect(s.expected, 6);
    expect(s.status, PlanningStatus.pendingReview);
  });

  group('current vs scheduled blocks', () {
    final today = DateTime(2026, 12, 4);
    final phase1 = {'id': 'a', 'is_active': true, 'start_date': '2026-11-02'};
    final phase2 = {'id': 'b', 'is_active': true, 'start_date': '2026-12-07'};
    final phase3 = {'id': 'c', 'is_active': true, 'start_date': '2027-01-04'};
    final old = {'id': 'z', 'is_active': false, 'start_date': '2026-10-01'};
    final blocks = [phase3, old, phase2, phase1];

    test('current = newest active block that has started', () {
      expect(currentBlock(blocks, today: today)?['id'], 'a');
      expect(currentBlock(blocks, today: DateTime(2026, 12, 7))?['id'], 'b');
    });

    test('a block starting today is current, not scheduled', () {
      expect(isScheduledBlock(phase2, today: DateTime(2026, 12, 7)), isFalse);
      expect(isScheduledBlock(phase2, today: today), isTrue);
    });

    test('scheduled blocks are sorted soonest first', () {
      expect(scheduledBlocks(blocks, today: today).map((b) => b['id']),
          ['b', 'c']);
    });

    test('only scheduled blocks -> no current block', () {
      expect(currentBlock([phase2], today: today), isNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/workout_summary.dart';

void main() {
  test('weekStartLocal returns Monday 00:00', () {
    // Sunday 2026-12-06 -> Monday 2026-11-30
    expect(weekStartLocal(DateTime(2026, 12, 6, 15)), DateTime(2026, 11, 30));
    expect(weekStartLocal(DateTime(2026, 11, 30)), DateTime(2026, 11, 30));
  });

  test('trainingDaysPerWeek prefers week_days, falls back to days_per_week',
      () {
    expect(trainingDaysPerWeek({'week_days': [1, 3, 5]}), 3);
    expect(trainingDaysPerWeek({'week_days': [], 'days_per_week': 4}), 4);
    expect(trainingDaysPerWeek({}), 3);
  });

  test('daysCompletedThisWeek counts distinct days incl. today, capped', () {
    expect(daysCompletedThisWeek([1], 2, 3), 2);
    expect(daysCompletedThisWeek([1, 2], 2, 3), 2);
    expect(daysCompletedThisWeek([1, 2, 3, 4], 5, 3), 3);
  });

  test('liftedDelta only counts exercises present in both', () {
    final prev = {
      'a': {'1': 40, '2': 45.0},
      'b': {'1': '30'},
    };
    expect(liftedDelta({'a': 50, 'b': 30, 'c': 100}, prev), 5);
    expect(liftedDelta({'a': 50}, null), 0);
  });

  test('fmtKgEs and modeReps', () {
    expect(fmtKgEs(40.0), '40');
    expect(fmtKgEs(2.5), '2,5');
    expect(modeReps([10, 8, 10]), 10);
    expect(modeReps([]), null);
  });
}

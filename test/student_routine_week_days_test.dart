import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/routine_days.dart';
import 'package:north_star/features/student/student_routine_screen.dart';
import 'package:north_star/services/student_service.dart';

Map<String, dynamic> _ex(String id, int day, String name) => {
      'id': id,
      'day_number': day,
      'order_index': 0,
      'sets': 3,
      'reps_target': '10',
      'rest_seconds': 60,
      'exercises': {'id': 'x$id', 'name': name, 'muscle_group': 'Pecho'},
    };

void main() {
  test('resolveWeekDays: explicit days win, legacy falls back to N days', () {
    expect(resolveWeekDays({'week_days': [7, 1, 2, 2]}), [1, 2, 7]);
    expect(resolveWeekDays({'week_days': [], 'days_per_week': 3}), [1, 2, 3]);
    expect(resolveWeekDays({}), [1, 2, 3]);
  });

  // A copied routine where the coach deselected Wednesday: its old exercises
  // stay in the DB but the student must see a rest day (coach report
  // 2026-12-21, routine 66cc0fd4).
  testWidgets('deselected weekday shows as rest day for the student',
      (tester) async {
    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final routine = {
      'id': 'r1',
      'title': 'Rutina',
      'week_days': [1, 2, 4, 5, 7],
      'days_per_week': 5,
      'routine_exercises': [
        _ex('a', 1, 'Remo en polea'),
        _ex('b', 3, 'Peck Deck'), // leftover Wednesday from the copy
      ],
      'routine_day_titles': [
        {'day_number': 1, 'title': 'ESPALDA'},
        {'day_number': 3, 'title': 'PECHO/BRAZOS'},
      ],
    };
    await tester.pumpWidget(ProviderScope(
      overrides: [
        activeRoutineProvider.overrideWith((ref) async => routine),
        myCardioProvider.overrideWith((ref) async => <String, dynamic>{}),
      ],
      child: const MaterialApp(home: StudentRoutineScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('PECHO/BRAZOS'), findsNothing); // no title on the pill
    await tester.tap(find.text('Mié'));
    await tester.pumpAndSettle();
    expect(find.text('Peck Deck'), findsNothing);
    expect(find.text('Día de descanso'), findsOneWidget);

    await tester.tap(find.text('Lun'));
    await tester.pumpAndSettle();
    expect(find.text('Remo en polea'), findsOneWidget);
  });
}

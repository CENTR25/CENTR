import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/student/student_meal_plan_screen.dart';
import 'package:north_star/services/student_service.dart';

Map<String, dynamic> _item(String id, int day, String slot, int order, int kcal) => {
      'id': id,
      'day_number': day,
      'time_of_day': slot,
      'order_index': order,
      'meal_title': 'Comida $id',
      'calories': kcal,
    };

void main() {
  // Carb cycling: day totals differ, and the legacy plan-wide 2200 must not be
  // the student's target any more (Alan / coach feedback 2026-12-21).
  final plan = {
    'id': 'plan-1',
    'title': 'Plan',
    'days': 2,
    'target_calories': 2200,
    'meal_plan_items': [
      _item('a', 1, 'breakfast', 0, 500), // Op 1
      _item('b', 1, 'breakfast', 1, 900), // Op 2 (alternative, not summed)
      _item('c', 1, 'lunch', 0, 800),
      _item('d', 2, 'breakfast', 0, 600),
      _item('e', 2, 'lunch', 0, 1000),
    ],
  };

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        activeMealPlanProvider.overrideWith((ref) async => plan),
        todayMealCompletionsProvider.overrideWith((ref) async => {}),
      ],
      child: const MaterialApp(home: StudentMealPlanScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('target is each day\'s Op 1 total, meals counted per slot',
      (tester) async {
    await pump(tester);
    expect(find.text('0 de 1300 kcal'), findsOneWidget);
    expect(find.text('0 de 2 comidas'), findsOneWidget);
    expect(find.textContaining('2200'), findsNothing);

    await tester.tap(find.text('Día 2'));
    await tester.pumpAndSettle();
    expect(find.text('0 de 1600 kcal'), findsOneWidget);
    expect(find.text('0 de 2 comidas'), findsOneWidget);
  });
}

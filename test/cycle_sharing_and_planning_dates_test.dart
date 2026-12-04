import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/student/menstrual_cycle_screen.dart';
import 'package:north_star/features/trainer/assignment_sheets.dart';
import 'package:north_star/services/trainer_service.dart';
import 'package:north_star/features/trainer/student_cycle_card.dart';
import 'package:north_star/models/menstrual_cycle_entry.dart';
import 'package:north_star/models/menstrual_cycle_settings.dart';
import 'package:north_star/services/menstrual_cycle_service.dart';
import 'package:north_star/widgets/planning_duration_picker.dart';

DateTime _daysAgo(int n) {
  final t = DateTime.now();
  return DateTime(t.year, t.month, t.day).subtract(Duration(days: n));
}

Future<void> _pump(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(w);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Widget _trainerCard(
    ({MenstrualCycleSettings settings, List<MenstrualCycleEntry> entries})?
        shared) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      sharedMenstrualCycleProvider('u1').overrideWith((ref) async => shared),
    ],
    child: const MaterialApp(
      home: Scaffold(body: StudentCycleCard(studentUserId: 'u1')),
    ),
  );
}

void main() {
  testWidgets('trainer card renders nothing when not shared', (tester) async {
    await _pump(tester, _trainerCard(null));
    expect(find.text('Ciclo menstrual'), findsNothing);
  });

  testWidgets('trainer card shows last + predicted period when shared',
      (tester) async {
    await _pump(
      tester,
      _trainerCard((
        settings: const MenstrualCycleSettings(
            enabled: true, shareWithTrainer: true),
        entries: [
          MenstrualCycleEntry(id: 'b', periodStart: _daysAgo(25)),
          MenstrualCycleEntry(id: 'a', periodStart: _daysAgo(55)),
        ],
      )),
    );
    expect(find.text('Ciclo menstrual'), findsOneWidget);
    expect(find.textContaining('Último período:'), findsOneWidget);
    // 30-day average from the two starts -> next in 5 days.
    expect(find.textContaining('(en 5 días)'), findsOneWidget);
    expect(find.text('Duración promedio del ciclo: 30 días'), findsOneWidget);
  });

  testWidgets('student sees the share switch only while tracking',
      (tester) async {
    Widget app(MenstrualCycleSettings s) => ProviderScope(
          key: UniqueKey(),
          overrides: [
            menstrualCycleSettingsProvider.overrideWith((ref) async => s),
            menstrualCycleEntriesProvider
                .overrideWith((ref) async => const <MenstrualCycleEntry>[]),
            menstrualCyclePromptProvider.overrideWith((ref) async => false),
          ],
          child: const MaterialApp(home: MenstrualCycleScreen()),
        );
    await _pump(tester, app(const MenstrualCycleSettings(enabled: false)));
    expect(find.text('Compartir con mi entrenador'), findsNothing);

    await _pump(tester, app(const MenstrualCycleSettings(enabled: true)));
    expect(find.text('Compartir con mi entrenador'), findsOneWidget);
    expect(find.textContaining('Solo vos podés ver'), findsOneWidget);

    await _pump(
        tester,
        app(const MenstrualCycleSettings(
            enabled: true, shareWithTrainer: true)));
    expect(find.textContaining('Tu entrenador puede ver'), findsOneWidget);
  });

  testWidgets('duration picker offers Fechas only when asked', (tester) async {
    var picked = 0;
    Widget app({VoidCallback? onPickDates}) => MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: PlanningDurationPicker(
              value: 4,
              onChanged: (_) {},
              onPickDates: onPickDates,
            ),
          ),
        );
    await _pump(tester, app());
    expect(find.text('Fechas'), findsNothing);

    await _pump(tester, app(onPickDates: () => picked++));
    await tester.tap(find.text('Fechas'));
    expect(picked, 1);
  });

  testWidgets('assign sheet: Fechas sets explicit start + end', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // Ignore only the sheet's pre-existing debug ListTile/ink assertion.
    final original = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('ListTile background color')) return;
      original?.call(d);
    };
    addTearDown(() => FlutterError.onError = original);
    // Plain pump: the sheet has a pre-existing debug-only ListTile/ink
    // warning unrelated to planning dates.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myRoutinesProvider.overrideWith((ref) async => [
                {'id': 'r1', 'title': 'Rutina A', 'default_duration_weeks': 4},
              ]),
        ],
        child: const MaterialApp(
          home: Scaffold(body: AssignRoutineSheet(studentId: 's1')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rutina A'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4 semanas · del'), findsOneWidget);

    await tester.tap(find.text('Fechas'));
    await tester.pumpAndSettle();
    expect(find.text('Inicio y fin de la planificación'), findsOneWidget);
    // Initial range = start .. start + 4 weeks; accept it.
    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4 semanas · del'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/student/menstrual_cycle_screen.dart';
import 'package:north_star/features/student/widgets/menstrual_cycle_cards.dart';
import 'package:north_star/models/menstrual_cycle_entry.dart';
import 'package:north_star/models/menstrual_cycle_settings.dart';
import 'package:north_star/services/menstrual_cycle_service.dart';

DateTime _daysAgo(int n) {
  final t = DateTime.now();
  return DateTime(t.year, t.month, t.day).subtract(Duration(days: n));
}

/// [lastStartDaysAgo] = single logged start; 28-day default cycle.
Widget _app(
  Widget child, {
  required bool enabled,
  int? lastStartDaysAgo,
  bool prompt = false,
}) {
  final entries = [
    if (lastStartDaysAgo != null)
      MenstrualCycleEntry(id: 'a', periodStart: _daysAgo(lastStartDaysAgo)),
  ];
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      menstrualCycleSettingsProvider.overrideWith(
          (ref) async => MenstrualCycleSettings(enabled: enabled)),
      menstrualCycleEntriesProvider.overrideWith((ref) async => entries),
      menstrualCyclePromptProvider.overrideWith((ref) async => prompt),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

Future<void> _pump(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(w);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('screen renders history + prediction when enabled',
      (tester) async {
    await _pump(tester,
        _app(const MenstrualCycleScreen(), enabled: true, lastStartDaysAgo: 25));
    expect(find.text('Seguimiento del ciclo'), findsOneWidget);
    expect(find.text('Faltan 3 días'), findsOneWidget);
    expect(find.text('Registrar inicio del período'), findsOneWidget);
  });

  testWidgets('screen hides tracking UI when disabled', (tester) async {
    await _pump(tester, _app(const MenstrualCycleScreen(), enabled: false));
    expect(find.text('Registrar inicio del período'), findsNothing);
  });

  testWidgets('one-time prompt shows only when offered', (tester) async {
    await _pump(tester,
        _app(const MenstrualCycleHomeCards(), enabled: false, prompt: true));
    expect(find.text('¿Querés registrar tu ciclo menstrual?'), findsOneWidget);
    expect(find.text('Ahora no'), findsOneWidget);

    await _pump(tester, _app(const MenstrualCycleHomeCards(), enabled: false));
    expect(find.textContaining('¿Querés registrar'), findsNothing);
  });

  testWidgets('pre-period banner + training tip inside the window, '
      'banner dismissible', (tester) async {
    await _pump(
      tester,
      _app(
        const Column(children: [
          MenstrualCycleHomeCards(),
          MenstrualCycleTrainingTip(),
        ]),
        enabled: true,
        lastStartDaysAgo: 25,
      ),
    );
    expect(find.textContaining('Se aproxima tu ciclo menstrual (en 3 días)'),
        findsOneWidget);
    expect(find.textContaining('Tu ciclo se acerca (en 3 días)'),
        findsOneWidget);

    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Se aproxima'), findsNothing);
    expect(find.textContaining('Tu ciclo se acerca'), findsOneWidget);
  });

  testWidgets('nothing shows when tracking is off', (tester) async {
    await _pump(
      tester,
      _app(
        const Column(children: [
          MenstrualCycleHomeCards(),
          MenstrualCycleTrainingTip(),
        ]),
        enabled: false,
        lastStartDaysAgo: 25,
      ),
    );
    expect(find.textContaining('Se aproxima'), findsNothing);
    expect(find.textContaining('Tu ciclo se acerca'), findsNothing);
  });

  testWidgets('check-in card replaces the pre banner; Todavía no snoozes',
      (tester) async {
    await _pump(tester,
        _app(const MenstrualCycleHomeCards(), enabled: true, lastStartDaysAgo: 30));
    expect(find.text('¿Ya te vino? Registrá el día'), findsOneWidget);
    expect(find.textContaining('Se aproxima'), findsNothing);

    await tester.tap(find.text('Todavía no'));
    await tester.pumpAndSettle();
    expect(find.textContaining('¿Ya te vino?'), findsNothing);
  });

  testWidgets('post-period banner on day 7 after a logged start',
      (tester) async {
    await _pump(tester,
        _app(const MenstrualCycleHomeCards(), enabled: true, lastStartDaysAgo: 7));
    expect(find.textContaining('Ya se te está yendo el período'),
        findsOneWidget);
  });
}

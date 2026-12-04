import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/widgets/planning_duration_picker.dart';

void main() {
  testWidgets('"Otra" on an open-ended routine shows an empty field, not null',
      (tester) async {
    int? value;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => PlanningDurationPicker(
            value: value,
            onChanged: (w) => setState(() => value = w),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Otra'));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
    expect(value, isNull);
    expect(find.text('Fecha de fin'), findsOneWidget);
  });
}

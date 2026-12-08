import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/widgets/collapsible_note_text.dart';

Widget _host(String text) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(
        width: 200,
        child: CollapsibleNoteText(
          text: text,
          style: const TextStyle(fontSize: 14),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('short note shows no toggle', (tester) async {
    await tester.pumpWidget(_host('Nota corta'));
    expect(find.text('Ver más'), findsNothing);
  });

  testWidgets('long note collapses and toggles Ver más / Ver menos', (
    tester,
  ) async {
    await tester.pumpWidget(_host('Texto largo de la nota. ' * 20));
    expect(find.text('Ver más'), findsOneWidget);
    await tester.tap(find.text('Ver más'));
    await tester.pump();
    expect(find.text('Ver menos'), findsOneWidget);
    await tester.ensureVisible(find.text('Ver menos'));
    await tester.tap(find.text('Ver menos'));
    await tester.pump();
    expect(find.text('Ver más'), findsOneWidget);
  });
}

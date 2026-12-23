import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/student/student_profile_edit_screen.dart';
import 'package:north_star/services/auth_service.dart';
import 'package:north_star/services/student_service.dart';

class _FakeStudent implements StudentService {
  bool saved = false;
  double? height;

  @override
  Future<void> updateMyProfile({
    String? name,
    double? heightCm,
    int? age,
    String? goal,
    String? trainingLevel,
    String? injuries,
    String? phone,
    String? avatarUrl,
    double? weight,
  }) async {
    saved = true;
    height = heightCm;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_FakeStudent> _save(WidgetTester tester, {required String height}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final student = _FakeStudent();
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      currentUserProvider.overrideWithValue(null),
      studentServiceProvider.overrideWithValue(student),
      myAthleteProfileProvider
          .overrideWith((ref) async => {'name': 'Ana', 'weight': 60}),
    ],
    child: const MaterialApp(home: StudentProfileEditScreen()),
  ));
  await tester.pumpAndSettle();
  // Order on screen: name, weight, height, age.
  await tester.enterText(find.byType(TextField).at(2), height);
  await tester.tap(find.text('Guardar cambios'));
  await tester.pumpAndSettle();
  return student;
}

void main() {
  for (final (typed, saved) in [
    ('1.62', 162.0),
    ('1,62', 162.0),
    ('162', 162.0),
    ('', null),
  ]) {
    testWidgets('height "$typed" is saved as $saved', (tester) async {
      final student = await _save(tester, height: typed);
      expect(student.saved, isTrue);
      expect(student.height, saved);
    });
  }

  testWidgets('an implausible height is explained and not saved',
      (tester) async {
    final student = await _save(tester, height: '16');
    expect(student.saved, isFalse);
    expect(find.textContaining('Revisá la altura'), findsOneWidget);
  });
}

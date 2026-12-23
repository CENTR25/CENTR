import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:north_star/core/constants/intake_form.dart';
import 'package:north_star/features/student/student_intake_screen.dart';
import 'package:north_star/models/intake_schema.dart';
import 'package:north_star/services/auth_service.dart';
import 'package:north_star/services/intake_schema_service.dart';
import 'package:north_star/services/student_service.dart';

class _FakeAuth extends StateNotifier<AuthState> implements AuthNotifier {
  _FakeAuth() : super(const AuthState());

  @override
  Future<void> refreshProfile() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSchema implements IntakeSchemaService {
  @override
  Future<List<IntakeSectionDto>> getSchemaForStudent(String? trainerId) async =>
      [
        const IntakeSectionDto(
          title: 'Datos Personales',
          iconName: 'badge_outlined',
          fields: [
            IntakeFieldDto(
              key: 'height_cm',
              label: 'Altura (cm)',
              type: IntakeFieldTypeDtoEnum.number,
              required: true,
            ),
            IntakeFieldDto(
              key: 'weight_kg',
              label: 'Peso actual (kg)',
              type: IntakeFieldTypeDtoEnum.number,
            ),
          ],
        ),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStudent implements StudentService {
  Map<String, dynamic>? submitted;

  @override
  Future<void> submitIntake(Map<String, dynamic> responses) async =>
      submitted = responses;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_FakeStudent> _submit(
  WidgetTester tester, {
  required String height,
  required String weight,
}) async {
  final student = _FakeStudent();
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      authProvider.overrideWith((ref) => _FakeAuth()),
      intakeSchemaServiceProvider.overrideWithValue(_FakeSchema()),
      studentServiceProvider.overrideWithValue(student),
    ],
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const StudentIntakeScreen()),
        GoRoute(path: '/student', builder: (_, _) => const Text('home')),
      ]),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).at(0), height);
  await tester.enterText(find.byType(TextField).at(1), weight);
  await tester.pump();
  await tester.tap(find.byType(ElevatedButton).last);
  await tester.pumpAndSettle();
  return student;
}

void main() {
  test('default form asks for height and weight under the validated keys', () {
    final keys = kIntakeSections.expand((s) => s.fields).map((f) => f.key);
    expect(keys, containsAll(['height_cm', 'weight_kg']));
  });

  // Each weight is what a real student typed; the separator used to be
  // stripped, so 59.800 was saved as 59800 and overflowed numeric(5,2).
  for (final (typed, saved) in [
    ('59.800', '59.8'),
    ('59,8', '59.8'),
    ('62.83', '62.83'),
    ('70', '70'),
  ]) {
    testWidgets('weight "$typed" is submitted as $saved', (tester) async {
      final student = await _submit(tester, height: '156', weight: typed);
      expect(student.submitted?['weight_kg'], saved);
      expect(find.text('home'), findsOneWidget);
    });
  }

  for (final (typed, saved) in [
    ('1.65', '165'),
    ('1,65', '165'),
    ('165', '165'),
    ('165,5', '165.5'),
  ]) {
    testWidgets('height "$typed" is submitted as $saved', (tester) async {
      final student = await _submit(tester, height: typed, weight: '70');
      expect(student.submitted?['height_cm'], saved);
    });
  }

  testWidgets('an implausible weight is explained and not submitted',
      (tester) async {
    final student = await _submit(tester, height: '156', weight: '59800');
    expect(student.submitted, isNull);
    expect(find.textContaining('Revisá el peso'), findsOneWidget);
  });

  testWidgets('an implausible height is explained and not submitted',
      (tester) async {
    final student = await _submit(tester, height: '23', weight: '70');
    expect(student.submitted, isNull);
    expect(find.textContaining('Revisá la altura'), findsOneWidget);
  });

  testWidgets('an optional weight can stay empty', (tester) async {
    final student = await _submit(tester, height: '156', weight: '');
    expect(student.submitted, {'height_cm': '156'});
  });
}

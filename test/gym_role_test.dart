import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/gym/gym_home_view.dart';
import 'package:north_star/models/gym_metrics.dart';
import 'package:north_star/models/user_model.dart';
import 'package:north_star/services/auth_service.dart';
import 'package:north_star/services/gym_service.dart';

Map<String, dynamic> _json() => {
      'gym_name': 'Gym Centro',
      'max_students': 50,
      'days': 30,
      'profes': 2,
      'students': 24,
      'active_today': 3,
      'active_7d': 11,
      'active_30d': 15,
      'sessions_today': 4,
      'sessions_7d': 21,
      'sessions_period': 49,
      'new_students_30d': 2,
      'checkins_30d': 7,
      'per_day': [
        for (var i = 0; i < 30; i++)
          {'d': '2026-11-${(i + 1).toString().padLeft(2, '0')}', 'n': i % 4},
      ],
      'by_hour': [
        for (var h = 0; h < 24; h++) {'h': h, 'n': h == 19 ? 9 : 1},
      ],
      'by_weekday': [
        {'w': 1, 'n': 6}, {'w': 2, 'n': 17}, {'w': 3, 'n': 8}, {'w': 4, 'n': 12},
        {'w': 5, 'n': 5}, {'w': 6, 'n': 1}, {'w': 7, 'n': 0},
      ],
      'per_trainer': [
        {'trainer_id': 't1', 'name': 'Ana', 'students': 20, 'active_7d': 9, 'sessions_7d': 18},
        {'trainer_id': 't2', 'name': 'Beto', 'students': 4, 'active_7d': 2, 'sessions_7d': 3},
      ],
      'inactive': [
        {'athlete_id': 'a1', 'name': 'Carla', 'trainer_name': 'Ana', 'last_session': null},
        {'athlete_id': 'a2', 'name': 'Dario', 'trainer_name': 'Beto', 'last_session': '2026-11-10T19:30:00'},
      ],
    };

void main() {
  group('UserRole', () {
    test('parses gym', () {
      expect(UserRole.fromString('gym'), UserRole.gym);
      expect(UserRole.fromString('Gimnasio'), UserRole.gym);
      expect(UserRole.gym.displayName, 'Gimnasio');
    });
  });

  group('GymMetrics.fromJson', () {
    test('reads counts, fixed-length series and peaks', () {
      final m = GymMetrics.fromJson(_json());
      expect(m.students, 24);
      expect(m.maxStudents, 50);
      expect(m.perDay, hasLength(30));
      expect(m.byHour, hasLength(24));
      expect(m.byWeekday, [6, 17, 8, 12, 5, 1, 0]);
      expect(m.peakHour, 19);
      expect(m.peakWeekday, 1); // Tuesday
      expect(m.perTrainer.first.name, 'Ana');
      expect(m.inactive.first.lastSession, isNull);
      expect(m.inactive.last.lastSession, DateTime(2026, 11, 10, 19, 30));
    });

    test('tolerates missing / null fields', () {
      final m = GymMetrics.fromJson({'max_students': null});
      expect(m.maxStudents, isNull);
      expect(m.byHour, List.filled(24, 0));
      expect(m.byWeekday, List.filled(7, 0));
      expect(m.peakHour, isNull);
      expect(m.perDay, isEmpty);
    });
  });

  testWidgets('gym dashboard renders KPIs, charts and lists', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider.overrideWith((ref) => null),
        myGymProvider.overrideWith(
            (ref) async => {'id': 'g1', 'name': 'Gym Centro'}),
        gymMetricsProvider
            .overrideWith((ref) async => GymMetrics.fromJson(_json())),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: GymHomeView(onOpenProfes: () {}, onOpenAlumnos: () {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Gym Centro'), findsOneWidget);
    expect(find.text('24/50'), findsOneWidget);
    expect(find.text('Por hora · pico a las 19 h'), findsOneWidget);
    expect(find.text('Por día · más movimiento los martes'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Carla'), findsOneWidget);
    expect(find.textContaining('Sin entrenar en 90+ días'), findsOneWidget);
  });

  testWidgets('gym dashboard empty state', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider.overrideWith((ref) => null),
        myGymProvider.overrideWith((ref) async => {'id': 'g1', 'name': 'G'}),
        gymMetricsProvider.overrideWith(
            (ref) async => GymMetrics.fromJson({'gym_name': 'G', 'days': 30})),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: GymHomeView(onOpenProfes: () {}, onOpenAlumnos: () {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Todavía no hay entrenamientos registrados.'),
        findsOneWidget);
  });
}

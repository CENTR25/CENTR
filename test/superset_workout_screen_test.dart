import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/student/workout_session_screen.dart';
import 'package:north_star/services/active_workout_service.dart';
import 'package:north_star/services/student_service.dart';
import 'package:north_star/services/workout_draft_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// No-op platform so NotificationService's plugin calls resolve to null.
class _FakeNotificationsPlatform extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> cancelAll() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<void>.value();
}

class _NoopActiveWorkout extends ActiveWorkoutNotifier {
  @override
  Future<void> start(ActiveWorkout workout) async {}

  @override
  Future<void> finish() async {}
}

class _FakeStudentService implements StudentService {
  final List<Map<String, dynamic>> saved = [];
  List<Map<String, dynamic>> recent = [];

  @override
  Future<List<Map<String, dynamic>>> getRecentWorkoutSessions(
    dynamic routineId, {
    int limit = 4,
  }) async =>
      recent;

  @override
  Future<void> saveWorkoutSession(Map<String, dynamic> logData) async {
    saved.add(logData);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _ex(String id, int order, String name,
        {String? group,
        int sets = 2,
        int rest = 30,
        String reps = '10',
        int? dropSet,
        List<int>? dropSets,
        int? drops}) =>
    {
      'dropset_set': dropSet,
      'dropset_sets': dropSets,
      'dropset_drops': drops,
      'id': 're-$id',
      'order_index': order,
      'sets': sets,
      'reps_target': reps,
      'rest_seconds': rest,
      'superset_group': group,
      'exercises': {'id': id, 'name': name},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();
    // iOS resolves to our fake platform (no iOS plugin) so calls no-op.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    // Swallow plugin channels (audio, notifications) that don't exist in tests.
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'),
            (call) async => null);
  });

  Future<_FakeStudentService> pumpScreen(
      WidgetTester tester, List<Map<String, dynamic>> exercises,
      {List<Map<String, dynamic>> recent = const []}) async {
    final fake = _FakeStudentService()..recent = recent;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        studentServiceProvider.overrideWithValue(fake),
        activeWorkoutProvider.overrideWith((ref) => _NoopActiveWorkout()),
      ],
      child: MaterialApp(
        home: WorkoutSessionScreen(
          routine: const {'id': 'routine-1', 'name': 'R'},
          exercises: exercises,
          dayNumber: 1,
        ),
      ),
    ));
    // 3-2-1 countdown.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    return fake;
  }

  testWidgets('opening the workout marks it active without dirtying a listener mid-build',
      (tester) async {
    final fake = _FakeStudentService();
    await tester.pumpWidget(ProviderScope(
      overrides: [studentServiceProvider.overrideWithValue(fake)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            // Stands in for the home "Entrenamiento en curso" row.
            body: Consumer(
              builder: (_, ref, __) => Text(
                  ref.watch(activeWorkoutProvider)?.routineId ?? 'idle'),
            ),
            floatingActionButton: FloatingActionButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => WorkoutSessionScreen(
                  routine: const {'id': 'routine-1', 'name': 'R'},
                  exercises: [_ex('a', 0, 'Press banca')],
                  dayNumber: 1,
                ),
              )),
            ),
          ),
        ),
      ),
    ));
    expect(find.text('idle'), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 500));
    final container =
        ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    expect(container.read(activeWorkoutProvider)?.routineId, 'routine-1');
    // Drain the 3-2-1 countdown timers.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('superset shows both exercises and one button logs both',
      (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = await pumpScreen(tester, [
      _ex('a', 0, 'Press banca', group: 'A'),
      _ex('b', 1, 'Aperturas', group: 'A', rest: 45),
      _ex('c', 2, 'Sentadilla'),
    ]);

    expect(find.text('Superserie 1 de 2'), findsOneWidget);
    expect(find.text('Press banca'), findsWidgets);
    expect(find.text('Aperturas'), findsWidgets);
    expect(find.text('Completar serie'), findsOneWidget);

    // Reps are required for both members.
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(0), '50');
    await tester.enterText(fields.at(1), '10');
    await tester.tap(find.text('Completar serie'));
    await tester.pump();
    expect(find.text('Descanso'), findsNothing);
    expect(find.textContaining('Completá las repeticiones'), findsOneWidget);

    await tester.enterText(fields.at(2), '20');
    await tester.enterText(fields.at(3), '12');
    await tester.tap(find.text('Completar serie'));
    await tester.pump();
    expect(find.text('Descanso'), findsOneWidget);
    expect(find.text('50 kg x 10'), findsOneWidget);
    expect(find.text('20 kg x 12'), findsOneWidget);
    expect(fake.saved, isEmpty);

    // Skip rest -> set 2 of the same block.
    await tester.tap(find.text('Saltar descanso'));
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('Superserie 1 de 2'), findsOneWidget);

    // Finish set 2, then the next block (single exercise) appears.
    final f2 = find.byType(TextField);
    // Decimal comma, as Spanish keyboards type it.
    await tester.enterText(f2.at(0), '52,5');
    await tester.enterText(f2.at(1), '9');
    await tester.enterText(f2.at(2), '22');
    await tester.enterText(f2.at(3), '11');
    await tester.tap(find.text('Completar serie'));
    await tester.pump();
    await tester.tap(find.text('Saltar descanso'));
    await tester.pump();
    expect(find.text('Sentadilla'), findsWidgets);
    expect(find.text('Comenzar descanso'), findsOneWidget);

    // Complete the last exercise (2 sets) -> session saved keyed by exercise id.
    for (var s = 0; s < 2; s++) {
      await tester.enterText(find.byType(TextField).at(0), '80');
      await tester.enterText(find.byType(TextField).at(1), '8');
      await tester.tap(find.text('Comenzar descanso'));
      await tester.pump();
      if (s == 0) {
        await tester.tap(find.text('Saltar descanso'));
        await tester.pump();
      }
    }
    await tester.pump();
    expect(fake.saved, hasLength(1));
    final saved = fake.saved.single;
    expect(saved['sets_completed'], 6);
    final sl = saved['set_logs'] as Map;
    expect(sl.keys.toSet(), {'a', 'b', 'c'});
    expect((sl['a'] as Map)['1'], 50.0);
    expect((sl['a'] as Map)['2'], 52.5);
    expect((sl['b'] as Map)['2'], 22.0);
    expect(((saved['reps_logs'] as Map)['b'] as Map)['1'], 12);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('routine without supersets keeps the single-exercise view',
      (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpScreen(tester, [
      _ex('a', 0, 'Press banca'),
      _ex('b', 1, 'Aperturas'),
    ]);
    expect(find.text('Ejercicio 1 de 2'), findsOneWidget);
    expect(find.text('Comenzar descanso'), findsOneWidget);
    expect(find.text('Completar serie'), findsNothing);
    expect(find.byType(TextField), findsNWidgets(2));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('draft resume restores paired inputs and set number',
      (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.runAsync(() => WorkoutDraftService().save(WorkoutDraft(
          routineId: 'routine-1',
          dayNumber: 1,
          startedAt: null,
          exerciseCount: 2,
          visitOrder: const [0, 1],
          visitPos: 0,
          currentSet: 2,
          recordedWeights: const {
            0: {1: 50.0},
            1: {1: 20.0},
          },
          recordedReps: const {
            0: {1: 10},
            1: {1: 12},
          },
          pendingWeight: '52',
          pendingReps: '9',
          pendingExtra: const {
            1: ['22', '11'],
          },
          savedAt: DateTime.now(),
        )));

    await pumpScreen(tester, [
      _ex('a', 0, 'Press banca', group: 'A'),
      _ex('b', 1, 'Aperturas', group: 'A'),
    ]);
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('2/2'), findsOneWidget);
    final fields = find.byType(TextField);
    String textAt(int i) =>
        tester.widget<TextField>(fields.at(i)).controller!.text;
    expect([textAt(0), textAt(1), textAt(2), textAt(3)],
        ['52', '9', '22', '11']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('resumed workout keeps the time trained before the app closed',
      (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.runAsync(() => WorkoutDraftService().save(WorkoutDraft(
          routineId: 'routine-1',
          dayNumber: 1,
          startedAt: null,
          exerciseCount: 1,
          visitOrder: const [0],
          visitPos: 0,
          currentSet: 2,
          recordedWeights: const {
            0: {1: 50.0},
          },
          recordedReps: const {
            0: {1: 10},
          },
          pendingWeight: '50',
          pendingReps: '10',
          elapsed: const Duration(minutes: 40),
          restTime: const Duration(minutes: 12),
          savedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        )));

    final fake = await pumpScreen(tester, [_ex('a', 0, 'Press banca')]);
    await tester.tap(find.text('Comenzar descanso'));
    await tester.pump();

    expect(fake.saved.single['duration_seconds'],
        inInclusiveRange(45 * 60, 45 * 60 + 30));
    expect(find.textContaining('45', findRichText: true), findsWidgets);
    expect(find.textContaining('12', findRichText: true), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });

  group('dropset banner', () {
    void bigView(WidgetTester tester) {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('single exercise: only on the dropset series', (tester) async {
      bigView(tester);
      await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', dropSet: 2, drops: 1),
      ]);
      expect(find.byKey(const Key('dropset-banner')), findsNothing);
      await tester.enterText(find.byType(TextField).at(0), '50');
      await tester.enterText(find.byType(TextField).at(1), '10');
      await tester.tap(find.text('Comenzar descanso'));
      await tester.pump();
      await tester.tap(find.text('Saltar descanso'));
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      expect(find.byKey(const Key('dropset-banner')), findsOneWidget);
      expect(find.textContaining('Recordá que tenés que hacer un drop set'),
          findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('superset: banner per member, names the exercise',
        (tester) async {
      bigView(tester);
      await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', group: 'A', dropSet: 1, drops: 2),
        _ex('b', 1, 'Aperturas', group: 'A'),
      ]);
      expect(find.byKey(const ValueKey('dropset-banner-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('dropset-banner-1')), findsNothing);
      expect(find.textContaining('Press banca — Drop set x2'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('draft resume on the dropset series still shows it',
        (tester) async {
      bigView(tester);
      await tester.runAsync(() => WorkoutDraftService().save(WorkoutDraft(
            routineId: 'routine-1',
            dayNumber: 1,
            startedAt: null,
            exerciseCount: 1,
            visitOrder: const [0],
            visitPos: 0,
            currentSet: 2,
            recordedWeights: const {
              0: {1: 50.0},
            },
            recordedReps: const {
              0: {1: 10},
            },
            pendingWeight: '',
            pendingReps: '',
            pendingExtra: const {},
            savedAt: DateTime.now(),
          )));
      await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', dropSet: 2, drops: 1),
      ]);
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('2/2'), findsOneWidget);
      expect(find.byKey(const Key('dropset-banner')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('superset reps box', () {
    Future<double> repsFontAt(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', group: 'A', reps: '10-12'),
        _ex('b', 1, 'Aperturas', group: 'A', reps: '12-15'),
      ]);
      expect(tester.takeException(), isNull);
      final reps = tester.widget<TextField>(find.byType(TextField).at(1));
      debugDefaultTargetPlatformOverride = null;
      return reps.style!.fontSize!;
    }

    testWidgets('range hint shrinks to fit at 320 wide', (tester) async {
      expect(await repsFontAt(tester, 320), lessThan(34));
    });

    testWidgets('range hint shrinks to fit at 375 wide', (tester) async {
      final size = await repsFontAt(tester, 375);
      expect(size, lessThan(34));
      expect(size, greaterThanOrEqualTo(16));
    });

    testWidgets('wide screen keeps the full size', (tester) async {
      expect(await repsFontAt(tester, 900), 34);
    });
  });

  group('set notes', () {
    void bigView(WidgetTester tester) {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('note is saved keyed by exercise id and set', (tester) async {
      bigView(tester);
      final fake = await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', sets: 1),
      ]);
      // Single exercise: the button sits in the "Registra tu serie" header.
      expect(find.text('Agregar nota'), findsOneWidget);
      await tester.tap(find.byKey(const Key('set-note-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('set-note-field')), '  Me costó  ');
      await tester.tap(find.byKey(const Key('set-note-save')));
      await tester.pumpAndSettle();
      expect(find.text('Me costó'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), '50');
      await tester.enterText(find.byType(TextField).at(1), '10');
      await tester.tap(find.text('Comenzar descanso'));
      await tester.pump();
      expect(fake.saved, hasLength(1));
      expect(fake.saved.single['set_notes'], {
        'a': {'1': 'Me costó'},
      });
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('no notes -> empty set_notes (key not sent by the service)',
        (tester) async {
      bigView(tester);
      final fake = await pumpScreen(tester, [
        _ex('a', 0, 'Press banca', sets: 1),
      ]);
      await tester.enterText(find.byType(TextField).at(0), '50');
      await tester.enterText(find.byType(TextField).at(1), '10');
      await tester.tap(find.text('Comenzar descanso'));
      await tester.pump();
      expect(fake.saved.single['set_notes'], isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("shows last time's note for the same series",
        (tester) async {
      bigView(tester);
      await pumpScreen(tester, [
        _ex('a', 0, 'Press banca'),
      ], recent: [
        {
          'created_at': '2026-12-01T10:00:00Z',
          'set_logs': {
            'a': {'1': 40}
          },
          'reps_logs': {
            'a': {'1': 10}
          },
          'set_notes': {
            'a': {'1': 'Bajar el banco'}
          },
        },
      ]);
      await tester.pump();
      expect(find.text('La vez pasada: Bajar el banco'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('multi-series dropset shows the banner on every chosen series',
      (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, [
      _ex('a', 0, 'Press banca',
          sets: 3, dropSet: 1, dropSets: [1, 3], drops: 1),
    ]);
    final shown = <bool>[];
    for (var s = 1; s <= 3; s++) {
      shown.add(find.byKey(const Key('dropset-banner')).evaluate().isNotEmpty);
      if (s == 3) break;
      await tester.enterText(find.byType(TextField).at(0), '50');
      await tester.enterText(find.byType(TextField).at(1), '10');
      await tester.tap(find.text('Comenzar descanso'));
      await tester.pump();
      await tester.tap(find.text('Saltar descanso'));
      await tester.pump();
    }
    expect(shown, [true, false, true]);
    debugDefaultTargetPlatformOverride = null;
  });
}

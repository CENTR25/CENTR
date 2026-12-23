import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/services/workout_draft_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

WorkoutDraft _make({
  String routineId = 'r1',
  int dayNumber = 2,
  DateTime? savedAt,
}) =>
    WorkoutDraft(
      routineId: routineId,
      dayNumber: dayNumber,
      startedAt: DateTime(2026, 1, 1, 10).toIso8601String(),
      exerciseCount: 3,
      visitOrder: const [0, 2, 1],
      visitPos: 1,
      currentSet: 2,
      recordedWeights: const {
        0: {1: 50.0, 2: 55.5},
        2: {1: 20.0},
      },
      recordedReps: const {
        0: {1: 10, 2: 8},
        2: {1: 12},
      },
      pendingWeight: '60',
      pendingReps: '6',
      savedAt: savedAt ?? DateTime(2026, 1, 1, 10, 30),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('toJson/fromJson round-trips all fields', () {
    final draft = _make();
    final restored = WorkoutDraft.fromJson(draft.toJson());

    expect(restored.routineId, draft.routineId);
    expect(restored.dayNumber, draft.dayNumber);
    expect(restored.startedAt, draft.startedAt);
    expect(restored.exerciseCount, draft.exerciseCount);
    expect(restored.visitOrder, draft.visitOrder);
    expect(restored.visitPos, draft.visitPos);
    expect(restored.currentSet, draft.currentSet);
    expect(restored.recordedWeights, draft.recordedWeights);
    expect(restored.recordedReps, draft.recordedReps);
    expect(restored.pendingWeight, draft.pendingWeight);
    expect(restored.pendingReps, draft.pendingReps);
    expect(restored.savedAt, draft.savedAt);
  });

  test('save then load returns an equivalent draft', () async {
    final service = WorkoutDraftService();
    await service.save(_make());

    final loaded = await service.load('r1', 2);
    expect(loaded, isNotNull);
    expect(loaded!.recordedWeights[0]![2], 55.5);
    expect(loaded.recordedReps[2]![1], 12);
    expect(loaded.visitOrder, [0, 2, 1]);
  });

  test('load is keyed by routine + day — no cross-bleed', () async {
    final service = WorkoutDraftService();
    await service.save(_make(routineId: 'r1', dayNumber: 2));

    expect(await service.load('r1', 3), isNull);
    expect(await service.load('r2', 2), isNull);
    expect(await service.load('r1', 2), isNotNull);
  });

  test('clear removes only its own key', () async {
    final service = WorkoutDraftService();
    await service.save(_make(routineId: 'r1', dayNumber: 1));
    await service.save(_make(routineId: 'r1', dayNumber: 2));

    await service.clear('r1', 1);
    expect(await service.load('r1', 1), isNull);
    expect(await service.load('r1', 2), isNotNull);
  });

  test('clearAll wipes every draft', () async {
    final service = WorkoutDraftService();
    await service.save(_make(routineId: 'r1', dayNumber: 1));
    await service.save(_make(routineId: 'r2', dayNumber: 5));

    await service.clearAll();
    expect(await service.load('r1', 1), isNull);
    expect(await service.load('r2', 5), isNull);
  });

  test('pendingExtra round-trips and is absent from old drafts', () {
    final withExtra = WorkoutDraft(
      routineId: 'r1',
      dayNumber: 1,
      startedAt: null,
      exerciseCount: 2,
      visitOrder: const [0, 1],
      visitPos: 0,
      currentSet: 1,
      recordedWeights: const {},
      recordedReps: const {},
      pendingWeight: '40',
      pendingReps: '10',
      pendingExtra: const {
        1: ['25', '12'],
      },
      savedAt: DateTime(2026, 1, 1),
    );
    final restored = WorkoutDraft.fromJson(withExtra.toJson());
    expect(restored.pendingExtra, {
      1: ['25', '12'],
    });

    // A draft written before supersets has no pending_extra key.
    final old = _make().toJson();
    expect(old.containsKey('pending_extra'), isFalse);
    expect(WorkoutDraft.fromJson(old).pendingExtra, isEmpty);
  });

  group('time totals on resume', () {
    final saved = DateTime(2026, 1, 1, 10, 30);
    WorkoutDraft timed({bool isPaused = false}) => WorkoutDraft.fromJson({
          ..._make(savedAt: saved).toJson(),
          'elapsed_seconds': 40 * 60,
          'rest_seconds': 10 * 60,
          'rest_remaining_seconds': 60,
          'is_paused': isPaused,
        });

    test('a short time away counts; rest only until it would have ended', () {
      final now = saved.add(const Duration(minutes: 5));
      expect(timed().elapsedAt(now), const Duration(minutes: 45));
      expect(timed().restTimeAt(now), const Duration(minutes: 11));
    });

    test('coming back hours later keeps the totals without the gap', () {
      final now = saved.add(const Duration(hours: 5));
      expect(timed().elapsedAt(now), const Duration(minutes: 40));
      expect(timed().restTimeAt(now), const Duration(minutes: 10));
    });

    test('time away while paused does not count', () {
      final now = saved.add(const Duration(minutes: 5));
      expect(timed(isPaused: true).elapsedAt(now), const Duration(minutes: 40));
      expect(timed(isPaused: true).restTimeAt(now), const Duration(minutes: 10));
    });

    test('drafts saved before the totals existed still load', () {
      final old = _make(savedAt: saved).toJson()
        ..remove('elapsed_seconds')
        ..remove('rest_seconds')
        ..remove('rest_remaining_seconds')
        ..remove('is_paused');
      expect(WorkoutDraft.fromJson(old).elapsedAt(saved), Duration.zero);
    });
  });

  test('recordedNotes round-trips and is absent from old drafts', () {
    final withNotes = WorkoutDraft(
      routineId: 'r1',
      dayNumber: 1,
      startedAt: null,
      exerciseCount: 2,
      visitOrder: const [0, 1],
      visitPos: 0,
      currentSet: 2,
      recordedWeights: const {},
      recordedReps: const {},
      pendingWeight: '',
      pendingReps: '',
      recordedNotes: const {
        0: {1: 'Me dolió el hombro', 2: 'Subir 2 kg'},
      },
      savedAt: DateTime(2026, 1, 1),
    );
    final restored = WorkoutDraft.fromJson(withNotes.toJson());
    expect(restored.recordedNotes, {
      0: {1: 'Me dolió el hombro', 2: 'Subir 2 kg'},
    });

    final old = _make().toJson();
    expect(old.containsKey('recorded_notes'), isFalse);
    expect(WorkoutDraft.fromJson(old).recordedNotes, isEmpty);
  });
}

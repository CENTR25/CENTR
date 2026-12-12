import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/check_in_recap.dart';

const _squat = '11111111-1111-1111-1111-111111111111';
const _bench = '22222222-2222-2222-2222-222222222222';
const _row = '33333333-3333-3333-3333-333333333333';
const _curl = '44444444-4444-4444-4444-444444444444';

Map<String, dynamic> _session(String startedAt, Map<String, Map<String, num>> logs) => {
      'is_completed': true,
      'started_at': startedAt,
      'set_logs': logs,
    };

void main() {
  final now = DateTime.utc(2026, 9, 26, 12);

  Map<String, dynamic> student({
    List<Map<String, dynamic>> sessions = const [],
    List<Map<String, dynamic>> weights = const [],
    List<Map<String, dynamic>>? checkIns,
    int daysPerWeek = 3,
  }) =>
      {
        'created_at': '2026-06-01T10:00:00Z',
        'workout_sessions': sessions,
        'body_progress': weights,
        'athlete_routines': [
          {
            'is_active': true,
            'start_date': '2026-06-01',
            'routines': {'days_per_week': daysPerWeek},
          },
        ],
        'check_ins': checkIns ??
            [
              {
                'id': 'ci-2',
                'created_at': '2026-09-24T10:00:00Z',
                'photo_urls': ['after.jpg'],
              },
              {
                'id': 'ci-1',
                'created_at': '2026-08-17T10:00:00Z',
                'photo_urls': ['before.jpg'],
                'reviewed_at': '2026-08-18T10:00:00Z',
              },
            ],
      };

  test('without check-ins: activity-only recap ending today', () {
    final r = computeCheckInRecap(student(checkIns: const []), now: now);
    expect(r.hasCheckIn, isFalse);
    expect(r.periodEnd, now);
    expect(r.afterPhotoUrl, isNull);
    expect(r.isReviewed, isFalse);
    expect(now.difference(r.periodStart).inDays, lessThanOrEqualTo(30));
  });

  test('period is previous..latest check-in; month/photos/review flag', () {
    final r = computeCheckInRecap(student(), now: now);
    expect(r.checkInId, 'ci-2');
    expect(r.monthName, 'septiembre');
    expect(r.isReviewed, isFalse);
    expect(r.beforePhotoUrl, 'before.jpg');
    expect(r.afterPhotoUrl, 'after.jpg');
    expect(r.periodStart.toUtc(), DateTime.utc(2026, 8, 17, 10));
  });

  test('adherence = completed in period / (days_per_week x weeks)', () {
    // 38 days ~ 5.43 weeks x 3 = 16 planned.
    final sessions = [
      for (var i = 0; i < 12; i++)
        _session('2026-08-${18 + i}T10:00:00Z', {}),
      // Outside the period: must not count.
      _session('2026-08-10T10:00:00Z', {}),
      _session('2026-09-25T10:00:00Z', {}),
    ];
    final r = computeCheckInRecap(student(sessions: sessions), now: now);
    expect(r.sessionsDone, 12);
    expect(r.sessionsPlanned, 16);
    expect(r.adherencePct, 75);
  });

  test('adherence unknown without days_per_week', () {
    final r = computeCheckInRecap(student(daysPerWeek: 0), now: now);
    expect(r.adherencePct, isNull);
  });

  test('weight delta vs last entry before period; "hoy" = latest overall', () {
    final r = computeCheckInRecap(
      student(weights: [
        {'date': '2026-08-10', 'body_weight': 81.3},
        {'date': '2026-09-20', 'body_weight': 80.1},
        {'date': '2026-09-30', 'body_weight': 79.0}, // after the check-in
      ]),
      now: now,
    );
    expect(r.weightDelta, closeTo(-1.2, 1e-9));
    expect(r.weightNow, 79.0);
  });

  test('weight delta needs two points', () {
    final r = computeCheckInRecap(
      student(weights: [
        {'date': '2026-09-20', 'body_weight': 80.1},
      ]),
      now: now,
    );
    expect(r.weightDelta, isNull);
  });

  test('records, top gains and days without training', () {
    final sessions = [
      _session('2026-08-01T10:00:00Z', {
        _squat: {'1': 85, '2': 80},
        _bench: {'1': 55},
        _row: {'1': 45},
        _curl: {'1': 20},
      }),
      _session('2026-08-20T10:00:00Z', {
        _squat: {'1': 90},
        _bench: {'1': 60},
        _row: {'1': 50},
        _curl: {'1': 20}, // equal -> no record
        'not-a-uuid-legacy-index-key': {'1': 999},
      }),
      _session('2026-09-20T10:00:00Z', {
        _squat: {'1': 92.5},
      }),
    ];
    final r = computeCheckInRecap(student(sessions: sessions), now: now);
    expect(r.loadRecords, 3);
    expect(r.topGains.map((g) => g.exerciseId), [_squat, _bench, _row]);
    expect(r.topGains.first.from, 85);
    expect(r.topGains.first.to, 92.5);
    expect(r.topGains.first.delta, 7.5);
    expect(r.daysSinceLastWorkout, 6);
  });

  test('gain falls back to first vs best in period when no prior history', () {
    final sessions = [
      _session('2026-08-20T10:00:00Z', {_squat: {'1': 60}}),
      _session('2026-09-10T10:00:00Z', {_squat: {'1': 70}}),
    ];
    final r = computeCheckInRecap(student(sessions: sessions), now: now);
    expect(r.loadRecords, 0); // nothing before the period to beat
    expect(r.topGains.single.from, 60);
    expect(r.topGains.single.to, 70);
  });

  test('es-AR number formatting', () {
    expect(formatKgNumber(92.5), '92,5');
    expect(formatKgNumber(85), '85');
    expect(formatKgDelta(-1.2), '-1,2 kg');
    expect(formatKgDelta(7.5), '+7,5 kg');
    expect(formatKgDelta(0), '0 kg');
    expect(shortDateEs(DateTime(2026, 8, 17)), '17 ago');
  });
}

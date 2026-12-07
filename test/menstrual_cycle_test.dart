import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/menstrual_cycle.dart';

DateTime d(int m, int day, [int y = 2026]) => DateTime(y, m, day);

/// Starts separated by the given cycle lengths, beginning on [first].
List<DateTime> chain(DateTime first, List<int> lengths) {
  final out = [first];
  for (final l in lengths) {
    out.add(out.last.add(Duration(days: l)));
  }
  return out;
}

void main() {
  group('averageCycleLength', () {
    test('fewer than 2 entries -> null', () {
      expect(averageCycleLength(const []), isNull);
      expect(averageCycleLength([d(11, 1)]), isNull);
    });

    test('2+ entries -> rounded average (order-independent)', () {
      // gaps 30, 31 -> 30.5 -> 31
      expect(averageCycleLength([d(11, 1), d(9, 1), d(10, 1)]), 31);
    });

    test('outliers outside 21..45 are ignored', () {
      // 20 (too short) and 60 (forgot a month) dropped -> 30
      expect(averageCycleLength(chain(d(1, 1), [20, 30, 60])), 30);
    });

    test('boundaries 21 and 45 count', () {
      expect(averageCycleLength(chain(d(1, 1), [21])), 21);
      expect(averageCycleLength(chain(d(1, 1), [45])), 45);
    });

    test('only outliers -> null', () {
      expect(averageCycleLength(chain(d(1, 1), [50, 18])), isNull);
    });

    test('averages only the last 6 plausible cycles', () {
      // old cycles of 40 are outside the last-6 window -> avg of six 28s
      expect(
        averageCycleLength(chain(d(1, 1, 2025), [40, 40, 28, 28, 28, 28, 28, 28])),
        28,
      );
      // an outlier in the middle does not consume a slot
      expect(
        averageCycleLength(
            chain(d(1, 1, 2025), [40, 26, 26, 90, 26, 26, 26, 26])),
        26,
      );
    });

    test('duplicate dates do not create a zero gap', () {
      expect(averageCycleLength([d(11, 1), d(11, 1)]), isNull);
    });
  });

  group('predictedCycleLength fallbacks', () {
    test('no data -> 28', () {
      expect(predictedCycleLength(const []), 28);
    });

    test('one entry -> typical length when set', () {
      expect(predictedCycleLength([d(11, 1)], typicalLength: 30), 30);
    });

    test('out-of-range typical length is ignored', () {
      expect(predictedCycleLength([d(11, 1)], typicalLength: 90), 28);
    });

    test('history overrides typical length', () {
      expect(
        predictedCycleLength(chain(d(1, 1), [27, 29]), typicalLength: 35),
        28,
      );
    });

    test('only outlier history -> typical length', () {
      expect(predictedCycleLength(chain(d(1, 1), [60]), typicalLength: 27), 27);
    });
  });

  test('toDateColumn formats the local calendar day', () {
    expect(toDateColumn(DateTime(2026, 3, 7, 23, 59)), '2026-03-07');
  });

  group('predictNextPeriod', () {
    test('no data -> null', () {
      expect(predictNextPeriod(starts: const [], today: d(12, 1)), isNull);
    });

    test('next start = latest start + length, ignores time of day', () {
      final p = predictNextPeriod(
        starts: [DateTime(2026, 12, 20, 23, 30)],
        today: DateTime(2027, 1, 12, 8),
      )!;
      expect(p.nextStart, DateTime(2027, 1, 17));
      expect(p.daysUntil, 5);
    });
  });

  group('cycleHomeState — pre-period window (predicted Dec 8)', () {
    CycleHomeState at(DateTime today) =>
        cycleHomeState(starts: [d(11, 10)], today: today);

    test('6 days before -> no warning', () {
      expect(at(d(12, 2)).preWarning, isFalse);
    });
    test('5 days before -> warning', () {
      final s = at(d(12, 3));
      expect(s.preWarning, isTrue);
      expect(s.prediction!.daysUntil, 5);
    });
    test('predicted day -> warning and check-in', () {
      final s = at(d(12, 8));
      expect(s.preWarning, isTrue);
      expect(s.needsCheckIn, isTrue);
    });
    test('day after -> no warning, still needs check-in', () {
      final s = at(d(12, 9));
      expect(s.preWarning, isFalse);
      expect(s.needsCheckIn, isTrue);
    });
  });

  group('cycleHomeState — check-in', () {
    test('before the predicted date -> no check-in', () {
      expect(
        cycleHomeState(starts: [d(11, 10)], today: d(12, 7)).needsCheckIn,
        isFalse,
      );
    });

    test('logging the start (2 days early) clears the check-in', () {
      // Predicted Dec 8 from Nov 10; she logs Dec 6 -> prediction moves on.
      final s = cycleHomeState(starts: [d(11, 10), d(12, 6)], today: d(12, 9));
      expect(s.needsCheckIn, isFalse);
    });

    test('no data -> nothing', () {
      final s = cycleHomeState(starts: const [], today: d(12, 9));
      expect(s.prediction, isNull);
      expect(s.preWarning, isFalse);
      expect(s.needsCheckIn, isFalse);
      expect(s.postPeriodStart, isNull);
    });
  });

  group('cycleHomeState — post-period banner (logged Dec 1)', () {
    DateTime? at(DateTime today) =>
        cycleHomeState(starts: [d(12, 1)], today: today).postPeriodStart;

    test('day 6 -> hidden', () => expect(at(d(12, 7)), isNull));
    test('day 7 -> shown', () => expect(at(d(12, 8)), d(12, 1)));
    test('day 9 -> shown (3rd day)', () => expect(at(d(12, 10)), d(12, 1)));
    test('day 10 -> hidden', () => expect(at(d(12, 11)), isNull));
  });

  group('shouldOfferCyclePrompt', () {
    bool offer(Object? sexo,
            {bool intake = true, bool answered = false, bool on = false}) =>
        shouldOfferCyclePrompt(
          intakeSexo: sexo,
          intakeCompleted: intake,
          alreadyAnswered: answered,
          enabled: on,
        );

    test('Femenino (any case/spaces) -> offer', () {
      expect(offer('Femenino'), isTrue);
      expect(offer(' femenino '), isTrue);
    });
    test('other / missing values -> no offer', () {
      expect(offer('Masculino'), isFalse);
      expect(offer('Otro'), isFalse);
      expect(offer(null), isFalse);
    });
    test('answered, enabled or no intake -> no offer', () {
      expect(offer('Femenino', answered: true), isFalse);
      expect(offer('Femenino', on: true), isFalse);
      expect(offer('Femenino', intake: false), isFalse);
    });
  });

  group('isExplicitlyMale', () {
    test('only an explicit Masculino hides the cycle entry', () {
      expect(isExplicitlyMale('Masculino'), isTrue);
      expect(isExplicitlyMale('  masculino '), isTrue);
      expect(isExplicitlyMale('Femenino'), isFalse);
      expect(isExplicitlyMale('Otro'), isFalse);
      expect(isExplicitlyMale(null), isFalse);
    });
  });
}

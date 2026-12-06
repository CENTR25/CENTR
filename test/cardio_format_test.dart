import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/cardio_format.dart';

void main() {
  test('duration label adds unit to digits, keeps legacy text', () {
    expect(cardioDurationLabel('11'), '11 min');
    expect(cardioDurationLabel('30 min'), '30 min');
    expect(cardioDurationLabel('media hora'), 'media hora');
    expect(cardioDurationLabel('  '), isNull);
    expect(cardioDurationLabel(null), isNull);
  });

  test('duration digits extracts first number from legacy text', () {
    expect(cardioDurationDigits('30 min'), '30');
    expect(cardioDurationDigits('abc'), '');
    expect(cardioDurationDigits(null), '');
  });

  test('summary composes activity, minutes and level', () {
    expect(cardioSummary(activity: 'Bici', duration: '11', level: '4'),
        'Bici · 11 min · Nivel 4');
    expect(cardioSummary(), '');
  });

  test('custom activity and timing detection', () {
    expect(isCustomCardioActivity('Bici'), isFalse);
    expect(isCustomCardioActivity('Natación'), isTrue);
    expect(isCustomCardioActivity(null), isFalse);
    expect(CardioTiming.isCustom(CardioTiming.pre), isFalse);
    expect(CardioTiming.isCustom('Antes de dormir'), isTrue);
    expect(CardioTiming.label(CardioTiming.fasted), 'En ayunas');
    expect(CardioTiming.label('Antes de dormir'), 'Antes de dormir');
    expect(CardioTiming.label(''), isNull);
  });
}

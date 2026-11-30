import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/meal_macros.dart';
import 'package:north_star/models/exercise_model.dart';

void main() {
  group('optionMacros', () {
    test('uses explicit summed macros and calories', () {
      final t = optionMacros({
        'calories': 420,
        'macros': {'p': 30, 'c': 40.5, 'f': 12},
      });
      expect(t.kcal, 420);
      expect(t.p, 30);
      expect(t.c, 40.5);
      expect(t.f, 12);
    });

    test('falls back to summing food lines', () {
      final t = optionMacros({
        'macros': {
          'items': [
            {'name': 'Huevo', 'kcal': 70, 'p': 6, 'c': 0.5, 'f': 5},
            {'name': 'Pan', 'kcal': '80', 'p': '3', 'c': '15', 'f': '1'},
          ],
        },
      });
      expect(t.kcal, 150);
      expect(t.p, 9);
      expect(t.c, 15.5);
      expect(t.f, 6);
    });

    test('legacy row with only calories has no macros', () {
      final t = optionMacros({'calories': 300, 'macros': null});
      expect(t.kcal, 300);
      expect(t.hasMacros, isFalse);
      expect(macrosLabel(t), isEmpty);
    });
  });

  test('dayTotals counts only the first option of each slot', () {
    final t = dayTotals({
      'breakfast': [
        {'calories': 400, 'macros': {'p': 20, 'c': 50, 'f': 10}},
        {'calories': 900, 'macros': {'p': 90, 'c': 90, 'f': 90}},
      ],
      'lunch': [
        {'calories': 600, 'macros': {'p': 40, 'c': 60, 'f': 20}},
      ],
      'snack': [],
    });
    expect(t.kcal, 1000);
    expect(t.p, 60);
    expect(t.c, 110);
    expect(t.f, 30);
  });

  test('fmtGrams trims trailing zero', () {
    expect(fmtGrams(12), '12');
    expect(fmtGrams(12.34), '12.3');
  });

  test('ExerciseModel.firstImageUrl skips blanks', () {
    final ex = ExerciseModel.fromMap({
      'id': 'x',
      'name': 'Sentadilla',
      'image_urls': ['', 'https://a/b.jpg'],
    });
    expect(ex.firstImageUrl, 'https://a/b.jpg');
    expect(
      ExerciseModel.fromMap({'id': 'y', 'name': 'n'}).firstImageUrl,
      isNull,
    );
  });
}

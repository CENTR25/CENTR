import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/meal_macros.dart';

void main() {
  group('parseQty', () {
    test('amount + unit', () {
      final q = parseQty('150 g')!;
      expect(q.amount, 150);
      expect(q.unit, 'g');
    });
    test('comma decimal, no space', () {
      final q = parseQty('1,5u')!;
      expect(q.amount, 1.5);
      expect(q.unit, 'u');
    });
    test('free text is not editable', () {
      expect(parseQty('a gusto'), isNull);
      expect(parseQty(''), isNull);
      expect(parseQty('0 g'), isNull);
    });
  });

  group('scaleFoodLine', () {
    const papa = {'name': 'Papa', 'qty': '150 g', 'kcal': 116, 'p': 3.1, 'c': 26.2, 'f': 0.1};

    test('scales kcal and macros linearly', () {
      final l = scaleFoodLine(papa, 300);
      expect(l['qty'], '300 g');
      expect(l['kcal'], 232);
      expect(l['p'], 6.2);
      expect(l['c'], 52.4);
      expect(l['name'], 'Papa');
    });

    test('same amount is a no-op on values', () {
      final l = scaleFoodLine(papa, 150);
      expect(l['kcal'], 116);
      expect(l['c'], 26.2);
    });

    test('unparseable planned qty returns the line unchanged', () {
      final l = scaleFoodLine({'name': 'Sal', 'qty': 'a gusto', 'kcal': 0}, 5);
      expect(l['qty'], 'a gusto');
    });
  });

  group('trainer in-place quantity edit', () {
    test('re-scaling an already scaled line round-trips and totals follow', () {
      const rice = {'name': 'Arroz', 'qty': '100 g', 'kcal': 130, 'p': 2.7, 'c': 28.0, 'f': 0.3};
      const egg = {'name': 'Huevo', 'qty': '2 u', 'kcal': 140, 'p': 12.0, 'c': 1.0, 'f': 10.0};
      final foods = <Map<String, dynamic>>[rice, egg];
      foods[0] = scaleFoodLine(foods[0], 250);
      expect(foods[0]['qty'], '250 g');
      expect(foods[0]['kcal'], 325);
      final total = foods.fold<MacroTotals>(MacroTotals.zero,
          (s, l) => s + optionMacros({'calories': l['kcal'], 'macros': l}));
      expect(total.kcal, 465);
      expect(total.c, closeTo(71, 0.01));
      // Edit the same line again, back to the original amount.
      foods[0] = scaleFoodLine(foods[0], 100);
      expect(foods[0]['kcal'], 130);
      expect(foods[0]['c'], 28.0);
      expect(foods[0]['qty'], '100 g');
    });

    test('decimal amounts keep the unit', () {
      final l = scaleFoodLine(
          {'name': 'Leche', 'qty': '200 ml', 'kcal': 100, 'p': 6.0, 'c': 10.0, 'f': 4.0}, 1.5 * 100);
      expect(l['qty'], '150 ml');
      expect(l['kcal'], 75);
    });
  });
}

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
}

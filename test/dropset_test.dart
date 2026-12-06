import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/dropset.dart';

void main() {
  test('dropsetOf needs both valid columns', () {
    expect(dropsetOf({}), isNull);
    expect(dropsetOf({'dropset_set': 2}), isNull);
    expect(dropsetOf({'dropset_set': 0, 'dropset_drops': 1}), isNull);
    final d = dropsetOf({'dropset_set': 3, 'dropset_drops': 2})!;
    expect((d.set, d.drops), (3, 2));
    expect(dropsetOf({'dropset_set': 1, 'dropset_drops': 9})!.drops, 5);
  });

  test('isDropsetSet matches only the chosen series', () {
    final row = {'dropset_set': 3, 'dropset_drops': 1};
    expect([for (var i = 1; i <= 4; i++) isDropsetSet(row, i)],
        [false, false, true, false]);
    expect(isDropsetSet({}, 1), isFalse);
  });

  test('clampDropsetSet follows lowered sets', () {
    expect(clampDropsetSet(4, 2), 2);
    expect(clampDropsetSet(1, 5), 1);
    expect(clampDropsetSet(0, 3), 1);
    expect(clampDropsetSet(3, 0), 1);
  });

  test('banner text singular, plural and named', () {
    expect(dropsetBannerText(1),
        'Recordá que tenés que hacer un drop set: bajá la carga y seguí haciendo repeticiones');
    expect(dropsetBannerText(3),
        'Drop set x3: bajá la carga 3 veces y seguí haciendo repeticiones');
    expect(dropsetBannerText(2, exerciseName: 'Press'),
        startsWith('Press — Drop set x2'));
  });
}

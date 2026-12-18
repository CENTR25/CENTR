import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/dropset.dart';

void main() {
  test('dropsetOf needs drops plus a valid series', () {
    expect(dropsetOf({}), isNull);
    expect(dropsetOf({'dropset_set': 2}), isNull);
    expect(dropsetOf({'dropset_set': 0, 'dropset_drops': 1}), isNull);
    final d = dropsetOf({'dropset_set': 3, 'dropset_drops': 2})!;
    expect(d.sets, [3]);
    expect(d.drops, 2);
    expect(dropsetOf({'dropset_set': 1, 'dropset_drops': 9})!.drops, 5);
  });

  test('dropsetOf prefers dropset_sets, falls back to dropset_set', () {
    expect(
        dropsetOf({
          'dropset_set': 1,
          'dropset_sets': [3, 1, 3, 2],
          'dropset_drops': 1,
        })!
            .sets,
        [1, 2, 3]);
    // Web (supabase JS) may hand back non-int numbers/strings.
    expect(
        dropsetOf({
          'dropset_sets': [2.0, '3'],
          'dropset_drops': 1,
        })!
            .sets,
        [2, 3]);
    expect(
        dropsetOf({'dropset_set': 2, 'dropset_sets': [], 'dropset_drops': 1})!
            .sets,
        [2]);
    expect(
        dropsetOf({'dropset_set': 2, 'dropset_sets': null, 'dropset_drops': 1})!
            .sets,
        [2]);
    expect(dropsetOf({'dropset_sets': [1, 2]}), isNull);
  });

  test('isDropsetSet matches only the chosen series', () {
    final row = {'dropset_set': 3, 'dropset_drops': 1};
    expect([for (var i = 1; i <= 4; i++) isDropsetSet(row, i)],
        [false, false, true, false]);
    expect(isDropsetSet({}, 1), isFalse);
    final multi = {
      'dropset_set': 1,
      'dropset_sets': [1, 3],
      'dropset_drops': 2,
    };
    expect([for (var i = 1; i <= 4; i++) isDropsetSet(multi, i)],
        [true, false, true, false]);
  });

  test('clampDropsetSets follows lowered sets', () {
    expect(clampDropsetSets([4], 2), [2]);
    expect(clampDropsetSets([1], 5), [1]);
    expect(clampDropsetSets([0], 3), [3]);
    expect(clampDropsetSets([3], 0), [1]);
    expect(clampDropsetSets([1, 3, 4], 3), [1, 3]);
    expect(clampDropsetSets([], 4), [4]);
  });

  test('dropsetSeriesLabel compresses runs', () {
    expect(dropsetSeriesLabel([2]), '2');
    expect(dropsetSeriesLabel([3, 2]), '2-3');
    expect(dropsetSeriesLabel([1, 3]), '1, 3');
    expect(dropsetSeriesLabel([1, 2, 3, 5]), '1-3, 5');
    expect(dropsetSeriesText([2]), 'serie 2');
    expect(dropsetSeriesText([1, 3]), 'series 1, 3');
  });

  test('dropsetWriteFields keeps legacy column and pre-migration saves', () {
    // Single series: no dropset_sets key (works before the migration).
    expect(dropsetWriteFields([2], 1),
        {'dropset_set': 2, 'dropset_drops': 1});
    // Multi: legacy column = lowest series.
    expect(dropsetWriteFields([3, 1], 2), {
      'dropset_set': 1,
      'dropset_drops': 2,
      'dropset_sets': [1, 3],
    });
    // Back to one series clears a stored multi value.
    expect(
        dropsetWriteFields([2], 1, existing: {
          'dropset_set': 2,
          'dropset_sets': [2, 3],
          'dropset_drops': 1,
        }),
        {'dropset_set': 2, 'dropset_drops': 1, 'dropset_sets': null});
    // Off: clear only what the row had.
    expect(dropsetWriteFields(null, null, existing: {'dropset_set': null}),
        isEmpty);
    expect(
        dropsetWriteFields(null, null,
            existing: {'dropset_set': 2, 'dropset_drops': 1}),
        {'dropset_set': null, 'dropset_drops': null});
    expect(
        dropsetWriteFields([], 1, existing: {
          'dropset_set': 1,
          'dropset_sets': [1, 2],
          'dropset_drops': 1,
        }),
        {'dropset_set': null, 'dropset_drops': null, 'dropset_sets': null});
    expect(dropsetWriteFields(null, null), isEmpty);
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

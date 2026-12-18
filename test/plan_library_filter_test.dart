import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/plan_library_filter.dart';
import 'package:north_star/models/plan_folder.dart';

void main() {
  final routines = <Map<String, dynamic>>[
    {
      'id': 'a',
      'title': 'Fuerza A',
      'week_days': [1, 3, 5],
      'folder_id': 'f1',
    },
    {'id': 'b', 'title': 'Hipertrofia', 'days_per_week': 4, 'folder_id': null},
    // week_days wins over days_per_week.
    {
      'id': 'c',
      'title': 'Fuerza B',
      'week_days': [1, 2, 4, 5],
      'days_per_week': 3,
      'folder_id': 'f2',
    },
    // Neither set -> legacy default of 3.
    {'id': 'd', 'title': 'Vieja'},
  ];

  List<String> ids(List<Map<String, dynamic>> rows) => [
    for (final r in rows) r['id'] as String,
  ];

  group('routineDayCounts', () {
    test('distinct, ascending, from week_days else days_per_week', () {
      expect(routineDayCounts(routines), [3, 4]);
    });

    test('empty list -> no counts', () {
      expect(routineDayCounts(const []), isEmpty);
    });

    test('days_per_week as a string (web) is coerced', () {
      expect(
        routineDayCounts([
          {'days_per_week': '5'},
        ]),
        [5],
      );
    });
  });

  group('filterPlanLibrary', () {
    test('no filters returns everything', () {
      expect(ids(filterPlanLibrary(routines)), ['a', 'b', 'c', 'd']);
    });

    test('folder id', () {
      expect(ids(filterPlanLibrary(routines, folder: 'f1')), ['a']);
    });

    test('unfiled = null or missing folder_id', () {
      expect(ids(filterPlanLibrary(routines, folder: kUnfiledFolder)), [
        'b',
        'd',
      ]);
    });

    test('day count', () {
      expect(ids(filterPlanLibrary(routines, dayCount: 4)), ['b', 'c']);
      expect(ids(filterPlanLibrary(routines, dayCount: 3)), ['a', 'd']);
    });

    test('query + folder + day count combine', () {
      expect(
        ids(
          filterPlanLibrary(
            routines,
            query: 'fuerza',
            folder: 'f2',
            dayCount: 4,
          ),
        ),
        ['c'],
      );
      expect(ids(filterPlanLibrary(routines, query: 'fuerza', dayCount: 3)), [
        'a',
      ]);
    });

    test('meal plans: folder only, missing column degrades to unfiled', () {
      final plans = <Map<String, dynamic>>[
        {'id': 'p1', 'title': 'Déficit'},
        {'id': 'p2', 'title': 'Volumen', 'folder_id': 'm1'},
      ];
      expect(ids(filterPlanLibrary(plans, folder: 'm1')), ['p2']);
      expect(ids(filterPlanLibrary(plans, folder: kUnfiledFolder)), ['p1']);
    });
  });

  test('PlanFolder.fromJson coerces values', () {
    final f = PlanFolder.fromJson({
      'id': 1,
      'name': 'Hombres',
      'kind': 'meal_plan',
    });
    expect(f.id, '1');
    expect(f.name, 'Hombres');
    expect(f.kind, PlanFolder.kindMealPlan);
  });
}

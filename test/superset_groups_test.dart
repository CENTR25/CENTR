import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/utils/superset_groups.dart';

Map<String, dynamic> row(String id, {String? g, int sets = 3, int rest = 60}) =>
    {'id': id, 'superset_group': g, 'sets': sets, 'rest_seconds': rest};

void main() {
  test('fold groups consecutive same tokens, singles stay alone', () {
    final rows = [row('a'), row('b', g: 'A'), row('c', g: 'A'), row('d'),
      row('e', g: 'B')];
    final blocks = foldExerciseBlocks(rows);
    expect(blocks.map((b) => b.map((r) => r['id']).toList()).toList(),
        [['a'], ['b', 'c'], ['d'], ['e']]);
    expect(foldGroupsToBlocks([null, 'A', 'A', null, 'B']),
        [[0], [1, 2], [3], [4]]);
    expect(foldGroupsToBlocks([null, null]), [[0], [1]]);
    expect(foldGroupsToBlocks(['A', 'A', 'A']), [[0, 1, 2]]);
    expect(foldGroupsToBlocks(['A', 'A', 'A', 'A'], maxSize: 3),
        [[0, 1, 2], [3]]);
  });

  test('empty/whitespace tokens are ungrouped', () {
    expect(supersetGroupOf({'superset_group': '  '}), isNull);
    expect(supersetGroupOf({'superset_group': ' A '}), 'A');
    expect(supersetGroupOf({}), isNull);
  });

  test('sets from first member, rest from last member', () {
    final block = [row('a', g: 'A', sets: 4, rest: 30),
      row('b', g: 'A', sets: 3, rest: 90)];
    expect(blockSets(block), 4);
    expect(blockRestSeconds(block), 90);
    expect(blockSets([{'id': 'x'}]), 3);
    expect(blockRestSeconds([{'id': 'x'}]), 60);
  });

  test('new token skips used ones', () {
    expect(newSupersetToken([]), 'A');
    expect(newSupersetToken(['A', null, 'B']), 'C');
    expect(newSupersetToken([for (var i = 0; i < 26; i++) String.fromCharCode(65 + i)]), 'AA');
  });

  test('repair ungroups singletons and splits non-adjacent reuse', () {
    final rows = [row('a', g: 'A'), row('b'), row('c', g: 'A'), row('d', g: 'A')];
    final ch = repairGroups(rows);
    expect(ch['a'], isNull);
    expect(ch.containsKey('a'), isTrue);
    expect(ch.containsKey('c'), isFalse); // first 2+ run keeps the token
    // Second 2+ run of same token gets a fresh one.
    final rows2 = [row('a', g: 'A'), row('b', g: 'A'), row('x'),
      row('c', g: 'A'), row('d', g: 'A')];
    final ch2 = repairGroups(rows2);
    expect(ch2['c'], isNotNull);
    expect(ch2['c'], ch2['d']);
    expect(ch2['c'], isNot('A'));
    expect(repairGroups([row('a', g: 'A'), row('b', g: 'A')]), isEmpty);
  });

  test('group with next / ungroup', () {
    final rows = [row('a'), row('b'), row('c')];
    expect(canGroupWithNext(rows, 0), isTrue);
    expect(canGroupWithNext(rows, 2), isFalse);
    final ch = groupWithNextChanges(rows, 0);
    expect(ch, {'a': 'A', 'b': 'A'});

    final grouped = [row('a', g: 'A'), row('b', g: 'A'), row('c')];
    expect(canGroupWithNext(grouped, 0), isFalse); // already together
    // Joining the third member is allowed (triserie), a 4th is not.
    expect(groupWithNextChanges(grouped, 1), {'b': 'A', 'c': 'A'});
    final tri = [row('a', g: 'A'), row('b', g: 'A'), row('c', g: 'A'), row('d')];
    expect(canGroupWithNext(tri, 2), isFalse);
    // Two groups never merge.
    final two = [row('a', g: 'A'), row('b', g: 'A'), row('c', g: 'B'), row('d', g: 'B')];
    expect(canGroupWithNext(two, 1), isFalse);

    expect(ungroupChanges(grouped, 0), {'a': null, 'b': null});
    expect(ungroupChanges(rows, 0), isEmpty);
    final mid = [row('a', g: 'A'), row('b', g: 'A'), row('c', g: 'A')];
    expect(ungroupChanges(mid, 1), {'b': null, 'a': null, 'c': null});
    expect(ungroupChanges(mid, 2), {'c': null});
  });

  test('moveBlock moves a pair as a unit', () {
    final rows = [row('a'), row('b', g: 'A'), row('c', g: 'A'), row('d')];
    final out = moveBlock(rows, 1, 2);
    expect(out.map((r) => r['id']).toList(), ['a', 'd', 'b', 'c']);
    final out2 = moveBlock(rows, 2, 0);
    expect(out2.map((r) => r['id']).toList(), ['d', 'a', 'b', 'c']);
  });

  test('resizeRepsTarget', () {
    expect(resizeRepsTarget('10-12', 5), '10-12');
    expect(resizeRepsTarget('10|8|6', 2), '10|8');
    expect(resizeRepsTarget('10|8', 4), '10|8|8|8');
    expect(resizeRepsTarget('10|8', 2), '10|8');
  });

  test('visitOrderKeepsBlocks', () {
    final blocks = [[0], [1, 2], [3]];
    expect(visitOrderKeepsBlocks([0, 1, 2, 3], blocks), isTrue);
    expect(visitOrderKeepsBlocks([0, 3, 1, 2], blocks), isTrue);
    expect(visitOrderKeepsBlocks([1, 0, 2, 3], blocks), isFalse);
    expect(visitOrderKeepsBlocks([2, 1, 0, 3], blocks), isFalse);
  });
}

/// Pure helpers for superseries (routine_exercises.superset_group).
///
/// Members of a superset share the same non-empty `superset_group` token and
/// sit next to each other in order. A biserie has 2 members; 3 is tolerated.
/// Everything here is UI/DB free so it can be unit-tested.
library;

/// Largest group the editor will build. Longer runs read from the DB are still
/// rendered as one block.
const int kMaxSupersetSize = 3;

/// The trimmed superset token of a routine_exercises row, or null.
String? supersetGroupOf(Map<String, dynamic> row) {
  final g = row['superset_group']?.toString().trim();
  return (g == null || g.isEmpty) ? null : g;
}

/// Fold per-position group tokens into blocks of consecutive positions.
/// Consecutive equal non-null tokens form one block; everything else is a
/// block of one. Returns lists of positions (indices into [groups]).
///
/// [maxSize] (optional) splits longer runs into chunks of at most that size.
List<List<int>> foldGroupsToBlocks(List<String?> groups, {int? maxSize}) {
  final blocks = <List<int>>[];
  for (var i = 0; i < groups.length; i++) {
    final g = groups[i];
    if (g != null &&
        blocks.isNotEmpty &&
        groups[blocks.last.last] == g &&
        (maxSize == null || blocks.last.length < maxSize)) {
      blocks.last.add(i);
    } else {
      blocks.add([i]);
    }
  }
  return blocks;
}

/// Fold ordered routine_exercises rows into blocks (1 row = normal exercise,
/// 2+ rows = superset).
List<List<Map<String, dynamic>>> foldExerciseBlocks(
  List<Map<String, dynamic>> rows,
) =>
    [
      for (final b in foldGroupsToBlocks(
        [for (final r in rows) supersetGroupOf(r)],
      ))
        [for (final i in b) rows[i]],
    ];

/// Number of series a block performs: the FIRST member's `sets` (default 3).
int blockSets(List<Map<String, dynamic>> block) =>
    block.isEmpty ? 3 : ((block.first['sets'] as num?)?.toInt() ?? 3);

/// Rest between series of a block: the LAST member's `rest_seconds`
/// (default 60).
int blockRestSeconds(List<Map<String, dynamic>> block) => block.isEmpty
    ? 60
    : ((block.last['rest_seconds'] as num?)?.toInt() ?? 60);

/// Token not used by any of [existing] ('A', 'B', ... 'Z', then 'AA'...).
String newSupersetToken(Iterable<String?> existing) {
  final used = {
    for (final e in existing)
      if (e != null && e.trim().isNotEmpty) e.trim(),
  };
  String name(int n) {
    var s = '';
    var x = n;
    do {
      s = String.fromCharCode(65 + x % 26) + s;
      x = x ~/ 26 - 1;
    } while (x >= 0);
    return s;
  }

  for (var i = 0;; i++) {
    final t = name(i);
    if (!used.contains(t)) return t;
  }
}

/// Repair broken groups in an ordered list of rows. Returns the changes needed
/// as `row id -> new token (null = ungroup)`; an empty map means all fine.
/// Rules: a run of 1 becomes ungrouped; a token that reappears in a second,
/// non-adjacent run gets a fresh token (if that run has 2+ members) so the two
/// runs never merge into one logical group.
Map<String, String?> repairGroups(List<Map<String, dynamic>> rows) {
  final groups = [for (final r in rows) supersetGroupOf(r)];
  final changes = <String, String?>{};
  final seen = <String>{};
  final taken = <String?>[...groups];
  for (final run in foldGroupsToBlocks(groups)) {
    final token = groups[run.first];
    if (token == null) continue;
    if (run.length < 2) {
      changes[rows[run.first]['id'].toString()] = null;
      continue;
    }
    if (!seen.add(token)) {
      final fresh = newSupersetToken(taken);
      taken.add(fresh);
      for (final i in run) {
        changes[rows[i]['id'].toString()] = fresh;
      }
    }
  }
  return changes;
}

/// Can the row at [index] be grouped with the one right after it?
bool canGroupWithNext(List<Map<String, dynamic>> rows, int index) {
  if (index < 0 || index + 1 >= rows.length) return false;
  final a = supersetGroupOf(rows[index]);
  final b = supersetGroupOf(rows[index + 1]);
  if (a != null && a == b) return false; // already together
  if (a != null && b != null) return false; // would merge two groups
  final blocks = foldGroupsToBlocks([for (final r in rows) supersetGroupOf(r)]);
  final sizeA = blocks.firstWhere((bl) => bl.contains(index)).length;
  final sizeB = blocks.firstWhere((bl) => bl.contains(index + 1)).length;
  return sizeA + sizeB <= kMaxSupersetSize;
}

/// Changes (`id -> token`) to group the row at [index] with the next one.
/// Joins an existing neighbouring group if there is one, else a new token.
/// Empty when [canGroupWithNext] is false.
Map<String, String?> groupWithNextChanges(
  List<Map<String, dynamic>> rows,
  int index,
) {
  if (!canGroupWithNext(rows, index)) return {};
  final a = supersetGroupOf(rows[index]);
  final b = supersetGroupOf(rows[index + 1]);
  final token = a ?? b ?? newSupersetToken([for (final r in rows) supersetGroupOf(r)]);
  return {
    rows[index]['id'].toString(): token,
    rows[index + 1]['id'].toString(): token,
  };
}

/// Changes to remove the row at [index] from its group. A leftover single
/// member is ungrouped too, and a row in the middle of 3 splits the rest.
Map<String, String?> ungroupChanges(
  List<Map<String, dynamic>> rows,
  int index,
) {
  if (index < 0 || index >= rows.length || supersetGroupOf(rows[index]) == null) {
    return {};
  }
  final copy = [
    for (var i = 0; i < rows.length; i++)
      {
        'id': rows[i]['id'],
        'superset_group': i == index ? null : rows[i]['superset_group'],
      },
  ];
  return {
    rows[index]['id'].toString(): null,
    ...repairGroups(copy),
  };
}

/// Reorder [rows] by moving the block at [from] to position [to] (indices into
/// the block list, `to` is the insertion index AFTER removing the block, like
/// ReorderableListView's adjusted newIndex). Returns the new flat row order.
List<Map<String, dynamic>> moveBlock(
  List<Map<String, dynamic>> rows,
  int from,
  int to,
) {
  final blocks = foldExerciseBlocks(rows);
  if (from < 0 || from >= blocks.length) return List.of(rows);
  final moved = blocks.removeAt(from);
  blocks.insert(to.clamp(0, blocks.length), moved);
  return [for (final b in blocks) ...b];
}

/// Resize a per-set reps target (`'10|8|6'`) to [sets] entries, repeating the
/// last value when growing. Plain targets (`'10-12'`) are returned unchanged.
String resizeRepsTarget(String reps, int sets) {
  if (!reps.contains('|')) return reps;
  final parts = reps.split('|');
  if (parts.length == sets) return reps;
  final out = parts.length > sets
      ? parts.sublist(0, sets)
      : [...parts, for (var i = parts.length; i < sets; i++) parts.last];
  return out.join('|');
}

/// Is [visitOrder] (a permutation of 0..n-1 of exercise positions) consistent
/// with [blocks]: every block's members appear contiguously, in order?
bool visitOrderKeepsBlocks(List<int> visitOrder, List<List<int>> blocks) {
  for (final b in blocks) {
    if (b.length < 2) continue;
    final start = visitOrder.indexOf(b.first);
    if (start < 0 || start + b.length > visitOrder.length) return false;
    for (var k = 0; k < b.length; k++) {
      if (visitOrder[start + k] != b[k]) return false;
    }
  }
  return true;
}

/// Pure helpers for the dropset reminder (routine_exercises.dropset_sets /
/// dropset_set / dropset_drops). A dropset is only a reminder: drops are never
/// logged.
///
/// `dropset_sets int[]` holds every series that carries the dropset. The
/// legacy `dropset_set int` is still written (= lowest series) so older
/// clients keep working; readers prefer `dropset_sets` and fall back to
/// `[dropset_set]`.
library;

const int kMaxDropsetDrops = 5;

int? _toInt(Object? v) =>
    v is num ? v.toInt() : (v == null ? null : int.tryParse(v.toString()));

/// Sorted, de-duplicated series numbers >= 1.
List<int> _normalize(Iterable<int> sets) =>
    sets.where((s) => s >= 1).toSet().toList()..sort();

/// Dropset of a routine_exercises row as (series, drops), or null when none.
/// [sets] is sorted and never empty.
({List<int> sets, int drops})? dropsetOf(Map<String, dynamic> row) {
  final d = _toInt(row['dropset_drops']);
  if (d == null || d < 1) return null;
  final multi = row['dropset_sets'];
  var sets = multi is List
      ? _normalize(multi.map(_toInt).whereType<int>())
      : const <int>[];
  if (sets.isEmpty) {
    final s = _toInt(row['dropset_set']);
    if (s == null || s < 1) return null;
    sets = [s];
  }
  return (sets: sets, drops: d.clamp(1, kMaxDropsetDrops));
}

/// Does [setNumber] (1-based) carry the dropset of [row]?
bool isDropsetSet(Map<String, dynamic> row, int setNumber) =>
    dropsetOf(row)?.sets.contains(setNumber) ?? false;

/// Keep the dropset series inside 1..[sets] (e.g. after lowering sets).
/// Never returns an empty list: falls back to the last series.
List<int> clampDropsetSets(List<int> dropsetSets, int sets) {
  final max = sets < 1 ? 1 : sets;
  final kept = _normalize(dropsetSets.where((s) => s <= max));
  return kept.isEmpty ? [max] : kept;
}

/// Compact series label: [2, 3] -> "2-3", [1, 3] -> "1, 3",
/// [1, 2, 3, 5] -> "1-3, 5".
String dropsetSeriesLabel(List<int> sets) {
  final s = _normalize(sets);
  final parts = <String>[];
  var i = 0;
  while (i < s.length) {
    var j = i;
    while (j + 1 < s.length && s[j + 1] == s[j] + 1) {
      j++;
    }
    parts.add(j > i ? '${s[i]}-${s[j]}' : '${s[i]}');
    i = j + 1;
  }
  return parts.join(', ');
}

/// "serie 2" / "series 1, 3" (Spanish product copy).
String dropsetSeriesText(List<int> sets) =>
    '${sets.length == 1 ? 'serie' : 'series'} ${dropsetSeriesLabel(sets)}';

/// routine_exercises columns to write for a dropset on [sets] with [drops]
/// (null/empty [sets] = no dropset). Keys are only included when needed so
/// saves keep working before the dropset_sets migration: `dropset_sets` is
/// sent only for 2+ series, or as null to clear a value [existing] holds.
Map<String, dynamic> dropsetWriteFields(
  List<int>? sets,
  int? drops, {
  Map<String, dynamic>? existing,
}) {
  final hadMulti = existing?['dropset_sets'] != null;
  final n = sets == null ? const <int>[] : _normalize(sets);
  if (n.isEmpty || drops == null) {
    final hadDropset = existing != null &&
        (existing['dropset_set'] != null || existing['dropset_drops'] != null);
    return {
      if (hadDropset) ...{'dropset_set': null, 'dropset_drops': null},
      if (hadMulti) 'dropset_sets': null,
    };
  }
  return {
    'dropset_set': n.first,
    'dropset_drops': drops.clamp(1, kMaxDropsetDrops),
    if (n.length > 1)
      'dropset_sets': n
    else if (hadMulti)
      'dropset_sets': null,
  };
}

/// Student-facing reminder text (Spanish product copy).
String dropsetBannerText(int drops, {String? exerciseName}) {
  final body = drops <= 1
      ? 'Recordá que tenés que hacer un drop set: bajá la carga y seguí '
          'haciendo repeticiones'
      : 'Drop set x$drops: bajá la carga $drops veces y seguí haciendo '
          'repeticiones';
  return exerciseName == null ? body : '$exerciseName — $body';
}

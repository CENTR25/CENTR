/// Pure helpers for the dropset reminder (routine_exercises.dropset_set /
/// dropset_drops). A dropset is only a reminder: drops are never logged.
library;

const int kMaxDropsetDrops = 5;

/// Dropset of a routine_exercises row as (series, drops), or null when none.
/// Both columns must be present and valid.
({int set, int drops})? dropsetOf(Map<String, dynamic> row) {
  final s = (row['dropset_set'] as num?)?.toInt();
  final d = (row['dropset_drops'] as num?)?.toInt();
  if (s == null || d == null || s < 1 || d < 1) return null;
  return (set: s, drops: d.clamp(1, kMaxDropsetDrops));
}

/// Does [setNumber] (1-based) carry the dropset of [row]?
bool isDropsetSet(Map<String, dynamic> row, int setNumber) =>
    dropsetOf(row)?.set == setNumber;

/// Keep the dropset series inside 1..[sets] (e.g. after lowering sets).
int clampDropsetSet(int dropsetSet, int sets) =>
    dropsetSet.clamp(1, sets < 1 ? 1 : sets);

/// Student-facing reminder text (Spanish product copy).
String dropsetBannerText(int drops, {String? exerciseName}) {
  final body = drops <= 1
      ? 'Recordá que tenés que hacer un drop set: bajá la carga y seguí '
          'haciendo repeticiones'
      : 'Drop set x$drops: bajá la carga $drops veces y seguí haciendo '
          'repeticiones';
  return exerciseName == null ? body : '$exerciseName — $body';
}

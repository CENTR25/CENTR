import 'billing_format.dart' show asStr;
import 'workout_summary.dart' show trainingDaysPerWeek;

/// Pure filtering for the trainer Planes library (routines / meal plans).

/// Folder filter value meaning "only items without a folder".
const kUnfiledFolder = '__unfiled__';

/// Distinct training-day counts present in [routines], ascending. Uses the
/// same per-week count the app shows elsewhere (`week_days`, else
/// `days_per_week`).
List<int> routineDayCounts(Iterable<Map<String, dynamic>> routines) {
  return {for (final r in routines) trainingDaysPerWeek(r)}.toList()..sort();
}

/// Filters library rows by title [query] (already lower-cased), [folder]
/// (null = all, [kUnfiledFolder] = no folder, else a folder id) and, for
/// routines, [dayCount] (null = any).
List<Map<String, dynamic>> filterPlanLibrary(
  List<Map<String, dynamic>> items, {
  String query = '',
  String? folder,
  int? dayCount,
}) {
  return items.where((r) {
    if (query.isNotEmpty &&
        !(asStr(r['title']) ?? '').toLowerCase().contains(query)) {
      return false;
    }
    if (folder != null) {
      final f = asStr(r['folder_id']);
      if (folder == kUnfiledFolder ? f != null : f != folder) return false;
    }
    if (dayCount != null && trainingDaysPerWeek(r) != dayCount) return false;
    return true;
  }).toList();
}

/// Training weekdays of a routine (1=Mon … 7=Sun, sorted).
///
/// `week_days` is the source of truth: the trainer editor only shows these
/// days, so exercises left on a deselected day (e.g. a copied routine whose
/// Wednesday was removed) must not show anywhere else either. Legacy routines
/// without `week_days` fall back to the first `days_per_week` days.
List<int> resolveWeekDays(Map<String, dynamic> routine) {
  final raw = routine['week_days'];
  final days = (raw is List ? raw : const [])
      .map((e) => (e as num).toInt())
      .where((d) => d >= 1 && d <= 7)
      .toSet()
      .toList();
  if (days.isNotEmpty) {
    days.sort();
    return days;
  }
  final count = (routine['days_per_week'] as num?)?.toInt() ?? 3;
  return [for (var d = 1; d <= count.clamp(1, 7); d++) d];
}

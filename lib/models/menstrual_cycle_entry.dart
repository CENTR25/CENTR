import '../core/utils/billing_format.dart';

/// One logged period start (row of `menstrual_cycle_entries`). Owner-written;
/// her trainer can read it only while she shares it (never admins).
class MenstrualCycleEntry {
  final String id;
  final DateTime periodStart; // calendar date (local midnight)

  const MenstrualCycleEntry({required this.id, required this.periodStart});

  factory MenstrualCycleEntry.fromJson(Map<String, dynamic> json) {
    // `date` arrives as "YYYY-MM-DD"; parsing a value without an offset gives
    // local midnight. Coerce — web values may not be plain Dart Strings.
    final d = DateTime.tryParse(asStr(json['period_start']) ?? '');
    return MenstrualCycleEntry(
      id: asStr(json['id']) ?? '',
      periodStart: d == null ? DateTime(1970) : DateTime(d.year, d.month, d.day),
    );
  }
}

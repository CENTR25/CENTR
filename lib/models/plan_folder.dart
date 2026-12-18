import '../core/utils/billing_format.dart' show asStr;

/// A trainer-owned folder in the Planes library (`plan_folders`). [kind] is
/// 'routine' or 'meal_plan'; each kind has its own folder set.
class PlanFolder {
  static const kindRoutine = 'routine';
  static const kindMealPlan = 'meal_plan';

  final String id;
  final String name;
  final String kind;

  const PlanFolder({required this.id, required this.name, required this.kind});

  factory PlanFolder.fromJson(Map<String, dynamic> json) => PlanFolder(
    id: asStr(json['id']) ?? '',
    name: asStr(json['name']) ?? '',
    kind: asStr(json['kind']) ?? kindRoutine,
  );
}

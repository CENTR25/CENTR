import '../core/utils/billing_format.dart';

/// The student's own cycle-tracking settings (`menstrual_cycle_settings`).
/// No row = feature off and the one-time prompt not answered yet.
class MenstrualCycleSettings {
  final bool enabled;
  final int? typicalCycleLength;

  /// Set when she answered the one-time home prompt (Sí or Ahora no).
  final DateTime? promptAnsweredAt;

  const MenstrualCycleSettings({
    this.enabled = false,
    this.typicalCycleLength,
    this.promptAnsweredAt,
  });

  static const off = MenstrualCycleSettings();

  factory MenstrualCycleSettings.fromJson(Map<String, dynamic> json) {
    return MenstrualCycleSettings(
      enabled: asBool(json['enabled']),
      typicalCycleLength: asInt(json['typical_cycle_length']),
      promptAnsweredAt: asDate(json['prompt_answered_at']),
    );
  }
}

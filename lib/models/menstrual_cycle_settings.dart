import '../core/utils/billing_format.dart';

/// The student's own cycle-tracking settings (`menstrual_cycle_settings`).
/// No row = feature off and the one-time prompt not answered yet.
class MenstrualCycleSettings {
  final bool enabled;
  final int? typicalCycleLength;

  /// Set when she answered the one-time home prompt (Sí or Ahora no).
  final DateTime? promptAnsweredAt;

  /// Opt-in: her own trainer can read (never edit) the cycle data while
  /// tracking is on. RLS enforces it (add_menstrual_cycle_trainer_sharing.sql).
  final bool shareWithTrainer;

  const MenstrualCycleSettings({
    this.enabled = false,
    this.typicalCycleLength,
    this.promptAnsweredAt,
    this.shareWithTrainer = false,
  });

  static const off = MenstrualCycleSettings();

  factory MenstrualCycleSettings.fromJson(Map<String, dynamic> json) {
    return MenstrualCycleSettings(
      enabled: asBool(json['enabled']),
      typicalCycleLength: asInt(json['typical_cycle_length']),
      promptAnsweredAt: asDate(json['prompt_answered_at']),
      shareWithTrainer: asBool(json['share_with_trainer']),
    );
  }
}

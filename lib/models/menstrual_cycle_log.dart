import '../core/utils/billing_format.dart';

/// Contraceptive methods (value = DB key, label = UI copy).
const kContraceptiveMethods = <String, String>{
  'none': 'Ninguno',
  'pill': 'Pastillas',
  'hormonal_iud': 'DIU hormonal',
  'copper_iud': 'DIU de cobre',
  'patch': 'Parche',
  'other': 'Otro',
};

/// Mood options (value = DB key).
const kCycleMoods = <String, ({String emoji, String label})>{
  'happy': (emoji: '😊', label: 'Feliz'),
  'calm': (emoji: '😌', label: 'Tranquila'),
  'energetic': (emoji: '💪', label: 'Con energía'),
  'tired': (emoji: '😴', label: 'Cansada'),
  'sensitive': (emoji: '🥹', label: 'Sensible'),
  'sad': (emoji: '😢', label: 'Triste'),
  'anxious': (emoji: '😰', label: 'Ansiosa'),
  'irritable': (emoji: '😠', label: 'Irritable'),
};

/// Symptom options (value = DB key).
const kCycleSymptoms = <String, String>{
  'bloating': 'Hinchazón',
  'cramps': 'Cólicos',
  'headache': 'Dolor de cabeza',
  'fatigue': 'Fatiga',
  'breast_tenderness': 'Sensibilidad en los pechos',
  'back_pain': 'Dolor de espalda',
  'nausea': 'Náuseas',
  'acne': 'Acné',
  'cravings': 'Antojos',
  'insomnia': 'Insomnio',
  'emotional': 'Emocional',
  'low_libido': 'Bajo deseo',
};

/// One day's mood + symptoms (row of `menstrual_cycle_daily_logs`). Owner-only:
/// never shared with trainers, even when she shares her period dates.
class MenstrualCycleLog {
  final DateTime date; // calendar date (local midnight)
  final String? mood;
  final List<String> symptoms;

  const MenstrualCycleLog({
    required this.date,
    this.mood,
    this.symptoms = const [],
  });

  factory MenstrualCycleLog.fromJson(Map<String, dynamic> json) {
    final d = DateTime.tryParse(asStr(json['log_date']) ?? '');
    final raw = json['symptoms'];
    return MenstrualCycleLog(
      date: d == null ? DateTime(1970) : DateTime(d.year, d.month, d.day),
      mood: asStr(json['mood']),
      symptoms: raw is List
          ? raw.map((e) => e.toString()).toList()
          : const <String>[],
    );
  }
}

/// Pure helpers for the structured cardio fields on `athletes`
/// (cardio_activity / cardio_duration / cardio_level / cardio_timing).
///
/// Storage conventions (no extra "other" columns):
/// - `cardio_duration` is text holding only digits (minutes). Legacy rows may
///   hold free text such as "30 min"; readers must tolerate it.
/// - `cardio_activity` holds a preset name ([cardioActivities]) or, for
///   "Otro", the custom text itself.
/// - `cardio_timing` holds a preset key ([CardioTiming]) or, for "Otro",
///   the custom text itself.
library;

const cardioActivities = [
  'Escaladora',
  'Cinta',
  'Bici',
  'Elíptica',
  'Caminata',
];

/// A cardio_activity value that is not one of the presets = custom ("Otro").
bool isCustomCardioActivity(String? activity) =>
    activity != null &&
    activity.trim().isNotEmpty &&
    !cardioActivities.contains(activity);

/// Preset keys stored in `athletes.cardio_timing`.
class CardioTiming {
  static const pre = 'pre_entreno';
  static const post = 'post_entreno';
  static const fasted = 'en_ayunas';

  /// (key, label) in display order.
  static const presets = [
    (pre, 'Pre-Entrenamiento'),
    (post, 'Post-Entrenamiento'),
    (fasted, 'En ayunas'),
  ];

  static bool isPreset(String? value) =>
      presets.any((p) => p.$1 == value);

  /// A non-empty value that is not a preset key = custom ("Otro") text.
  static bool isCustom(String? value) =>
      value != null && value.trim().isNotEmpty && !isPreset(value);

  /// Human label for a stored value (preset label or the custom text);
  /// null when empty.
  static String? label(String? value) {
    final v = value?.trim();
    if (v == null || v.isEmpty) return null;
    for (final p in presets) {
      if (p.$1 == v) return p.$2;
    }
    return v;
  }
}

/// Display label for a stored duration: "11" -> "11 min"; values that already
/// contain text ("30 min", "media hora") are returned as-is; empty -> null.
String? cardioDurationLabel(String? duration) {
  final d = duration?.trim();
  if (d == null || d.isEmpty) return null;
  return RegExp(r'^\d+$').hasMatch(d) ? '$d min' : d;
}

/// Digits to pre-fill the numeric minutes field with: the first run of digits
/// of a (possibly legacy free-text) value, or '' when there is none.
String cardioDurationDigits(String? duration) =>
    RegExp(r'\d+').firstMatch(duration ?? '')?.group(0) ?? '';

/// One-line summary used for cardio_description and the trainer rows.
String cardioSummary({String? activity, String? duration, String? level}) {
  final dur = cardioDurationLabel(duration);
  final lvl = level?.trim();
  return [
    if (activity != null && activity.trim().isNotEmpty) activity.trim(),
    if (dur != null) dur,
    if (lvl != null && lvl.isNotEmpty) 'Nivel $lvl',
  ].join(' · ');
}

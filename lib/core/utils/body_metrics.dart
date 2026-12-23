const kInvalidHeightMessage =
    'Revisá la altura: tiene que estar en centímetros, por ejemplo 165.';

/// Reads a typed body weight in kg ("59,8", "59.800"). Null when it isn't a
/// plausible weight, e.g. grams.
double? parseWeightKg(String raw) => _inRange(_parse(raw), 20, 400);

/// Reads a typed height in cm. Metres ("1,65") are converted, since people
/// answer either way. Null when it isn't a plausible height.
double? parseHeightCm(String raw) {
  final value = _parse(raw);
  final cm = value != null && value < 3 ? value * 100 : value;
  return _inRange(cm, 100, 250);
}

/// "59.80" -> "59.8", "165.0" -> "165".
String formatMetric(double value) =>
    value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

double? _parse(String raw) =>
    double.tryParse(raw.trim().replaceAll(',', '.'));

double? _inRange(double? value, double min, double max) =>
    value != null && value >= min && value <= max ? value : null;

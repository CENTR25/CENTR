/// Calorie + macro math for meal plan options (`meal_plan_items` rows).
///
/// An option stores `calories` (int) and `macros` jsonb shaped
/// `{p, c, f, items?: [{name, qty, kcal, p, c, f}], notes?}`. Older rows may
/// carry only `calories`, or `items` without the summed p/c/f.
class MacroTotals {
  final int kcal;
  final double p;
  final double c;
  final double f;

  const MacroTotals({this.kcal = 0, this.p = 0, this.c = 0, this.f = 0});

  static const zero = MacroTotals();

  bool get hasMacros => p > 0 || c > 0 || f > 0;

  MacroTotals operator +(MacroTotals o) =>
      MacroTotals(kcal: kcal + o.kcal, p: p + o.p, c: c + o.c, f: f + o.f);
}

double _n(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// 12.0 → "12", 12.34 → "12.3".
String fmtGrams(double v) {
  final r = (v * 10).roundToDouble() / 10;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
}

/// Totals for one option. Explicit summed values win; otherwise the food
/// lines in `macros.items` are summed.
MacroTotals optionMacros(Map<String, dynamic> item) {
  final macros = item['macros'];
  final lines = macros is Map && macros['items'] is List
      ? (macros['items'] as List).whereType<Map>().toList()
      : const <Map>[];
  double sumLines(String k) => lines.fold<double>(0, (s, l) => s + _n(l[k]));

  final cal = item['calories'];
  final kcal = cal is num
      ? cal.round()
      : sumLines('kcal').round();
  double pick(String k) {
    if (macros is Map && macros[k] != null) return _n(macros[k]);
    return sumLines(k);
  }

  return MacroTotals(kcal: kcal, p: pick('p'), c: pick('c'), f: pick('f'));
}

/// A day's total, counting ONE option per meal slot (the first, i.e. "Op 1"):
/// options within a slot are alternatives the student chooses between, so
/// adding them all up would overstate the day.
MacroTotals dayTotals(Map<String, List<Map<String, dynamic>>> bySlot) {
  var total = MacroTotals.zero;
  for (final options in bySlot.values) {
    if (options.isEmpty) continue;
    total = total + optionMacros(options.first);
  }
  return total;
}

/// "P 20 · C 35.5 · G 8 g", or empty when there are no macros.
String macrosLabel(MacroTotals t) => t.hasMacros
    ? 'P ${fmtGrams(t.p)} · C ${fmtGrams(t.c)} · G ${fmtGrams(t.f)} g'
    : '';

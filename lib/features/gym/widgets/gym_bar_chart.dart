import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/theme_redesign.dart';

/// Single-series column chart for the gym dashboard (dataviz rules): one hue,
/// thin columns with a 4px rounded top and square baseline, hairline solid
/// grid, recessive axis text, tap tooltip on every column, and only the peak
/// value labeled directly. The card title names the series (no legend).
class GymBarChart extends StatelessWidget {
  final List<int> values;

  /// Axis label for index i, or null to skip that tick (keeps labels sparse).
  final String? Function(int i) axisLabel;

  /// Tooltip text for index i, e.g. "Lun 3 dic · 4 entrenamientos".
  final String Function(int i) tooltip;
  final double height;

  const GymBarChart({
    super.key,
    required this.values,
    required this.axisLabel,
    required this.tooltip,
    this.height = 150,
  });

  static const _bar = RedesignColors.secundario600; // #01B69A, ≥3:1 on navy
  static const _peak = RedesignColors.secundario300;
  static const _ink = RedesignColors.primario300;
  static const _grid = Color(0x1FFFFFFF);

  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<int>(0, math.max);
    final peak = maxV == 0 ? -1 : values.indexOf(maxV);
    final top = _niceMax(maxV);

    return SizedBox(
      height: height,
      child: LayoutBuilder(builder: (context, c) {
        // ≤24px columns, never filling the slot; leftover is air.
        final slot = c.maxWidth / math.max(values.length, 1);
        final width = math.min(24.0, math.max(3.0, slot * 0.6));
        return BarChart(
          BarChartData(
            maxY: top.toDouble(),
            minY: 0,
            alignment: BarChartAlignment.spaceAround,
            borderData: FlBorderData(
              show: true,
              border: const Border(bottom: BorderSide(color: _grid)),
            ),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: math.max(1, top / 2).toDouble(),
              getDrawingHorizontalLine: (_) =>
                  const FlLine(color: _grid, strokeWidth: 1),
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 26,
                  interval: math.max(1, top / 2).toDouble(),
                  getTitlesWidget: (v, meta) => Text(
                    v.toInt().toString(),
                    style: const TextStyle(color: _ink, fontSize: 10),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 20,
                  getTitlesWidget: (v, meta) {
                    final label = axisLabel(v.toInt());
                    if (label == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(label,
                          style: const TextStyle(color: _ink, fontSize: 10)),
                    );
                  },
                ),
              ),
            ),
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => RedesignColors.primario800,
                tooltipRoundedRadius: 10,
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipItem: (group, _, __, ___) => BarTooltipItem(
                  tooltip(group.x),
                  const TextStyle(
                      color: RedesignColors.primario50,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
            barGroups: [
              for (var i = 0; i < values.length; i++)
                BarChartGroupData(
                  x: i,
                  barRods: [
                    BarChartRodData(
                      toY: values[i].toDouble(),
                      width: width,
                      color: i == peak ? _peak : _bar,
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4)),
                    ),
                  ],
                ),
            ],
          ),
        );
      }),
    );
  }

  /// Clean axis top: next even number ≥ max (min 2).
  static int _niceMax(int maxV) {
    if (maxV <= 2) return 2;
    if (maxV <= 10) return maxV.isEven ? maxV : maxV + 1;
    final step = math.pow(10, (math.log(maxV) / math.ln10).floor()).toInt();
    return ((maxV / step).ceil() * step);
  }
}

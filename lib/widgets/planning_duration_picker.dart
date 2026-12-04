import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/theme_redesign.dart';
import '../core/utils/planning.dart';

/// Planning-block length: Sin fin / Semanal / Mensual / Bimestral /
/// Trimestral / Otra (N semanas). [value] null = open-ended routine.
/// With [onPickDates] it also offers "Fechas" (explicit start + end dates);
/// [datesSelected] marks that pill as the active choice.
/// Without [onPickDates] it offers "Fecha de fin" instead: pick an end date
/// and it becomes the number of weeks counted from [start] (default today).
class PlanningDurationPicker extends StatefulWidget {
  final int? value;
  final ValueChanged<int?> onChanged;
  final VoidCallback? onPickDates;
  final bool datesSelected;
  final DateTime? start;

  const PlanningDurationPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.onPickDates,
    this.datesSelected = false,
    this.start,
  });

  @override
  State<PlanningDurationPicker> createState() => _PlanningDurationPickerState();
}

class _PlanningDurationPickerState extends State<PlanningDurationPicker> {
  static bool _isPreset(int? w) => planningPresets.any((p) => p.$2 == w);

  // Not `late`: a lazy controller would first read `_custom` after tapping
  // "Otra" (already true, value still null) and show the text "null".
  late bool _custom = widget.value != null && !_isPreset(widget.value);
  late final TextEditingController _ctrl = TextEditingController(
      text: widget.value != null && !_isPreset(widget.value)
          ? '${widget.value}'
          : '');

  DateTime get _start => dateOnly(widget.start ?? DateTime.now());

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Future<void> _pickEnd() async {
    final start = _start;
    final current = widget.value;
    final picked = await showDatePicker(
      context: context,
      initialDate: planningEnd(start, current ?? 4),
      firstDate: start,
      lastDate: planningEnd(start, 104),
      helpText: 'Fecha de finalización',
    );
    if (picked == null || !mounted) return;
    final weeks = planningWeeks(start, picked).clamp(1, 104);
    setState(() {
      _custom = !_isPreset(weeks);
      _ctrl.text = _custom ? '$weeks' : '';
    });
    widget.onChanged(weeks);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _pill(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? RedesignColors.secundario300
              : RedesignColors.secundario300.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
          border: Border.all(
            color: RedesignColors.secundario300
                .withValues(alpha: selected ? 1 : 0.4),
            width: 0.5,
          ),
        ),
        child: Text(
          label,
          style: RedesignType.buttonSm.copyWith(
            color: selected
                ? RedesignColors.secundario900
                : RedesignColors.secundario300,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, weeks) in planningPresets)
              _pill(label,
                  !widget.datesSelected && !_custom && widget.value == weeks,
                  () {
                setState(() => _custom = false);
                widget.onChanged(weeks);
              }),
            _pill('Otra', !widget.datesSelected && _custom, () {
              setState(() => _custom = true);
              widget.onChanged(int.tryParse(_ctrl.text));
            }),
            if (widget.onPickDates != null)
              // No state change here: a cancelled date picker keeps the
              // previous choice.
              _pill('Fechas', widget.datesSelected, widget.onPickDates!)
            else
              GestureDetector(
                onTap: _pickEnd,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius:
                        BorderRadius.circular(RedesignRadius.buttonSm),
                    border: Border.all(
                      color: RedesignColors.secundario300
                          .withValues(alpha: 0.4),
                      width: 0.5,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.event_rounded,
                          size: 16, color: RedesignColors.secundario300),
                      const SizedBox(width: 6),
                      Text(
                        'Fecha de fin',
                        style: RedesignType.buttonSm.copyWith(
                          color: RedesignColors.secundario300,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        // Templates have no start date yet: preview the end from today.
        if (widget.onPickDates == null &&
            widget.start == null &&
            widget.value != null) ...[
          const SizedBox(height: 8),
          Text(
            'Si empieza hoy, termina el '
            '${_fmt(planningEnd(_start, widget.value!))}',
            style: RedesignType.label
                .copyWith(color: RedesignColors.primario300),
          ),
        ],
        if (_custom && !widget.datesSelected) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: 160,
            child: TextField(
              controller: _ctrl,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              style: const TextStyle(color: RedesignColors.primario50),
              decoration: const InputDecoration(
                isDense: true,
                suffixText: 'semanas',
              ),
              onChanged: (t) {
                final n = int.tryParse(t);
                widget.onChanged(n != null && n >= 1 && n <= 104 ? n : null);
              },
            ),
          ),
        ],
      ],
    );
  }
}

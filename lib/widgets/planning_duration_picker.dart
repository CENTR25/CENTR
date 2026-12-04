import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/theme_redesign.dart';
import '../core/utils/planning.dart';

/// Planning-block length: Sin fin / Semanal / Mensual / Bimestral /
/// Trimestral / Otra (N semanas). [value] null = open-ended routine.
/// With [onPickDates] it also offers "Fechas" (explicit start + end dates);
/// [datesSelected] marks that pill as the active choice.
class PlanningDurationPicker extends StatefulWidget {
  final int? value;
  final ValueChanged<int?> onChanged;
  final VoidCallback? onPickDates;
  final bool datesSelected;

  const PlanningDurationPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.onPickDates,
    this.datesSelected = false,
  });

  @override
  State<PlanningDurationPicker> createState() => _PlanningDurationPickerState();
}

class _PlanningDurationPickerState extends State<PlanningDurationPicker> {
  late bool _custom = widget.value != null &&
      !planningPresets.any((p) => p.$2 == widget.value);
  late final _ctrl = TextEditingController(
      text: _custom ? '${widget.value}' : '');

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
              _pill('Fechas', widget.datesSelected, widget.onPickDates!),
          ],
        ),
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

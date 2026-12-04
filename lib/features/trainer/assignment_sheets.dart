import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/theme_redesign.dart';
import '../../core/utils/planning.dart';
import '../../widgets/planning_duration_picker.dart';
import '../../services/trainer_service.dart';
import 'student_detail_screen.dart';

// ==================== ASSIGN ROUTINE SHEET ====================

class AssignRoutineSheet extends ConsumerStatefulWidget {
  final String studentId;

  /// Prefilled start date. A future start schedules the routine as the next
  /// phase: the current block keeps running until then.
  final DateTime? initialStart;

  const AssignRoutineSheet({
    super.key,
    required this.studentId,
    this.initialStart,
  });

  @override
  ConsumerState<AssignRoutineSheet> createState() => _AssignRoutineSheetState();
}

class _AssignRoutineSheetState extends ConsumerState<AssignRoutineSheet> {
  String? _selectedRoutineId;
  late DateTime _startDate = dateOnly(widget.initialStart ?? DateTime.now());

  bool get _isScheduled => _startDate.isAfter(dateOnly(DateTime.now()));
  // Planning-block length in weeks (null = open-ended); prefilled from the
  // routine's default_duration_weeks when a routine is picked.
  int? _weeks;
  // Explicit end date from the "Fechas" option; overrides [_weeks].
  DateTime? _customEnd;
  bool _isLoading = false;

  DateTime? get _endDate => _customEnd ??
      (_weeks == null ? null : planningEnd(_startDate, _weeks!));

  /// "Fechas": pick the block's start and end dates directly.
  Future<void> _pickRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 90)),
      lastDate: now.add(const Duration(days: 730)),
      initialDateRange: DateTimeRange(
        start: _startDate,
        end: _endDate ?? planningEnd(_startDate, 4),
      ),
      helpText: 'Inicio y fin de la planificación',
      saveText: 'Listo',
    );
    if (range == null) return;
    setState(() {
      _startDate = dateOnly(range.start);
      _customEnd = dateOnly(range.end);
    });
  }

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime.now().subtract(const Duration(days: 90)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null) return;
    setState(() {
      _startDate = dateOnly(picked);
      // Keep an explicit end valid if the new start passes it.
      if (_customEnd != null && _customEnd!.isBefore(_startDate)) {
        _customEnd = null;
      }
    });
  }

  Widget _planningSection() {
    final end = _endDate;
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
              color: RedesignColors.secundario300.withValues(alpha: 0.2)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Planificación',
                    style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                        fontWeight: FontWeight.w700)),
              ),
              TextButton.icon(
                onPressed: _pickStart,
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text('Inicio ${_fmt(_startDate)}'),
              ),
            ],
          ),
          PlanningDurationPicker(
            // Re-key on routine change so the custom field resets.
            key: ValueKey(_selectedRoutineId),
            value: _weeks,
            onChanged: (w) => setState(() {
              _weeks = w;
              _customEnd = null;
            }),
            onPickDates: _pickRange,
            datesSelected: _customEnd != null,
          ),
          const SizedBox(height: 8),
          Text(
            end == null
                ? 'Sin fecha de fin: la rutina queda asignada indefinidamente.'
                : '${weeksLabel(planningWeeks(_startDate, end))} · '
                    'del ${_fmt(_startDate)} al ${_fmt(end)}',
            style: RedesignType.label
                .copyWith(color: RedesignColors.primario300),
          ),
          if (_isScheduled) ...[
            const SizedBox(height: 4),
            Text(
              'Se activa el ${_fmt(_startDate)}. Hasta entonces el alumno '
              'sigue con su rutina actual.',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.secundario300),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final routinesAsync = ref.watch(myRoutinesProvider);

    return _AssignSheetShell(
      title: widget.initialStart != null
          ? 'Programar siguiente bloque'
          : 'Asignar rutina',
      subtitle: widget.initialStart != null
          ? 'Elegí la rutina de la próxima fase'
          : 'Elegí la rutina para este alumno',
      actionLabel: 'Guardar',
      isLoading: _isLoading,
      canSubmit: _selectedRoutineId != null,
      onSubmit: _assignRoutine,
      child: routinesAsync.when(
        data: (routines) {
          if (routines.isEmpty) {
            return const _AssignEmpty(text: 'No tienes rutinas creadas.');
          }
          return Column(
            children: [
              Expanded(
                child: RadioGroup<String>(
            groupValue: _selectedRoutineId,
            onChanged: (val) => setState(() {
              _selectedRoutineId = val;
              final r = routines.firstWhere((r) => r['id'] == val,
                  orElse: () => const {});
              _weeks = (r['default_duration_weeks'] as num?)?.toInt();
              _customEnd = null;
            }),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              itemCount: routines.length,
              itemBuilder: (context, index) {
                final routine = routines[index];
                return _AssignItemCard(
                  value: routine['id'] as String,
                  title: routine['title'] ?? 'Rutina',
                  subtitle: routine['objective'] ?? '',
                  selected: _selectedRoutineId == routine['id'],
                );
              },
            ),
                ),
              ),
              if (_selectedRoutineId != null) _planningSection(),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _AssignEmpty(text: 'Error: $e'),
      ),
    );
  }

  Future<void> _assignRoutine() async {
    if (_selectedRoutineId == null) return;

    setState(() => _isLoading = true);

    try {
      final service = ref.read(trainerServiceProvider);
      await service.assignRoutineToStudent(
        athleteId: widget.studentId,
        routineId: _selectedRoutineId!,
        startDate: _startDate,
        endDate: _endDate,
      );

      // Invalidate student detail provider to refresh info
      ref.invalidate(studentDetailProvider(widget.studentId));
      ref.invalidate(athletePlanningsProvider(widget.studentId));
      ref.invalidate(trainerPlanningsProvider);
      ref.invalidate(myStudentsProvider);

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isScheduled
                ? 'Bloque programado desde el ${_fmt(_startDate)}'
                : 'Rutina asignada correctamente'),
            backgroundColor: RedesignColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: RedesignColors.danger,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}

// ==================== ASSIGN MEAL PLAN SHEET ====================

class AssignMealPlanSheet extends ConsumerStatefulWidget {
  final String studentId;

  const AssignMealPlanSheet({super.key, required this.studentId});

  @override
  ConsumerState<AssignMealPlanSheet> createState() =>
      _AssignMealPlanSheetState();
}

class _AssignMealPlanSheetState extends ConsumerState<AssignMealPlanSheet> {
  String? _selectedMealPlanId;
  final DateTime _startDate = DateTime.now();
  DateTime? _endDate;
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    final mealPlansAsync = ref.watch(myMealPlansProvider);

    return _AssignSheetShell(
      title: 'Asignar plan',
      subtitle: 'Elegí el plan de alimentación',
      actionLabel: 'Guardar',
      isLoading: _isLoading,
      canSubmit: _selectedMealPlanId != null,
      onSubmit: _assignMealPlan,
      child: mealPlansAsync.when(
        data: (plans) {
          if (plans.isEmpty) {
            return const _AssignEmpty(text: 'No tienes planes creados.');
          }
          return RadioGroup<String>(
            groupValue: _selectedMealPlanId,
            onChanged: (val) => setState(() => _selectedMealPlanId = val),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              itemCount: plans.length,
              itemBuilder: (context, index) {
                final plan = plans[index];
                return _AssignItemCard(
                  value: plan['id'] as String,
                  title: plan['title'] ?? 'Plan',
                  subtitle: plan['objective'] ?? '',
                  selected: _selectedMealPlanId == plan['id'],
                );
              },
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _AssignEmpty(text: 'Error: $e'),
      ),
    );
  }

  Future<void> _assignMealPlan() async {
    if (_selectedMealPlanId == null) return;

    setState(() => _isLoading = true);

    try {
      final service = ref.read(trainerServiceProvider);
      await service.assignMealPlanToStudent(
        athleteId: widget.studentId,
        mealPlanId: _selectedMealPlanId!,
        startDate: _startDate,
        endDate: _endDate,
      );

      // Invalidate student detail provider to refresh info
      ref.invalidate(studentDetailProvider(widget.studentId));

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Plan asignado correctamente'),
            backgroundColor: RedesignColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: RedesignColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}

// ==================== SHARED PIECES ====================

/// Navy→teal gradient picker sheet: handle, title/subtitle + close, a scrollable
/// selection list, and a bottom mint action button.
class _AssignSheetShell extends StatelessWidget {
  final String title;
  final String subtitle;
  final String actionLabel;
  final bool isLoading;
  final bool canSubmit;
  final VoidCallback onSubmit;
  final Widget child;

  const _AssignSheetShell({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.isLoading,
    required this.canSubmit,
    required this.onSubmit,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.8,
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              RedesignColors.primario900,
              RedesignColors.secundario900,
            ],
          ),
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: RedesignColors.primario50.withValues(alpha: 0.30),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 14, 16, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: RedesignType.headingMd.copyWith(
                              color: RedesignColors.primario50,
                              fontSize: 24,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario300),
                          ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.of(context).maybePop(),
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded,
                            color: RedesignColors.primario300, size: 24),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: child),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: (isLoading || !canSubmit) ? null : onSubmit,
                    child: isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: RedesignColors.onActionPrimary,
                            ),
                          )
                        : Text(actionLabel),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AssignItemCard extends StatelessWidget {
  final String value;
  final String title;
  final String subtitle;
  final bool selected;

  const _AssignItemCard({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: RedesignColors.surface,
        borderRadius: BorderRadius.circular(RedesignRadius.card),
        border: Border.all(
          color: selected
              ? RedesignColors.secundario300
              : RedesignColors.secundario300.withValues(alpha: 0.18),
          width: selected ? 1.2 : 1,
        ),
      ),
      child: RadioListTile<String>(
        value: value,
        title: Text(
          title,
          style: RedesignType.bodySm.copyWith(
            color: RedesignColors.primario50,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
        subtitle: subtitle.isEmpty
            ? null
            : Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: RedesignType.label
                    .copyWith(color: RedesignColors.primario300),
              ),
        secondary: selected
            ? const Icon(Icons.check_circle_rounded,
                color: RedesignColors.actionPrimary)
            : null,
        activeColor: RedesignColors.actionPrimary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(RedesignRadius.card),
        ),
      ),
    );
  }
}

class _AssignEmpty extends StatelessWidget {
  final String text;

  const _AssignEmpty({required this.text});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: RedesignType.bodySm.copyWith(color: RedesignColors.primario300),
        ),
      ),
    );
  }
}

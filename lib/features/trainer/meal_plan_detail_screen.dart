import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/theme/theme_redesign.dart';
import '../../core/constants/meal_times.dart';
import '../../core/utils/meal_macros.dart';
import '../../services/trainer_service.dart';
import '../../services/storage_service.dart';
import '../../widgets/collapsible_note_text.dart';
import '../shared/redesign_toast.dart';
import 'banco_alimentos_screen.dart';
import 'food_edit_sheet.dart' show confirmDestructive;
import 'nuevo_plan_screen.dart';
import 'student_detail_screen.dart' show studentDetailProvider;

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

final mealPlanDetailProvider =
    FutureProvider.family<Map<String, dynamic>?, String>((ref, planId) async {
  final service = ref.watch(trainerServiceProvider);
  return service.getMealPlan(planId);
});

// ---------------------------------------------------------------------------
// MealPlanDetailScreen
// ---------------------------------------------------------------------------

class MealPlanDetailScreen extends ConsumerStatefulWidget {
  final String planId;
  final String planName;
  /// Set when opened in a student context. Triggers copy-on-edit logic.
  final String? athleteId;
  final String? studentName;

  const MealPlanDetailScreen({
    super.key,
    required this.planId,
    required this.planName,
    this.athleteId,
    this.studentName,
  });

  @override
  ConsumerState<MealPlanDetailScreen> createState() =>
      _MealPlanDetailScreenState();
}

class _MealPlanDetailScreenState extends ConsumerState<MealPlanDetailScreen> {
  int _currentDay = 1;

  // How many days to show. Null = derive from the data (max day with meals).
  // The "+" pill bumps this (after persisting meal_plans.days) so the new empty
  // day shows immediately, before the plan provider refreshes.
  int? _dayCountOverride;

  // After personalizing, we work on the COPY's id.
  late String _activePlanId;

  @override
  void initState() {
    super.initState();
    _activePlanId = widget.planId;
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  List<int> _distinctDays(List items) {
    final days = <int>{};
    for (final item in items) {
      final d = item['day_number'];
      if (d is int) days.add(d);
    }
    final sorted = days.toList()..sort();
    return sorted.isEmpty ? [1] : sorted;
  }

  Map<String, List<Map<String, dynamic>>> _groupByTime(
      Map<String, dynamic> plan, List items, int dayNum) {
    final slots = mealSlotsOf(plan, items);
    final dayItems = items
        .where((i) => i['day_number'] == dayNum)
        .map((i) => Map<String, dynamic>.from(i as Map))
        .toList();

    dayItems.sort((a, b) {
      final ao = mealSlotIndex(slots, a['time_of_day'] as String?);
      final bo = mealSlotIndex(slots, b['time_of_day'] as String?);
      final oc = ao.compareTo(bo);
      if (oc != 0) return oc;
      final ai =
          (a['order_index'] as int?) ?? (a['sort_order'] as int?) ?? 0;
      final bi =
          (b['order_index'] as int?) ?? (b['sort_order'] as int?) ?? 0;
      return ai.compareTo(bi);
    });

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final item in dayItems) {
      final time = (item['time_of_day'] as String?) ?? 'breakfast';
      grouped.putIfAbsent(time, () => []).add(item);
    }
    return grouped;
  }

  // ── Copy-on-edit gate ──────────────────────────────────────────────────────
  //
  // When in student context and the plan is a shared TEMPLATE (cloned_from == null),
  // ask the trainer before the first edit whether to personalise or update the
  // template in place.
  // Returns true if the edit should proceed; mutates _activePlanId if a copy
  // was created.

  Future<bool> _checkEditGate(
      BuildContext context, Map<String, dynamic> plan) async {
    // No student context or already a copy → edit directly
    if (widget.athleteId == null) return true;
    if (plan['cloned_from'] != null) return true;
    if (_activePlanId != widget.planId) return true; // already personalized

    // It's a shared template in student context → show the sheet
    final result = await _showWhereToApplySheet(context, plan);
    return result == true;
  }

  /// [item] as it exists in the plan being edited. If the gate just made a
  /// personalized copy, [item] still belongs to the template, so return the
  /// copy's option that was cloned from it (by cloned_from_item key).
  Future<Map<String, dynamic>?> _itemInActivePlan(
      Map<String, dynamic> plan, Map<String, dynamic> item) async {
    if (_activePlanId == plan['id']) return item;
    final copy =
        await ref.read(trainerServiceProvider).getMealPlan(_activePlanId);
    for (final i in (copy?['meal_plan_items'] as List? ?? const [])) {
      if (i is Map && i['cloned_from_item'] == item['id']) {
        return Map<String, dynamic>.from(i);
      }
    }
    return null;
  }

  // Returns true to proceed, false/null to cancel.
  Future<bool?> _showWhereToApplySheet(
      BuildContext context, Map<String, dynamic> plan) async {
    final title = (plan['title'] as String?) ?? 'Plan';
    final name = widget.studentName ?? 'este alumno';

    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WhereToApplySheet(
        planTitle: title,
        studentName: name,
        onPersonalize: () async {
          Navigator.pop(context, true); // close sheet first
          // Perform personalization
          try {
            final newId = await ref
                .read(trainerServiceProvider)
                .personalizeMealPlanForStudent(
                  athleteId: widget.athleteId!,
                  mealPlanId: widget.planId,
                  newTitle: '$title — $name',
                );
            if (mounted) {
              setState(() => _activePlanId = newId);
              ref.invalidate(mealPlanDetailProvider(newId));
              ref.invalidate(studentDetailProvider(widget.athleteId!));
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text('Error al personalizar: $e'),
                    backgroundColor: RedesignColors.danger),
              );
            }
          }
        },
        onUpdateTemplate: () => Navigator.pop(context, true),
      ),
    );
  }

  Future<void> _editPlan(
      BuildContext context, Map<String, dynamic> plan) async {
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    // After personalizing, edit the COPY (fresh fetch, same shape).
    var target = plan;
    if (_activePlanId != plan['id']) {
      final fresh =
          await ref.read(trainerServiceProvider).getMealPlan(_activePlanId);
      if (fresh == null || !context.mounted) return;
      target = fresh;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => NuevoPlanScreen(editPlan: target)),
    );
    if (saved == true) {
      ref.invalidate(mealPlanDetailProvider(_activePlanId));
      ref.invalidate(myMealPlansProvider);
      if (context.mounted) {
        showRedesignToast(context, title: '¡Plan actualizado!');
      }
    }
  }

  // ── Add day / clear meals ──────────────────────────────────────────────────

  /// "+" pill: persist the new day count on the plan so an empty day survives
  /// leaving the screen, then show it.
  Future<void> _addDay(
      BuildContext context, Map<String, dynamic> plan, int dayCount) async {
    if (dayCount >= kMaxPlanDays) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Máximo $kMaxPlanDays días por plan.'),
            backgroundColor: RedesignColors.danger),
      );
      return;
    }
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    try {
      await ref
          .read(trainerServiceProvider)
          .setMealPlanDays(_activePlanId, dayCount + 1);
      ref.invalidate(mealPlanDetailProvider(_activePlanId));
      ref.invalidate(myMealPlansProvider);
      if (!mounted) return;
      setState(() {
        _dayCountOverride = dayCount + 1;
        _currentDay = dayCount + 1;
      });
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('No se pudo agregar el día: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    }
  }

  /// "Limpiar comidas": delete every meal of the currently selected day after
  /// a confirmation. Other days, the day itself and the slots stay.
  Future<void> _clearDayMeals(
      BuildContext context, Map<String, dynamic> plan) async {
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    final day = _currentDay;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario900,
          title: Text('¿Limpiar las comidas del Día $day?',
              style: const TextStyle(color: RedesignColors.primario50)),
          content: Text(
              'Se borran todas las comidas del Día $day. '
              'Los demás días y los momentos del plan se mantienen. '
              'Esta acción no se puede deshacer.',
              style: const TextStyle(color: RedesignColors.primario300)),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: RedesignColors.primario300,
                  minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: RedesignColors.peligro400,
                  minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Borrar Día $day'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      // After personalizing, this is the student's copy, never the template.
      await ref.read(trainerServiceProvider).clearMealPlanItems(_activePlanId, dayNumber: day);
      ref.invalidate(mealPlanDetailProvider(_activePlanId));
      ref.invalidate(myMealPlansProvider);
      if (context.mounted) {
        showRedesignToast(context,
            title: 'Comidas del Día $day eliminadas', icon: Icons.delete_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    }
  }

  // ── Sheet launchers ────────────────────────────────────────────────────────

  void _showAddMealSheet(
      BuildContext context, Map<String, dynamic> plan, int day, String time) {
    _checkEditGate(context, plan).then((allowed) {
      if (!allowed || !context.mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _NuevaComidaSheet(
          planId: _activePlanId,
          slots: mealSlotsOf(plan, (plan['meal_plan_items'] as List?)),
          dayNumber: day,
          initialTime: time,
          onSaved: () {
            ref.invalidate(mealPlanDetailProvider(_activePlanId));
            ref.invalidate(myMealPlansProvider);
          },
        ),
      );
    });
  }

  void _showEditMealSheet(BuildContext context, Map<String, dynamic> plan,
      Map<String, dynamic> item) {
    _checkEditGate(context, plan).then((allowed) async {
      if (!allowed || !context.mounted) return;
      // After personalizing, edit the student's copy of this option.
      final target = await _itemInActivePlan(plan, item);
      if (target == null || !context.mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _NuevaComidaSheet(
          planId: _activePlanId,
          slots: mealSlotsOf(plan, (plan['meal_plan_items'] as List?)),
          dayNumber: (target['day_number'] as int?) ?? 1,
          initialTime:
              (target['time_of_day'] as String?) ?? 'breakfast',
          editItem: target,
          onSaved: () {
            ref.invalidate(mealPlanDetailProvider(_activePlanId));
            ref.invalidate(myMealPlansProvider);
          },
        ),
      );
    });
  }

  Future<void> _copyItem(BuildContext context, Map<String, dynamic> plan,
      Map<String, dynamic> item, List<int> days) async {
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    final from = (item['day_number'] as int?) ?? _currentDay;
    final targets = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CopyToDaysSheet(
        plan: plan,
        days: days,
        fromDay: from,
        mealTitle: (item['meal_title'] as String?) ?? 'Comida',
      ),
    );
    if (targets == null || targets.isEmpty || !context.mounted) return;
    try {
      // The gate may have swapped in a personalized copy: copy into THAT plan.
      await ref.read(trainerServiceProvider).copyMealPlanItemToDays(
          {...item, 'meal_plan_id': _activePlanId}, targets);
      ref.invalidate(mealPlanDetailProvider(_activePlanId));
      ref.invalidate(myMealPlansProvider);
      if (context.mounted) {
        showRedesignToast(context,
            title: 'Comida copiada',
            subtitle: '${targets.length} '
                '${targets.length == 1 ? 'día' : 'días'}',
            icon: Icons.copy_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    }
  }

  Future<void> _deleteItem(BuildContext context, Map<String, dynamic> plan,
      Map<String, dynamic> item) async {
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    if (!await confirmDestructive(context, 'Eliminar comida') ||
        !context.mounted) {
      return;
    }
    try {
      // After personalizing, delete the student's copy, never the template's.
      final target = await _itemInActivePlan(plan, item);
      if (target == null) return;
      await ref
          .read(trainerServiceProvider)
          .removeMealPlanItem(target['id'] as String);
      ref.invalidate(mealPlanDetailProvider(_activePlanId));
      ref.invalidate(myMealPlansProvider);
      if (context.mounted) {
        showRedesignToast(context,
            title: 'Comida eliminada', icon: Icons.delete_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    }
  }

  /// Drag a meal option to [toSlot] at [toIndex] (index in that slot's current
  /// list, "insert before"). Handles both reordering inside a slot and moving
  /// across slots; rewrites time_of_day for the moved meal and order_index
  /// 0..n-1 for the destination (and source) slot. Op N numbers follow the
  /// order, so they recalculate on refresh.
  Future<void> _moveMeal(
      BuildContext context,
      Map<String, dynamic> plan,
      Map<String, List<Map<String, dynamic>>> grouped,
      Map<String, dynamic> item,
      String toSlot,
      int toIndex) async {
    final fromSlot = (item['time_of_day'] as String?) ?? 'breakfast';
    final dest = [...(grouped[toSlot] ?? const <Map<String, dynamic>>[])];
    final fromIdx = dest.indexWhere((e) => e['id'] == item['id']);
    if (fromIdx >= 0) {
      // Same slot: removing the item shifts later targets up by one.
      if (toIndex == fromIdx || toIndex == fromIdx + 1) return;
      dest.removeAt(fromIdx);
      if (toIndex > fromIdx) toIndex--;
    }
    final allowed = await _checkEditGate(context, plan);
    if (!allowed || !context.mounted) return;
    try {
      final moved = await _itemInActivePlan(plan, item);
      if (moved == null) return;
      final ordered = <Map<String, dynamic>>[];
      for (final it in dest) {
        final t = await _itemInActivePlan(plan, it);
        if (t == null) return;
        ordered.add(t);
      }
      ordered.insert(toIndex.clamp(0, ordered.length), moved);
      final service = ref.read(trainerServiceProvider);
      for (var i = 0; i < ordered.length; i++) {
        final isMoved = ordered[i]['id'] == moved['id'];
        final updates = <String, dynamic>{
          if (ordered[i]['order_index'] != i) 'order_index': i,
          if (isMoved && fromSlot != toSlot) 'time_of_day': toSlot,
        };
        if (updates.isNotEmpty) {
          await service.updateMealPlanItem(
              ordered[i]['id'] as String, updates);
        }
      }
      if (fromSlot != toSlot) {
        // Close the gap left in the source slot.
        final rest = (grouped[fromSlot] ?? const <Map<String, dynamic>>[])
            .where((e) => e['id'] != item['id'])
            .toList();
        for (var i = 0; i < rest.length; i++) {
          final t = await _itemInActivePlan(plan, rest[i]);
          if (t != null && t['order_index'] != i) {
            await service.updateMealPlanItem(
                t['id'] as String, {'order_index': i});
          }
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Error al mover: $e'),
            backgroundColor: RedesignColors.danger));
      }
    }
    ref.invalidate(mealPlanDetailProvider(_activePlanId));
    ref.invalidate(myMealPlansProvider);
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final planAsync = ref.watch(mealPlanDetailProvider(_activePlanId));

    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded,
                color: RedesignColors.primario50, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
          centerTitle: true,
          actions: [
            if (planAsync.valueOrNull != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TextButton.icon(
                  onPressed: () => _editPlan(context, planAsync.value!),
                  style: TextButton.styleFrom(
                    foregroundColor: RedesignColors.secundario300,
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('Editar plan'),
                ),
              ),
          ],
          title: planAsync.when(
            data: (plan) {
              final title = (plan?['title'] as String?) ?? widget.planName;
              final kcal = plan?['target_calories'] as int?;
              final prefix = widget.studentName != null
                  ? 'Plan de ${widget.studentName}'
                  : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    prefix ?? title,
                    style: const TextStyle(
                      color: RedesignColors.primario50,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Metropolis',
                    ),
                  ),
                  if (kcal != null)
                    Text(
                      '$kcal kcal',
                      style: const TextStyle(
                        color: RedesignColors.primario300,
                        fontSize: 12,
                        fontFamily: 'Metropolis',
                      ),
                    ),
                ],
              );
            },
            loading: () => Text(
              widget.planName,
              style: const TextStyle(
                color: RedesignColors.primario50,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFamily: 'Metropolis',
              ),
            ),
            error: (_, __) => Text(widget.planName),
          ),
        ),
        body: planAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(
                color: RedesignColors.actionPrimary),
          ),
          error: (e, _) => Center(
            child: Text('Error: $e',
                style: const TextStyle(color: RedesignColors.danger)),
          ),
          data: (plan) {
            if (plan == null) {
              return const Center(child: Text('Plan no encontrado'));
            }

            final items = (plan['meal_plan_items'] as List?) ?? [];
            final grouped = _groupByTime(plan, items, _currentDay);
            // Show a CONTIGUOUS run of days (1..N). Base = the plan's stored
            // `days` (from the Nuevo plan flow) or the furthest day with meals,
            // whichever is larger; the "+" pill can extend it further.
            final maxDataDay = _distinctDays(items).last;
            final storedDays = (plan['days'] as int?) ?? 1;
            final planNote = (plan['note'] as String?)?.trim();
            final baseDays = storedDays > maxDataDay ? storedDays : maxDataDay;
            final dayCount =
                (_dayCountOverride ?? baseDays).clamp(baseDays, 999);
            final days = List<int>.generate(dayCount, (i) => i + 1);

            // Keep _currentDay valid after refresh
            if (!days.contains(_currentDay)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _currentDay = days.first);
              });
            }

            final isClone = plan['cloned_from'] != null;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── "Copia personalizada" banner ──────────────────────────
                if (isClone)
                  Padding(
                    padding:
                        const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: RedesignColors.primario600,
                        borderRadius:
                            BorderRadius.circular(RedesignRadius.banner),
                        border: Border.all(
                          color: RedesignColors.secundario300
                              .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.copy_rounded,
                              color: RedesignColors.secundario300,
                              size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Copia personalizada. La plantilla no cambia.',
                              style: RedesignType.label.copyWith(
                                  color: RedesignColors.secundario300),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // ── Plan note ─────────────────────────────────────────────
                if (planNote != null && planNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: RedesignColors.primario700,
                        borderRadius:
                            BorderRadius.circular(RedesignRadius.banner),
                        border: Border.all(
                          color: RedesignColors.secundario300
                              .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.info_outline_rounded,
                              color: RedesignColors.secundario300, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: CollapsibleNoteText(
                              text: planNote,
                              style: RedesignType.label.copyWith(
                                  color: RedesignColors.primario50),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // ── Day pills ─────────────────────────────────────────────
                SizedBox(
                  height: 50,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding:
                        const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    itemCount: days.length + 1,
                    itemBuilder: (context, index) {
                      // Trailing "+" pill: add a new (empty) day.
                      if (index == days.length) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => _addDay(context, plan, dayCount),
                            child: Container(
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 9),
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                borderRadius: BorderRadius.circular(
                                    RedesignRadius.buttonSm),
                                border: Border.all(
                                  color: RedesignColors.secundario300
                                      .withValues(alpha: 0.5),
                                  width: 1,
                                ),
                              ),
                              child: const Icon(Icons.add_rounded,
                                  color: RedesignColors.secundario300,
                                  size: 20),
                            ),
                          ),
                        );
                      }
                      final day = days[index];
                      final isSelected = day == _currentDay;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () =>
                              setState(() => _currentDay = day),
                          child: AnimatedContainer(
                            duration:
                                const Duration(milliseconds: 150),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 22, vertical: 11),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? RedesignColors.secundario300
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                  RedesignRadius.buttonSm),
                              border: Border.all(
                                color: RedesignColors.secundario300
                                    .withValues(
                                        alpha: isSelected ? 1 : 0.5),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              dayLabelOf(plan, day),
                              style: RedesignType.buttonSm.copyWith(
                                color: isSelected
                                    ? RedesignColors.secundario900
                                    : RedesignColors.secundario300,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                // ── Clear this day's meals ───────────────────────────────────────
                if (items.any((i) => i['day_number'] == _currentDay))
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: TextButton.icon(
                        onPressed: () => _clearDayMeals(context, plan),
                        style: TextButton.styleFrom(
                          foregroundColor: RedesignColors.peligro400,
                          minimumSize: const Size(0, 36),
                        ),
                        icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                        label: const Text('Limpiar comidas'),
                      ),
                    ),
                  ),

                // ── Day content ───────────────────────────────────────────
                Expanded(
                  child: _DayContent(
                    plan: plan,
                    items: items,
                    currentDay: _currentDay,
                    groupedByTime: grouped,
                    onAddMeal: (time) =>
                        _showAddMealSheet(context, plan, _currentDay, time),
                    onEditMeal: (item) =>
                        _showEditMealSheet(context, plan, item),
                    onCopyMeal: (item) =>
                        _copyItem(context, plan, item, days),
                    onDeleteMeal: (item) =>
                        _deleteItem(context, plan, item),
                    onMoveMeal: (item, slot, index) => _moveMeal(
                        context, plan, grouped, item, slot, index),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _DayContent
// ---------------------------------------------------------------------------

class _DayContent extends StatelessWidget {
  final Map<String, dynamic> plan;
  final List items;
  final int currentDay;
  final Map<String, List<Map<String, dynamic>>> groupedByTime;
  final void Function(String time) onAddMeal;
  final void Function(Map<String, dynamic> item) onEditMeal;
  final void Function(Map<String, dynamic> item) onCopyMeal;
  final void Function(Map<String, dynamic> item) onDeleteMeal;
  final _MoveMeal onMoveMeal;

  const _DayContent({
    required this.plan,
    required this.items,
    required this.currentDay,
    required this.groupedByTime,
    required this.onAddMeal,
    required this.onEditMeal,
    required this.onCopyMeal,
    required this.onDeleteMeal,
    required this.onMoveMeal,
  });

  @override
  Widget build(BuildContext context) {
    final dayItems = items.where((i) => i['day_number'] == currentDay);
    final isEmpty  = dayItems.isEmpty;
    final slots    = mealSlotsOf(plan, items);
    final firstSlot = slots.first.key;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isEmpty) ...[
            const SizedBox(height: 32),
            Center(
              child: Column(
                children: [
                  Icon(Icons.restaurant_menu_rounded,
                      size: 52,
                      color: RedesignColors.primario300
                          .withValues(alpha: 0.4)),
                  const SizedBox(height: 16),
                  Text(
                    'Sin comida para este día',
                    style: RedesignType.bodySm
                        .copyWith(color: RedesignColors.primario300),
                  ),
                  const SizedBox(height: 20),
                  GestureDetector(
                    onTap: () => onAddMeal(firstSlot),
                    child: Text(
                      '+ Agregar comida',
                      style: RedesignType.buttonSm.copyWith(
                        color: RedesignColors.actionPrimaryDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            _DayTotalCard(
              totals: dayTotals(groupedByTime),
              targetKcal: (plan['target_calories'] as num?)?.round(),
            ),
            const SizedBox(height: 16),
            for (final slot in slots) ...[
              _TimeSection(
                label: slot.label,
                items: groupedByTime[slot.key] ?? [],
                onAdd: () => onAddMeal(slot.key),
                onEdit: onEditMeal,
                onCopy: onCopyMeal,
                onDelete: onDeleteMeal,
                onMove: (item, index) => onMoveMeal(item, slot.key, index),
              ),
              const SizedBox(height: 16),
            ],
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _DayTotalCard — day's kcal + macros (Op 1 of each meal slot)
// ---------------------------------------------------------------------------

class _DayTotalCard extends StatelessWidget {
  final MacroTotals totals;
  final int? targetKcal;

  const _DayTotalCard({required this.totals, this.targetKcal});

  @override
  Widget build(BuildContext context) {
    Widget stat(String label, String value) => Expanded(
          child: Column(
            children: [
              Text(
                value,
                style: RedesignType.bodySm.copyWith(
                  color: RedesignColors.primario50,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: RedesignType.label
                    .copyWith(color: RedesignColors.primario300),
              ),
            ],
          ),
        );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.card),
        border: Border.all(
          color: RedesignColors.secundario300.withValues(alpha: 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Total del día',
            style: RedesignType.bodySm.copyWith(
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              stat(
                targetKcal != null ? 'de $targetKcal kcal' : 'kcal',
                '${totals.kcal}',
              ),
              stat('Proteínas', '${fmtGrams(totals.p)} g'),
              stat('Carbos', '${fmtGrams(totals.c)} g'),
              stat('Grasas', '${fmtGrams(totals.f)} g'),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Suma la Op 1 de cada comida.',
            style: RedesignType.label.copyWith(
              color: RedesignColors.primario400,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _TimeSection — one meal slot (e.g. Desayuno)
// ---------------------------------------------------------------------------

const _kReorderHintSeenKey = 'meal_reorder_hint_seen';

typedef _MoveMeal = void Function(
    Map<String, dynamic> item, String slotKey, int index);

class _TimeSection extends StatelessWidget {
  final String label;
  final List<Map<String, dynamic>> items;
  final VoidCallback onAdd;
  final void Function(Map<String, dynamic>) onEdit;
  final void Function(Map<String, dynamic>) onCopy;
  final void Function(Map<String, dynamic>) onDelete;
  final void Function(Map<String, dynamic> item, int index) onMove;

  const _TimeSection({
    required this.label,
    required this.items,
    required this.onAdd,
    required this.onEdit,
    required this.onCopy,
    required this.onDelete,
    required this.onMove,
  });

  @override
  Widget build(BuildContext context) {
    // Whole section is a drop zone (append); each card is a nested zone
    // (insert before it). Long-press a card and drag it to reorder or to move
    // it to another meal slot.
    return DragTarget<Map<String, dynamic>>(
      onAcceptWithDetails: (d) => onMove(d.data, items.length),
      builder: (context, candidates, _) => Container(
        decoration: candidates.isEmpty
            ? null
            : BoxDecoration(
                borderRadius: BorderRadius.circular(RedesignRadius.card),
                border: Border.all(
                    color: RedesignColors.actionPrimaryDark, width: 1.5),
              ),
        child: _content(context),
      ),
    );
  }

  Widget _content(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section header
        Row(
          children: [
            Text(
              label,
              style: RedesignType.bodySm.copyWith(
                color: RedesignColors.primario50,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: onAdd,
              child: Text(
                'Agregar',
                style: RedesignType.buttonSm.copyWith(
                  color: RedesignColors.actionPrimaryDark,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (items.isEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(
              color: RedesignColors.primario700.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(RedesignRadius.card),
              border: Border.all(
                color: RedesignColors.secundario300.withValues(alpha: 0.1),
              ),
            ),
            child: Text(
              'Sin comidas en este horario',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario400),
            ),
          ),
        ] else
          for (var i = 0; i < items.length; i++)
            DragTarget<Map<String, dynamic>>(
              key: ValueKey(items[i]['id']),
              onAcceptWithDetails: (d) => onMove(d.data, i),
              builder: (context, candidates, _) => Padding(
                padding: EdgeInsets.only(
                    bottom: i < items.length - 1 ? 8 : 0, top: 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (candidates.isNotEmpty)
                      Container(
                        height: 3,
                        margin: const EdgeInsets.only(bottom: 5),
                        decoration: BoxDecoration(
                          color: RedesignColors.actionPrimaryDark,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    LongPressDraggable<Map<String, dynamic>>(
                      data: items[i],
                      hapticFeedbackOnStart: true,
                      feedback: Material(
                        color: Colors.transparent,
                        child: Opacity(
                          opacity: 0.85,
                          child: SizedBox(
                            width: MediaQuery.sizeOf(context).width - 40,
                            child: _OptionCard(
                              item: items[i],
                              opNumber: i + 1,
                              showDragHandle: true,
                              onEdit: () {},
                              onCopy: () {},
                              onDelete: () {},
                            ),
                          ),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: 0.3,
                        child: _OptionCard(
                          item: items[i],
                          opNumber: i + 1,
                          showDragHandle: true,
                          onEdit: () {},
                          onCopy: () {},
                          onDelete: () {},
                        ),
                      ),
                      child: _OptionCard(
                        item: items[i],
                        opNumber: i + 1,
                        showDragHandle: true,
                        onEdit: () => onEdit(items[i]),
                        onCopy: () => onCopy(items[i]),
                        onDelete: () => onDelete(items[i]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// _OptionCard — expandable item card
// ---------------------------------------------------------------------------

class _OptionCard extends StatefulWidget {
  final Map<String, dynamic> item;
  final int opNumber;
  final bool showDragHandle;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  const _OptionCard({
    required this.item,
    required this.opNumber,
    this.showDragHandle = false,
    required this.onEdit,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  State<_OptionCard> createState() => _OptionCardState();
}

class _OptionCardState extends State<_OptionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final title = (item['meal_title'] as String?) ?? 'Comida';
    final kcal = item['calories'] as int?;
    final macroLine = macrosLabel(optionMacros(item));
    final desc = item['meal_description'] as String?;
    final imageUrl = item['image_url'] as String?;

    return Container(
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.card),
        border: Border.all(
          color: RedesignColors.secundario300.withValues(alpha: 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header row ──────────────────────────────────────────────────
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(RedesignRadius.card),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  if (widget.showDragHandle) ...[
                    const Icon(
                      Icons.drag_indicator_rounded,
                      size: 20,
                      color: RedesignColors.primario400,
                    ),
                    const SizedBox(width: 6),
                  ],
                  // "Op N" badge
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: RedesignColors.primario900
                          .withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Op ${widget.opNumber}',
                      style: RedesignType.label.copyWith(
                        color: RedesignColors.primario200,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Thumbnail (optional)
                  if (imageUrl != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: CachedNetworkImage(
                        imageUrl: imageUrl,
                        width: 36,
                        height: 36,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => const SizedBox(
                            width: 36, height: 36),
                        errorWidget: (_, __, ___) =>
                            const SizedBox(width: 36, height: 36),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  // Title + kcal
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (kcal != null || macroLine.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            [
                              if (kcal != null) '$kcal kcal',
                              if (macroLine.isNotEmpty) macroLine,
                            ].join(' · '),
                            style: RedesignType.label.copyWith(
                                color: RedesignColors.primario300),
                          ),
                        ],
                      ],
                    ),
                  ),
                  // Expand chevron
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: RedesignColors.primario400,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),

          // ── Expanded content ────────────────────────────────────────────
          if (_expanded) ...[
            const Divider(height: 1, color: RedesignColors.primario600),
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (desc != null && desc.trim().isNotEmpty) ...[
                    Text(
                      desc,
                      style: RedesignType.label.copyWith(
                          color: RedesignColors.primario200),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Material(
                          color: RedesignColors.primario600,
                          borderRadius: BorderRadius.circular(
                              RedesignRadius.buttonLg),
                          child: InkWell(
                            onTap: widget.onEdit,
                            borderRadius: BorderRadius.circular(
                                RedesignRadius.buttonLg),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: 12),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.edit_rounded,
                                      size: 16,
                                      color: RedesignColors.primario50),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Editar',
                                    style: RedesignType.buttonSm
                                        .copyWith(
                                      color: RedesignColors.primario50,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      // #2: save this option as a reusable favorite.
                      Consumer(builder: (context, ref, _) {
                        final title =
                            (widget.item['meal_title'] as String?)?.trim();
                        // Favorites carry no FK to the option; match the
                        // saved row by title (as before) so the star can
                        // toggle it off again.
                        final saved = ref
                            .watch(favoriteMealsProvider)
                            .valueOrNull
                            ?.where((f) =>
                                (f['title'] as String?)?.trim() == title)
                            .firstOrNull;
                        return IconButton(
                          tooltip: saved != null
                              ? 'Quitar de favoritas'
                              : 'Guardar en favoritas',
                          icon: Icon(
                              saved != null
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: RedesignColors.secundario300,
                              size: 22),
                          onPressed: () async {
                            // Capture before the await: this card can be
                            // disposed while the write runs.
                            final messenger = ScaffoldMessenger.of(context);
                            final container =
                                ProviderScope.containerOf(context);
                            final service = ref.read(trainerServiceProvider);
                            try {
                              if (saved != null) {
                                await service
                                    .deleteFavoriteMeal(saved['id'] as String);
                              } else {
                                await service.addFavoriteMeal(widget.item);
                              }
                              container.invalidate(favoriteMealsProvider);
                              if (context.mounted) {
                                showRedesignToast(context,
                                    title: saved != null
                                        ? 'Quitada de favoritas'
                                        : 'Guardada en favoritas');
                              }
                            } catch (e) {
                              messenger.showSnackBar(SnackBar(
                                content: Text('No se pudo guardar: $e'),
                                backgroundColor: RedesignColors.danger,
                              ));
                            }
                          },
                        );
                      }),
                      IconButton(
                        onPressed: widget.onCopy,
                        tooltip: 'Copiar a otros días',
                        icon: const Icon(Icons.copy_rounded,
                            color: RedesignColors.secundario300, size: 20),
                      ),
                      IconButton(
                        onPressed: widget.onDelete,
                        tooltip: 'Eliminar',
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: RedesignColors.danger, size: 22),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _CopyToDaysSheet — pick the days a meal option is copied to
// ---------------------------------------------------------------------------

class _CopyToDaysSheet extends StatefulWidget {
  final Map<String, dynamic> plan;
  final List<int> days;
  final int fromDay;
  final String mealTitle;

  const _CopyToDaysSheet({
    required this.plan,
    required this.days,
    required this.fromDay,
    required this.mealTitle,
  });

  @override
  State<_CopyToDaysSheet> createState() => _CopyToDaysSheetState();
}

class _CopyToDaysSheetState extends State<_CopyToDaysSheet> {
  final Set<int> _selected = {};

  List<int> get _targets =>
      widget.days.where((d) => d != widget.fromDay).toList();

  @override
  Widget build(BuildContext context) {
    final targets = _targets;
    final allSelected =
        targets.isNotEmpty && _selected.length == targets.length;

    return Theme(
      data: RedesignTheme.theme,
      child: Container(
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
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color:
                          RedesignColors.primario50.withValues(alpha: 0.30),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Copiar a otros días',
                  style: RedesignType.headingMd.copyWith(
                    color: RedesignColors.primario50,
                    fontSize: 20,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '"${widget.mealTitle}" se agrega en el mismo horario de los '
                  'días que elijas. Después podés editarla en cada día.',
                  style: RedesignType.label
                      .copyWith(color: RedesignColors.primario300),
                ),
                const SizedBox(height: 18),
                if (targets.isEmpty)
                  Text(
                    'Agregá otro día con el botón "+" para poder copiar.',
                    style: RedesignType.bodySm
                        .copyWith(color: RedesignColors.primario300),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _dayChip(
                        label: 'Todos',
                        selected: allSelected,
                        onTap: () => setState(() {
                          if (allSelected) {
                            _selected.clear();
                          } else {
                            _selected
                              ..clear()
                              ..addAll(targets);
                          }
                        }),
                      ),
                      for (final d in targets)
                        _dayChip(
                          label: dayLabelOf(widget.plan, d),
                          selected: _selected.contains(d),
                          onTap: () => setState(() {
                            if (!_selected.remove(d)) _selected.add(d);
                          }),
                        ),
                    ],
                  ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context, (_selected.toList()..sort())),
                    child: Text(_selected.isEmpty
                        ? 'Elegí los días'
                        : 'Copiar a ${_selected.length} '
                            '${_selected.length == 1 ? 'día' : 'días'}'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dayChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? RedesignColors.secundario300 : Colors.transparent,
          borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
          border: Border.all(
            color: RedesignColors.secundario300
                .withValues(alpha: selected ? 1 : 0.5),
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
}

// ---------------------------------------------------------------------------
// _WhereToApplySheet — copy-on-edit decision
// ---------------------------------------------------------------------------
//
// Shown when editing a shared template in a student context.
// Two options: "Solo a X" (personalize) or "Actualizar la plantilla".
// Simplification: no "N alumnos" count. Flagged.

class _WhereToApplySheet extends StatefulWidget {
  final String planTitle;
  final String studentName;
  final Future<void> Function() onPersonalize;
  final VoidCallback onUpdateTemplate;

  const _WhereToApplySheet({
    required this.planTitle,
    required this.studentName,
    required this.onPersonalize,
    required this.onUpdateTemplate,
  });

  @override
  State<_WhereToApplySheet> createState() => _WhereToApplySheetState();
}

class _WhereToApplySheetState extends State<_WhereToApplySheet> {
  // 0 = solo a X (default), 1 = update template
  int _choice = 0;
  bool _isSaving = false;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75),
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom),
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
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color:
                          RedesignColors.primario50.withValues(alpha: 0.30),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '¿Dónde aplicar los cambios?',
                  style: RedesignType.headingMd.copyWith(
                    color: RedesignColors.primario50,
                    fontSize: 20,
                  ),
                ),
                const SizedBox(height: 18),

                // Option 0: Solo a X
                _ChoiceCard(
                  selected: _choice == 0,
                  title: 'Solo a ${widget.studentName}',
                  description:
                      'Se guarda como "${widget.planTitle} — ${widget.studentName}". '
                      'La plantilla queda igual.',
                  onTap: () => setState(() => _choice = 0),
                ),
                const SizedBox(height: 10),

                // Option 1: Update template
                _ChoiceCard(
                  selected: _choice == 1,
                  title: 'Actualizar la plantilla',
                  description:
                      'Cambia el plan "${widget.planTitle}" para todos los alumnos '
                      'que lo usan.',
                  onTap: () => setState(() => _choice = 1),
                ),
                const SizedBox(height: 20),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving
                        ? null
                        : () async {
                            setState(() => _isSaving = true);
                            if (_choice == 0) {
                              await widget.onPersonalize();
                            } else {
                              widget.onUpdateTemplate();
                            }
                          },
                    child: _isSaving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: RedesignColors.onActionPrimary,
                            ),
                          )
                        : const Text('Guardar'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  final bool selected;
  final String title;
  final String description;
  final VoidCallback onTap;

  const _ChoiceCard({
    required this.selected,
    required this.title,
    required this.description,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: RedesignColors.primario700,
          borderRadius: BorderRadius.circular(RedesignRadius.card),
          border: Border.all(
            color: selected
                ? RedesignColors.secundario300
                : RedesignColors.secundario300.withValues(alpha: 0.18),
            width: selected ? 1.2 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected
                  ? RedesignColors.actionPrimary
                  : RedesignColors.primario400,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: RedesignType.label
                        .copyWith(color: RedesignColors.primario300),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _NuevaComidaSheet — add or edit a meal item
// ---------------------------------------------------------------------------

class _NuevaComidaSheet extends ConsumerStatefulWidget {
  final String planId;
  final List<MealSlot> slots;
  final int dayNumber;
  final String initialTime;
  final Map<String, dynamic>? editItem; // non-null → EDIT mode
  final VoidCallback onSaved;

  const _NuevaComidaSheet({
    required this.planId,
    required this.slots,
    required this.dayNumber,
    required this.initialTime,
    this.editItem,
    required this.onSaved,
  });

  @override
  ConsumerState<_NuevaComidaSheet> createState() =>
      _NuevaComidaSheetState();
}

class _NuevaComidaSheetState extends ConsumerState<_NuevaComidaSheet> {
  final _nameController = TextEditingController();
  final _calController = TextEditingController();
  final _descController = TextEditingController();
  // Manual macros (grams), only used when the option has no food lines;
  // with food lines the macros are summed from them.
  final _pController = TextEditingController();
  final _cController = TextEditingController();
  final _fController = TextEditingController();

  late String _selectedTime;
  String? _uploadedImageUrl;
  bool _isUploading = false;
  bool _isSaving = false;

  // Foods that make up THIS option (one meal_plan_items row). Each pick from
  // the Banco appends a line; they're persisted inside the row's `macros`
  // jsonb as {p, c, f, items: [...], notes} so the option can be re-edited.
  // Line shape: {name, qty, kcal:int, p, c, f}.
  final List<Map<String, dynamic>> _foods = [];
  // Name / calories auto-follow the food list until the trainer types their
  // own (an emptied field goes back to auto).
  bool _nameTouched = false;
  bool _kcalTouched = false;

  @override
  void initState() {
    super.initState();
    _selectedTime = widget.initialTime;

    // Prefill from edit item
    final item = widget.editItem;
    if (item != null) {
      _nameController.text = (item['meal_title'] as String?) ?? '';
      _calController.text =
          (item['calories'] as num?)?.round().toString() ?? '';
      _uploadedImageUrl = item['image_url'] as String?;
      final t = item['time_of_day'] as String?;
      if (t != null) _selectedTime = t;
      final macros = item['macros'];
      final saved = macros is Map ? macros['items'] : null;
      if (saved is List && saved.isNotEmpty) {
        for (final f in saved) {
          if (f is Map) _foods.add(Map<String, dynamic>.from(f));
        }
        _descController.text = (macros['notes'] ?? '').toString();
        _nameTouched = _nameController.text.trim() != _autoName();
        _kcalTouched = _calController.text.trim() != _sumKcal.toString();
      } else {
        _descController.text = (item['meal_description'] as String?) ?? '';
        _nameTouched = true;
        if (macros is Map) {
          String g(String k) {
            final v = _n(macros[k]);
            return v > 0 ? _fmt(v) : '';
          }
          _pController.text = g('p');
          _cController.text = g('c');
          _fController.text = g('f');
        }
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _calController.dispose();
    _descController.dispose();
    _pController.dispose();
    _cController.dispose();
    _fController.dispose();
    super.dispose();
  }

  // ── Food list helpers ──────────────────────────────────────────────────────

  static double _n(dynamic v) =>
      v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

  static double _r1(double v) => (v * 10).roundToDouble() / 10;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  String _autoName() =>
      _foods.map((f) => (f['name'] ?? '').toString()).join(' + ');

  int get _sumKcal => _foods.fold<int>(0, (s, f) => s + _n(f['kcal']).round());
  double _sumMacro(String k) =>
      _r1(_foods.fold<double>(0, (s, f) => s + _n(f[k])));

  /// Re-derive name (unless typed by hand) and calories from the food list.
  void _syncFromFoods() {
    if (_foods.isEmpty) return;
    if (!_nameTouched || _nameController.text.trim().isEmpty) {
      _nameController.text = _autoName();
    }
    if (!_kcalTouched || _calController.text.trim().isEmpty) {
      _calController.text = _sumKcal.toString();
    }
  }

  // ── Favorite meals (#2) ────────────────────────────────────────────────────

  Future<void> _openFavorites() async {
    final fav = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: RedesignColors.primario800,
      isScrollControlled: true,
      builder: (_) => const _FavoriteMealsSheet(),
    );
    if (fav == null || !mounted) return;
    _applyFavorite(fav);
  }

  /// Replace the form with a saved favorite (title, kcal, foods/macros,
  /// notes, photo). The trainer can still tweak it before saving.
  void _applyFavorite(Map<String, dynamic> fav) {
    setState(() {
      _foods.clear();
      _nameController.text = (fav['title'] ?? '').toString();
      _nameTouched = true;
      _calController.text = (fav['calories'] as num?)?.round().toString() ?? '';
      _kcalTouched = true;
      _uploadedImageUrl = fav['image_url'] as String? ?? _uploadedImageUrl;
      final macros = fav['macros'];
      final items = macros is Map ? macros['items'] : null;
      _pController.clear();
      _cController.clear();
      _fController.clear();
      if (items is List && items.isNotEmpty) {
        for (final f in items) {
          if (f is Map) _foods.add(Map<String, dynamic>.from(f));
        }
        _descController.text = (macros['notes'] ?? '').toString();
      } else {
        _descController.text = (fav['description'] ?? '').toString();
        if (macros is Map) {
          String g(String k) {
            final v = _n(macros[k]);
            return v > 0 ? _fmt(v) : '';
          }
          _pController.text = g('p');
          _cController.text = g('c');
          _fController.text = g('f');
        }
      }
    });
  }

  // ── Add a food from Banco de alimentos ─────────────────────────────────────

  Future<void> _openBanco() async {
    // Multi-pick: the bank stays open while the trainer adds several foods
    // and returns them all on "Finalizar" (or one prepared meal from Comidas).
    final picked = await Navigator.push<List<Map<String, dynamic>>>(
      context,
      MaterialPageRoute(
          builder: (_) => const BancoAlimentosScreen(multiPick: true)),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      final wasEmpty = _foods.isEmpty;
      // Legacy single-food option being extended: keep what it had as the
      // first line so adding "Pan" to "Huevo" doesn't drop the huevo. The
      // trainer's title stays as-is and the legacy description stays in
      // Indicaciones (notes) rather than being crammed into the line's qty.
      final legacyTitle = _nameController.text.trim();
      if (wasEmpty && widget.editItem != null && legacyTitle.isNotEmpty) {
        final m = widget.editItem!['macros'];
        _foods.add({
          'name': legacyTitle,
          'qty': '',
          'kcal': int.tryParse(_calController.text.trim()) ?? 0,
          'p': m is Map ? _n(m['p']) : 0,
          'c': m is Map ? _n(m['c']) : 0,
          'f': m is Map ? _n(m['f']) : 0,
        });
      }
      for (final result in picked) {
        final macros = result['macros'];
        _foods.add({
          'name': (result['meal_title'] ?? 'Alimento').toString(),
          'qty': (result['meal_description'] ?? '').toString().trim(),
          'kcal': _n(result['calories']).round(),
          'p': macros is Map ? _n(macros['p']) : 0,
          'c': macros is Map ? _n(macros['c']) : 0,
          'f': macros is Map ? _n(macros['f']) : 0,
        });
        _uploadedImageUrl ??= result['image_url'] as String?;
        final t = result['time_of_day'] as String?;
        if (wasEmpty && t != null && widget.slots.any((s) => s.key == t)) {
          _selectedTime = t;
        }
      }
      _syncFromFoods();
    });
  }

  Future<void> _removeFood(int i) async {
    final name = '${_foods[i]['name'] ?? ''}'.trim();
    final ok = await confirmDestructive(
        context, name.isEmpty ? 'Eliminar alimento' : 'Eliminar "$name"');
    if (!ok || !mounted || i >= _foods.length) return;
    setState(() {
      _foods.removeAt(i);
      if (_foods.isEmpty) {
        if (!_nameTouched) _nameController.clear();
        if (!_kcalTouched) _calController.clear();
      } else {
        _syncFromFoods();
      }
    });
  }

  /// Change one food line's quantity in place: kcal and P/C/G rescale
  /// linearly (same math as the student's "Editar cantidades"), and the
  /// option's auto name/kcal re-sync. Free-text quantities ("a gusto") can't
  /// be scaled, so they stay read-only.
  Future<void> _editFoodQty(int i) async {
    if (i >= _foods.length) return;
    final q = parseQty(_foods[i]['qty']?.toString());
    if (q == null) return;
    final v = await showDialog<double>(
      context: context,
      builder: (_) => Theme(
        data: RedesignTheme.theme,
        child: _QtyDialog(
          name: '${_foods[i]['name'] ?? ''}',
          amount: q.amount,
          unit: q.unit,
        ),
      ),
    );
    if (v == null || !mounted || i >= _foods.length) return;
    setState(() {
      _foods[i] = scaleFoodLine(_foods[i], v);
      _syncFromFoods();
    });
  }

  // ── Photo upload ───────────────────────────────────────────────────────────

  Future<void> _pickPhoto() async {
    final picked = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (picked == null || !mounted) return;
    setState(() => _isUploading = true);
    try {
      final bytes = await picked.readAsBytes();
      final ext = picked.path.split('.').last.toLowerCase();
      final url = await ref
          .read(storageServiceProvider)
          .uploadMealImageBytes(bytes, ext, widget.planId);
      if (mounted) setState(() => _uploadedImageUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error al subir foto: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  // ── Save ───────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    var name = _nameController.text.trim();
    if (name.isEmpty && _foods.isNotEmpty) name = _autoName();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('El nombre es requerido.'),
            backgroundColor: RedesignColors.danger),
      );
      return;
    }
    final overlay = Overlay.maybeOf(context);
    final nav = Navigator.of(context);
    setState(() => _isSaving = true);

    try {
      final service = ref.read(trainerServiceProvider);
      final kcal = int.tryParse(_calController.text.trim());
      final notes = _descController.text.trim();

      // Multi-food option: one line per food in the description (what the
      // student sees) + structured items/macros for re-editing.
      String? desc = notes.isEmpty ? null : notes;
      Map<String, dynamic>? macros;
      if (_foods.isNotEmpty) {
        final lines = [
          for (final f in _foods)
            '• ${f['name']}${(f['qty'] ?? '').toString().isEmpty ? '' : ' — ${f['qty']}'}',
        ];
        desc = [...lines, if (notes.isNotEmpty) notes].join('\n');
        macros = {
          'p': _sumMacro('p'),
          'c': _sumMacro('c'),
          'f': _sumMacro('f'),
          'items': _foods,
          if (notes.isNotEmpty) 'notes': notes,
        };
      } else {
        double? g(TextEditingController c) =>
            double.tryParse(c.text.trim().replaceAll(',', '.'));
        final p = g(_pController), c = g(_cController), f = g(_fController);
        if (p != null || c != null || f != null) {
          macros = {'p': p ?? 0, 'c': c ?? 0, 'f': f ?? 0};
        }
      }

      if (widget.editItem != null) {
        // EDIT mode
        final prevMacros = widget.editItem!['macros'];
        await service.updateMealPlanItem(widget.editItem!['id'] as String, {
          'meal_title': name,
          'calories': kcal,
          'meal_description': desc,
          'time_of_day': _selectedTime,
          // Also clears previous items / manual P-C-G when the fields are emptied.
          if (macros != null || prevMacros != null) 'macros': macros,
          if (_uploadedImageUrl != null) 'image_url': _uploadedImageUrl,
        });
      } else {
        // ADD mode
        await service.addMealPlanItem(
          mealPlanId: widget.planId,
          dayNumber: widget.dayNumber,
          timeOfDay: _selectedTime,
          name: name,
          description: desc,
          calories: kcal,
          macros: macros,
          imageUrl: _uploadedImageUrl,
        );
      }

      // One-time hint the first time a meal is added: meals can be reordered.
      var showReorderHint = false;
      if (widget.editItem == null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          if (!(prefs.getBool(_kReorderHintSeenKey) ?? false)) {
            showReorderHint = true;
            await prefs.setBool(_kReorderHintSeenKey, true);
          }
        } catch (_) {}
      }

      widget.onSaved();
      if (!mounted) return;
      nav.pop();
      if (overlay != null) {
        final toastCtx = overlay.context; // ignore: use_build_context_synchronously
        showRedesignToast(toastCtx, // ignore: use_build_context_synchronously
          title: widget.editItem != null
              ? '¡Guardado exitosamente!'
              : '¡Agregado exitosamente!',
          subtitle: showReorderHint
              ? 'Ahora podés ordenar las comidas: mantené presionada una y arrastrala.'
              : null,
          icon: showReorderHint ? Icons.drag_indicator_rounded : Icons.check_rounded,
          duration: showReorderHint
              ? const Duration(milliseconds: 4200)
              : const Duration(milliseconds: 1700),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'),
              backgroundColor: RedesignColors.danger),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.editItem != null;
    final timeLabel = widget.slots
        .firstWhere((s) => s.key == _selectedTime,
            orElse: () => MealSlot(_selectedTime,
                kMealTimeLabels[_selectedTime] ?? 'Comida'))
        .label;

    return Theme(
      data: RedesignTheme.theme,
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.9),
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom),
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
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: RedesignColors.primario50
                          .withValues(alpha: 0.30),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Header row
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isEdit ? 'Editar comida' : 'Nueva comida',
                            style: RedesignType.headingMd.copyWith(
                              color: RedesignColors.primario50,
                              fontSize: 22,
                            ),
                          ),
                          Text(
                            'Día ${widget.dayNumber} — $timeLabel',
                            style: RedesignType.label.copyWith(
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
                const SizedBox(height: 18),

                // ── Banco de alimentos CTA ──────────────────────────────
                // Each pick appends a food to THIS option (not a new option).
                GestureDetector(
                  onTap: _openBanco,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: RedesignColors.secundario300
                          .withValues(alpha: 0.12),
                      borderRadius:
                          BorderRadius.circular(RedesignRadius.card),
                      border: Border.all(
                        color: RedesignColors.secundario300
                            .withValues(alpha: 0.4),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.storefront_rounded,
                            color: RedesignColors.secundario300,
                            size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _foods.isEmpty
                                ? 'Elegir del banco de alimentos'
                                : 'Agregar otro alimento a esta opción',
                            style: RedesignType.bodySm.copyWith(
                              color: RedesignColors.secundario300,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            color: RedesignColors.secundario300,
                            size: 20),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _openFavorites,
                    style: TextButton.styleFrom(
                      foregroundColor: RedesignColors.secundario300,
                      minimumSize: const Size(0, 36),
                    ),
                    icon: const Icon(Icons.star_rounded, size: 18),
                    label: const Text('Usar una comida favorita'),
                  ),
                ),
                if (_foods.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _FoodListCard(
                    foods: _foods,
                    totalKcal: _sumKcal,
                    totalP: _sumMacro('p'),
                    totalC: _sumMacro('c'),
                    totalF: _sumMacro('f'),
                    fmt: _fmt,
                    onRemove: _removeFood,
                    onEditQty: _editFoodQty,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Seguí sumando alimentos a esta opción. Para una opción '
                    'distinta, guardá y tocá "Agregar" de nuevo.',
                    style: RedesignType.label
                        .copyWith(color: RedesignColors.primario400),
                  ),
                ],
                const SizedBox(height: 16),

                // ── Divider ──────────────────────────────────────────
                Row(
                  children: [
                    const Expanded(
                        child: Divider(
                            color: RedesignColors.primario600,
                            height: 1)),
                    Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        _foods.isEmpty
                            ? 'Cargá de manera manual'
                            : 'Detalle de la opción',
                        style: RedesignType.label.copyWith(
                            color: RedesignColors.primario400),
                      ),
                    ),
                    const Expanded(
                        child: Divider(
                            color: RedesignColors.primario600,
                            height: 1)),
                  ],
                ),
                const SizedBox(height: 16),

                // ── Foto (izq) + Nombre/Calorías (der) ──────────────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: _isUploading ? null : _pickPhoto,
                      child: SizedBox(
                        width: 116,
                        height: 118,
                        child: CustomPaint(
                          painter: _uploadedImageUrl == null
                              ? _DashedRRectPainter(
                                  color: RedesignColors.secundario300
                                      .withValues(alpha: 0.55),
                                  radius: 18,
                                )
                              : null,
                          child: Container(
                            decoration: BoxDecoration(
                              color: RedesignColors.primario700
                                  .withValues(alpha: 0.4),
                              borderRadius: BorderRadius.circular(18),
                              image: _uploadedImageUrl != null
                                  ? DecorationImage(
                                      image:
                                          NetworkImage(_uploadedImageUrl!),
                                      fit: BoxFit.cover,
                                    )
                                  : null,
                            ),
                            child: _isUploading
                                ? const Center(
                                    child: CircularProgressIndicator(
                                        color:
                                            RedesignColors.actionPrimary))
                                : _uploadedImageUrl == null
                                    ? Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          const Icon(
                                              Icons.add_a_photo_rounded,
                                              color: RedesignColors
                                                  .secundario300,
                                              size: 26),
                                          const SizedBox(height: 6),
                                          Text(
                                            'Añadir\nfotos',
                                            textAlign: TextAlign.center,
                                            style: RedesignType.label
                                                .copyWith(
                                                    color: RedesignColors
                                                        .secundario300),
                                          ),
                                        ],
                                      )
                                    : null,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        children: [
                          TextField(
                            controller: _nameController,
                            onChanged: (_) => _nameTouched = true,
                            style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario50),
                            decoration: const InputDecoration(
                              hintText: 'Nombre de la comida',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _calController,
                            onChanged: (_) => _kcalTouched = true,
                            keyboardType: TextInputType.number,
                            style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario50),
                            decoration: const InputDecoration(
                              hintText: 'Calorías (aprox.)',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                // Manual macros when no food lines (with foods they're summed).
                if (_foods.isEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final (ctrl, hint) in [
                        (_pController, 'Proteínas (g)'),
                        (_cController, 'Carbos (g)'),
                        (_fController, 'Grasas (g)'),
                      ]) ...[
                        if (ctrl != _pController) const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario50),
                            decoration: InputDecoration(hintText: hint),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: 16),

                // ── Momento del día pills ──────────────────────────────
                Text(
                  'Momento del día',
                  style: RedesignType.label
                      .copyWith(color: RedesignColors.primario300),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: widget.slots.map((slotObj) {
                    final slot = slotObj.key;
                    final selected = _selectedTime == slot;
                    final lbl = slotObj.label;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedTime = slot),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: selected
                              ? RedesignColors.secundario300
                              : RedesignColors.secundario300
                                  .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(
                              RedesignRadius.buttonSm),
                          border: Border.all(
                            color: RedesignColors.secundario300
                                .withValues(
                                    alpha: selected ? 1 : 0.4),
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          lbl,
                          style: RedesignType.buttonSm.copyWith(
                            color: selected
                                ? RedesignColors.secundario900
                                : RedesignColors.secundario300,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),

                // ── Descripción / indicaciones ─────────────────────────
                TextField(
                  controller: _descController,
                  maxLines: 3,
                  style: RedesignType.bodySm
                      .copyWith(color: RedesignColors.primario50),
                  decoration: InputDecoration(
                    hintText: _foods.isEmpty
                        ? 'Ingredientes / indicaciones'
                        : 'Indicaciones (opcional)',
                    prefixIcon: Padding(
                      padding: EdgeInsets.only(bottom: 40),
                      child: Icon(Icons.notes_rounded,
                          color: RedesignColors.primario400),
                    ),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 24),

                // ── Save button ────────────────────────────────────────
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _save,
                    child: _isSaving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: RedesignColors.onActionPrimary,
                            ),
                          )
                        : Text(isEdit
                            ? 'Guardar cambios'
                            : _foods.length > 1
                                ? 'Guardar opción en $timeLabel'
                                : '+ Agregar a $timeLabel'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}



/// Picker for the trainer's favorite meals; pops the chosen row.
class _FavoriteMealsSheet extends ConsumerWidget {
  const _FavoriteMealsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favsAsync = ref.watch(favoriteMealsProvider);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Text(
                'Comidas favoritas',
                style: RedesignType.bodyMd.copyWith(
                  color: RedesignColors.primario50,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(
              child: favsAsync.when(
                data: (favs) => favs.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                        child: Text(
                          'Todavía no guardaste comidas. Tocá la ⭐ en una '
                          'opción del plan para guardarla.',
                          style: RedesignType.bodySm
                              .copyWith(color: RedesignColors.primario300),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          for (final f in favs)
                            ListTile(
                              onTap: () => Navigator.pop(context, f),
                              title: Text(
                                (f['title'] ?? 'Comida').toString(),
                                style: RedesignType.bodySm.copyWith(
                                  color: RedesignColors.primario50,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                [
                                  if (f['calories'] != null)
                                    '${f['calories']} kcal',
                                  macrosLabel(optionMacros({
                                    'calories': f['calories'],
                                    'macros': f['macros'],
                                  })),
                                ].where((x) => x.isNotEmpty).join(' · '),
                                style: RedesignType.label.copyWith(
                                    color: RedesignColors.primario300),
                              ),
                              trailing: IconButton(
                                tooltip: 'Quitar de favoritas',
                                icon: const Icon(Icons.delete_outline_rounded,
                                    color: RedesignColors.danger, size: 20),
                                onPressed: () async {
                                  final ok = await confirmDestructive(
                                      context, 'Quitar de favoritas');
                                  if (!ok) return;
                                  await ref
                                      .read(trainerServiceProvider)
                                      .deleteFavoriteMeal(f['id'] as String);
                                  ref.invalidate(favoriteMealsProvider);
                                },
                              ),
                            ),
                        ],
                      ),
                loading: () => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text('Error: $e',
                      style: const TextStyle(color: RedesignColors.danger)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

double _num(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// Food lines that make up one meal option + summed kcal/macros.
class _FoodListCard extends StatelessWidget {
  final List<Map<String, dynamic>> foods;
  final int totalKcal;
  final double totalP;
  final double totalC;
  final double totalF;
  final String Function(double) fmt;
  final void Function(int index) onRemove;
  final void Function(int index) onEditQty;

  const _FoodListCard({
    required this.foods,
    required this.totalKcal,
    required this.totalP,
    required this.totalC,
    required this.totalF,
    required this.fmt,
    required this.onRemove,
    required this.onEditQty,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 12),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.card),
        border: Border.all(
          color: RedesignColors.secundario300.withValues(alpha: 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < foods.length; i++)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${foods[i]['name'] ?? ''}',
                        style: RedesignType.bodySm.copyWith(
                          color: RedesignColors.primario50,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        [
                          if ('${foods[i]['qty'] ?? ''}'.isNotEmpty)
                            '${foods[i]['qty']}',
                          '${foods[i]['kcal'] ?? 0} kcal',
                          'P ${fmt(_num(foods[i]['p']))} · '
                              'C ${fmt(_num(foods[i]['c']))} · '
                              'G ${fmt(_num(foods[i]['f']))} g',
                        ].join(' · '),
                        style: RedesignType.label
                            .copyWith(color: RedesignColors.primario300),
                      ),
                    ],
                  ),
                ),
                if (parseQty(foods[i]['qty']?.toString()) != null)
                  IconButton(
                    onPressed: () => onEditQty(i),
                    tooltip: 'Editar cantidad',
                    icon: const Icon(Icons.edit_rounded,
                        color: RedesignColors.secundario300, size: 18),
                  ),
                IconButton(
                  onPressed: () => onRemove(i),
                  tooltip: 'Quitar',
                  icon: const Icon(Icons.close_rounded,
                      color: RedesignColors.primario300, size: 20),
                ),
              ],
            ),
          const Divider(height: 14, color: RedesignColors.primario600),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'Total: $totalKcal kcal · P ${fmt(totalP)} g · '
              'C ${fmt(totalC)} g · G ${fmt(totalF)} g',
              style: RedesignType.label.copyWith(
                color: RedesignColors.secundario300,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Quantity prompt for one food line; pops the new amount (> 0) or null.
class _QtyDialog extends StatefulWidget {
  final String name;
  final double amount;
  final String unit;

  const _QtyDialog(
      {required this.name, required this.amount, required this.unit});

  @override
  State<_QtyDialog> createState() => _QtyDialogState();
}

class _QtyDialogState extends State<_QtyDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: fmtGrams(widget.amount));

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = double.tryParse(_ctrl.text.trim().replaceAll(',', '.'));
    if (v == null || v <= 0) return;
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: RedesignColors.primario900,
      title: Text(widget.name.isEmpty ? 'Cantidad' : widget.name,
          style: const TextStyle(color: RedesignColors.primario50)),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (_) => _submit(),
        style: const TextStyle(color: RedesignColors.primario50),
        decoration: InputDecoration(
          labelText: 'Cantidad',
          suffixText: widget.unit,
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
              foregroundColor: RedesignColors.primario300,
              minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        TextButton(
          style: TextButton.styleFrom(
              foregroundColor: RedesignColors.secundario300,
              minimumSize: const Size(0, 44)),
          onPressed: _submit,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Dashed rounded-rect border — meal photo "Añadir fotos" box (Figma).
class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedRRectPainter({required this.color, this.radius = 16});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final rrect = RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    const dash = 5.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = (dist + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter old) =>
      old.color != color || old.radius != radius;
}

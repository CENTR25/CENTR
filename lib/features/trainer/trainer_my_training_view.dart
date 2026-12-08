import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../services/student_service.dart';
import '../../services/trainer_service.dart';
import '../student/student_dashboard_screen.dart' show StudentHomeSections;
import '../student/student_meal_plan_screen.dart';
import '../student/student_training_nav.dart';
import 'assignment_sheets.dart';

/// The trainer's own athlete id (athletes.is_self row), created on first use by
/// the ensure_my_self_athlete RPC. The root ProviderScope is keyed by user id,
/// so this resets on login/logout.
final mySelfAthleteIdProvider = FutureProvider<String>((ref) {
  return ref.watch(trainerServiceProvider).ensureMySelfAthlete();
});

/// Segmented pill under the trainer home header: "Mis alumnos | Mi entrenamiento".
class HomeModeToggle extends StatelessWidget {
  final bool myTraining;
  final ValueChanged<bool> onChanged;

  const HomeModeToggle({
    super.key,
    required this.myTraining,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: RedesignColors.surface,
        borderRadius: BorderRadius.circular(40),
      ),
      child: Row(
        children: [
          Expanded(
            child: _segment('Mis alumnos', selected: !myTraining,
                onTap: () => onChanged(false)),
          ),
          Expanded(
            child: _segment('Mi entrenamiento', selected: myTraining,
                onTap: () => onChanged(true)),
          ),
        ],
      ),
    );
  }

  Widget _segment(String label,
      {required bool selected, required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? RedesignColors.actionPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(34),
        ),
        child: Text(
          label,
          style: RedesignType.bodySm.copyWith(
            color: selected
                ? RedesignColors.background
                : RedesignColors.primario50,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// "Mi entrenamiento": the student home for the trainer themself. Reuses the
/// student home sections and the student flows (Entrenar, check-in, peso,
/// suplementos, nutrición) as-is against the trainer's own athlete row.
class TrainerMyTrainingView extends ConsumerWidget {
  const TrainerMyTrainingView({super.key});

  Future<void> _assign(
    BuildContext context,
    WidgetRef ref,
    String selfId, {
    required bool routine,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Theme(
        data: RedesignTheme.theme,
        child: routine
            ? AssignRoutineSheet(studentId: selfId)
            : AssignMealPlanSheet(studentId: selfId),
      ),
    );
    // The student-side providers are cached; refresh what the assignment moves.
    ref.invalidate(activeRoutineProvider);
    ref.invalidate(activeMealPlanProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selfAsync = ref.watch(mySelfAthleteIdProvider);

    return selfAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(
          child: CircularProgressIndicator(
            valueColor:
                AlwaysStoppedAnimation<Color>(RedesignColors.actionPrimary),
          ),
        ),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          children: [
            Text(
              'No se pudo cargar tu entrenamiento.',
              style: RedesignType.bodySm
                  .copyWith(color: RedesignColors.primario300),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => ref.invalidate(mySelfAthleteIdProvider),
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
      data: (selfId) {
        final routine = ref.watch(activeRoutineProvider).valueOrNull;
        final hasRoutine = routine != null;
        return Padding(
          padding: const EdgeInsets.only(bottom: 130),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const StudentHomeSections(trainerSelf: true),
              const SizedBox(height: 28),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => openTraining(context, ref),
                        icon: const Icon(Icons.play_arrow_rounded, size: 22),
                        label: const Text('Entrenar'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const StudentMealPlanScreen(),
                              ),
                            ),
                            icon: const Icon(Icons.restaurant_rounded,
                                size: 18),
                            label: const Text('Nutrición'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    if (!hasRoutine) ...[
                      Text(
                        'Todavía no tenés una rutina asignada.',
                        style: RedesignType.bodySm
                            .copyWith(color: RedesignColors.primario300),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _assign(context, ref, selfId, routine: true),
                            icon: const Icon(Icons.fitness_center_rounded,
                                size: 18),
                            label: Text(hasRoutine
                                ? 'Cambiar mi rutina'
                                : 'Asignarme una rutina'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _assign(context, ref, selfId, routine: false),
                            icon: const Icon(Icons.restaurant_menu_rounded,
                                size: 18),
                            label: const Text('Asignarme un plan'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

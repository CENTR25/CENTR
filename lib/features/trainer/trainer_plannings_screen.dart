import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/planning.dart';
import '../../services/trainer_service.dart';
import 'student_planning_screen.dart';

/// Trainer-wide dashboard of planning blocks: what needs review, what's in
/// progress (soonest to end first), what's coming, what was reviewed — plus
/// how long the blocks being built are (e.g. "8 semanas ×5").
class TrainerPlanningsScreen extends ConsumerWidget {
  const TrainerPlanningsScreen({super.key, this.allTrainers = false});

  /// Admin overview: every trainer's blocks instead of only the caller's.
  final bool allTrainers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(trainerPlanningsProvider(allTrainers));
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: const BackButton(color: RedesignColors.primario50),
          centerTitle: true,
          title: Text('Planificaciones',
              style: RedesignType.bodyMd.copyWith(
                  color: RedesignColors.primario50,
                  fontWeight: FontWeight.w700)),
        ),
        body: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Text('No se pudo cargar: $e',
                style: const TextStyle(color: RedesignColors.danger)),
          ),
          data: (data) {
            final blocks = data['blocks'] ?? const [];
            final sessions = data['sessions'] ?? const [];
            final items = [
              for (final b in blocks) (b, summarizeBlock(b, sessions)),
            ];
            List<(Map<String, dynamic>, PlanningSummary)> where(
                    PlanningStatus st) =>
                items.where((i) => i.$2.status == st).toList();
            final pending = where(PlanningStatus.pendingReview);
            final running = where(PlanningStatus.inProgress);
            final upcoming = where(PlanningStatus.upcoming);
            // Most recently ended first.
            final reviewed = where(PlanningStatus.reviewed).reversed.toList();

            // Block lengths being built: weeks -> count.
            final lengths = <int, int>{};
            for (final (b, _) in items) {
              final w = planningWeeks(DateTime.parse(b['start_date'] as String),
                  DateTime.parse(b['end_date'] as String));
              lengths[w] = (lengths[w] ?? 0) + 1;
            }
            final lengthKeys = lengths.keys.toList()..sort();

            return RefreshIndicator(
              onRefresh: () async =>
                  ref.refresh(trainerPlanningsProvider(allTrainers).future),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  Row(
                    children: [
                      _Stat(value: pending.length, label: 'Por revisar',
                          color: RedesignColors.warning),
                      const SizedBox(width: 10),
                      _Stat(value: running.length, label: 'En curso',
                          color: RedesignColors.actionPrimary),
                      const SizedBox(width: 10),
                      _Stat(value: reviewed.length, label: 'Revisadas',
                          color: RedesignColors.success),
                    ],
                  ),
                  if (lengthKeys.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text('Duración de los bloques',
                        style: RedesignType.label.copyWith(
                            color: RedesignColors.primario300)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final w in lengthKeys)
                          _LengthChip(
                              label: '${weeksLabel(w)} ×${lengths[w]}'),
                      ],
                    ),
                  ],
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 48),
                      child: Text(
                        'Todavía no hay planificaciones.\nSe crean al asignar '
                        'una rutina a un alumno: en su perfil tocá '
                        'Entrenamiento → elegí la rutina y una duración '
                        '(semanal, mensual…) o fechas de inicio y fin.',
                        textAlign: TextAlign.center,
                        style: RedesignType.bodySm
                            .copyWith(color: RedesignColors.primario300),
                      ),
                    ),
                  _Section(title: 'Pendientes de revisión', items: pending),
                  _Section(title: 'En curso', items: running),
                  _Section(title: 'Por comenzar', items: upcoming),
                  _Section(title: 'Revisadas', items: reviewed),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<(Map<String, dynamic>, PlanningSummary)> items;
  const _Section({required this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Text('$title (${items.length})',
            style: RedesignType.bodySm.copyWith(
                color: RedesignColors.primario50,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final (b, s) in items) ...[
          PlanningBlockTile(
            block: b,
            summary: s,
            studentName: (b['athletes'] as Map?)?['name'] as String?,
            onOpen: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StudentPlanningScreen(
                  athleteId: b['athlete_id'] as String,
                  studentName:
                      (b['athletes'] as Map?)?['name'] as String? ?? 'Alumno',
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final int value;
  final String label;
  final Color color;
  const _Stat({required this.value, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: RedesignColors.primario700,
          borderRadius: BorderRadius.circular(RedesignRadius.card),
        ),
        child: Column(
          children: [
            Text('$value',
                style: RedesignType.bodyMd.copyWith(
                    color: color, fontWeight: FontWeight.w800, fontSize: 22)),
            const SizedBox(height: 2),
            Text(label,
                style: RedesignType.label
                    .copyWith(color: RedesignColors.primario300)),
          ],
        ),
      ),
    );
  }
}

class _LengthChip extends StatelessWidget {
  final String label;
  const _LengthChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: RedesignColors.secundario300.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label,
          style: RedesignType.label.copyWith(
              color: RedesignColors.secundario300,
              fontWeight: FontWeight.w600)),
    );
  }
}

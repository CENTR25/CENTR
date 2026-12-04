import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/menstrual_cycle.dart';
import '../../core/utils/planning.dart' show shortDate;
import '../../services/menstrual_cycle_service.dart';

/// Read-only menstrual cycle summary for the trainer (student Progreso tab).
/// Renders nothing unless the student tracks her cycle AND turned on
/// "Compartir con mi entrenador" — RLS returns no rows otherwise.
class StudentCycleCard extends ConsumerWidget {
  final String? studentUserId;

  const StudentCycleCard({super.key, required this.studentUserId});

  static const _title = TextStyle(
    fontFamily: 'Metropolis',
    color: RedesignColors.primario50,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  static const _body = TextStyle(
    fontFamily: 'Metropolis',
    color: RedesignColors.primario300,
    fontSize: 14,
    height: 1.4,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = studentUserId;
    if (uid == null) return const SizedBox.shrink();
    final shared = ref.watch(sharedMenstrualCycleProvider(uid)).valueOrNull;
    if (shared == null) return const SizedBox.shrink();

    final starts = shared.entries.map((e) => e.periodStart).toList();
    final prediction = predictNextPeriod(
      starts: starts,
      typicalLength: shared.settings.typicalCycleLength,
      today: DateTime.now(),
    );
    final average = averageCycleLength(starts);
    final length = average ?? shared.settings.typicalCycleLength;

    String until(int d) => d > 0
        ? 'en $d ${d == 1 ? 'día' : 'días'}'
        : d == 0
            ? 'hoy'
            : 'fecha estimada pasada, sin registro nuevo';

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: RedesignColors.surface,
          borderRadius: BorderRadius.circular(RedesignRadius.card),
          border: Border.all(
            color: RedesignColors.secundario300.withValues(alpha: 0.18),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.water_drop_outlined,
                    color: RedesignColors.secundario300, size: 18),
                SizedBox(width: 8),
                Expanded(child: Text('Ciclo menstrual', style: _title)),
              ],
            ),
            const SizedBox(height: 10),
            if (starts.isEmpty)
              const Text('Activó el seguimiento pero todavía no registró '
                  'ningún período.', style: _body)
            else ...[
              Text('Último período: ${shortDate(starts.first)}',
                  style: _body),
              if (prediction != null)
                Text(
                  'Próximo estimado: ${shortDate(prediction.nextStart)} '
                  '(${until(prediction.daysUntil)})',
                  style: _body.copyWith(
                    color: prediction.daysUntil >= 0 &&
                            prediction.daysUntil <= kPrePeriodWarningDays
                        ? RedesignColors.warning
                        : RedesignColors.primario300,
                  ),
                ),
              if (length != null)
                Text(
                  average != null
                      ? 'Duración promedio del ciclo: $length días'
                      : 'Duración habitual del ciclo: $length días',
                  style: _body,
                ),
              if (starts.length > 1) ...[
                const SizedBox(height: 6),
                Text(
                  'Registros: ${starts.take(6).map(shortDate).join(' · ')}',
                  style: _body.copyWith(fontSize: 12),
                ),
              ],
            ],
            const SizedBox(height: 8),
            Text(
              'Compartido por la alumna. Solo lectura.',
              style: _body.copyWith(
                  fontSize: 12, color: RedesignColors.primario400),
            ),
          ],
        ),
      ),
    );
  }
}

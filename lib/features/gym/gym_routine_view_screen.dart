import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/billing_format.dart';
import '../../core/utils/routine_days.dart';
import '../../core/utils/dropset.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';

/// Read-only routine view for the gym: days (with their titles) and the
/// exercises with sets / reps / weight / rest. No editing by design.
class GymRoutineViewScreen extends ConsumerWidget {
  final String routineId;
  const GymRoutineViewScreen({super.key, required this.routineId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gymRoutineProvider(routineId));
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            (async.valueOrNull?['title'] ?? 'Rutina').toString(),
            style: RedesignType.bodyMd.copyWith(
                color: RedesignColors.primario50, fontWeight: FontWeight.w700),
          ),
        ),
        body: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
              child: Text('Error: $e',
                  style: const TextStyle(color: RedesignColors.danger))),
          data: (r) {
            if (r == null) {
              return Center(
                  child: Text('Rutina no encontrada',
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario300)));
            }
            final titles = <int, String>{
              for (final t in ((r['routine_day_titles'] as List?) ?? const [])
                  .whereType<Map>())
                asInt(t['day_number']) ?? 0: (t['title'] ?? '').toString(),
            };
            // Only the routine's training days (deselected days may still
            // hold exercises from a copied routine).
            final trainingDays =
                resolveWeekDays(Map<String, dynamic>.from(r)).toSet();
            final byDay = <int, List<Map>>{};
            for (final e in ((r['routine_exercises'] as List?) ?? const [])
                .whereType<Map>()) {
              final d = asInt(e['day_number']) ?? 1;
              if (!trainingDays.contains(d)) continue;
              byDay.putIfAbsent(d, () => []).add(e);
            }
            for (final l in byDay.values) {
              l.sort((a, b) => (asInt(a['order_index']) ?? 0)
                  .compareTo(asInt(b['order_index']) ?? 0));
            }
            final days = byDay.keys.toList()..sort();

            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                Row(children: [
                  const Icon(Icons.visibility_outlined,
                      color: RedesignColors.primario400, size: 16),
                  const SizedBox(width: 6),
                  Text('Solo lectura',
                      style: RedesignType.label
                          .copyWith(color: RedesignColors.primario400)),
                ]),
                if ((r['objective'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(r['objective'].toString(),
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario300)),
                ],
                if (days.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Text('La rutina no tiene ejercicios.',
                        style: RedesignType.bodySm
                            .copyWith(color: RedesignColors.primario300)),
                  ),
                for (final d in days) ...[
                  const SizedBox(height: 20),
                  AdminSectionLabel(
                    (titles[d] ?? '').isEmpty ? 'Día $d' : 'Día $d · ${titles[d]}',
                  ),
                  const SizedBox(height: 10),
                  AdminCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(children: [
                      for (final e in byDay[d]!)
                        ListTile(
                          dense: true,
                          title: Text(
                            ((e['exercises'] as Map?)?['name'] ?? 'Ejercicio')
                                .toString(),
                            style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario50,
                                fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            _line(e),
                            style: RedesignType.label
                                .copyWith(color: RedesignColors.primario300),
                          ),
                        ),
                    ]),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  String _line(Map e) {
    final parts = <String>[];
    final sets = asInt(e['sets']);
    final reps = (e['reps_target'] ?? '').toString();
    if (sets != null) parts.add(reps.isEmpty ? '$sets series' : '$sets × $reps');
    final w = (e['weight_target'] ?? '').toString();
    if (w.isNotEmpty) parts.add(w);
    final rest = asInt(e['rest_seconds']);
    if (rest != null && rest > 0) parts.add('descanso ${rest}s');
    final ds = dropsetOf(Map<String, dynamic>.from(e));
    if (ds != null) {
      parts.add(ds.drops > 1
          ? 'drop set x${ds.drops} (${dropsetSeriesText(ds.sets)})'
          : 'drop set (${dropsetSeriesText(ds.sets)})');
    }
    final c = (e['comment'] ?? '').toString();
    if (c.isNotEmpty) parts.add(c);
    return parts.join(' · ');
  }
}

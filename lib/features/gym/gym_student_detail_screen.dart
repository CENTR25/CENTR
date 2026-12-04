import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/billing_format.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';
import '../shared/redesign_toast.dart';
import 'gym_routine_view_screen.dart';

const _months = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic'
];
String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// Read-only student overview for the gym: profe, active routine + planning,
/// recent completed sessions, last check-in. The only action is "Cambiar
/// profe" (gym_reassign_student RPC, both profes must belong to the gym).
class GymStudentDetailScreen extends ConsumerStatefulWidget {
  final String athleteId;
  const GymStudentDetailScreen({super.key, required this.athleteId});

  @override
  ConsumerState<GymStudentDetailScreen> createState() =>
      _GymStudentDetailScreenState();
}

class _GymStudentDetailScreenState
    extends ConsumerState<GymStudentDetailScreen> {
  bool _busy = false;

  Future<void> _changeTrainer(String? currentTrainerId) async {
    final trainers = await ref.read(gymTrainersProvider.future);
    if (!mounted) return;
    final options =
        trainers.where((t) => t['id'] != currentTrainerId).toList();
    if (options.isEmpty) {
      showRedesignToast(context,
          title: 'No hay otro profe',
          subtitle: 'Invitá otro profe para poder reasignar alumnos.',
          icon: Icons.info_outline_rounded);
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: RedesignColors.primario900,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Pasar a otro profe',
                  style: RedesignType.bodyMd.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700)),
            ),
            for (final t in options)
              ListTile(
                title: Text((t['name'] ?? 'Profe').toString(),
                    style: const TextStyle(color: RedesignColors.primario50)),
                subtitle: Text('${t['students_count'] ?? 0} alumnos',
                    style: const TextStyle(color: RedesignColors.primario300)),
                onTap: () => Navigator.pop(ctx, t['id'].toString()),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(gymServiceProvider).reassignStudent(widget.athleteId, picked);
      ref.invalidate(gymStudentDetailProvider(widget.athleteId));
      ref.invalidate(gymStudentsProvider);
      ref.invalidate(gymTrainersProvider);
      ref.invalidate(gymMetricsProvider);
      if (mounted) {
        showRedesignToast(context,
            title: 'Profe actualizado',
            subtitle: 'El alumno ahora está con su nuevo profe.');
      }
    } catch (e) {
      if (mounted) {
        showRedesignToast(context,
            title: 'No se pudo cambiar',
            subtitle: e.toString().replaceFirst('Exception: ', ''),
            icon: Icons.error_outline_rounded);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(gymStudentDetailProvider(widget.athleteId));
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            (async.valueOrNull?['name'] ?? 'Alumno').toString(),
            style: RedesignType.bodyMd.copyWith(
                color: RedesignColors.primario50, fontWeight: FontWeight.w700),
          ),
        ),
        body: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
              child: Text('Error: $e',
                  style: const TextStyle(color: RedesignColors.danger))),
          data: (s) {
            if (s == null) {
              return Center(
                  child: Text('Alumno no encontrado',
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario300)));
            }
            final routines = (s['athlete_routines'] as List?) ?? const [];
            final active = routines
                .whereType<Map>()
                .where((r) => r['is_active'] == true)
                .firstOrNull;
            final sessions = (s['sessions'] as List?) ?? const [];
            final lastCheckIn = asDate(s['last_check_in']);
            final trainerName =
                ((s['trainers'] as Map?)?['name'] ?? '—').toString();

            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                AdminCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _row('Profe', trainerName),
                      if ((s['goal'] ?? '').toString().isNotEmpty)
                        _row('Objetivo', s['goal'].toString()),
                      if ((s['training_level'] ?? '').toString().isNotEmpty)
                        _row('Nivel', s['training_level'].toString()),
                      if (asDate(s['created_at']) != null)
                        _row('Alta', _date(asDate(s['created_at'])!)),
                      _row(
                          'Último check-in',
                          lastCheckIn == null
                              ? 'Sin check-ins'
                              : _date(lastCheckIn)),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _changeTrainer(s['trainer_id']?.toString()),
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: const Text('Cambiar profe'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const AdminSectionLabel('Rutina actual'),
                const SizedBox(height: 10),
                AdminCard(
                  onTap: active == null
                      ? null
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => GymRoutineViewScreen(
                                  routineId: active['routine_id'].toString()),
                            ),
                          ),
                  child: active == null
                      ? Text('Sin rutina asignada.',
                          style: RedesignType.bodySm
                              .copyWith(color: RedesignColors.primario300))
                      : Row(children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ((active['routines'] as Map?)?['title'] ??
                                          'Rutina')
                                      .toString(),
                                  style: RedesignType.bodySm.copyWith(
                                      color: RedesignColors.primario50,
                                      fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _planning(active),
                                  style: RedesignType.label.copyWith(
                                      color: RedesignColors.primario300),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: RedesignColors.primario400),
                        ]),
                ),
                const SizedBox(height: 24),
                AdminSectionLabel('Últimos entrenamientos (${sessions.length})'),
                const SizedBox(height: 10),
                if (sessions.isEmpty)
                  Text('Todavía no completó entrenamientos.',
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario300))
                else
                  AdminCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(children: [
                      for (final w in sessions.whereType<Map>())
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.check_circle_rounded,
                              color: RedesignColors.success, size: 20),
                          title: Text(
                            ((w['routines'] as Map?)?['title'] ?? 'Entrenamiento')
                                .toString(),
                            style: RedesignType.bodySm
                                .copyWith(color: RedesignColors.primario50),
                          ),
                          subtitle: Text(
                            _sessionLine(w),
                            style: RedesignType.label
                                .copyWith(color: RedesignColors.primario300),
                          ),
                        ),
                    ]),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _planning(Map active) {
    final start = DateTime.tryParse((active['start_date'] ?? '').toString());
    final end = DateTime.tryParse((active['end_date'] ?? '').toString());
    if (end == null) {
      return start == null ? 'Sin fecha de fin' : 'Desde el ${_date(start)}';
    }
    return '${start == null ? '' : 'Del ${_date(start)} '}al ${_date(end)}';
  }

  String _sessionLine(Map w) {
    final d = asDate(w['started_at']);
    final mins = ((asInt(w['duration_seconds']) ?? 0) / 60).round();
    final when = d == null
        ? ''
        : '${_date(d)} · ${d.hour.toString().padLeft(2, '0')}:'
            '${d.minute.toString().padLeft(2, '0')}';
    return mins > 0 ? '$when · $mins min' : when;
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 120,
              child: Text(label,
                  style: RedesignType.label
                      .copyWith(color: RedesignColors.primario300)),
            ),
            Expanded(
              child: Text(value,
                  style: RedesignType.bodySm
                      .copyWith(color: RedesignColors.primario50)),
            ),
          ],
        ),
      );
}

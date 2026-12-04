import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../models/gym_metrics.dart';
import '../../services/auth_service.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';
import 'gym_profile_screen.dart';
import 'gym_student_detail_screen.dart';
import 'widgets/gym_bar_chart.dart';

const _weekdays = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
const _weekdaysLong = [
  'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'
];
const _months = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic'
];

String _plural(int n, String one, String many) => n == 1 ? one : many;

/// Gym Inicio — activity dashboard: KPIs, entrenamientos por día, horarios y
/// días pico, actividad por profe, alumnos inactivos.
class GymHomeView extends ConsumerWidget {
  final VoidCallback onOpenProfes;
  final VoidCallback onOpenAlumnos;

  const GymHomeView({
    super.key,
    required this.onOpenProfes,
    required this.onOpenAlumnos,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final gym = ref.watch(myGymProvider).valueOrNull;
    final metricsAsync = ref.watch(gymMetricsProvider);
    final name = (gym?['name'] ?? user?.name ?? 'Gimnasio').toString();

    return RefreshIndicator(
      color: RedesignColors.actionPrimary,
      backgroundColor: RedesignColors.primario800,
      onRefresh: () async {
        ref.invalidate(gymMetricsProvider);
        await ref.read(gymMetricsProvider.future);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AdminGradientHeader(
              greeting: '¡Hola!',
              title: name,
              trailing: AdminHeaderAvatar(
                name: name,
                avatarUrl: gym?['logo_url']?.toString(),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const GymProfileScreen()),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 130),
              child: metricsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 60),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('No se pudo cargar el panel: $e',
                    style: const TextStyle(color: RedesignColors.danger)),
                data: (m) => m == null
                    ? Text('No encontramos tu gimnasio.',
                        style: RedesignType.bodySm
                            .copyWith(color: RedesignColors.primario300))
                    : _Dashboard(
                        m: m,
                        onOpenProfes: onOpenProfes,
                        onOpenAlumnos: onOpenAlumnos,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dashboard extends StatelessWidget {
  final GymMetrics m;
  final VoidCallback onOpenProfes;
  final VoidCallback onOpenAlumnos;

  const _Dashboard({
    required this.m,
    required this.onOpenProfes,
    required this.onOpenAlumnos,
  });

  @override
  Widget build(BuildContext context) {
    final cap = m.maxStudents;
    final peakH = m.peakHour;
    final peakW = m.peakWeekday;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── KPIs ───────────────────────────────────────────────
        AdminCard(
          radius: 28,
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 18),
          child: Column(
            children: [
              Row(children: [
                Expanded(
                  child: _Kpi(
                    label: 'Activos hoy',
                    value: '${m.activeToday}',
                    sub: '${m.sessionsToday} '
                        '${_plural(m.sessionsToday, 'entrenamiento', 'entrenamientos')}',
                    highlight: true,
                  ),
                ),
                _vDivider(),
                Expanded(
                  child: _Kpi(
                    label: 'Activos 7 días',
                    value: '${m.active7d}',
                    sub: 'de ${m.students} '
                        '${_plural(m.students, 'alumno', 'alumnos')}',
                  ),
                ),
              ]),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Divider(height: 1, color: RedesignColors.primario600),
              ),
              Row(children: [
                Expanded(
                  child: _Kpi(
                    label: 'Entrenamientos 7 días',
                    value: '${m.sessions7d}',
                  ),
                ),
                _vDivider(),
                Expanded(
                  child: _Kpi(
                    label: 'Nuevos alumnos (30 días)',
                    value: '${m.newStudents30d}',
                  ),
                ),
              ]),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Divider(height: 1, color: RedesignColors.primario600),
              ),
              Row(children: [
                Expanded(
                  child: _Kpi(
                    label: 'Cupo de alumnos',
                    value: cap == null
                        ? '${m.students}'
                        : '${m.students}/$cap',
                    sub: cap == null ? 'Sin límite' : null,
                  ),
                ),
                _vDivider(),
                Expanded(
                  child: _Kpi(
                    label: 'Check-ins (30 días)',
                    value: '${m.checkins30d}',
                  ),
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onOpenProfes,
              icon: const Icon(Icons.badge_outlined, size: 18),
              label: Text('${m.profes} '
                  '${_plural(m.profes, 'profe', 'profes')}'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onOpenAlumnos,
              icon: const Icon(Icons.groups_rounded, size: 18),
              label: Text('${m.students} '
                  '${_plural(m.students, 'alumno', 'alumnos')}'),
            ),
          ),
        ]),

        // ── Entrenamientos por día ─────────────────────────────
        const SizedBox(height: 28),
        AdminSectionLabel('Entrenamientos por día (${m.days} días)'),
        const SizedBox(height: 12),
        AdminCard(
          padding: const EdgeInsets.fromLTRB(10, 18, 16, 10),
          child: m.sessionsPeriod == 0
              ? const _Empty('Todavía no hay entrenamientos registrados.')
              : GymBarChart(
                  values: [for (final d in m.perDay) d.count],
                  axisLabel: (i) {
                    // Sparse ticks: first, every 7th, last.
                    final last = m.perDay.length - 1;
                    if (i != 0 && i != last && (last - i) % 7 != 0) {
                      return null;
                    }
                    final d = m.perDay[i].day;
                    return '${d.day}/${d.month}';
                  },
                  tooltip: (i) {
                    final d = m.perDay[i];
                    return '${_weekdays[d.day.weekday - 1]} ${d.day.day} '
                        '${_months[d.day.month - 1]}\n${d.count} '
                        '${_plural(d.count, 'entrenamiento', 'entrenamientos')}';
                  },
                ),
        ),

        // ── Horarios y días pico ───────────────────────────────
        const SizedBox(height: 28),
        const AdminSectionLabel('¿Cuándo entrenan?'),
        const SizedBox(height: 12),
        AdminCard(
          padding: const EdgeInsets.fromLTRB(10, 16, 16, 10),
          child: m.sessionsPeriod == 0
              ? const _Empty('Sin datos todavía.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        peakH == null
                            ? 'Por hora'
                            : 'Por hora · pico a las $peakH h',
                        style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GymBarChart(
                      values: m.byHour,
                      height: 120,
                      axisLabel: (i) => i % 6 == 0 ? '$i h' : null,
                      tooltip: (i) => '$i:00 a ${i + 1}:00\n${m.byHour[i]} '
                          '${_plural(m.byHour[i], 'entrenamiento', 'entrenamientos')}',
                    ),
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        peakW == null
                            ? 'Por día de la semana'
                            : 'Por día · más movimiento los ${_weekdaysLong[peakW]}',
                        style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GymBarChart(
                      values: m.byWeekday,
                      height: 120,
                      axisLabel: (i) => _weekdays[i],
                      tooltip: (i) => '${_weekdays[i]}\n${m.byWeekday[i]} '
                          '${_plural(m.byWeekday[i], 'entrenamiento', 'entrenamientos')}',
                    ),
                  ],
                ),
        ),

        // ── Por profe ──────────────────────────────────────────
        const SizedBox(height: 28),
        const AdminSectionLabel('Actividad por profe (7 días)'),
        const SizedBox(height: 12),
        if (m.perTrainer.isEmpty)
          const AdminCard(child: _Empty('Todavía no hay profes. Invitalos desde Profes.'))
        else
          AdminCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(children: [
              for (var i = 0; i < m.perTrainer.length; i++) ...[
                _TrainerRow(t: m.perTrainer[i]),
                if (i != m.perTrainer.length - 1)
                  const Divider(height: 1, color: RedesignColors.primario600),
              ],
            ]),
          ),

        // ── Inactivos ──────────────────────────────────────────
        const SizedBox(height: 28),
        const AdminSectionLabel('Sin entrenar hace 14+ días'),
        const SizedBox(height: 12),
        if (m.inactive.isEmpty)
          const AdminCard(child: _Empty('Todos entrenaron en las últimas dos semanas.'))
        else
          AdminCard(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(children: [
              for (final s in m.inactive)
                ListTile(
                  dense: true,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          GymStudentDetailScreen(athleteId: s.athleteId),
                    ),
                  ),
                  leading: const Icon(Icons.schedule_rounded,
                      color: RedesignColors.warning, size: 20),
                  title: Text(s.name,
                      style: RedesignType.bodySm.copyWith(
                          color: RedesignColors.primario50,
                          fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    '${s.trainerName} · ${s.lastSession == null ? 'Sin entrenar en 90+ días' : 'Último: ${s.lastSession!.day} ${_months[s.lastSession!.month - 1]}'}',
                    style: RedesignType.label
                        .copyWith(color: RedesignColors.primario300),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: RedesignColors.primario400),
                ),
            ]),
          ),
      ],
    );
  }

  Widget _vDivider() => Container(
        width: 1,
        height: 40,
        color: RedesignColors.primario50.withValues(alpha: 0.08),
      );
}

class _Kpi extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  final bool highlight;

  const _Kpi({
    required this.label,
    required this.value,
    this.sub,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario300)),
          const SizedBox(height: 8),
          Text(
            value,
            style: RedesignType.headingMd.copyWith(
              color: highlight
                  ? RedesignColors.secundario300
                  : RedesignColors.primario50,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub!,
                style: RedesignType.label
                    .copyWith(color: RedesignColors.primario400)),
          ],
        ],
      ),
    );
  }
}

class _TrainerRow extends StatelessWidget {
  final GymTrainerActivity t;
  const _TrainerRow({required this.t});

  @override
  Widget build(BuildContext context) {
    final ratio = t.students == 0 ? 0.0 : t.active7d / t.students;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w600)),
            ),
            Text(
              '${t.sessions7d} '
              '${_plural(t.sessions7d, 'entrenamiento', 'entrenamientos')}',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario300),
            ),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              backgroundColor: RedesignColors.primario600,
              color: RedesignColors.secundario600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${t.active7d} de ${t.students} '
            '${_plural(t.students, 'alumno activo', 'alumnos activos')}',
            style: RedesignType.label
                .copyWith(color: RedesignColors.primario400),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        child: Text(text,
            style: RedesignType.bodySm
                .copyWith(color: RedesignColors.primario300)),
      );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/planning.dart';
import '../../services/trainer_service.dart';
import '../../widgets/planning_duration_picker.dart';
import 'assignment_sheets.dart';

/// One student's planning blocks ("planificaciones"): the current block week
/// by week (dated from its start, sessions done vs. expected), the trainer's
/// end-of-block review, and the history of past blocks.
class StudentPlanningScreen extends ConsumerWidget {
  final String athleteId;
  final String studentName;

  const StudentPlanningScreen({
    super.key,
    required this.athleteId,
    required this.studentName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(athletePlanningsProvider(athleteId));
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: const BackButton(color: RedesignColors.primario50),
          centerTitle: true,
          title: Column(
            children: [
              Text('Planificación',
                  style: RedesignType.bodyMd.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700)),
              Text(studentName,
                  style: RedesignType.label
                      .copyWith(color: RedesignColors.primario300)),
            ],
          ),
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
            if (blocks.isEmpty) {
              return const _Empty(
                  text: 'Este alumno todavía no tiene rutinas asignadas.');
            }
            final current = currentBlock(blocks);
            final scheduled = scheduledBlocks(blocks);
            final past = blocks
                .where((b) => b != current && !scheduled.contains(b))
                .toList();
            return RefreshIndicator(
              onRefresh: () async =>
                  ref.refresh(athletePlanningsProvider(athleteId).future),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  if (current != null)
                    _CurrentBlock(
                      athleteId: athleteId,
                      block: current,
                      summary: summarizeBlock(current, sessions),
                    )
                  else
                    const _Empty(text: 'Sin rutina activa.'),
                  if (scheduled.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Text('Próximos bloques',
                        style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      'Cada bloque reemplaza al anterior en su fecha de '
                      'inicio.',
                      style: RedesignType.label
                          .copyWith(color: RedesignColors.primario300),
                    ),
                    const SizedBox(height: 10),
                    for (final b in scheduled) ...[
                      PlanningBlockTile(
                        block: b,
                        summary: summarizeBlock(b, sessions),
                        onCancel: () => _cancelScheduled(context, ref, b),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                  if (past.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Text('Historial de planificaciones',
                        style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    for (final b in past) ...[
                      PlanningBlockTile(
                          block: b, summary: summarizeBlock(b, sessions)),
                      const SizedBox(height: 10),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _cancelScheduled(
      BuildContext context, WidgetRef ref, Map<String, dynamic> block) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          title: const Text('Cancelar bloque'),
          content: Text(
              '¿Quitar "${block['routines']?['title'] ?? 'Rutina'}" de los '
              'próximos bloques?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Volver')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Quitar',
                    style: TextStyle(color: RedesignColors.danger))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(trainerServiceProvider)
          .cancelScheduledBlock(block['id'] as String);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('No se pudo cancelar: $e'),
            backgroundColor: RedesignColors.danger));
      }
    }
    ref.invalidate(athletePlanningsProvider(athleteId));
    ref.invalidate(trainerPlanningsProvider);
  }
}

// ---------------------------------------------------------------------------
// Current block: header, overall progress, week list, actions, review
// ---------------------------------------------------------------------------

class _CurrentBlock extends ConsumerStatefulWidget {
  final String athleteId;
  final Map<String, dynamic> block;
  final PlanningSummary summary;

  const _CurrentBlock({
    required this.athleteId,
    required this.block,
    required this.summary,
  });

  @override
  ConsumerState<_CurrentBlock> createState() => _CurrentBlockState();
}

class _CurrentBlockState extends ConsumerState<_CurrentBlock> {
  late final _note =
      TextEditingController(text: widget.block['review_note'] as String? ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _refresh() {
    ref.invalidate(athletePlanningsProvider(widget.athleteId));
    ref.invalidate(trainerPlanningsProvider);
  }

  Future<void> _editDates() async {
    final start = DateTime.parse(widget.block['start_date'] as String);
    final endRaw = widget.block['end_date'] as String?;
    final result = await showModalBottomSheet<(DateTime, int?)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RedesignColors.primario900,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _EditDatesSheet(
        start: start,
        weeks: endRaw == null
            ? null
            : planningWeeks(start, DateTime.parse(endRaw)),
      ),
    );
    if (result == null || !mounted) return;
    final (newStart, weeks) = result;
    try {
      await ref.read(trainerServiceProvider).updatePlanningDates(
          widget.block['id'] as String,
          newStart,
          weeks == null ? null : planningEnd(newStart, weeks));
      _refresh();
    } catch (e) {
      _snack('No se pudo guardar: $e');
    }
  }

  Future<void> _review() async {
    setState(() => _saving = true);
    try {
      await ref
          .read(trainerServiceProvider)
          .reviewPlanning(widget.block['id'] as String, _note.text);
      _refresh();
    } catch (e) {
      _snack('No se pudo guardar: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Next phase: a routine that starts the day after this block ends (or
  /// tomorrow when it is open-ended / already over).
  Future<void> _scheduleNext() async {
    final tomorrow = dateOnly(DateTime.now()).add(const Duration(days: 1));
    final endRaw = widget.block['end_date'] as String?;
    var start = endRaw == null
        ? tomorrow
        : DateTime.parse(endRaw).add(const Duration(days: 1));
    if (start.isBefore(tomorrow)) start = tomorrow;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AssignRoutineSheet(
          studentId: widget.athleteId, initialStart: start),
    );
    if (mounted) _refresh();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: RedesignColors.danger));
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.block;
    final s = widget.summary;
    final open = s.status == PlanningStatus.openEnded;
    final ended = s.status == PlanningStatus.pendingReview ||
        s.status == PlanningStatus.reviewed;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _BlockHeader(block: b, summary: s),
          const SizedBox(height: 14),
          if (open) ...[
            Text(
              'Esta rutina no tiene fecha de fin. Poné una duración para '
              'seguirla semana a semana y revisarla al terminar.',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario300),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _editDates,
              icon: const Icon(Icons.event_note_rounded, size: 18),
              label: const Text('Convertir en planificación'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
            ),
          ] else ...[
            _OverallBar(summary: s),
            const SizedBox(height: 16),
            for (final w in s.weeks)
              _WeekRow(week: w, isCurrent: w.number == s.currentWeek),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _editDates,
                icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                label: const Text('Editar fechas'),
              ),
            ),
          ],
          if (ended) ...[
            const Divider(height: 28, color: RedesignColors.primario600),
            Text(
              s.status == PlanningStatus.reviewed
                  ? 'Revisión'
                  : 'Revisión de la planificación',
              style: RedesignType.bodySm.copyWith(
                  color: RedesignColors.primario50,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _note,
              minLines: 2,
              maxLines: 5,
              style: RedesignType.bodySm
                  .copyWith(color: RedesignColors.primario50),
              decoration: const InputDecoration(
                hintText: 'Cómo le fue, qué ajustar en el próximo bloque…',
              ),
            ),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: _saving ? null : _review,
              child: Text(s.status == PlanningStatus.reviewed
                  ? 'Guardar revisión'
                  : 'Marcar como revisada'),
            ),
          ],
          const Divider(height: 28, color: RedesignColors.primario600),
          OutlinedButton.icon(
            onPressed: _scheduleNext,
            icon: const Icon(Icons.playlist_add_rounded, size: 18),
            label: const Text('Programar siguiente bloque'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
          ),
          const SizedBox(height: 6),
          Text(
            'Ej.: semanas 1–4 con una rutina de 10–12 reps y desde la '
            'semana 5 otra de 6–8. Se activa sola en su fecha.',
            style:
                RedesignType.label.copyWith(color: RedesignColors.primario400),
          ),
        ],
      ),
    );
  }
}

class _EditDatesSheet extends StatefulWidget {
  final DateTime start;
  final int? weeks;
  const _EditDatesSheet({required this.start, required this.weeks});

  @override
  State<_EditDatesSheet> createState() => _EditDatesSheetState();
}

class _EditDatesSheetState extends State<_EditDatesSheet> {
  late DateTime _start = dateOnly(widget.start);
  late int? _weeks = widget.weeks;

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final end = _weeks == null ? null : planningEnd(_start, _weeks!);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          22, 20, 22, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Fechas de la planificación',
                style: RedesignType.bodyMd.copyWith(
                    color: RedesignColors.primario50,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () async {
                final p = await showDatePicker(
                  context: context,
                  initialDate: _start,
                  firstDate: DateTime(2024),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (p != null) setState(() => _start = dateOnly(p));
              },
              icon: const Icon(Icons.event_rounded, size: 18),
              label: Text('Inicio: ${_fmt(_start)}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            ),
            const SizedBox(height: 14),
            PlanningDurationPicker(
              value: _weeks,
              start: _start,
              onChanged: (w) => setState(() => _weeks = w),
            ),
            const SizedBox(height: 10),
            Text(
              end == null
                  ? 'Sin fecha de fin'
                  : '${weeksLabel(_weeks!)} · termina el ${_fmt(end)}',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario300),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, (_start, _weeks)),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared pieces (also used by the trainer-wide dashboard)
// ---------------------------------------------------------------------------

BoxDecoration _card() => BoxDecoration(
      color: RedesignColors.primario700,
      borderRadius: BorderRadius.circular(RedesignRadius.card),
      border: Border.all(
          color: RedesignColors.secundario300.withValues(alpha: 0.18)),
    );

Color planningStatusColor(PlanningStatus s) => switch (s) {
      PlanningStatus.pendingReview => RedesignColors.warning,
      PlanningStatus.reviewed => RedesignColors.success,
      PlanningStatus.inProgress => RedesignColors.actionPrimary,
      PlanningStatus.upcoming => RedesignColors.primario300,
      PlanningStatus.openEnded => RedesignColors.primario400,
    };

String planningPeriod(Map<String, dynamic> block) {
  final start = DateTime.parse(block['start_date'] as String);
  final endRaw = block['end_date'] as String?;
  if (endRaw == null) return 'Desde el ${shortDate(start)}';
  final end = DateTime.parse(endRaw);
  return '${shortDate(start)} – ${shortDate(end)} ${end.year} · '
      '${weeksLabel(planningWeeks(start, end))}';
}

class _BlockHeader extends StatelessWidget {
  final Map<String, dynamic> block;
  final PlanningSummary summary;
  final String? subtitle;
  const _BlockHeader(
      {required this.block, required this.summary, this.subtitle});

  @override
  Widget build(BuildContext context) {
    final title = (block['routines'] as Map?)?['title'] as String? ?? 'Rutina';
    final color = planningStatusColor(summary.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subtitle != null)
          Text(subtitle!,
              style: RedesignType.label.copyWith(
                  color: RedesignColors.primario200,
                  fontWeight: FontWeight.w600)),
        Text(title,
            style: RedesignType.bodyMd.copyWith(
                color: RedesignColors.primario50,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(planningPeriod(block),
            style: RedesignType.label
                .copyWith(color: RedesignColors.primario300)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _Chip(label: planningStatusLabel(summary.status), color: color),
            if (summary.currentWeek != null && summary.weeks.isNotEmpty)
              _Chip(
                label:
                    'Semana ${summary.currentWeek} de ${summary.weeks.length}',
                color: RedesignColors.primario200,
              ),
          ],
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final Color color;
  const _Chip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5), width: 0.5),
      ),
      child: Text(label,
          style: RedesignType.label
              .copyWith(color: color, fontWeight: FontWeight.w600)),
    );
  }
}

class _OverallBar extends StatelessWidget {
  final PlanningSummary summary;
  const _OverallBar({required this.summary});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                s.expected == 0
                    ? 'Todavía no empezó'
                    : '${s.done} de ${s.expected} entrenamientos',
                style: RedesignType.bodySm.copyWith(
                    color: RedesignColors.primario50,
                    fontWeight: FontWeight.w600),
              ),
            ),
            if (s.expected > 0)
              Text('${s.percent}%',
                  style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.secundario300,
                      fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 8),
        _Bar(ratio: s.ratio, height: 8),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  final double ratio;
  final double height;
  const _Bar({required this.ratio, this.height = 6});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LinearProgressIndicator(
        value: ratio,
        minHeight: height,
        backgroundColor: RedesignColors.primario600,
        valueColor:
            const AlwaysStoppedAnimation(RedesignColors.actionPrimary),
      ),
    );
  }
}

class _WeekRow extends StatelessWidget {
  final PlanningWeek week;
  final bool isCurrent;
  const _WeekRow({required this.week, required this.isCurrent});

  @override
  Widget build(BuildContext context) {
    final future = week.start.isAfter(dateOnly(DateTime.now()));
    final fg = future ? RedesignColors.primario400 : RedesignColors.primario50;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isCurrent
            ? RedesignColors.actionPrimary.withValues(alpha: 0.10)
            : RedesignColors.primario800,
        borderRadius: BorderRadius.circular(12),
        border: isCurrent
            ? Border.all(
                color: RedesignColors.actionPrimary.withValues(alpha: 0.6))
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 116,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Semana ${week.number}',
                    style: RedesignType.label
                        .copyWith(color: fg, fontWeight: FontWeight.w700)),
                Text('${shortDate(week.start)} – ${shortDate(week.end)}',
                    style: RedesignType.label.copyWith(
                        color: RedesignColors.primario400, fontSize: 11)),
              ],
            ),
          ),
          Expanded(child: _Bar(ratio: future ? 0 : week.ratio)),
          const SizedBox(width: 12),
          SizedBox(
            width: 36,
            child: Text(
              future ? '–' : '${week.done}/${week.expected}',
              textAlign: TextAlign.right,
              style: RedesignType.label
                  .copyWith(color: fg, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact, expandable row for one block: used for a student's past blocks
/// and in the trainer-wide dashboard (with [studentName] + [onOpen]).
class PlanningBlockTile extends StatefulWidget {
  final Map<String, dynamic> block;
  final PlanningSummary summary;
  final String? studentName;
  final VoidCallback? onOpen;

  /// Shown for scheduled blocks: removes the block before it starts.
  final VoidCallback? onCancel;

  const PlanningBlockTile({
    super.key,
    required this.block,
    required this.summary,
    this.studentName,
    this.onOpen,
    this.onCancel,
  });

  @override
  State<PlanningBlockTile> createState() => _PlanningBlockTileState();
}

class _PlanningBlockTileState extends State<PlanningBlockTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final note = (widget.block['review_note'] as String?)?.trim();
    return Container(
      decoration: _card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(RedesignRadius.card),
            onTap: widget.onOpen ?? () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _BlockHeader(
                            block: widget.block,
                            summary: s,
                            subtitle: widget.studentName),
                      ),
                      if (s.weeks.isNotEmpty && s.expected > 0)
                        Text('${s.percent}%',
                            style: RedesignType.bodyMd.copyWith(
                                color: RedesignColors.secundario300,
                                fontWeight: FontWeight.w700)),
                    ],
                  ),
                  if (s.weeks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _Bar(ratio: s.ratio),
                  ],
                  if (note != null && note.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('“$note”',
                        style: RedesignType.label.copyWith(
                            color: RedesignColors.primario200,
                            fontStyle: FontStyle.italic)),
                  ],
                ],
              ),
            ),
          ),
          if (widget.onCancel != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: TextButton.icon(
                onPressed: widget.onCancel,
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('Cancelar bloque'),
                style: TextButton.styleFrom(
                    foregroundColor: RedesignColors.primario300),
              ),
            ),
          if (_open && widget.onOpen == null && s.weeks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                children: [
                  for (final w in s.weeks)
                    _WeekRow(week: w, isCurrent: false),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Text(text,
            textAlign: TextAlign.center,
            style: RedesignType.bodySm
                .copyWith(color: RedesignColors.primario300)),
      ),
    );
  }
}

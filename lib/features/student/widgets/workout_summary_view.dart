import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../core/utils/billing_format.dart' show asInt, asStr;
import '../../../core/utils/workout_summary.dart';
import '../../../services/student_service.dart';

/// One line of "Lo que hiciste hoy".
class SummaryExercise {
  final String? exerciseId;
  final String name;
  final int sets;
  final int? reps;
  final double? topKg;

  const SummaryExercise({
    required this.exerciseId,
    required this.name,
    required this.sets,
    required this.reps,
    required this.topKg,
  });

  String get detail {
    final r = reps == null ? '' : 'x$reps';
    final w = topKg == null ? '' : ' - ${fmtKgEs(topKg!)}kg';
    return '$sets$r$w';
  }
}

/// "Entrenamiento finalizado" (Figma 1734:5657). Pure view over the finished
/// session's data plus two read-only queries (week progress, last session).
class WorkoutSummaryView extends ConsumerStatefulWidget {
  final Map<String, dynamic> routine;
  final int dayNumber;
  final DateTime? startedAt;
  final Duration totalTime;
  final Duration restTime;
  final List<SummaryExercise> exercises;
  final VoidCallback onFinish;
  final Widget? bottomNav;

  const WorkoutSummaryView({
    super.key,
    required this.routine,
    required this.dayNumber,
    required this.startedAt,
    required this.totalTime,
    required this.restTime,
    required this.exercises,
    required this.onFinish,
    this.bottomNav,
  });

  @override
  ConsumerState<WorkoutSummaryView> createState() => _WorkoutSummaryViewState();
}

class _WorkoutSummaryViewState extends ConsumerState<WorkoutSummaryView> {
  late final int _perWeek = trainingDaysPerWeek(widget.routine);
  late int _doneDays = 1;
  double? _liftedKg;
  bool _showAll = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final started = widget.startedAt ?? DateTime.now();
      final ctx =
          await ref.read(studentServiceProvider).getWorkoutSummaryContext(
                routineId: widget.routine['id'].toString(),
                dayNumber: widget.dayNumber,
                weekStart: weekStartLocal(started),
                before: started,
              );
      final today = <String, double>{
        for (final e in widget.exercises)
          if (e.exerciseId != null && e.topKg != null) e.exerciseId!: e.topKg!,
      };
      final delta = liftedDelta(today, ctx.previous?['set_logs']);
      if (!mounted) return;
      setState(() {
        _doneDays =
            daysCompletedThisWeek(ctx.weekDays, widget.dayNumber, _perWeek);
        _liftedKg = ctx.previous != null && delta > 0 ? delta : null;
      });
    } catch (_) {
      // Read-only extras: keep the defaults (1/N, no "lifted more" line).
    }
  }

  String get _dayLabel {
    String? title;
    for (final t in (widget.routine['routine_day_titles'] as List?) ??
        const []) {
      if (t is Map && asInt(t['day_number']) == widget.dayNumber) {
        title = asStr(t['title'])?.trim();
      }
    }
    final base = 'Día ${widget.dayNumber}';
    return title == null || title.isEmpty ? base : '$base - $title';
  }

  Future<void> _share(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final b = StringBuffer()
      ..writeln('¡Entrenamiento completado! 💪')
      ..writeln('${asStr(widget.routine['title']) ?? 'Rutina'} · $_dayLabel')
      ..writeln()
      ..writeln('Tiempo total: ${minutesOf(widget.totalTime)} min')
      ..writeln(
          'Ejercicio: ${minutesOf(widget.totalTime - widget.restTime)} min')
      ..writeln('Descansos: ${minutesOf(widget.restTime)} min');
    if (_liftedKg != null) {
      b.writeln('¡Levanté ${fmtKgEs(_liftedKg!)}kg más que la semana pasada!');
    }
    b
      ..writeln()
      ..writeln('Lo que hice hoy:');
    for (final e in widget.exercises) {
      b.writeln('• ${e.name}: ${e.detail}');
    }
    await Share.share(b.toString().trimRight(), sharePositionOrigin: origin);
  }

  @override
  Widget build(BuildContext context) {
    final exercises = widget.exercises;
    final visible =
        _showAll || exercises.length <= 3 ? exercises : exercises.sublist(0, 3);
    final restTime = widget.restTime;
    final workoutTime = widget.totalTime - restTime;

    return Scaffold(
      extendBody: true,
      backgroundColor: RedesignColors.background,
      bottomNavigationBar: widget.bottomNav,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              RedesignColors.primario900,
              RedesignColors.primario950,
              Color(0xFF0B1118),
            ],
          ),
        ),
        child: SafeArea(
          bottom: widget.bottomNav == null,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                24, 8, 24, widget.bottomNav == null ? 24 : 130),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: widget.onFinish,
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: RedesignColors.primario50, size: 28),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: _ProgressRing(done: _doneDays, total: _perWeek),
                ),
                const SizedBox(height: 20),
                const Text(
                  '¡Entrenamiento completado!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.primario50,
                    fontSize: 32,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _dayLabel,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.primario200,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    color: RedesignColors.primario700.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: IntrinsicHeight(
                    child: Row(
                      children: [
                        _SummaryStat(
                            minutes: minutesOf(widget.totalTime),
                            label: 'Tiempo total'),
                        const _StatDivider(),
                        _SummaryStat(
                            minutes: minutesOf(workoutTime), label: 'Ejercicio'),
                        const _StatDivider(),
                        _SummaryStat(
                            minutes: minutesOf(restTime), label: 'Descansos'),
                      ],
                    ),
                  ),
                ),
                if (_liftedKg != null) ...[
                  const SizedBox(height: 16),
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 14,
                      ),
                      children: [
                        const TextSpan(text: '¡Levantaste '),
                        TextSpan(
                          text: '${fmtKgEs(_liftedKg!)}kg',
                          style: const TextStyle(
                            color: RedesignColors.success,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const TextSpan(text: ' más que la semana pasada!'),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 28),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Lo que hiciste hoy',
                        style: TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario50,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '${exercises.length} ejercicio${exercises.length == 1 ? '' : 's'}',
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario300,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
                  decoration: BoxDecoration(
                    color: RedesignColors.primario700.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < visible.length; i++) ...[
                        if (i > 0)
                          Divider(
                              height: 1,
                              color: RedesignColors.primario500
                                  .withValues(alpha: 0.5)),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  visible[i].name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'Metropolis',
                                    color: RedesignColors.primario200,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                visible[i].detail,
                                style: const TextStyle(
                                  fontFamily: 'Metropolis',
                                  color: RedesignColors.primario50,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (visible.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            'Sin series registradas',
                            style: TextStyle(
                              fontFamily: 'Metropolis',
                              color: RedesignColors.primario400,
                              fontSize: 14,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (exercises.length > 3) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _showAll = !_showAll),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          _showAll
                              ? 'Mostrar menos'
                              : 'Mostrar los ${exercises.length} ejercicios',
                          style: const TextStyle(
                            fontFamily: 'Metropolis',
                            color: RedesignColors.secundario300,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: widget.onFinish,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: RedesignColors.actionPrimary,
                    foregroundColor: RedesignColors.onActionPrimary,
                    minimumSize: const Size(double.infinity, 56),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  child: const Text(
                    'Finalizar',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Metropolis',
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Builder(
                  builder: (btnContext) => OutlinedButton.icon(
                    onPressed: () => _share(btnContext),
                    icon: const Icon(Icons.file_upload_outlined, size: 22),
                    label: const Text(
                      'Compartir',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'Metropolis',
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: RedesignColors.actionPrimary,
                      minimumSize: const Size(double.infinity, 56),
                      side: const BorderSide(
                          color: RedesignColors.actionPrimary, width: 1),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30)),
                    ),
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

class _ProgressRing extends StatelessWidget {
  final int done;
  final int total;
  const _ProgressRing({required this.done, required this.total});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 188,
      height: 188,
      child: CustomPaint(
        painter: _RingPainter(total <= 0 ? 0 : (done / total).clamp(0.0, 1.0)),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$done/$total',
                style: const TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.primario50,
                  fontSize: 44,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              const Text(
                'días',
                style: TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.primario200,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  _RingPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 9.0;
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = RedesignColors.primario900
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = RedesignColors.actionPrimary.withValues(alpha: 0.12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = RedesignColors.actionPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress;
}

class _StatDivider extends StatelessWidget {
  const _StatDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        color: RedesignColors.primario400.withValues(alpha: 0.6),
      );
}

class _SummaryStat extends StatelessWidget {
  final int minutes;
  final String label;
  const _SummaryStat({required this.minutes, required this.label});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$minutes',
                  style: const TextStyle(fontSize: 24),
                ),
                const TextSpan(text: ' min', style: TextStyle(fontSize: 14)),
              ],
            ),
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario400,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

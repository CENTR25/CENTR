import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/check_in_recap.dart';
import '../../services/trainer_service.dart';
import '../../widgets/check_in_photo.dart';
import '../shared/redesign_toast.dart';
import 'student_detail_screen.dart' show studentDetailProvider;

// ---------------------------------------------------------------------------
// "Recap del mes" (Figma 1772:5914): trainer's review of a student's latest
// check-in. Numbers come from computeCheckInRecap (pure, unit-tested); this
// screen only renders them and drives the review / feedback actions.
// ---------------------------------------------------------------------------

/// exercise_id -> name, keyed by the sorted id list so the provider caches.
final _recapExerciseNamesProvider = FutureProvider.autoDispose
    .family<Map<String, String>, String>((ref, joinedIds) {
  final ids = joinedIds.isEmpty ? <String>[] : joinedIds.split(',');
  return ref.watch(trainerServiceProvider).getExerciseNames(ids);
});

class CheckInRecapScreen extends ConsumerStatefulWidget {
  final String studentId;
  const CheckInRecapScreen({super.key, required this.studentId});

  @override
  ConsumerState<CheckInRecapScreen> createState() => _CheckInRecapScreenState();
}

class _CheckInRecapScreenState extends ConsumerState<CheckInRecapScreen> {
  bool _busy = false;

  void _refresh() {
    ref.invalidate(studentDetailProvider(widget.studentId));
    ref.invalidate(myStudentsProvider);
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: RedesignColors.danger),
    );
  }

  Future<void> _markReviewed(CheckInRecap recap) async {
    setState(() => _busy = true);
    try {
      await ref.read(trainerServiceProvider).markCheckInReviewed(recap.checkInId);
      _refresh();
      if (mounted) showRedesignToast(context, title: 'Check-in revisado');
    } catch (e) {
      if (mounted) _showError('No se pudo marcar: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFeedback(CheckInRecap recap) async {
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // The sheet captures the OPENER's theme (legacy violet): pin it inside.
      builder: (_) => Theme(
        data: RedesignTheme.theme,
        child: _FeedbackSheet(initial: recap.feedback ?? ''),
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(trainerServiceProvider)
          .sendCheckInFeedback(recap.checkInId, text.trim());
      _refresh();
      if (mounted) showRedesignToast(context, title: 'Feedback enviado');
    } catch (e) {
      if (mounted) _showError('No se pudo enviar: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final studentAsync = ref.watch(studentDetailProvider(widget.studentId));
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: RedesignColors.primario50),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text(
            'Recap del mes',
            style: TextStyle(
              color: RedesignColors.primario50,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              fontFamily: 'Metropolis',
            ),
          ),
        ),
        body: studentAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: RedesignColors.actionPrimary),
          ),
          error: (e, _) => Center(
            child: Text('Error: $e',
                style: const TextStyle(color: RedesignColors.danger, fontFamily: 'Metropolis')),
          ),
          data: (student) {
            final recap = student == null ? null : computeCheckInRecap(student);
            if (recap == null) {
              return const Center(
                child: Text(
                  'No encontramos al alumno',
                  style: TextStyle(color: RedesignColors.primario300, fontFamily: 'Metropolis'),
                ),
              );
            }
            return _RecapBody(
              recap: recap,
              busy: _busy,
              onMarkReviewed: () => _markReviewed(recap),
              onFeedback: () => _openFeedback(recap),
            );
          },
        ),
      ),
    );
  }
}

class _RecapBody extends ConsumerWidget {
  final CheckInRecap recap;
  final bool busy;
  final VoidCallback onMarkReviewed;
  final VoidCallback onFeedback;

  const _RecapBody({
    required this.recap,
    required this.busy,
    required this.onMarkReviewed,
    required this.onFeedback,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = recap.topGains.map((g) => g.exerciseId).toList()..sort();
    final names = ref.watch(_recapExerciseNamesProvider(ids.join(','))).valueOrNull ??
        const <String, String>{};

    final adherence = recap.adherencePct;
    final weightDelta = recap.weightDelta;
    final since = recap.daysSinceLastWorkout;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: RedesignColors.primario700,
              borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
            ),
            child: Text(
              'RECAP DE ${recap.monthName.toUpperCase()}',
              style: const TextStyle(
                color: RedesignColors.primario200,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                fontFamily: 'Metropolis',
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _StatTile(
                  label: 'Entrenamientos',
                  value: recap.sessionsPlanned > 0
                      ? '${recap.sessionsDone}/${recap.sessionsPlanned}'
                      : '${recap.sessionsDone}',
                  caption: adherence != null
                      ? '${adherence.clamp(0, 100)}% de adherencia'
                      : 'Sin rutina activa',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  label: 'Peso',
                  value: weightDelta == null ? '—' : formatKgDelta(weightDelta),
                  caption: recap.weightNow == null
                      ? 'Sin registros'
                      : '${formatKgNumber(recap.weightNow!)} kg hoy',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatTile(
                  label: 'Récords de carga',
                  value: '+${recap.loadRecords}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  label: 'Días sin entrenar',
                  value: since == null ? '—' : '$since',
                  warning: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const _SectionTitle('Progreso de cargas'),
          const SizedBox(height: 12),
          if (recap.topGains.isEmpty)
            const _EmptyNote('Sin mejoras de carga en este período')
          else
            for (final g in recap.topGains)
              _GainRow(name: names[g.exerciseId] ?? 'Ejercicio', gain: g),
          if (!recap.hasCheckIn) ...[
            const SizedBox(height: 24),
            const _EmptyNote(
                'Todavía no envió un check-in: este recap muestra su actividad de los últimos 30 días.'),
          ] else ...[
          const SizedBox(height: 24),
          const _SectionTitle('Antes y ahora'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PhotoTile(
                  url: recap.beforePhotoUrl,
                  label: recap.beforeDate == null
                      ? 'Antes'
                      : 'Antes - ${shortDateEs(recap.beforeDate!)}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _PhotoTile(
                  url: recap.afterPhotoUrl,
                  label: recap.afterDate == null
                      ? 'Ahora'
                      : 'Ahora - ${shortDateEs(recap.afterDate!)}',
                ),
              ),
            ],
          ),
          if ((recap.feedback ?? '').isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: RedesignColors.primario800,
                borderRadius: BorderRadius.circular(RedesignRadius.banner),
                border: Border.all(
                  color: RedesignColors.secundario300.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Tu feedback enviado',
                    style: TextStyle(
                      color: RedesignColors.secundario300,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Metropolis',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    recap.feedback!,
                    style: const TextStyle(
                      color: RedesignColors.primario100,
                      fontSize: 14,
                      fontFamily: 'Metropolis',
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: busy || recap.isReviewed ? null : onMarkReviewed,
              child: Text(
                recap.isReviewed ? 'Check-in revisado' : 'Marcar check-in como revisado',
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: busy ? null : onFeedback,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                foregroundColor: RedesignColors.actionPrimary,
                side: const BorderSide(color: RedesignColors.actionPrimary),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(RedesignRadius.buttonLg),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Metropolis',
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              child: Text(
                (recap.feedback ?? '').isEmpty
                    ? 'Enviar feedback al alumno'
                    : 'Editar feedback al alumno',
              ),
            ),
          ),
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          color: RedesignColors.primario50,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          fontFamily: 'Metropolis',
        ),
      );
}

class _EmptyNote extends StatelessWidget {
  final String text;
  const _EmptyNote(this.text);

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: RedesignColors.surface,
          borderRadius: BorderRadius.circular(RedesignRadius.banner),
        ),
        child: Text(
          text,
          style: const TextStyle(
            color: RedesignColors.primario400,
            fontSize: 13,
            fontFamily: 'Metropolis',
          ),
        ),
      );
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final bool warning;

  const _StatTile({
    required this.label,
    required this.value,
    this.caption,
    this.warning = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 96),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: warning ? RedesignColors.advertencia900 : RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.banner + 5),
        border: warning
            ? Border.all(color: RedesignColors.advertencia800.withValues(alpha: 0.6))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: warning ? RedesignColors.advertencia200 : RedesignColors.primario200,
              fontSize: 13,
              fontFamily: 'Metropolis',
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              color: warning ? RedesignColors.advertencia400 : RedesignColors.primario50,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              fontFamily: 'Metropolis',
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(
              caption!,
              style: const TextStyle(
                color: RedesignColors.primario200,
                fontSize: 12,
                fontFamily: 'Metropolis',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GainRow extends StatelessWidget {
  final String name;
  final LoadGain gain;
  const _GainRow({required this.name, required this.gain});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.banner),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: RedesignColors.primario50,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Metropolis',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatKgNumber(gain.from)} kg → ${formatKgNumber(gain.to)} kg',
                  style: const TextStyle(
                    color: RedesignColors.primario200,
                    fontSize: 13,
                    fontFamily: 'Metropolis',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: RedesignColors.secundario900,
              borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
              border: Border.all(color: RedesignColors.secundario500),
            ),
            child: Text(
              formatKgDelta(gain.delta),
              style: const TextStyle(
                color: RedesignColors.secundario300,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFamily: 'Metropolis',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  final String? url;
  final String label;
  const _PhotoTile({required this.url, required this.label});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(RedesignRadius.banner + 5),
      child: Container(
        color: RedesignColors.primario700,
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 0.9,
              child: Container(
                width: double.infinity,
                color: Colors.black,
                // Image.network via CheckInPhoto: CachedNetworkImage repaints
                // black on Flutter web (see lessons 2026-09-29).
                child: url == null
                    ? const Center(
                        child: Icon(Icons.photo_camera_outlined,
                            color: RedesignColors.primario500, size: 32),
                      )
                    : CheckInPhoto(url: url!, cacheWidth: 600),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                label,
                style: const TextStyle(
                  color: RedesignColors.primario100,
                  fontSize: 13,
                  fontFamily: 'Metropolis',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedbackSheet extends StatefulWidget {
  final String initial;
  const _FeedbackSheet({required this.initial});

  @override
  State<_FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<_FeedbackSheet> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottom),
      decoration: const BoxDecoration(
        color: RedesignColors.primario900,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: RedesignColors.primario500,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Feedback para el alumno',
              style: TextStyle(
                color: RedesignColors.primario50,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                fontFamily: 'Metropolis',
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Lo verá junto a su check-in. También se marcará como revisado.',
              style: TextStyle(
                color: RedesignColors.primario300,
                fontSize: 13,
                fontFamily: 'Metropolis',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _ctrl,
              autofocus: true,
              minLines: 4,
              maxLines: 8,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(color: RedesignColors.primario50, fontFamily: 'Metropolis'),
              decoration: const InputDecoration(
                hintText: 'Escribe tu feedback…',
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, _ctrl.text),
              child: const Text('Enviar feedback'),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/check_in_recap.dart';
import '../../services/trainer_service.dart';
import '../shared/check_in_recap_view.dart';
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

    return CheckInRecapView(
      recap: recap,
      exerciseNames: names,
      noCheckInNote:
          'Todavía no envió un check-in: este recap muestra su actividad de los últimos 30 días.',
      feedbackLabel: 'Tu feedback enviado',
      footer: [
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

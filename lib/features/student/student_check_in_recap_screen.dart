import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/check_in_recap.dart';
import '../../services/student_service.dart';
import '../shared/check_in_recap_view.dart';

// ---------------------------------------------------------------------------
// Student's own read-only "Recap del mes": the same numbers and photos the
// trainer reviews, without the review / feedback actions. Opened from the card
// at the top of the training history.
// ---------------------------------------------------------------------------

/// The signed-in student's recap, or null when there is nothing to show yet
/// (no check-in, no completed session and no recorded weight).
final myCheckInRecapProvider =
    FutureProvider.autoDispose<CheckInRecap?>((ref) async {
  final data = await ref.watch(studentServiceProvider).getMyRecapData();
  if (data == null) return null;
  final recap = computeCheckInRecap(data);
  final empty = !recap.hasCheckIn &&
      recap.sessionsDone == 0 &&
      recap.weightNow == null;
  return empty ? null : recap;
});

/// exercise_id -> name, keyed by the sorted id list so the provider caches.
final _myRecapExerciseNamesProvider = FutureProvider.autoDispose
    .family<Map<String, String>, String>((ref, joinedIds) {
  final ids = joinedIds.isEmpty ? <String>[] : joinedIds.split(',');
  return ref.watch(studentServiceProvider).getExerciseNames(ids);
});

/// Card at the very top of the training history; hidden while loading, on
/// error, or when there is no recap yet.
class StudentRecapCard extends ConsumerWidget {
  const StudentRecapCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recap = ref.watch(myCheckInRecapProvider).valueOrNull;
    if (recap == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => StudentCheckInRecapScreen(recap: recap),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RedesignColors.surface,
            borderRadius: BorderRadius.circular(RedesignRadius.card),
            border: Border.all(
              color: RedesignColors.secundario300.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: RedesignColors.secundario700,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.trending_up_rounded,
                    color: RedesignColors.secundario200),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tu recap de ${recap.monthName}',
                      style: const TextStyle(
                        color: RedesignColors.primario50,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'Metropolis',
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Mirá tu progreso: peso, cargas y adherencia',
                      style: TextStyle(
                        color: RedesignColors.primario300,
                        fontSize: 13,
                        fontFamily: 'Metropolis',
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: RedesignColors.primario300),
            ],
          ),
        ),
      ),
    );
  }
}

class StudentCheckInRecapScreen extends ConsumerWidget {
  final CheckInRecap recap;
  const StudentCheckInRecapScreen({super.key, required this.recap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = recap.topGains.map((g) => g.exerciseId).toList()..sort();
    final names =
        ref.watch(_myRecapExerciseNamesProvider(ids.join(','))).valueOrNull ??
            const <String, String>{};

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
        body: CheckInRecapView(
          recap: recap,
          exerciseNames: names,
          noCheckInNote:
              'Todavía no enviaste un check-in: este recap muestra tu actividad de los últimos 30 días.',
          feedbackLabel: 'Feedback de tu entrenador',
        ),
      ),
    );
  }
}

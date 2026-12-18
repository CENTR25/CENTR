import 'package:flutter/material.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/check_in_recap.dart';
import '../../widgets/check_in_photo.dart';
import '../student/student_check_in_history_screen.dart'
    show CheckInPhotoViewerScreen;

// ---------------------------------------------------------------------------
// "Recap del mes" (Figma 1772:5914) body, shared by the trainer review screen
// and the student's read-only recap. Numbers come from computeCheckInRecap.
// ---------------------------------------------------------------------------

/// Read-only rendering of a [CheckInRecap]: stats, load gains, before/after
/// photos (tap to open full-screen) and the trainer's feedback. Shared by the
/// trainer's review screen and the student's own recap; role-specific copy and
/// actions come in as parameters.
class CheckInRecapView extends StatelessWidget {
  final CheckInRecap recap;

  /// exercise_id -> name for [CheckInRecap.topGains]; missing ids fall back.
  final Map<String, String> exerciseNames;

  /// Shown instead of the photos section when there is no check-in yet.
  final String noCheckInNote;

  /// Caption above the trainer's feedback text.
  final String feedbackLabel;

  /// Extra widgets after the feedback (trainer review actions).
  final List<Widget> footer;

  const CheckInRecapView({
    super.key,
    required this.recap,
    required this.exerciseNames,
    required this.noCheckInNote,
    required this.feedbackLabel,
    this.footer = const [],
  });

  // Before/after photos open in the shared swipeable, pinch-zoomable viewer.
  void _openPhoto(BuildContext context, String url) {
    final urls = [
      if (recap.beforePhotoUrl != null) recap.beforePhotoUrl!,
      if (recap.afterPhotoUrl != null) recap.afterPhotoUrl!,
    ];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Theme(
          data: RedesignTheme.theme,
          child: CheckInPhotoViewerScreen(
            urls: urls,
            initialIndex: urls.indexOf(url).clamp(0, urls.length - 1),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = exerciseNames;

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
            _EmptyNote(noCheckInNote),
          ] else ...[
          const SizedBox(height: 24),
          const _SectionTitle('Antes y ahora'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PhotoTile(
                  url: recap.beforePhotoUrl,
                  onTap: (u) => _openPhoto(context, u),
                  label: recap.beforeDate == null
                      ? 'Antes'
                      : 'Antes - ${shortDateEs(recap.beforeDate!)}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _PhotoTile(
                  url: recap.afterPhotoUrl,
                  onTap: (u) => _openPhoto(context, u),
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
                  Text(
                    feedbackLabel,
                    style: const TextStyle(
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
          ...footer,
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
  final ValueChanged<String> onTap;
  const _PhotoTile({required this.url, required this.label, required this.onTap});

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
                    : GestureDetector(
                        onTap: () => onTap(url!),
                        child: CheckInPhoto(url: url!, cacheWidth: 600),
                      ),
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

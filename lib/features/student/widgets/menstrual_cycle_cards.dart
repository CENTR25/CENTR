import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../core/utils/menstrual_cycle.dart';
import '../../../services/menstrual_cycle_service.dart';

const kCycleEstimateDisclaimer =
    'Es una estimación según tus registros, no un diagnóstico médico.';

String _inDays(int n) => switch (n) {
      0 => 'hoy',
      1 => 'en 1 día',
      _ => 'en $n días',
    };

DateTime _todayLocal() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Date picker for "first day of the period" (today or earlier).
Future<DateTime?> pickPeriodStartDate(BuildContext context,
    {DateTime? initial}) {
  final today = _todayLocal();
  final init = initial == null || initial.isAfter(today) ? today : initial;
  return showDatePicker(
    context: context,
    initialDate: init,
    firstDate: today.subtract(const Duration(days: 730)),
    lastDate: today,
    helpText: 'Primer día del período',
    cancelText: 'Cancelar',
    confirmText: 'Aceptar',
    builder: (ctx, child) => Theme(data: RedesignTheme.theme, child: child!),
  );
}

void _snack(BuildContext context, String msg) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      backgroundColor: RedesignColors.primario700,
      content:
          Text(msg, style: const TextStyle(color: RedesignColors.primario50)),
    ),
  );
}

/// Picks a date and logs it as a period start. Returns true when saved.
Future<bool> logPeriodStartFlow(BuildContext context, WidgetRef ref) async {
  // Capture before any await: this widget may rebuild/dispose meanwhile.
  final service = ref.read(menstrualCycleServiceProvider);
  final container = ProviderScope.containerOf(context);
  final picked = await pickPeriodStartDate(context);
  if (picked == null) return false;
  try {
    await service.addEntry(picked);
  } catch (e) {
    debugPrint('Error logging period start: $e');
    if (context.mounted) {
      _snack(context, 'No se pudo guardar la fecha (¿ya la registraste?)');
    }
    return false;
  }
  container.invalidate(menstrualCycleEntriesProvider);
  if (context.mounted) _snack(context, 'Listo, registramos la fecha.');
  return true;
}

/// All cycle cards for the student home, in priority order (at most one of
/// prompt / check-in / pre-period, plus the post-period banner). Renders
/// nothing for students who never opted in (except the one-time prompt) or
/// when the cycle tables can't be read. [padding] wraps each visible card.
class MenstrualCycleHomeCards extends ConsumerWidget {
  final EdgeInsetsGeometry padding;
  const MenstrualCycleHomeCards({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = <Widget>[];

    if (ref.watch(menstrualCyclePromptProvider).valueOrNull == true) {
      cards.add(const _OptInPromptCard());
    }

    final state = ref.watch(menstrualCycleHomeStateProvider).valueOrNull;
    if (state != null) {
      final dismissed = ref.watch(menstrualCycleDismissedProvider);
      final snoozedUntil = ref.watch(menstrualCycleCheckInSnoozeProvider);
      final today = _todayLocal();
      final p = state.prediction;

      final checkIn = state.needsCheckIn &&
          (snoozedUntil == null || !today.isBefore(snoozedUntil));
      final preKey = p == null ? '' : 'pre:${toDateColumn(p.nextStart)}';
      final post = state.postPeriodStart;
      final postKey = post == null ? '' : 'post:${toDateColumn(post)}';

      if (checkIn) {
        cards.add(const _CheckInCard());
      } else if (state.preWarning && p != null && !dismissed.contains(preKey)) {
        cards.add(_Banner(
          text: 'Se aproxima tu ciclo menstrual (${_inDays(p.daysUntil)}). '
              'Reducí la intensidad para mantenerte en orden.',
          onClose: () => _dismiss(ref, preKey),
        ));
      }
      if (post != null && !dismissed.contains(postKey)) {
        cards.add(_Banner(
          text: 'Ya se te está yendo el período, ya podés empezar a subir la '
              'intensidad.',
          onClose: () => _dismiss(ref, postKey),
        ));
      }
    }

    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final c in cards) Padding(padding: padding, child: c)],
    );
  }

  static void _dismiss(WidgetRef ref, String key) {
    ref
        .read(menstrualCycleDismissedProvider.notifier)
        .update((s) => {...s, key});
  }
}

// ---------------------------------------------------------------------------
// Card shell + buttons (explicit RedesignColors so nothing inherits violet)
// ---------------------------------------------------------------------------

class _CardShell extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const _CardShell({
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: RedesignColors.primario800,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: RedesignColors.secundario700),
      ),
      child: child,
    );
  }
}

const _cardText = TextStyle(
  fontFamily: 'Metropolis',
  color: RedesignColors.primario50,
  fontSize: 14,
  fontWeight: FontWeight.w600,
  height: 1.35,
);
const _disclaimer = TextStyle(
  fontFamily: 'Metropolis',
  color: RedesignColors.primario400,
  fontSize: 12,
);

class _ActionButtons extends StatelessWidget {
  final String primary;
  final String secondary;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;
  const _ActionButtons({
    required this.primary,
    required this.secondary,
    required this.onPrimary,
    required this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(
        fontFamily: 'Metropolis', fontSize: 14, fontWeight: FontWeight.w700);
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(30));
    return Row(
      children: [
        Expanded(
          child: ElevatedButton(
            onPressed: onPrimary,
            style: ElevatedButton.styleFrom(
              backgroundColor: RedesignColors.actionPrimary,
              foregroundColor: RedesignColors.onActionPrimary,
              disabledBackgroundColor: RedesignColors.primario600,
              disabledForegroundColor: RedesignColors.primario400,
              elevation: 0,
              // Inside a Row: override the theme's infinite minimum width.
              minimumSize: const Size(0, 42),
              shape: shape,
            ),
            child: Text(primary, style: label),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextButton(
            onPressed: onSecondary,
            style: TextButton.styleFrom(
              foregroundColor: RedesignColors.primario300,
              minimumSize: const Size(0, 42),
              shape: shape,
            ),
            child: Text(secondary, style: label),
          ),
        ),
      ],
    );
  }
}

/// Dismissible (session-local) informational banner.
class _Banner extends StatelessWidget {
  final String text;
  final VoidCallback onClose;
  const _Banner({required this.text, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.water_drop_outlined,
                color: RedesignColors.secundario300, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: _cardText),
                const SizedBox(height: 6),
                const Text(kCycleEstimateDisclaimer, style: _disclaimer),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cerrar',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded,
                color: RedesignColors.primario300, size: 20),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

/// One-time opt-in prompt. The answer is stored server-side
/// (prompt_answered_at) so it never reappears on another device.
class _OptInPromptCard extends ConsumerStatefulWidget {
  const _OptInPromptCard();

  @override
  ConsumerState<_OptInPromptCard> createState() => _OptInPromptCardState();
}

class _OptInPromptCardState extends ConsumerState<_OptInPromptCard> {
  bool _busy = false;

  Future<void> _answer(bool enable) async {
    setState(() => _busy = true);
    final service = ref.read(menstrualCycleServiceProvider);
    final container = ProviderScope.containerOf(context);
    try {
      await service.answerPrompt(enable: enable);
    } catch (e) {
      debugPrint('Error answering cycle prompt: $e');
      if (mounted) {
        setState(() => _busy = false);
        _snack(context, 'No se pudo guardar tu respuesta');
      }
      return;
    }
    if (enable && mounted) {
      await logPeriodStartFlow(context, ref);
    }
    // Refreshing settings hides this card (answered) and, after "Sí", shows
    // the tracking cards.
    container.invalidate(menstrualCycleSettingsProvider);
  }

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.water_drop_outlined,
                  color: RedesignColors.secundario300, size: 22),
              SizedBox(width: 12),
              Expanded(
                child: Text('¿Querés registrar tu ciclo menstrual?',
                    style: _cardText),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.only(left: 34),
            child: Text(
              'Te avisamos unos días antes para que ajustes la intensidad. '
              'Solo vos ves estos datos; tu entrenador no tiene acceso.',
              style: _disclaimer,
            ),
          ),
          const SizedBox(height: 12),
          _ActionButtons(
            primary: 'Sí',
            secondary: 'Ahora no',
            onPrimary: _busy ? null : () => _answer(true),
            onSecondary: _busy ? null : () => _answer(false),
          ),
        ],
      ),
    );
  }
}

/// Monthly "¿Ya te vino?" check-in once the predicted start has arrived and
/// nothing was logged around it. "Todavía no" snoozes it for 2 days
/// (session-local).
class _CheckInCard extends ConsumerWidget {
  const _CheckInCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.water_drop_outlined,
                  color: RedesignColors.secundario300, size: 22),
              SizedBox(width: 12),
              Expanded(
                child:
                    Text('¿Ya te vino? Registrá el día', style: _cardText),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ActionButtons(
            primary: 'Registrar',
            secondary: 'Todavía no',
            onPrimary: () => logPeriodStartFlow(context, ref),
            onSecondary: () => ref
                .read(menstrualCycleCheckInSnoozeProvider.notifier)
                .state = _todayLocal()
                .add(const Duration(days: kCheckInSnoozeDays)),
          ),
        ],
      ),
    );
  }
}

/// Short tip on the Entrenar screen from 5 days before the predicted start
/// until that day (independent of the home-banner dismissal).
class MenstrualCycleTrainingTip extends ConsumerWidget {
  final EdgeInsetsGeometry padding;
  const MenstrualCycleTrainingTip({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(menstrualCycleHomeStateProvider).valueOrNull;
    final p = state?.prediction;
    if (state == null || !state.preWarning || p == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: RedesignColors.secundario900,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.water_drop_outlined,
                color: RedesignColors.secundario300, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tu ciclo se acerca (${_inDays(p.daysUntil)}). Escuchá a tu '
                'cuerpo y bajá la intensidad si lo necesitás. (Estimación)',
                style: const TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.secundario100,
                  fontSize: 13,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

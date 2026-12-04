import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../core/utils/menstrual_cycle.dart' show toDateColumn;
import '../../../models/menstrual_cycle_log.dart';
import '../../../services/menstrual_cycle_service.dart';

const _title = TextStyle(
  fontFamily: 'Metropolis',
  color: RedesignColors.primario50,
  fontSize: 16,
  fontWeight: FontWeight.w700,
);
const _body = TextStyle(
  fontFamily: 'Metropolis',
  color: RedesignColors.primario300,
  fontSize: 14,
  height: 1.4,
);
const _muted = TextStyle(
  fontFamily: 'Metropolis',
  color: RedesignColors.primario400,
  fontSize: 12,
);

DateTime _today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Contraceptive method + "how do you feel today" (mood + symptoms) + recent
/// log. Private to the student: stored in owner-only tables that trainers can
/// never read, even when she shares her period dates.
class MenstrualCycleHealthSection extends ConsumerStatefulWidget {
  const MenstrualCycleHealthSection({super.key});

  @override
  ConsumerState<MenstrualCycleHealthSection> createState() =>
      _MenstrualCycleHealthSectionState();
}

class _MenstrualCycleHealthSectionState
    extends ConsumerState<MenstrualCycleHealthSection> {
  String? _mood;
  final Set<String> _symptoms = {};
  bool _seeded = false;
  bool _busy = false;

  MenstrualCycleService get _service => ref.read(menstrualCycleServiceProvider);

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor:
          error ? RedesignColors.peligro700 : RedesignColors.primario700,
      content: Text(msg,
          style: const TextStyle(color: RedesignColors.primario50)),
    ));
  }

  Future<void> _pickMethod(String? current) async {
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: SimpleDialog(
          backgroundColor: RedesignColors.primario700,
          title: const Text('Método anticonceptivo', style: _title),
          children: [
            for (final e in kContraceptiveMethods.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, e.key),
                child: Row(
                  children: [
                    Icon(
                      e.key == current
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: RedesignColors.secundario300,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Text(e.value, style: _body),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (result == null || result == current || !mounted) return;
    try {
      await _service.setContraceptiveMethod(result);
      ref.invalidate(menstrualContraceptiveProvider);
    } catch (e) {
      debugPrint('Contraceptive save error: $e');
      _toast('No se pudo guardar', error: true);
    }
  }

  Future<void> _saveToday() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_mood == null && _symptoms.isEmpty) {
        await _service.deleteLog(_today());
      } else {
        await _service.saveLog(_today(),
            mood: _mood, symptoms: _symptoms.toList());
      }
      ref.invalidate(menstrualCycleLogsProvider);
      _toast('Guardado');
    } catch (e) {
      debugPrint('Cycle log save error: $e');
      _toast('No se pudo guardar', error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final method = ref.watch(menstrualContraceptiveProvider).valueOrNull;
    final logs = ref.watch(menstrualCycleLogsProvider).valueOrNull ?? const [];

    // Prefill the editor once with today's existing log.
    if (!_seeded && ref.watch(menstrualCycleLogsProvider).hasValue) {
      _seeded = true;
      final key = toDateColumn(_today());
      for (final l in logs) {
        if (toDateColumn(l.date) == key) {
          _mood = l.mood;
          _symptoms.addAll(l.symptoms);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _box(
          padding: EdgeInsets.zero,
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            onTap: () => _pickMethod(method),
            title: const Text('Método anticonceptivo', style: _title),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                method == null
                    ? 'Tocá para indicar cuál usás.'
                    : kContraceptiveMethods[method] ?? method,
                style: _body,
              ),
            ),
            trailing: const Icon(Icons.edit_outlined,
                color: RedesignColors.secundario300, size: 20),
          ),
        ),
        const SizedBox(height: 16),
        _box(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('¿Cómo te sentís hoy?', style: _title),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in kCycleMoods.entries)
                    ChoiceChip(
                      label: Text('${e.value.emoji} ${e.value.label}'),
                      selected: _mood == e.key,
                      onSelected: (v) =>
                          setState(() => _mood = v ? e.key : null),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const Text('Síntomas', style: _title),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in kCycleSymptoms.entries)
                    FilterChip(
                      label: Text(e.value),
                      selected: _symptoms.contains(e.key),
                      onSelected: (v) => setState(() {
                        v ? _symptoms.add(e.key) : _symptoms.remove(e.key);
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _busy ? null : _saveToday,
                style: ElevatedButton.styleFrom(
                  backgroundColor: RedesignColors.actionPrimary,
                  foregroundColor: RedesignColors.onActionPrimary,
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                ),
                child: const Text('Guardar el día'),
              ),
              const SizedBox(height: 10),
              const Text(
                'Solo vos ves esta información: tu profe no la puede ver.',
                style: _muted,
              ),
            ],
          ),
        ),
        if (logs.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Últimos días', style: _title),
          const SizedBox(height: 10),
          _box(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < logs.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: RedesignColors.primario600,
                      indent: 18,
                      endIndent: 18,
                    ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                    leading: Text(
                      kCycleMoods[logs[i].mood]?.emoji ?? '•',
                      style: const TextStyle(fontSize: 24),
                    ),
                    title: Text(
                      '${logs[i].date.day}/${logs[i].date.month}',
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: logs[i].symptoms.isEmpty
                        ? null
                        : Text(
                            logs[i]
                                .symptoms
                                .map((k) => kCycleSymptoms[k] ?? k)
                                .join(', '),
                            style: _muted,
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _box({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
  }) =>
      Material(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

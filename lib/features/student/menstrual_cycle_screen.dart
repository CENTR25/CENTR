import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../core/utils/menstrual_cycle.dart';
import '../../models/menstrual_cycle_entry.dart';
import '../../services/menstrual_cycle_service.dart';
import 'widgets/menstrual_cycle_cards.dart';
import 'widgets/menstrual_cycle_health_section.dart';

const _months = [
  '', 'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];
String _fmt(DateTime d) => '${d.day} ${_months[d.month]} ${d.year}';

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

/// "Seguimiento del ciclo" — opt-in, student-only. She logs the first day of
/// each period; the app estimates the next one and warns her in-app (home
/// banner + Entrenar tip) from 5 days before. Only she can see this data.
class MenstrualCycleScreen extends ConsumerStatefulWidget {
  const MenstrualCycleScreen({super.key});

  @override
  ConsumerState<MenstrualCycleScreen> createState() =>
      _MenstrualCycleScreenState();
}

class _MenstrualCycleScreenState extends ConsumerState<MenstrualCycleScreen> {
  bool _busy = false;

  MenstrualCycleService get _service => ref.read(menstrualCycleServiceProvider);

  Future<void> _run(Future<void> Function() action, String errorMsg) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      debugPrint('Cycle tracking error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: RedesignColors.peligro700,
            content: Text(errorMsg,
                style: const TextStyle(color: RedesignColors.primario50)),
          ),
        );
      }
    }
    if (!mounted) return;
    ref.invalidate(menstrualCycleSettingsProvider);
    ref.invalidate(menstrualCycleEntriesProvider);
    setState(() => _busy = false);
  }

  Future<DateTime?> _pickDate(DateTime initial) =>
      pickPeriodStartDate(context, initial: initial);

  bool _isDuplicate(List<MenstrualCycleEntry> entries, DateTime d,
          {String? exceptId}) =>
      entries.any((e) => e.id != exceptId && e.periodStart == d);

  void _showDuplicate() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: RedesignColors.primario700,
        content: Text('Ya registraste esa fecha.',
            style: TextStyle(color: RedesignColors.primario50)),
      ),
    );
  }

  Future<void> _addEntry(List<MenstrualCycleEntry> entries) async {
    final picked = await _pickDate(DateTime.now());
    if (picked == null || !mounted) return;
    if (_isDuplicate(entries, picked)) return _showDuplicate();
    await _run(() => _service.addEntry(picked), 'No se pudo guardar la fecha');
  }

  Future<void> _editEntry(
      List<MenstrualCycleEntry> entries, MenstrualCycleEntry entry) async {
    final picked = await _pickDate(entry.periodStart);
    if (picked == null || !mounted || picked == entry.periodStart) return;
    if (_isDuplicate(entries, picked, exceptId: entry.id)) {
      return _showDuplicate();
    }
    await _run(() => _service.updateEntry(entry.id, picked),
        'No se pudo actualizar la fecha');
  }

  Future<void> _deleteEntry(MenstrualCycleEntry entry) async {
    final ok = await _confirm(
      title: '¿Borrar este registro?',
      message: 'Se eliminará el inicio del ${_fmt(entry.periodStart)}.',
      confirmLabel: 'Borrar',
    );
    if (ok != true) return;
    await _run(() => _service.deleteEntry(entry.id), 'No se pudo borrar');
  }

  Future<void> _editTypicalLength(int? current) async {
    final result = await showDialog<int?>(
      context: context,
      builder: (_) => _TypicalLengthDialog(initial: current),
    );
    // null = cancelled (button or barrier); 0 = cleared.
    if (result == null) return;
    final value = result == 0 ? null : result;
    if (value == current) return;
    await _run(() => _service.setTypicalCycleLength(value),
        'No se pudo guardar la duración');
  }

  /// Turning tracking off offers to erase her whole history. Dismissing the
  /// dialog leaves tracking on.
  Future<void> _onTrackingChanged(bool enabled) async {
    if (enabled) {
      await _run(() => _service.setEnabled(true),
          'No se pudo guardar el cambio');
      return;
    }
    final deleteAll = await _confirm(
      title: 'Desactivar seguimiento',
      message: '¿Querés borrar también tu historial? Se eliminan tus '
          'períodos, síntomas, estados de ánimo y método anticonceptivo. '
          'No se puede deshacer.',
      confirmLabel: 'Borrar mi historial',
      cancelLabel: 'Conservar historial',
    );
    if (deleteAll == null) return;
    await _run(
      () => deleteAll
          ? _service.disableAndDeleteAll()
          : _service.setEnabled(false),
      'No se pudo guardar el cambio',
    );
    if (deleteAll && mounted) {
      ref.invalidate(menstrualContraceptiveProvider);
      ref.invalidate(menstrualCycleLogsProvider);
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
    String cancelLabel = 'Cancelar',
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: Dialog(
          backgroundColor: RedesignColors.primario800,
          insetPadding: const EdgeInsets.symmetric(horizontal: 36),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, textAlign: TextAlign.center, style: _title),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center, style: _body),
                const SizedBox(height: 22),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: RedesignColors.peligro600,
                    foregroundColor: RedesignColors.primario50,
                    elevation: 0,
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  child: Text(confirmLabel,
                      style: const TextStyle(
                          fontFamily: 'Metropolis',
                          fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: TextButton.styleFrom(
                    foregroundColor: RedesignColors.primario300,
                    minimumSize: const Size(double.infinity, 44),
                  ),
                  child: Text(cancelLabel,
                      style: const TextStyle(fontFamily: 'Metropolis')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(menstrualCycleSettingsProvider);

    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back,
                        color: Colors.white, size: 26),
                  ),
                  const SizedBox(width: 4),
                  const Expanded(
                    child: Text(
                      'Seguimiento del ciclo',
                      style: TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              settingsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.only(top: 60),
                  child: Center(
                    child: CircularProgressIndicator(
                      valueColor: AlwaysStoppedAnimation<Color>(
                          RedesignColors.actionPrimary),
                    ),
                  ),
                ),
                error: (_, __) => const Text(
                    'No se pudo cargar el seguimiento',
                    style: _body),
                data: (settings) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text('Activar seguimiento',
                                    style: _title),
                              ),
                              Switch(
                                value: settings.enabled,
                                onChanged: _busy
                                    ? null
                                    : (v) => _onTrackingChanged(v),
                                activeThumbColor: RedesignColors.primario950,
                                activeTrackColor: RedesignColors.actionPrimary,
                                inactiveThumbColor: RedesignColors.primario300,
                                inactiveTrackColor: RedesignColors.primario600,
                                trackOutlineColor: const WidgetStatePropertyAll(
                                    Colors.transparent),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Registrá el primer día de tu período y te '
                            'avisamos unos días antes del próximo para que '
                            'puedas ajustar la intensidad de tus entrenamientos.',
                            style: _body,
                          ),
                          if (settings.enabled) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const Expanded(
                                  child: Text('Compartir con mi entrenador',
                                      style: _title),
                                ),
                                Switch(
                                  value: settings.shareWithTrainer,
                                  onChanged: _busy
                                      ? null
                                      : (v) => _run(
                                          () => _service
                                              .setShareWithTrainer(v),
                                          'No se pudo guardar el cambio'),
                                  activeThumbColor:
                                      RedesignColors.primario950,
                                  activeTrackColor:
                                      RedesignColors.actionPrimary,
                                  inactiveThumbColor:
                                      RedesignColors.primario300,
                                  inactiveTrackColor:
                                      RedesignColors.primario600,
                                  trackOutlineColor:
                                      const WidgetStatePropertyAll(
                                          Colors.transparent),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Icon(
                                  settings.enabled && settings.shareWithTrainer
                                      ? Icons.visibility_outlined
                                      : Icons.lock_outline_rounded,
                                  color: RedesignColors.secundario300,
                                  size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  settings.enabled && settings.shareWithTrainer
                                      ? 'Tu entrenador puede ver tus fechas '
                                          'y la estimación (no puede '
                                          'editarlas).'
                                      : 'Solo vos podés ver estos datos. Tu '
                                          'entrenador no tiene acceso.',
                                  style: const TextStyle(
                                    fontFamily: 'Metropolis',
                                    color: RedesignColors.secundario200,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (settings.enabled) ...[
                      const SizedBox(height: 16),
                      _EnabledContent(
                        typicalLength: settings.typicalCycleLength,
                        busy: _busy,
                        onAdd: _addEntry,
                        onEdit: _editEntry,
                        onDelete: _deleteEntry,
                        onEditTypical: _editTypicalLength,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EnabledContent extends ConsumerWidget {
  final int? typicalLength;
  final bool busy;
  final Future<void> Function(List<MenstrualCycleEntry>) onAdd;
  final Future<void> Function(List<MenstrualCycleEntry>, MenstrualCycleEntry)
      onEdit;
  final Future<void> Function(MenstrualCycleEntry) onDelete;
  final Future<void> Function(int?) onEditTypical;

  const _EnabledContent({
    required this.typicalLength,
    required this.busy,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
    required this.onEditTypical,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries =
        ref.watch(menstrualCycleEntriesProvider).valueOrNull ?? const [];
    final prediction =
        ref.watch(menstrualCycleHomeStateProvider).valueOrNull?.prediction;
    final average =
        averageCycleLength(entries.map((e) => e.periodStart).toList());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Prediction
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Próximo período estimado', style: _title),
              const SizedBox(height: 8),
              if (prediction == null)
                const Text(
                  'Registrá el primer día de tu último período para ver la '
                  'estimación.',
                  style: _body,
                )
              else ...[
                Text(
                  _fmt(prediction.nextStart),
                  style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.secundario300,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  prediction.daysUntil > 0
                      ? 'Faltan ${prediction.daysUntil} '
                          '${prediction.daysUntil == 1 ? 'día' : 'días'}'
                      : prediction.daysUntil == 0
                          ? 'Es hoy'
                          : 'La fecha estimada ya pasó. Registrá el inicio '
                              'cuando llegue.',
                  style: _body,
                ),
              ],
              const SizedBox(height: 10),
              const Text(kCycleEstimateDisclaimer, style: _muted),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Cycle length
        _Card(
          padding: EdgeInsets.zero,
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            onTap: busy ? null : () => onEditTypical(typicalLength),
            title: const Text('Duración del ciclo', style: _title),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                average != null
                    ? 'Promedio de tus registros: $average días'
                    : typicalLength != null
                        ? 'Tu duración habitual: $typicalLength días'
                        : 'Por defecto: $kDefaultCycleLength días. '
                            'Tocá para indicar la tuya.',
                style: _body,
              ),
            ),
            trailing: const Icon(Icons.edit_outlined,
                color: RedesignColors.secundario300, size: 20),
          ),
        ),
        const SizedBox(height: 20),

        ElevatedButton.icon(
          onPressed: busy ? null : () => onAdd(entries),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Registrar inicio del período'),
          style: ElevatedButton.styleFrom(
            backgroundColor: RedesignColors.actionPrimary,
            foregroundColor: RedesignColors.onActionPrimary,
            disabledBackgroundColor: RedesignColors.primario600,
            disabledForegroundColor: RedesignColors.primario400,
            elevation: 0,
            minimumSize: const Size(double.infinity, 52),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30)),
            textStyle: const TextStyle(
                fontFamily: 'Metropolis',
                fontSize: 16,
                fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 24),

        const MenstrualCycleHealthSection(),
        const SizedBox(height: 24),

        const Text('Historial', style: _title),
        const SizedBox(height: 10),
        if (entries.isEmpty)
          const Text('Todavía no registraste ningún período.', style: _body)
        else
          _Card(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: RedesignColors.primario600,
                      indent: 18,
                      endIndent: 18,
                    ),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.only(left: 18, right: 4),
                    leading: const Icon(Icons.water_drop_outlined,
                        color: RedesignColors.secundario300),
                    title: Text(
                      _fmt(entries[i].periodStart),
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: RedesignColors.primario50,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: i + 1 < entries.length
                        ? Text(
                            'Ciclo de ${entries[i].periodStart.difference(entries[i + 1].periodStart).inDays} días',
                            style: _muted,
                          )
                        : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Editar',
                          onPressed:
                              busy ? null : () => onEdit(entries, entries[i]),
                          icon: const Icon(Icons.edit_outlined,
                              color: RedesignColors.primario300, size: 20),
                        ),
                        IconButton(
                          tooltip: 'Borrar',
                          onPressed: busy ? null : () => onDelete(entries[i]),
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: RedesignColors.peligro300, size: 20),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const _Card({
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  Widget build(BuildContext context) {
    // Material (not a decorated Container) so ListTile ink/taps render on it.
    return Material(
      color: RedesignColors.primario700,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Returns the new typical length (15–60), 0 to clear it, or null when
/// cancelled.
class _TypicalLengthDialog extends StatefulWidget {
  final int? initial;
  const _TypicalLengthDialog({required this.initial});

  @override
  State<_TypicalLengthDialog> createState() => _TypicalLengthDialogState();
}

class _TypicalLengthDialogState extends State<_TypicalLengthDialog> {
  late final _ctrl =
      TextEditingController(text: widget.initial?.toString() ?? '');
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return Navigator.pop(context, 0);
    final v = int.tryParse(text);
    if (v == null || v < kMinTypicalCycle || v > kMaxTypicalCycle) {
      setState(() => _error =
          'Ingresá un número entre $kMinTypicalCycle y $kMaxTypicalCycle');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(16));
    return Theme(
      data: RedesignTheme.theme,
      child: Dialog(
        backgroundColor: RedesignColors.primario800,
        insetPadding: const EdgeInsets.symmetric(horizontal: 36),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Duración habitual del ciclo',
                  textAlign: TextAlign.center, style: _title),
              const SizedBox(height: 8),
              const Text(
                'Días entre el inicio de un período y el siguiente. Se usa '
                'hasta que tengas al menos dos registros.',
                textAlign: TextAlign.center,
                style: _body,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                cursorColor: RedesignColors.actionPrimaryDark,
                style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.primario50,
                    fontSize: 16),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  hintText: 'Ej: $kDefaultCycleLength',
                  hintStyle: const TextStyle(color: RedesignColors.primario400),
                  suffixText: 'días',
                  suffixStyle:
                      const TextStyle(color: RedesignColors.primario300),
                  errorText: _error,
                  errorStyle: const TextStyle(color: RedesignColors.peligro300),
                  filled: true,
                  fillColor: RedesignColors.inputFill,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                  border: const OutlineInputBorder(
                      borderRadius: radius, borderSide: BorderSide.none),
                  enabledBorder: const OutlineInputBorder(
                      borderRadius: radius, borderSide: BorderSide.none),
                  focusedBorder: const OutlineInputBorder(
                    borderRadius: radius,
                    borderSide:
                        BorderSide(color: RedesignColors.inputBorderFocused),
                  ),
                  errorBorder: const OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(color: RedesignColors.peligro400),
                  ),
                  focusedErrorBorder: const OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(color: RedesignColors.peligro400),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: RedesignColors.actionPrimary,
                  foregroundColor: RedesignColors.onActionPrimary,
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                ),
                child: const Text('Guardar',
                    style: TextStyle(
                        fontFamily: 'Metropolis',
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  foregroundColor: RedesignColors.primario300,
                  minimumSize: const Size(double.infinity, 44),
                ),
                child: const Text('Cancelar',
                    style: TextStyle(fontFamily: 'Metropolis')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

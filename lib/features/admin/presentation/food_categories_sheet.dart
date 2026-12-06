import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../services/food_service.dart';
import '../widgets/admin_redesign_sheet.dart';

/// Admin sheet to create, rename and delete custom food categories. Built-in
/// categories are listed read-only. Deleting is blocked while foods use it.
class FoodCategoriesSheet extends ConsumerStatefulWidget {
  const FoodCategoriesSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const FoodCategoriesSheet(),
      );

  @override
  ConsumerState<FoodCategoriesSheet> createState() =>
      _FoodCategoriesSheetState();
}

class _FoodCategoriesSheetState extends ConsumerState<FoodCategoriesSheet> {
  final _newCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _newCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() op) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await op();
      ref.invalidate(foodCategoriesProvider);
      await ref.read(foodCategoriesProvider.future);
    } catch (e) {
      final msg = e.toString();
      _error = msg.contains('23503')
          ? 'No se puede eliminar: hay alimentos que usan esta categoría.'
          : msg.contains('23505')
              ? 'Ya existe una categoría con ese nombre.'
              : 'No se pudo guardar el cambio.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _add() async {
    final name = _newCtrl.text.trim();
    if (name.isEmpty) return;
    await _run(() => ref.read(foodServiceProvider).createCategory(name));
    if (_error == null) _newCtrl.clear();
  }

  Future<void> _rename(FoodCategory c) async {
    final ctrl = TextEditingController(text: c.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario900,
          title: const Text('Renombrar categoría',
              style: TextStyle(color: RedesignColors.primario50)),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 60,
            style: const TextStyle(color: RedesignColors.primario50),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                child: const Text('Guardar')),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || name == c.name || !mounted) return;
    await _run(() => ref.read(foodServiceProvider).renameCategory(c.id, name));
  }

  Future<void> _delete(FoodCategory c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario900,
          title: Text('Eliminar "${c.name}"',
              style: const TextStyle(color: RedesignColors.primario50)),
          content: const Text(
              'Solo se puede eliminar si ningún alimento la usa.',
              style: TextStyle(color: RedesignColors.primario300)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar')),
            TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: RedesignColors.peligro400),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Eliminar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => ref.read(foodServiceProvider).deleteCategory(c.id));
  }

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(foodCategoriesProvider).valueOrNull ?? const [];
    final custom = cats.where((c) => !c.isBuiltin).toList();
    final builtin = cats.where((c) => c.isBuiltin).toList();
    return AdminRedesignSheet(
      children: [
        Text('Categorías de alimentos',
            style: RedesignType.headingMd
                .copyWith(color: RedesignColors.primario50, fontSize: 24)),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _newCtrl,
              maxLength: 60,
              style: const TextStyle(color: RedesignColors.primario50),
              decoration: const InputDecoration(
                  hintText: 'Nueva categoría (ej. Barritas de proteína)',
                  counterText: ''),
              onSubmitted: (_) => _add(),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Agregar',
            onPressed: _busy ? null : _add,
            icon: const Icon(Icons.add_circle_rounded,
                color: RedesignColors.secundario300),
          ),
        ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!,
                style: RedesignType.bodySm
                    .copyWith(color: RedesignColors.danger)),
          ),
        const SizedBox(height: 12),
        if (custom.isEmpty)
          Text('Todavía no creaste categorías propias.',
              style: RedesignType.bodySm
                  .copyWith(color: RedesignColors.primario300)),
        for (final c in custom)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(c.name,
                style: const TextStyle(color: RedesignColors.primario50)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Renombrar',
                onPressed: _busy ? null : () => _rename(c),
                icon: const Icon(Icons.edit_rounded,
                    color: RedesignColors.primario300),
              ),
              IconButton(
                tooltip: 'Eliminar',
                onPressed: _busy ? null : () => _delete(c),
                icon: const Icon(Icons.delete_rounded,
                    color: RedesignColors.peligro400),
              ),
            ]),
          ),
        if (builtin.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Predefinidas: ${builtin.map((c) => c.name).join(' · ')}',
              style: RedesignType.bodySm
                  .copyWith(color: RedesignColors.primario400)),
        ],
      ],
    );
  }
}

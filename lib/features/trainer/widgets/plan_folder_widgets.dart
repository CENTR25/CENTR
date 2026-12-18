import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../models/plan_folder.dart';
import '../../../services/trainer_service.dart';

/// Folder UI for the trainer Planes library: filter chips, "Mover a carpeta"
/// sheet and the folder manager (create / rename / delete).

/// Single pill chip used by the Planes filter rows.
class PlanFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  const PlanFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? RedesignColors.secundario900
        : RedesignColors.primario300;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected
            ? RedesignColors.secundario300
            : RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
              border: Border.all(
                color: RedesignColors.secundario300.withValues(alpha: 0.20),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: RedesignType.buttonSm.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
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

/// Horizontally scrolling row of [PlanFilterChip]s.
class PlanFilterRow extends StatelessWidget {
  final List<Widget> chips;

  const PlanFilterRow({super.key, required this.chips});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: chips),
    );
  }
}

Widget _sheetShell(BuildContext context, List<Widget> children) {
  return Theme(
    data: RedesignTheme.theme,
    child: Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [RedesignColors.primario900, RedesignColors.secundario900],
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 18),
                  decoration: BoxDecoration(
                    color: RedesignColors.primario500,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _sheetTitle(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 14),
  child: Text(
    text,
    style: RedesignType.headingMd.copyWith(color: RedesignColors.primario50),
  ),
);

Widget _sheetOption({
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  bool selected = false,
  Widget? trailing,
}) {
  return ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      icon,
      color: selected
          ? RedesignColors.secundario300
          : RedesignColors.primario300,
    ),
    title: Text(
      label,
      style: RedesignType.bodySm.copyWith(
        color: selected
            ? RedesignColors.secundario300
            : RedesignColors.primario50,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
    ),
    trailing:
        trailing ??
        (selected
            ? const Icon(
                Icons.check_rounded,
                color: RedesignColors.secundario300,
              )
            : null),
    onTap: onTap,
  );
}

/// Asks for a folder name; returns the trimmed name or null when cancelled.
Future<String?> promptPlanFolderName(
  BuildContext context, {
  String initial = '',
}) async {
  final ctrl = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => Theme(
      data: RedesignTheme.theme,
      child: AlertDialog(
        backgroundColor: RedesignColors.primario800,
        title: Text(
          initial.isEmpty ? 'Nueva carpeta' : 'Renombrar carpeta',
          style: RedesignType.headingMd.copyWith(
            color: RedesignColors.primario50,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          style: RedesignType.bodySm.copyWith(color: RedesignColors.primario50),
          decoration: const InputDecoration(hintText: 'Nombre de la carpeta'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  return (result == null || result.isEmpty) ? null : result;
}

void _showError(BuildContext context, String msg) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(msg), backgroundColor: RedesignColors.danger),
  );
}

/// "Mover a carpeta": files the routine/meal plan [itemId] into one of the
/// trainer's [kind] folders, or un-files it.
Future<void> showMoveToPlanFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String kind,
  required String itemId,
  required String? currentFolderId,
}) async {
  final folders = ref.read(myPlanFoldersProvider(kind)).valueOrNull ?? const [];
  final table = kind == PlanFolder.kindRoutine ? 'routines' : 'meal_plans';
  final listProvider = kind == PlanFolder.kindRoutine
      ? myRoutinesProvider
      : myMealPlansProvider;

  // Sentinel results: '' = un-file, '+' = create a new folder first.
  final picked = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _sheetShell(ctx, [
      _sheetTitle('Mover a carpeta'),
      for (final f in folders)
        _sheetOption(
          icon: Icons.folder_rounded,
          label: f.name,
          selected: f.id == currentFolderId,
          onTap: () => Navigator.pop(ctx, f.id),
        ),
      _sheetOption(
        icon: Icons.folder_off_outlined,
        label: 'Sin carpeta',
        selected: currentFolderId == null,
        onTap: () => Navigator.pop(ctx, ''),
      ),
      _sheetOption(
        icon: Icons.create_new_folder_outlined,
        label: 'Nueva carpeta',
        onTap: () => Navigator.pop(ctx, '+'),
      ),
    ]),
  );
  if (picked == null || !context.mounted) return;

  final service = ref.read(trainerServiceProvider);
  try {
    String? target = picked.isEmpty ? null : picked;
    if (picked == '+') {
      final name = await promptPlanFolderName(context);
      if (name == null) return;
      target = await service.createPlanFolder(kind, name);
      ref.invalidate(myPlanFoldersProvider(kind));
    }
    if (target == currentFolderId) return;
    await service.setPlanFolder(table, itemId, target);
    ref.invalidate(listProvider);
  } catch (e) {
    if (context.mounted) _showError(context, 'No se pudo mover: $e');
  }
}

/// Folder manager: create, rename and delete the trainer's [kind] folders.
/// Deleting a folder only un-files its items.
Future<void> showManagePlanFoldersSheet(
  BuildContext context,
  WidgetRef ref, {
  required String kind,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ManageFoldersSheet(kind: kind),
  );
}

class _ManageFoldersSheet extends ConsumerWidget {
  final String kind;

  const _ManageFoldersSheet({required this.kind});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders =
        ref.watch(myPlanFoldersProvider(kind)).valueOrNull ?? const [];
    final service = ref.read(trainerServiceProvider);
    final listProvider = kind == PlanFolder.kindRoutine
        ? myRoutinesProvider
        : myMealPlansProvider;

    Future<void> run(Future<void> Function() op, String error) async {
      try {
        await op();
        ref.invalidate(myPlanFoldersProvider(kind));
        ref.invalidate(listProvider);
      } catch (e) {
        if (context.mounted) _showError(context, '$error: $e');
      }
    }

    return _sheetShell(context, [
      _sheetTitle('Carpetas'),
      if (folders.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'Todavía no tenés carpetas. Creá una para ordenar tu biblioteca.',
            style: RedesignType.label.copyWith(
              color: RedesignColors.primario300,
            ),
          ),
        ),
      for (final f in folders)
        _sheetOption(
          icon: Icons.folder_rounded,
          label: f.name,
          onTap: null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Renombrar',
                icon: const Icon(
                  Icons.edit_outlined,
                  color: RedesignColors.primario300,
                ),
                onPressed: () async {
                  final name = await promptPlanFolderName(
                    context,
                    initial: f.name,
                  );
                  if (name == null || name == f.name) return;
                  await run(
                    () => service.renamePlanFolder(f.id, name),
                    'No se pudo renombrar',
                  );
                },
              ),
              IconButton(
                tooltip: 'Eliminar',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: RedesignColors.danger,
                ),
                onPressed: () async {
                  final ok = await _confirmDelete(context, f.name);
                  if (ok != true) return;
                  await run(
                    () => service.deletePlanFolder(f.id),
                    'No se pudo eliminar',
                  );
                },
              ),
            ],
          ),
        ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: () async {
            final name = await promptPlanFolderName(context);
            if (name == null) return;
            await run(
              () => service.createPlanFolder(kind, name),
              'No se pudo crear',
            );
          },
          icon: const Icon(Icons.create_new_folder_outlined, size: 20),
          label: const Text('Nueva carpeta'),
        ),
      ),
    ]);
  }

  Future<bool?> _confirmDelete(BuildContext context, String name) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario800,
          title: Text(
            '¿Eliminar "$name"?',
            style: RedesignType.headingMd.copyWith(
              color: RedesignColors.primario50,
            ),
          ),
          content: Text(
            'Lo que esté adentro no se borra: queda sin carpeta.',
            style: RedesignType.bodySm.copyWith(
              color: RedesignColors.primario200,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Eliminar',
                style: TextStyle(color: RedesignColors.danger),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

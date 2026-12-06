import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/theme_redesign.dart';
import '../../models/affiliated_brand_model.dart';
import '../../services/affiliated_brand_service.dart';
import '../../services/trainer_service.dart';
import '../../widgets/benefits_content.dart';
import '../admin/presentation/admin_brand_editor_screen.dart';
import '../admin/widgets/admin_common.dart';
import '../shared/redesign_toast.dart';

/// Trainer-facing Beneficios: the global PRGS brands (same content students
/// see) plus "Mis marcas", the trainer's own private brands that only their
/// students can see. Reached from the trainer profile menu.
class TrainerBenefitsScreen extends ConsumerStatefulWidget {
  const TrainerBenefitsScreen({super.key});

  @override
  ConsumerState<TrainerBenefitsScreen> createState() =>
      _TrainerBenefitsScreenState();
}

class _TrainerBenefitsScreenState extends ConsumerState<TrainerBenefitsScreen> {
  bool _mine = false;

  Future<void> _openEditor([AffiliatedBrand? brand]) async {
    final trainerId = await ref.read(myTrainerIdProvider.future);
    if (trainerId == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AdminBrandEditorScreen(brand: brand, trainerId: trainerId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          title: const Text('Beneficios'),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        floatingActionButton: _mine
            ? FloatingActionButton.extended(
                onPressed: _openEditor,
                backgroundColor: RedesignColors.actionPrimary,
                foregroundColor: RedesignColors.onActionPrimary,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Nueva marca'),
              )
            : null,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: [
                  AdminFilterChip(
                    label: 'Beneficios PRGS',
                    active: !_mine,
                    onTap: () => setState(() => _mine = false),
                  ),
                  const SizedBox(width: 8),
                  AdminFilterChip(
                    label: 'Mis marcas',
                    active: _mine,
                    onTap: () => setState(() => _mine = true),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _mine
                  ? const _MyBrandsList()
                  : const BenefitsContent(),
            ),
          ],
        ),
      ),
    );
  }
}

class _MyBrandsList extends ConsumerWidget {
  const _MyBrandsList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myOwnBrandsProvider);
    return RefreshIndicator(
      color: RedesignColors.actionPrimary,
      onRefresh: () async {
        ref.invalidate(myOwnBrandsProvider);
        await ref.read(myOwnBrandsProvider.future);
      },
      child: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const Center(
          child: Text('No se pudieron cargar tus marcas',
              style: TextStyle(color: Colors.white54)),
        ),
        data: (items) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 130),
          children: [
            Text(
              'Marcas y descuentos propios. Solo los ven tus alumnos, en '
              '"Marcas o descuentos asociados a tu entrenador".',
              style: RedesignType.label.copyWith(color: Colors.white70),
            ),
            const SizedBox(height: 14),
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 50),
                child: Center(
                  child: Text('Todavía no cargaste marcas.',
                      style: TextStyle(color: Colors.white54)),
                ),
              ),
            for (final b in items) _MyBrandCard(brand: b),
          ],
        ),
      ),
    );
  }
}

class _MyBrandCard extends ConsumerWidget {
  final AffiliatedBrand brand;
  const _MyBrandCard({required this.brand});

  void _refresh(WidgetRef ref) {
    ref.invalidate(myOwnBrandsProvider);
    ref.invalidate(trainerPrivateBrandsProvider);
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final trainerId = await ref.read(myTrainerIdProvider.future);
    if (trainerId == null || !context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AdminBrandEditorScreen(brand: brand, trainerId: trainerId),
      ),
    );
  }

  Future<void> _toggle(WidgetRef ref) async {
    await ref.read(affiliatedBrandServiceProvider).updateBrand(
          brand.id,
          name: brand.name,
          discountCode: brand.discountCode,
          bannerText: brand.bannerText,
          websiteUrl: brand.websiteUrl,
          instagramUrl: brand.instagramUrl,
          logoUrl: brand.logoUrl,
          isActive: !brand.isActive,
          benefitDescription: brand.benefitDescription,
          category: brand.category,
          discountLabel: brand.discountLabel,
        );
    _refresh(ref);
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          title: const Text('Eliminar marca'),
          content: Text('¿Eliminar "${brand.name}"? No se puede deshacer.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Eliminar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await ref.read(affiliatedBrandServiceProvider).deleteBrand(brand.id);
    _refresh(ref);
    if (context.mounted) {
      showRedesignToast(context,
          title: 'Marca eliminada', subtitle: 'Se eliminó la marca.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = brand.logoUrl;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AdminCard(
        padding: const EdgeInsets.all(12),
        onTap: () => _edit(context, ref),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: RedesignColors.primario800,
                borderRadius: BorderRadius.circular(12),
              ),
              child: (logo != null && logo.isNotEmpty)
                  ? Image.network(logo, fit: BoxFit.cover)
                  : const Icon(Icons.storefront_outlined,
                      color: RedesignColors.primario300),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    brand.name,
                    style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (brand.discountLabel?.trim().isNotEmpty ?? false) ...[
                    const SizedBox(height: 4),
                    Text(brand.discountLabel!,
                        style: RedesignType.label
                            .copyWith(color: RedesignColors.secundario300)),
                  ],
                  const SizedBox(height: 8),
                  AdminStatusPill(
                    label: brand.isActive ? 'Activa' : 'Oculta',
                    color: brand.isActive
                        ? RedesignColors.success
                        : RedesignColors.primario400,
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
              onSelected: (v) {
                if (v == 'edit') _edit(context, ref);
                if (v == 'toggle') _toggle(ref);
                if (v == 'delete') _delete(context, ref);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Editar')),
                PopupMenuItem(
                  value: 'toggle',
                  child: Text(brand.isActive ? 'Ocultar' : 'Mostrar'),
                ),
                const PopupMenuItem(value: 'delete', child: Text('Eliminar')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/constants/app_constants.dart';
import '../core/theme/theme_redesign.dart';
import '../services/affiliated_brand_service.dart';
import '../models/affiliated_brand_model.dart';

/// Read-only list of affiliated-brand discounts. Shared by the student
/// "Beneficio" tab and the trainer's benefits screen.
class BenefitsContent extends ConsumerStatefulWidget {
  /// When true, brand cards render in a compact 2-column grid instead of the
  /// full-width stacked list. Defaults to the list (trainer screen passes none).
  final bool grid;

  /// Source of the brand list. Defaults to the global PRGS brands; the
  /// student's "your trainer's brands" screen passes the trainer-private one.
  final FutureProvider<List<AffiliatedBrand>>? brandsProvider;

  /// Hide the PRGS "Contactar" banner (not relevant for trainer-private lists).
  final bool showCtaBanner;

  /// Optional disclaimer shown above the list.
  final String? disclaimer;

  /// Show the "Marcas o descuentos asociados a tu entrenador" button above the
  /// list (only when the student's trainer has active private brands).
  final bool showTrainerBrandsButton;

  const BenefitsContent({
    super.key,
    this.grid = false,
    this.brandsProvider,
    this.showCtaBanner = true,
    this.disclaimer,
    this.showTrainerBrandsButton = false,
  });

  @override
  ConsumerState<BenefitsContent> createState() => _BenefitsContentState();
}

// Category filter chips — index 0 = "Todos" (show all).
// Slug at index N (1-based) maps to affiliated_brands.category.
const List<String> _kCategoryLabels = ['Todos', 'Ropa', 'Nutrición', 'Salud'];
// Corresponding DB slugs; null = no filter (Todos).
const List<String?> _kCategorySlugs = [null, 'ropa', 'nutricion', 'salud'];

class _BenefitsContentState extends ConsumerState<BenefitsContent> {
  int _selectedCategory = 0;

  Future<void> _openUrl(BuildContext context, String? rawUrl) async {
    final value = rawUrl?.trim() ?? '';
    if (value.isEmpty) return;
    final url = value.startsWith('http') ? value : 'https://$value';
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    // Web: explicit '_blank' forces a NEW browsing context. With the default
    // (empty) target, an installed iOS PWA can navigate its own window to the
    // brand site, and going back reboots the Flutter app (white screen).
    final ok = await launchUrl(
      uri,
      mode: LaunchMode.inAppBrowserView,
      webOnlyWindowName: '_blank',
    );
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el enlace')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.brandsProvider ?? activeBrandsProvider;
    final brandsAsync = ref.watch(provider);
    final hasTrainerBrands = widget.showTrainerBrandsButton &&
        (ref.watch(trainerPrivateBrandsProvider).valueOrNull?.isNotEmpty ??
            false);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(provider);
        if (widget.showTrainerBrandsButton) {
          ref.invalidate(trainerPrivateBrandsProvider);
        }
      },
      color: RedesignColors.actionPrimary,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 12,
          bottom: MediaQuery.of(context).padding.bottom + 120,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasTrainerBrands) ...[
              _TrainerBrandsButton(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const StudentTrainerBrandsScreen(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (widget.disclaimer != null) ...[
              _DisclaimerNote(text: widget.disclaimer!),
              const SizedBox(height: 16),
            ],

            // ── CTA banner ────────────────────────────────────────────────
            if (widget.showCtaBanner) ...[
              _CtaBanner(
                onTap: () =>
                    _openUrl(context, AppConstants.prgsBrandsWhatsappUrl),
              ),
              const SizedBox(height: 20),
            ],

            // ── Category filter chips ─────────────────────────────────────
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _kCategoryLabels.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final selected = _selectedCategory == i;
                  return _FilterChip(
                    label: _kCategoryLabels[i],
                    selected: selected,
                    onTap: () => setState(() => _selectedCategory = i),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),

            // ── Brand cards ───────────────────────────────────────────────
            brandsAsync.when(
              data: (brands) {
                // Filter by selected category slug; null slug = show all.
                final slug = _kCategorySlugs[_selectedCategory];
                final filtered = slug == null
                    ? brands
                    : brands.where((b) => b.category == slug).toList();

                if (filtered.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 60),
                    child: Center(
                      child: Text(
                        'Pronto tendrás descuentos exclusivos aquí',
                        style: TextStyle(color: Colors.white54),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                if (widget.grid) {
                  return GridView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      // Fixed height (not aspect ratio) so the action buttons
                      // always fit on any screen width.
                      mainAxisExtent: 272,
                    ),
                    children: filtered
                        .map(
                          (b) => _BrandGridCard(
                            brand: b,
                            onOpenUrl: (url) => _openUrl(context, url),
                          ),
                        )
                        .toList(),
                  );
                }
                return Column(
                  children: filtered
                      .map(
                        (b) => _BrandCard(
                          brand: b,
                          onOpenUrl: (url) => _openUrl(context, url),
                        ),
                      )
                      .toList(),
                );
              },
              loading: () => const Padding(
                padding: EdgeInsets.only(top: 60),
                child: Center(
                  child: CircularProgressIndicator(
                    color: RedesignColors.actionPrimary,
                  ),
                ),
              ),
              error: (e, _) => const Padding(
                padding: EdgeInsets.only(top: 60),
                child: Center(
                  child: Text(
                    'No se pudieron cargar los descuentos',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Trainer-private brands entry point + disclaimer
// ─────────────────────────────────────────────────────────────────────────────

/// Disclaimer shown on the trainer-private brands list.
const String kTrainerBrandsDisclaimer =
    'PRGS no está asociado a estas marcas, son pura y exclusivamente '
    'arreglos internos con TU entrenador.';

class _TrainerBrandsButton extends StatelessWidget {
  final VoidCallback onTap;
  const _TrainerBrandsButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
          border: Border.all(color: RedesignColors.actionPrimary, width: 1.2),
        ),
        child: const Row(
          children: [
            Icon(Icons.local_offer_outlined,
                size: 18, color: RedesignColors.actionPrimary),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Marcas o descuentos asociados a tu entrenador',
                style: TextStyle(
                  fontFamily: 'Metropolis',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: RedesignColors.actionPrimary,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 20, color: RedesignColors.actionPrimary),
          ],
        ),
      ),
    );
  }
}

class _DisclaimerNote extends StatelessWidget {
  final String text;
  const _DisclaimerNote({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded,
              size: 18, color: Colors.white70),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                fontSize: 12.5,
                height: 1.35,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Student screen listing the private brands/discounts of their trainer.
class StudentTrainerBrandsScreen extends StatelessWidget {
  const StudentTrainerBrandsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('Marcas de tu entrenador'),
        ),
        body: BenefitsContent(
          brandsProvider: trainerPrivateBrandsProvider,
          showCtaBanner: false,
          disclaimer: kTrainerBrandsDisclaimer,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Filter chip
// ─────────────────────────────────────────────────────────────────────────────

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? RedesignColors.actionPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
          border: Border.all(color: RedesignColors.actionPrimary, width: 1.2),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'Metropolis',
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected
                ? RedesignColors.onActionPrimary
                : RedesignColors.actionPrimary,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Brand card — full-width stacked design per Figma
// ─────────────────────────────────────────────────────────────────────────────

/// Returns a capitalized display label for a category slug,
/// e.g. 'nutricion' → 'Nutrición'.
String _categoryDisplayLabel(String? slug) {
  switch (slug) {
    case 'ropa':
      return 'Ropa';
    case 'nutricion':
      return 'Nutrición';
    case 'salud':
      return 'Salud';
    default:
      return '';
  }
}

class _BrandCard extends StatelessWidget {
  final AffiliatedBrand brand;
  final void Function(String? url) onOpenUrl;

  const _BrandCard({required this.brand, required this.onOpenUrl});

  @override
  Widget build(BuildContext context) {
    // "Categoría • Nombre de marca" subtitle — category portion only when set.
    final categoryLabel = _categoryDisplayLabel(brand.category);
    final subtitleText = categoryLabel.isNotEmpty
        ? '$categoryLabel • ${brand.name}'
        : brand.name;

    // Big headline: prefer discountLabel, fall back to benefitDescription, then name.
    final headlineText = brand.discountLabel?.isNotEmpty == true
        ? brand.discountLabel!
        : (brand.benefitDescription?.isNotEmpty == true
              ? brand.benefitDescription!
              : brand.name);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        // Figma card surface: primario700 (#1E2A36) — dark but distinct from bg
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(RedesignRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Top row: icon tile + discount headline + code ───────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Square icon tile
              _IconTile(brand: brand),
              const SizedBox(width: 14),
              // Discount headline
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Big bold discount headline (discountLabel > benefitDescription > name)
                    Text(
                      headlineText,
                      style: const TextStyle(
                        fontFamily: 'Metropolis',
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // Muted description line (benefitDescription, only when
                    // discountLabel is also set — otherwise it was used above).
                    if (brand.discountLabel?.isNotEmpty == true &&
                        brand.benefitDescription?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        brand.benefitDescription!,
                        style: const TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario300,
                          fontSize: 12,
                          height: 1.4,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ] else if (brand.bannerText?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        brand.bannerText!,
                        style: const TextStyle(
                          fontFamily: 'Metropolis',
                          color: RedesignColors.primario300,
                          fontSize: 12,
                          height: 1.4,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              // Discount code — top-right in teal
              if (brand.discountCode?.isNotEmpty == true) ...[
                const SizedBox(width: 10),
                Text(
                  'Código: ${brand.discountCode}',
                  style: const TextStyle(
                    fontFamily: 'Metropolis',
                    color: RedesignColors.actionPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),

          // ── Subtitle: Categoría • Nombre de marca ──────────────────────
          const SizedBox(height: 10),
          Text(
            subtitleText,
            style: const TextStyle(
              fontFamily: 'Metropolis',
              color: RedesignColors.primario300,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),

          // ── Action buttons — full-width, stacked ───────────────────────
          if (brand.hasWebsite || brand.hasInstagram) ...[
            const SizedBox(height: 16),
            if (brand.hasWebsite)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => onOpenUrl(brand.websiteUrl),
                  icon: const Icon(Icons.storefront_rounded, size: 18),
                  label: const Text('Ver tienda'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: RedesignColors.actionPrimary,
                    foregroundColor: RedesignColors.onActionPrimary,
                    elevation: 0,
                    minimumSize: const Size(double.infinity, 48),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        RedesignRadius.buttonLg,
                      ),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Metropolis',
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            if (brand.hasWebsite && brand.hasInstagram)
              const SizedBox(height: 10),
            if (brand.hasInstagram)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => onOpenUrl(brand.instagramDisplayUrl),
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: const Text('Instagram'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 48),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: const BorderSide(color: Colors.white38, width: 1),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        RedesignRadius.buttonLg,
                      ),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Metropolis',
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Brand card — compact grid variant (2 columns)
// ─────────────────────────────────────────────────────────────────────────────

class _BrandGridCard extends StatelessWidget {
  final AffiliatedBrand brand;
  final void Function(String? url) onOpenUrl;

  const _BrandGridCard({required this.brand, required this.onOpenUrl});

  @override
  Widget build(BuildContext context) {
    final categoryLabel = _categoryDisplayLabel(brand.category);
    final headlineText = brand.discountLabel?.isNotEmpty == true
        ? brand.discountLabel!
        : (brand.benefitDescription?.isNotEmpty == true
              ? brand.benefitDescription!
              : brand.name);
    // Primary tap target: website first, then Instagram.
    final primaryUrl = brand.hasWebsite
        ? brand.websiteUrl
        : (brand.hasInstagram ? brand.instagramDisplayUrl : null);

    return GestureDetector(
      onTap: primaryUrl == null ? null : () => onOpenUrl(primaryUrl),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: RedesignColors.primario700,
          borderRadius: BorderRadius.circular(RedesignRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IconTile(brand: brand),
            const SizedBox(height: 12),
            Text(
              headlineText,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              categoryLabel.isNotEmpty
                  ? '$categoryLabel • ${brand.name}'
                  : brand.name,
              style: const TextStyle(
                fontFamily: 'Metropolis',
                color: RedesignColors.primario300,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const Spacer(),
            if (brand.discountCode?.isNotEmpty == true)
              Text(
                'Código: ${brand.discountCode}',
                style: const TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.actionPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            if (brand.hasWebsite || brand.hasInstagram) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  if (brand.hasWebsite)
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => onOpenUrl(brand.websiteUrl),
                        icon: const Icon(Icons.storefront_rounded, size: 15),
                        label: const Text(
                          'Ver tienda',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: RedesignColors.actionPrimary,
                          foregroundColor: RedesignColors.onActionPrimary,
                          elevation: 0,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              RedesignRadius.buttonSm,
                            ),
                          ),
                          textStyle: const TextStyle(
                            fontFamily: 'Metropolis',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (brand.hasWebsite && brand.hasInstagram)
                    const SizedBox(width: 8),
                  if (brand.hasInstagram)
                    brand.hasWebsite
                        ? SizedBox(
                            width: 36,
                            height: 36,
                            child: OutlinedButton(
                              onPressed: () =>
                                  onOpenUrl(brand.instagramDisplayUrl),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 36),
                                padding: EdgeInsets.zero,
                                side: const BorderSide(
                                  color: Colors.white38,
                                  width: 1,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    RedesignRadius.buttonSm,
                                  ),
                                ),
                              ),
                              child: const Icon(
                                Icons.camera_alt_outlined,
                                size: 18,
                                semanticLabel: 'Instagram',
                              ),
                            ),
                          )
                        : Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  onOpenUrl(brand.instagramDisplayUrl),
                              icon: const Icon(
                                Icons.camera_alt_outlined,
                                size: 15,
                              ),
                              label: const Text('Instagram'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                side: const BorderSide(
                                  color: Colors.white38,
                                  width: 1,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    RedesignRadius.buttonSm,
                                  ),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Metropolis',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Icon tile — square, rounded, slightly lighter dark fill
// ─────────────────────────────────────────────────────────────────────────────

class _IconTile extends StatelessWidget {
  final AffiliatedBrand brand;
  const _IconTile({required this.brand});

  @override
  Widget build(BuildContext context) {
    // Use logo if available; otherwise show a contextual icon.
    final hasLogo = brand.logoUrl?.isNotEmpty == true;

    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: RedesignColors.primario800,
        borderRadius: BorderRadius.circular(RedesignRadius.iconBadge),
        image: hasLogo
            ? DecorationImage(
                image: NetworkImage(brand.logoUrl!),
                fit: BoxFit.cover,
              )
            : null,
      ),
      child: hasLogo
          ? null
          : const Icon(
              Icons.local_offer_rounded,
              color: RedesignColors.actionPrimary,
              size: 26,
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CTA banner — redesign: dark pill, (i) icon, outlined teal "Contactar" button
// ─────────────────────────────────────────────────────────────────────────────

class _CtaBanner extends StatelessWidget {
  final VoidCallback onTap;
  const _CtaBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RedesignSpacing.bannerPaddingH,
        vertical: RedesignSpacing.bannerPaddingV,
      ),
      decoration: BoxDecoration(
        color: RedesignColors.primario600, // #31363B — dark info banner
        borderRadius: BorderRadius.circular(RedesignRadius.banner),
      ),
      child: Row(
        children: [
          // Info circle icon
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: RedesignColors.primario500.withValues(alpha: 0.4),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.info_outline_rounded,
              color: Colors.white70,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              '¿Queres que tu marca/emprendimiento figure acá?',
              style: TextStyle(
                fontFamily: 'Metropolis',
                color: Colors.white,
                fontWeight: FontWeight.w500,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(width: 10),
          // Outlined teal "Contactar" pill button
          GestureDetector(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(RedesignRadius.buttonSm),
                border: Border.all(
                  color: RedesignColors.actionPrimary,
                  width: 1.2,
                ),
              ),
              child: const Text(
                'Contactar',
                style: TextStyle(
                  fontFamily: 'Metropolis',
                  color: RedesignColors.actionPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

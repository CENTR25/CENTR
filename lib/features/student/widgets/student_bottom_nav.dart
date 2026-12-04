import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/theme_redesign.dart';
import '../../../services/student_service.dart' show studentInGymProvider;

/// Active tab enum for the new PRGS student bottom nav.
enum StudentNavTab { inicio, entrenar, nutricion }

/// PRGS student bottom nav (Figma "Navbar"): full-bleed, top-rounded, frosted
/// glass bar filled with translucent teal (#01B69A @25% = navbarBackground),
/// with a raised glowing "Entrenar" FAB in the centre. H 92 + device safe area.
/// Use as `Scaffold.bottomNavigationBar` with `extendBody: true`.
class StudentBottomNav extends ConsumerWidget {
  final StudentNavTab active;
  final VoidCallback? onInicioTap;
  final VoidCallback? onEntrenarTap;
  final VoidCallback? onNutricionTap;

  /// When already on the Entrenar screen, the centre FAB shows a play icon and
  /// its tap starts the workout directly (instead of the dumbbell "go to
  /// Entrenar" affordance used elsewhere).
  final bool isOnEntrenarScreen;

  const StudentBottomNav({
    super.key,
    required this.active,
    this.onInicioTap,
    this.onEntrenarTap,
    this.onNutricionTap,
    this.isOnEntrenarScreen = false,
  });

  static const double _barHeight = 88; // visible bar (FAB raises above it)
  static const double _fabRaise = 22; // FAB overhang above the bar
  static const double _fabSize = 62;
  static const double _topRadius = 32;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final safe = MediaQuery.of(context).padding.bottom;
    // Gym students have no nutrition; the slot stays so the FAB stays centred.
    final showNutricion =
        !(ref.watch(studentInGymProvider).valueOrNull ?? false);

    return SizedBox(
      height: _barHeight + _fabRaise + safe,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // ── Bar (full-bleed, top-rounded, frosted teal glass) ──────────
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(_topRadius),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 20,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(_topRadius),
                ),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    height: _barHeight + safe,
                    padding: EdgeInsets.only(bottom: safe),
                    decoration: BoxDecoration(
                      color: RedesignColors.navbarBackground, // #01B69A @25%
                      border: Border(
                        top: BorderSide(
                          color: RedesignColors.secundario300.withValues(
                            alpha: 0.30,
                          ),
                          width: 1,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _NavItem(
                            icon: Icons.home_rounded,
                            label: 'Inicio',
                            isActive: active == StudentNavTab.inicio,
                            onTap: onInicioTap,
                          ),
                        ),
                        Expanded(
                          child: _NavItem(
                            icon: null,
                            label: 'Entrenar',
                            isActive: active == StudentNavTab.entrenar,
                            onTap: onEntrenarTap,
                          ),
                        ),
                        Expanded(
                          child: showNutricion
                              ? _NavItem(
                                  icon: Icons.restaurant_rounded,
                                  label: 'Nutrición',
                                  isActive: active == StudentNavTab.nutricion,
                                  onTap: onNutricionTap,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // ── Raised Entrenar FAB ────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: onEntrenarTap,
                child: Container(
                  width: _fabSize,
                  height: _fabSize,
                  decoration: BoxDecoration(
                    color: RedesignColors.actionPrimary,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: RedesignColors.actionPrimary.withValues(
                          alpha: 0.55,
                        ),
                        blurRadius: 22,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Icon(
                    isOnEntrenarScreen
                        ? Icons.play_arrow_rounded
                        : Icons.fitness_center_rounded,
                    color: RedesignColors.onActionPrimary,
                    size: isOnEntrenarScreen ? 32 : 26,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool isActive;
  final VoidCallback? onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? RedesignColors.primario50
        : RedesignColors.primario300;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Reserve the icon slot so the centre label lines up with the sides.
          SizedBox(
            height: 24,
            child: icon == null ? null : Icon(icon, color: color, size: 24),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Metropolis',
              color: color,
              fontSize: 15,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

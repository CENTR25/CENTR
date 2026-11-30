import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../../core/theme/theme_redesign.dart';

/// Active tab for the PRGS trainer bottom nav.
enum TrainerNavTab { inicio, alumnos, planes }

/// PRGS trainer bottom nav (Figma "Navbar entrenador"): full-bleed, top-rounded,
/// frosted teal glass bar with a raised glowing "Alumnos" FAB in the centre.
/// Mirrors [StudentBottomNav]. Use with `extendBody: true`.
class TrainerBottomNav extends StatelessWidget {
  final TrainerNavTab active;
  final VoidCallback? onInicioTap;
  final VoidCallback? onAlumnosTap;
  final VoidCallback? onPlanesTap;

  const TrainerBottomNav({
    super.key,
    required this.active,
    this.onInicioTap,
    this.onAlumnosTap,
    this.onPlanesTap,
  });

  /// At or above this width (desktop web) the bar becomes a compact,
  /// centred floating pill instead of the full-bleed phone bar.
  static const double desktopBreakpoint = 900;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final safe = MediaQuery.of(context).padding.bottom;
    final barHeight = compact ? 60.0 : 88.0;
    final fabRaise = compact ? 14.0 : 22.0;
    final fabSize = compact ? 46.0 : 62.0;
    final bottomGap = compact ? 16.0 : 0.0;
    final radius = compact
        ? BorderRadius.circular(30)
        : const BorderRadius.vertical(top: Radius.circular(32));

    final nav = SizedBox(
      height: barHeight + fabRaise + safe + bottomGap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // ── Bar (full-bleed, top-rounded, frosted teal glass) ──────────
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomGap,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 20,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    height: barHeight + safe,
                    padding: EdgeInsets.only(bottom: safe),
                    decoration: BoxDecoration(
                      color: RedesignColors.navbarBackground, // #01B69A @25%
                      border: Border(
                        top: BorderSide(
                          color: RedesignColors.secundario300
                              .withValues(alpha: 0.30),
                          width: 1,
                        ),
                      ),
                      borderRadius: compact ? radius : null,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _NavItem(
                            icon: Icons.home_rounded,
                            label: 'Inicio',
                            isActive: active == TrainerNavTab.inicio,
                            compact: compact,
                            onTap: onInicioTap,
                          ),
                        ),
                        // Centre slot — FAB floats above, label sits under it.
                        Expanded(
                          child: _NavItem(
                            icon: null,
                            label: 'Alumnos',
                            isActive: active == TrainerNavTab.alumnos,
                            compact: compact,
                            onTap: onAlumnosTap,
                          ),
                        ),
                        Expanded(
                          child: _NavItem(
                            icon: Icons.menu_book_rounded,
                            label: 'Planes',
                            isActive: active == TrainerNavTab.planes,
                            compact: compact,
                            onTap: onPlanesTap,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // ── Raised Alumnos FAB ─────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: onAlumnosTap,
                child: Container(
                  width: fabSize,
                  height: fabSize,
                  decoration: BoxDecoration(
                    color: RedesignColors.actionPrimary,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: RedesignColors.actionPrimary
                            .withValues(alpha: 0.55),
                        blurRadius: 22,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.groups_rounded,
                    color: RedesignColors.onActionPrimary,
                    size: compact ? 22 : 26,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!compact) return nav;
    // heightFactor keeps the Align as tall as the pill (Scaffold hands the
    // bottomNavigationBar loose constraints up to the full screen height).
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: nav,
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool isActive;
  final VoidCallback? onTap;
  final bool compact;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        isActive ? RedesignColors.primario50 : RedesignColors.primario300;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Reserve the icon slot so the centre label lines up with the sides.
          SizedBox(
            height: compact ? 20 : 24,
            child: icon == null
                ? null
                : Icon(icon, color: color, size: compact ? 20 : 24),
          ),
          SizedBox(height: compact ? 3 : 5),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Metropolis',
              color: color,
              fontSize: compact ? 13 : 15,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/theme_redesign.dart';

/// PRGS gym bottom nav — same frosted teal glass bar as [AdminBottomNav] /
/// [TrainerBottomNav], three tabs. Use with `extendBody: true`.
class GymBottomNav extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onTap;

  const GymBottomNav({
    super.key,
    required this.activeIndex,
    required this.onTap,
  });

  static const _items = [
    (Icons.insights_rounded, 'Inicio'),
    (Icons.badge_outlined, 'Profes'),
    (Icons.groups_rounded, 'Alumnos'),
  ];

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.of(context).padding.bottom;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: 88 + safe,
          padding: EdgeInsets.only(bottom: safe),
          decoration: BoxDecoration(
            color: RedesignColors.navbarBackground,
            border: Border(
              top: BorderSide(
                color: RedesignColors.secundario300.withValues(alpha: 0.30),
              ),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 20,
                offset: Offset(0, -4),
              ),
            ],
          ),
          child: Row(
            children: [
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == activeIndex,
                    label: _items[i].$2,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onTap(i),
                      child: _item(_items[i].$1, _items[i].$2, i == activeIndex),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(IconData icon, String label, bool active) {
    final color = active ? RedesignColors.primario50 : RedesignColors.primario300;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 24),
        const SizedBox(height: 5),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Metropolis',
            color: color,
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

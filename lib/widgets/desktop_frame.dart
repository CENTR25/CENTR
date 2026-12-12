import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/theme_redesign.dart';

// ---------------------------------------------------------------------------
// Desktop web presentation. PRGS is designed for phones (390pt Figma); on a
// wide browser window the screens used to stretch edge to edge. These helpers
// only kick in on desktop-sized WEB windows, so phones (portrait or landscape)
// and the native apps render exactly as before.
// ---------------------------------------------------------------------------

/// Width of the app column on desktop web.
const double kDesktopAppWidth = 560;

/// True on a desktop-sized web window: wide AND tall, so a phone in landscape
/// (≈844×390) never qualifies.
/// Reads the real browser window (View), not MediaQuery: inside [DesktopFrame]
/// MediaQuery reports the narrow app column.
bool isDesktopWeb(BuildContext context) {
  if (!kIsWeb) return false;
  MediaQuery.sizeOf(context); // rebuild on resize
  final view = View.of(context);
  final size = view.physicalSize / view.devicePixelRatio;
  return size.width >= 900 && size.height >= 560;
}

/// Wraps the whole app (MaterialApp.builder). On desktop web the app renders
/// as a centered column over a navy backdrop; everything else passes through.
class DesktopFrame extends StatelessWidget {
  final Widget child;
  const DesktopFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!isDesktopWeb(context)) return child;
    final mq = MediaQuery.of(context);
    final width = kDesktopAppWidth;
    return ColoredBox(
      color: const Color(0xFF00111F),
      child: Stack(
        children: [
          // Soft teal/navy glow behind the column.
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.6),
                  radius: 1.1,
                  colors: [Color(0xFF0B2E4A), Color(0xFF00111F)],
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: width,
              height: mq.size.height,
              decoration: const BoxDecoration(
                color: RedesignColors.background,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 40,
                    spreadRadius: 4,
                  ),
                ],
                border: Border.symmetric(
                  vertical: BorderSide(color: Color(0x1FFFFFFF)),
                ),
              ),
              clipBehavior: Clip.hardEdge,
              // Screens that size themselves from MediaQuery see the column,
              // not the browser window.
              child: MediaQuery(
                data: mq.copyWith(size: Size(width, mq.size.height)),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Large prev/next arrows (+ ←/→ keys and mouse drag) for a full-screen photo
/// [PageView]. Arrows only show on desktop web; on phones swiping is enough.
/// Put it in a [Stack] above the PageView; it fills the stack.
class DesktopPagerArrows extends StatelessWidget {
  final PageController controller;
  final int count;
  final int current;

  const DesktopPagerArrows({
    super.key,
    required this.controller,
    required this.count,
    required this.current,
  });

  void _go(int delta) {
    final target = current + delta;
    if (target < 0 || target >= count) return;
    controller.animateToPage(target,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopWeb(context) || count < 2) return const SizedBox.shrink();
    return Positioned.fill(
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _go(-1);
            return KeyEventResult.handled;
          }
          if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
            _go(1);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        // Lets clicks/drags through to the PageView except on the arrows.
        child: Stack(
          children: [
            if (current > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: _ArrowButton(
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Foto anterior',
                    onTap: () => _go(-1)),
              ),
            if (current < count - 1)
              Align(
                alignment: Alignment.centerRight,
                child: _ArrowButton(
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Foto siguiente',
                    onTap: () => _go(1)),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _ArrowButton(
      {required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: Colors.black.withValues(alpha: 0.55),
        shape: const CircleBorder(
            side: BorderSide(color: Color(0x40FFFFFF), width: 1.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Tooltip(
            message: tooltip,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(icon, color: Colors.white, size: 44),
            ),
          ),
        ),
      ),
    );
  }
}

/// Scroll behavior that also lets a mouse drag a PageView (Flutter web only
/// drags with touch by default).
class MouseDragScrollBehavior extends MaterialScrollBehavior {
  const MouseDragScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
        ...super.dragDevices,
        PointerDeviceKind.mouse,
      };
}

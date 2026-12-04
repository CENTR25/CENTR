import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import 'gym_home_view.dart';
import 'gym_students_view.dart';
import 'gym_trainers_view.dart';
import 'widgets/gym_bottom_nav.dart';

/// PRGS gym shell — Inicio (activity dashboard) · Profes · Alumnos. Profile is
/// reached from the Inicio header avatar. Same pattern as the admin shell.
class GymDashboardScreen extends ConsumerStatefulWidget {
  const GymDashboardScreen({super.key});

  @override
  ConsumerState<GymDashboardScreen> createState() => _GymDashboardScreenState();
}

class _GymDashboardScreenState extends ConsumerState<GymDashboardScreen> {
  int _index = 0;
  late final PageController _page = PageController(initialPage: _index);

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _goTo(int i) {
    setState(() => _index = i);
    _page.animateToPage(i,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOutQuart);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        extendBody: true,
        body: PageView(
          controller: _page,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            GymHomeView(
              onOpenProfes: () => _goTo(1),
              onOpenAlumnos: () => _goTo(2),
            ),
            const GymTrainersView(),
            const GymStudentsView(),
          ],
        ),
        bottomNavigationBar: GymBottomNav(activeIndex: _index, onTap: _goTo),
      ),
    );
  }
}

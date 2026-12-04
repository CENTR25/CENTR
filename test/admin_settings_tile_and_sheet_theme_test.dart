import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/core/theme/app_theme.dart';
import 'package:north_star/core/theme/theme_redesign.dart';
import 'package:north_star/features/admin/widgets/admin_common.dart';
import 'package:north_star/features/admin/widgets/admin_redesign_sheet.dart';

void main() {
  testWidgets('Configuración tiles share one height regardless of copy', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 375,
            child: Column(
              children: [
                AdminSettingsTile(
                  icon: Icons.assignment_outlined,
                  title: 'Formulario de Atleta',
                  subtitle: 'Editar el formulario de bienvenida',
                  onTap: () {},
                ),
                AdminSettingsTile(
                  icon: Icons.storefront_outlined,
                  title: 'Gimnasios',
                  subtitle: 'Cuentas, cupos y profes de sala',
                  onTap: () {},
                ),
                AdminSettingsTile(
                  icon: Icons.medication_outlined,
                  title: 'Suplementos',
                  subtitle: 'Lista de agregado rápido',
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final sizes = tester
        .widgetList<AdminSettingsTile>(find.byType(AdminSettingsTile))
        .map((w) => tester.getSize(find.byWidget(w)))
        .toSet();
    expect(sizes, hasLength(1));
  });

  testWidgets('AdminRedesignSheet pins the Redesign theme under the legacy '
      'app theme', (tester) async {
    late ThemeData inner;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: AdminRedesignSheet(
            children: [
              Builder(
                builder: (context) {
                  inner = Theme.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      ),
    );

    expect(inner.inputDecorationTheme.fillColor, RedesignColors.inputFill);
    expect(
      inner.elevatedButtonTheme.style!.backgroundColor!.resolve({}),
      RedesignColors.actionPrimary,
    );
  });
}

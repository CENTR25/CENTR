import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../services/auth_service.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';
import '../shared/redesign_toast.dart';
import '../trainer/change_password_screen.dart';

/// Gym profile: name / phone, change password, sign out. The student cap is
/// shown read-only (admin sets it).
class GymProfileScreen extends ConsumerStatefulWidget {
  const GymProfileScreen({super.key});

  @override
  ConsumerState<GymProfileScreen> createState() => _GymProfileScreenState();
}

class _GymProfileScreenState extends ConsumerState<GymProfileScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _loaded = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(gymServiceProvider)
          .updateMyGym(name: _name.text, phone: _phone.text);
      ref.invalidate(myGymProvider);
      ref.invalidate(gymMetricsProvider);
      if (mounted) {
        showRedesignToast(
          context,
          title: 'Guardado',
          subtitle: 'Actualizamos los datos del gimnasio.',
        );
      }
    } catch (e) {
      if (mounted) {
        showRedesignToast(
          context,
          title: 'No se pudo guardar',
          subtitle: '$e',
          icon: Icons.error_outline_rounded,
        );
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario800,
          title: const Text(
            'Cerrar sesión',
            style: TextStyle(color: RedesignColors.primario50),
          ),
          content: const Text(
            '¿Querés cerrar sesión?',
            style: TextStyle(color: RedesignColors.primario300),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Cerrar sesión',
                style: TextStyle(color: RedesignColors.danger),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    // Capture the notifier before any dispose (lesson: ref-after-dispose).
    final notifier = ref.read(authProvider.notifier);
    await notifier.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final gym = ref.watch(myGymProvider).valueOrNull;
    final email = ref.watch(currentUserProvider)?.email ?? '';
    if (gym != null && !_loaded) {
      _loaded = true;
      _name.text = (gym['name'] ?? '').toString();
      _phone.text = (gym['phone'] ?? '').toString();
    }
    final cap = gym?['max_students'];

    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            'Mi gimnasio',
            style: RedesignType.bodyMd.copyWith(
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            Text(
              email,
              style: RedesignType.bodySm.copyWith(
                color: RedesignColors.primario300,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              style: RedesignType.bodySm.copyWith(
                color: RedesignColors.primario50,
              ),
              decoration: const InputDecoration(
                labelText: 'Nombre del gimnasio',
                prefixIcon: Icon(Icons.storefront_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              style: RedesignType.bodySm.copyWith(
                color: RedesignColors.primario50,
              ),
              decoration: const InputDecoration(
                labelText: 'Teléfono (opcional)',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Guardando...' : 'Guardar'),
              ),
            ),
            const SizedBox(height: 24),
            AdminCard(
              child: Row(
                children: [
                  const Icon(
                    Icons.groups_rounded,
                    color: RedesignColors.actionPrimary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      cap == null
                          ? 'Cupo de alumnos: sin límite'
                          : 'Cupo de alumnos: $cap',
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            AdminCard(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    color: RedesignColors.actionPrimary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Cambiar contraseña',
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: RedesignColors.primario400,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            Center(
              child: TextButton(
                onPressed: _logout,
                child: Text(
                  'Cerrar sesión',
                  style: RedesignType.buttonLg.copyWith(
                    color: RedesignColors.danger,
                    fontWeight: FontWeight.w600,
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

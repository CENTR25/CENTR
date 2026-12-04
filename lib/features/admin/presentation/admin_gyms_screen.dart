import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_redesign.dart';
import '../../../services/admin_service.dart';
import '../../shared/redesign_toast.dart';
import '../widgets/admin_common.dart';
import '../widgets/admin_redesign_sheet.dart';

String _err(Object e) => e.toString().replaceFirst('Exception: ', '');

/// Admin Gimnasios: create gym accounts (with student cap), see profes and
/// students per gym, edit the cap, link/unlink existing trainers.
class AdminGymsScreen extends ConsumerWidget {
  const AdminGymsScreen({super.key});

  void _create(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreateGymSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(adminGymsProvider);
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            'Gimnasios',
            style: RedesignType.bodyMd.copyWith(
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: AdminAddPillButton(
                label: 'Nuevo',
                onTap: () => _create(context),
              ),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(adminGymsProvider);
            await ref.read(adminGymsProvider.future);
          },
          child: async.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Error: ${_err(e)}',
                    style: const TextStyle(color: RedesignColors.danger),
                  ),
                ),
              ],
            ),
            data: (gyms) => ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                Text(
                  'Cada gimnasio invita a sus profes de sala y ve la actividad '
                  'de sus alumnos. El cupo de alumnos lo definís vos.',
                  style: RedesignType.label.copyWith(
                    color: RedesignColors.primario300,
                  ),
                ),
                const SizedBox(height: 16),
                if (gyms.isEmpty)
                  AdminCard(
                    child: Text(
                      'Todavía no hay gimnasios.',
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario300,
                      ),
                    ),
                  ),
                for (final g in gyms) _GymCard(gym: g),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GymCard extends ConsumerWidget {
  final Map<String, dynamic> gym;
  const _GymCard({required this.gym});

  Future<void> _editCap(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController(
      text: gym['max_students'] == null ? '' : '${gym['max_students']}',
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario800,
          title: const Text(
            'Cupo de alumnos',
            style: TextStyle(color: RedesignColors.primario50),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(color: RedesignColors.primario50),
            decoration: const InputDecoration(hintText: 'Vacío = sin límite'),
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
    if (result == null) return;
    try {
      await ref
          .read(adminServiceProvider)
          .updateGymCap(gym['id'].toString(), int.tryParse(result));
      ref.invalidate(adminGymsProvider);
    } catch (e) {
      if (context.mounted) {
        showRedesignToast(
          context,
          title: 'No se pudo guardar',
          subtitle: _err(e),
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  Future<void> _attachTrainer(BuildContext context, WidgetRef ref) async {
    final all = await ref.read(adminTrainersProvider.future);
    if (!context.mounted) return;
    final free = all.where((t) => t['gym_id'] == null).toList();
    if (free.isEmpty) {
      showRedesignToast(
        context,
        title: 'Sin entrenadores libres',
        subtitle: 'Todos los entrenadores ya pertenecen a un gimnasio.',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: RedesignColors.primario900,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  'Sumar entrenador a ${gym['name']}',
                  style: RedesignType.bodyMd.copyWith(
                    color: RedesignColors.primario50,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Pasa a ser profe de sala: sus alumnos cuentan para el '
                  'cupo del gimnasio y el gimnasio los puede ver.',
                  style: RedesignType.label.copyWith(
                    color: RedesignColors.primario300,
                  ),
                ),
              ),
              for (final t in free)
                ListTile(
                  title: Text(
                    (t['name'] ?? '').toString(),
                    style: const TextStyle(color: RedesignColors.primario50),
                  ),
                  subtitle: Text(
                    ((t['profiles'] as Map?)?['email'] ?? '').toString(),
                    style: const TextStyle(color: RedesignColors.primario300),
                  ),
                  onTap: () => Navigator.pop(ctx, t['id'].toString()),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    await _setGym(context, ref, picked, gym['id'].toString());
  }

  Future<void> _setGym(
    BuildContext context,
    WidgetRef ref,
    String trainerId,
    String? gymId,
  ) async {
    try {
      await ref.read(adminServiceProvider).setTrainerGym(trainerId, gymId);
      ref.invalidate(adminGymsProvider);
      ref.invalidate(adminTrainersProvider);
      ref.invalidate(adminPendientesProvider);
    } catch (e) {
      if (context.mounted) {
        showRedesignToast(
          context,
          title: 'No se pudo actualizar',
          subtitle: _err(e),
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  Future<void> _resend(BuildContext context, WidgetRef ref) async {
    try {
      final r = await ref
          .read(adminServiceProvider)
          .resendGymInvitation(gym['user_id'].toString());
      if (!context.mounted) return;
      showRedesignToast(
        context,
        title: r.emailSent
            ? 'Invitación reenviada'
            : 'No se pudo enviar el mail',
        subtitle: r.emailSent ? 'Le enviamos un nuevo link.' : r.link,
      );
    } catch (e) {
      if (context.mounted) {
        showRedesignToast(
          context,
          title: 'No se pudo reenviar',
          subtitle: _err(e),
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trainers = (gym['trainers'] as List?) ?? const [];
    final owner = gym['owner'] as Map?;
    final pending = owner?['first_login_at'] == null;
    final cap = gym['max_students'];
    final students = gym['students_count'] ?? 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AdminCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    (gym['name'] ?? '').toString(),
                    style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (pending)
                  const AdminStatusPill(
                    label: 'Invitado',
                    color: RedesignColors.warning,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              (owner?['email'] ?? '').toString(),
              style: RedesignType.label.copyWith(
                color: RedesignColors.primario300,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${trainers.length} ${trainers.length == 1 ? 'profe' : 'profes'} · '
              '$students${cap == null ? '' : '/$cap'} alumnos'
              '${cap == null ? ' · sin límite' : ''}',
              style: RedesignType.label.copyWith(
                color: RedesignColors.primario50,
              ),
            ),
            if (trainers.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final t in trainers.whereType<Map>())
                Row(
                  children: [
                    const Icon(
                      Icons.badge_outlined,
                      size: 16,
                      color: RedesignColors.primario400,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        (t['name'] ?? '').toString(),
                        style: RedesignType.label.copyWith(
                          color: RedesignColors.primario300,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Quitar del gimnasio',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.link_off_rounded,
                        size: 18,
                        color: RedesignColors.primario400,
                      ),
                      onPressed: () =>
                          _setGym(context, ref, t['id'].toString(), null),
                    ),
                  ],
                ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () => _editCap(context, ref),
                  icon: const Icon(Icons.groups_rounded, size: 18),
                  label: const Text('Cupo'),
                ),
                TextButton.icon(
                  onPressed: () => _attachTrainer(context, ref),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: const Text('Sumar entrenador'),
                ),
                if (pending)
                  TextButton.icon(
                    onPressed: () => _resend(context, ref),
                    icon: const Icon(Icons.mail_outline_rounded, size: 18),
                    label: const Text('Reenviar invitación'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateGymSheet extends ConsumerStatefulWidget {
  const _CreateGymSheet();

  @override
  ConsumerState<_CreateGymSheet> createState() => _CreateGymSheetState();
}

class _CreateGymSheetState extends ConsumerState<_CreateGymSheet> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _cap = TextEditingController();
  final _phone = TextEditingController();
  bool _loading = false;
  Map<String, dynamic>? _created;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _cap.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      final r = await ref
          .read(adminServiceProvider)
          .createGym(
            email: _email.text.trim(),
            name: _name.text.trim(),
            maxStudents: int.tryParse(_cap.text.trim()),
            phone: _phone.text,
          );
      ref.invalidate(adminGymsProvider);
      if (!mounted) return;
      setState(() {
        _created = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showRedesignToast(
        context,
        title: 'No se pudo crear',
        subtitle: _err(e),
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Widget _field(
    TextEditingController c,
    String hint,
    IconData icon, {
    TextInputType? type,
    String? Function(String?)? validator,
    List<TextInputFormatter>? formatters,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      keyboardType: type,
      inputFormatters: formatters,
      style: RedesignType.bodySm.copyWith(color: RedesignColors.primario50),
      decoration: InputDecoration(hintText: hint, prefixIcon: Icon(icon)),
      validator: validator,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = _created;
    if (c != null) {
      final sent = c['sent'] == true;
      return AdminRedesignSheet(
        children: [
          const Center(
            child: Icon(
              Icons.check_circle_rounded,
              color: RedesignColors.success,
              size: 52,
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(
              '¡Gimnasio creado!',
              style: RedesignType.bodyMd.copyWith(
                color: RedesignColors.primario50,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              sent
                  ? 'Le enviamos el mail de invitación.'
                  : 'No pudimos enviar el mail: compartí el link y la contraseña.',
              textAlign: TextAlign.center,
              style: RedesignType.label.copyWith(
                color: sent
                    ? RedesignColors.actionPrimaryDark
                    : RedesignColors.advertencia300,
              ),
            ),
          ),
          const SizedBox(height: 16),
          SelectableText(
            'Link: ${c['link'] ?? ''}',
            style: const TextStyle(
              color: RedesignColors.primario50,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(
            'Contraseña temporal: ${c['temp_password'] ?? ''}',
            style: const TextStyle(
              color: RedesignColors.primario50,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Listo'),
            ),
          ),
        ],
      );
    }
    return AdminRedesignSheet(
      children: [
        Text(
          'Nuevo gimnasio',
          style: RedesignType.headingMd.copyWith(
            color: RedesignColors.primario50,
            fontSize: 24,
          ),
        ),
        const SizedBox(height: 16),
        Form(
          key: _form,
          child: Column(
            children: [
              _field(
                _name,
                'Nombre del gimnasio',
                Icons.storefront_outlined,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Requerido' : null,
              ),
              _field(
                _email,
                'Email del responsable',
                Icons.mail_outline_rounded,
                type: TextInputType.emailAddress,
                validator: (v) =>
                    (v == null || !v.contains('@')) ? 'Email inválido' : null,
              ),
              _field(
                _cap,
                'Cupo de alumnos (vacío = sin límite)',
                Icons.groups_rounded,
                type: TextInputType.number,
                formatters: [FilteringTextInputFormatter.digitsOnly],
              ),
              _field(
                _phone,
                'Teléfono (opcional)',
                Icons.phone_outlined,
                type: TextInputType.phone,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _loading ? null : _submit,
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text(_loading ? 'Creando...' : 'Crear e invitar'),
          ),
        ),
      ],
    );
  }
}

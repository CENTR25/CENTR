import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme_redesign.dart';
import '../../services/gym_service.dart';
import '../admin/widgets/admin_common.dart';
import '../admin/widgets/admin_redesign_sheet.dart';
import '../shared/redesign_toast.dart';
import 'gym_routine_view_screen.dart';
import 'gym_student_detail_screen.dart';

String _err(Object e) => e.toString().replaceFirst('Exception: ', '');

/// Gym Profes — the gym's profes de sala: invite, resend invitation, open
/// detail (students + routines, read-only), remove.
class GymTrainersView extends ConsumerWidget {
  const GymTrainersView({super.key});

  void _invite(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const GymInviteTrainerSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gymTrainersProvider);
    return RefreshIndicator(
      color: RedesignColors.actionPrimary,
      backgroundColor: RedesignColors.primario800,
      onRefresh: () async {
        ref.invalidate(gymTrainersProvider);
        await ref.read(gymTrainersProvider.future);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AdminGradientHeader(
              title: 'Profes',
              trailing: AdminAddPillButton(
                label: 'Invitar',
                onTap: () => _invite(context),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 130),
              child: async.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text(
                  'Error: ${_err(e)}',
                  style: const TextStyle(color: RedesignColors.danger),
                ),
                data: (trainers) => trainers.isEmpty
                    ? AdminCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Todavía no hay profes de sala',
                              style: RedesignType.bodySm.copyWith(
                                color: RedesignColors.primario50,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Invitá a tus profes: van a poder crear rutinas y '
                              'administrar a los alumnos del gimnasio.',
                              style: RedesignType.label.copyWith(
                                color: RedesignColors.primario300,
                              ),
                            ),
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              onPressed: () => _invite(context),
                              icon: const Icon(
                                Icons.person_add_alt_1_rounded,
                                size: 18,
                              ),
                              label: const Text('Invitar profe'),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        children: [
                          for (final t in trainers) _TrainerCard(trainer: t),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool _pending(Map<String, dynamic> t) =>
    (t['profiles'] as Map?)?['first_login_at'] == null;

class _TrainerCard extends StatelessWidget {
  final Map<String, dynamic> trainer;
  const _TrainerCard({required this.trainer});

  @override
  Widget build(BuildContext context) {
    final name = (trainer['name'] ?? 'Profe').toString();
    final photo = trainer['profile_photo']?.toString();
    final count = trainer['students_count'] as int? ?? 0;
    final pending = _pending(trainer);
    final email = ((trainer['profiles'] as Map?)?['email'] ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AdminCard(
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => GymTrainerDetailScreen(trainer: trainer),
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: RedesignColors.primario700,
              backgroundImage: (photo != null && photo.isNotEmpty)
                  ? NetworkImage(photo)
                  : null,
              child: (photo == null || photo.isEmpty)
                  ? Text(
                      name.trim().isEmpty ? 'P' : name.trim()[0].toUpperCase(),
                      style: const TextStyle(
                        color: RedesignColors.primario50,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario50,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    pending
                        ? email
                        : '$count ${count == 1 ? 'alumno' : 'alumnos'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RedesignType.label.copyWith(
                      color: RedesignColors.primario300,
                    ),
                  ),
                ],
              ),
            ),
            if (pending)
              const AdminStatusPill(
                label: 'Invitado',
                color: RedesignColors.warning,
              ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              color: RedesignColors.primario400,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Invite sheet ───────────────────────────────────────────────────────────

class GymInviteTrainerSheet extends ConsumerStatefulWidget {
  const GymInviteTrainerSheet({super.key});

  @override
  ConsumerState<GymInviteTrainerSheet> createState() =>
      _GymInviteTrainerSheetState();
}

class _GymInviteTrainerSheetState extends ConsumerState<GymInviteTrainerSheet> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _specialty = TextEditingController();
  bool _loading = false;
  ({String link, String tempPassword, bool emailSent})? _created;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _specialty.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      final r = await ref
          .read(gymServiceProvider)
          .inviteTrainer(
            email: _email.text.trim(),
            name: _name.text.trim(),
            specialty: _specialty.text,
          );
      ref.invalidate(gymTrainersProvider);
      ref.invalidate(gymMetricsProvider);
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
        title: 'No se pudo invitar',
        subtitle: _err(e),
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _created;
    return AdminRedesignSheet(
      children: c == null
          ? [
              Text(
                'Invitar profe de sala',
                style: RedesignType.headingMd.copyWith(
                  color: RedesignColors.primario50,
                  fontSize: 24,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Le creamos la cuenta de entrenador vinculada a tu gimnasio y '
                'le enviamos el link de activación por mail.',
                style: RedesignType.label.copyWith(
                  color: RedesignColors.primario300,
                ),
              ),
              const SizedBox(height: 18),
              Form(
                key: _form,
                child: Column(
                  children: [
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Email',
                        prefixIcon: Icon(Icons.mail_outline_rounded),
                      ),
                      validator: (v) => (v == null || !v.contains('@'))
                          ? 'Email inválido'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _name,
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Nombre completo',
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Requerido' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _specialty,
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario50,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Especialidad (opcional)',
                        prefixIcon: Icon(Icons.fitness_center_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _loading ? null : _submit,
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: Text(_loading ? 'Enviando...' : 'Enviar invitación'),
                ),
              ),
            ]
          : [
              Center(
                child: Column(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      color: RedesignColors.success,
                      size: 52,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '¡Profe invitado!',
                      style: RedesignType.bodyMd.copyWith(
                        color: RedesignColors.primario50,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      c.emailSent
                          ? 'Le enviamos el mail de invitación a ${_email.text.trim()}.'
                          : 'No pudimos enviar el mail: copiá el link y la '
                                'contraseña y compartilos.',
                      textAlign: TextAlign.center,
                      style: RedesignType.label.copyWith(
                        color: c.emailSent
                            ? RedesignColors.actionPrimaryDark
                            : RedesignColors.advertencia300,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _CopyRow(label: 'Link de invitación', value: c.link),
              const SizedBox(height: 10),
              _CopyRow(label: 'Contraseña temporal', value: c.tempPassword),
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
}

class _CopyRow extends StatelessWidget {
  final String label;
  final String value;
  const _CopyRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: RedesignType.label.copyWith(color: RedesignColors.primario300),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: RedesignColors.primario900,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: const TextStyle(
                    color: RedesignColors.primario50,
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copiar',
                icon: const Icon(
                  Icons.copy_rounded,
                  color: RedesignColors.actionPrimaryDark,
                  size: 18,
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: value));
                  showRedesignToast(
                    context,
                    title: 'Copiado',
                    subtitle: 'Se copió al portapapeles.',
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Profe detail ───────────────────────────────────────────────────────────

class GymTrainerDetailScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> trainer;
  const GymTrainerDetailScreen({super.key, required this.trainer});

  @override
  ConsumerState<GymTrainerDetailScreen> createState() =>
      _GymTrainerDetailScreenState();
}

class _GymTrainerDetailScreenState
    extends ConsumerState<GymTrainerDetailScreen> {
  bool _busy = false;

  String get _id => widget.trainer['id'].toString();

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      final r = await ref
          .read(gymServiceProvider)
          .resendInvitation(widget.trainer['user_id'].toString());
      if (!mounted) return;
      showRedesignToast(
        context,
        title: r.emailSent
            ? 'Invitación reenviada'
            : 'No se pudo enviar el mail',
        subtitle: r.emailSent
            ? 'Le enviamos un nuevo link de activación.'
            : 'Compartí este link: ${r.link}',
        icon: r.emailSent ? Icons.check_rounded : Icons.error_outline_rounded,
      );
    } catch (e) {
      if (mounted) {
        showRedesignToast(
          context,
          title: 'No se pudo reenviar',
          subtitle: _err(e),
          icon: Icons.error_outline_rounded,
        );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove(int students) async {
    if (students > 0) {
      showRedesignToast(
        context,
        title: 'Tiene alumnos asignados',
        subtitle:
            'Pasá sus alumnos a otro profe desde Alumnos antes de '
            'quitarlo.',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: RedesignTheme.theme,
        child: AlertDialog(
          backgroundColor: RedesignColors.primario800,
          title: const Text(
            'Quitar profe',
            style: TextStyle(color: RedesignColors.primario50),
          ),
          content: const Text(
            'Se desvincula del gimnasio y su cuenta queda desactivada.',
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
                'Quitar',
                style: TextStyle(color: RedesignColors.danger),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(gymServiceProvider).removeTrainer(_id);
      ref.invalidate(gymTrainersProvider);
      ref.invalidate(gymMetricsProvider);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showRedesignToast(
          context,
          title: 'No se pudo quitar',
          subtitle: _err(e),
          icon: Icons.error_outline_rounded,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.trainer;
    final name = (t['name'] ?? 'Profe').toString();
    final email = ((t['profiles'] as Map?)?['email'] ?? '').toString();
    final routines = ref.watch(gymTrainerRoutinesProvider(_id));
    final students = (ref.watch(gymStudentsProvider).valueOrNull ?? const [])
        .where((s) => s['trainer_id'] == _id)
        .toList();

    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(
            name,
            style: RedesignType.bodyMd.copyWith(
              color: RedesignColors.primario50,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            AdminCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    email,
                    style: RedesignType.bodySm.copyWith(
                      color: RedesignColors.primario300,
                    ),
                  ),
                  if ((t['specialty'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      t['specialty'].toString(),
                      style: RedesignType.label.copyWith(
                        color: RedesignColors.primario400,
                      ),
                    ),
                  ],
                  if (_pending(t)) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Todavía no activó su cuenta.',
                      style: RedesignType.label.copyWith(
                        color: RedesignColors.warning,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _resend,
                      icon: const Icon(Icons.mail_outline_rounded, size: 18),
                      label: const Text('Reenviar invitación'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            AdminSectionLabel('Alumnos (${students.length})'),
            const SizedBox(height: 10),
            if (students.isEmpty)
              Text(
                'Sin alumnos asignados.',
                style: RedesignType.bodySm.copyWith(
                  color: RedesignColors.primario300,
                ),
              )
            else
              AdminCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final s in students)
                      ListTile(
                        dense: true,
                        title: Text(
                          (s['name'] ?? 'Alumno').toString(),
                          style: RedesignType.bodySm.copyWith(
                            color: RedesignColors.primario50,
                          ),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: RedesignColors.primario400,
                        ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => GymStudentDetailScreen(
                              athleteId: s['id'].toString(),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 24),
            const AdminSectionLabel('Rutinas (solo lectura)'),
            const SizedBox(height: 10),
            routines.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Text(
                'Error: ${_err(e)}',
                style: const TextStyle(color: RedesignColors.danger),
              ),
              data: (list) => list.isEmpty
                  ? Text(
                      'Todavía no creó rutinas.',
                      style: RedesignType.bodySm.copyWith(
                        color: RedesignColors.primario300,
                      ),
                    )
                  : AdminCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          for (final r in list)
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.fitness_center_rounded,
                                color: RedesignColors.actionPrimary,
                                size: 20,
                              ),
                              title: Text(
                                (r['title'] ?? 'Rutina').toString(),
                                style: RedesignType.bodySm.copyWith(
                                  color: RedesignColors.primario50,
                                ),
                              ),
                              subtitle: r['days_per_week'] == null
                                  ? null
                                  : Text(
                                      '${r['days_per_week']} días por semana',
                                      style: RedesignType.label.copyWith(
                                        color: RedesignColors.primario300,
                                      ),
                                    ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                color: RedesignColors.primario400,
                              ),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => GymRoutineViewScreen(
                                    routineId: r['id'].toString(),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 32),
            Center(
              child: TextButton(
                onPressed: _busy ? null : () => _remove(students.length),
                child: Text(
                  'Quitar profe del gimnasio',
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

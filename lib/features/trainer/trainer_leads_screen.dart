import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/theme_redesign.dart';
import '../../models/intake_schema.dart';
import '../../models/lead.dart';
import '../../services/lead_service.dart';
import '../../services/trainer_service.dart';
import '../shared/redesign_toast.dart';
import 'intake_editor_screen.dart';
import 'student_limit_dialog.dart';

/// "Solicitudes": the trainer's public request form (replaces the Google Form
/// in their Instagram bio) + the inbox of people who filled it.
class TrainerLeadsScreen extends ConsumerStatefulWidget {
  /// 0 = inbox, 1 = form editor.
  final int initialTab;
  const TrainerLeadsScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<TrainerLeadsScreen> createState() => _TrainerLeadsScreenState();
}

class _TrainerLeadsScreenState extends ConsumerState<TrainerLeadsScreen> {
  late int _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final newCount = ref.watch(newLeadsCountProvider).valueOrNull ?? 0;
    return Theme(
      data: RedesignTheme.theme,
      child: Scaffold(
        backgroundColor: RedesignColors.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded,
                color: RedesignColors.primario50, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            'Solicitudes',
            style: RedesignType.bodySm.copyWith(
              fontWeight: FontWeight.w600,
              color: RedesignColors.primario50,
            ),
          ),
          centerTitle: true,
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: _Segmented(
                labels: [
                  newCount > 0 ? 'Recibidas ($newCount)' : 'Recibidas',
                  'Mi formulario',
                ],
                selected: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
            ),
            Expanded(
              child: _tab == 0
                  ? _LeadsInbox(onOpenForm: () => setState(() => _tab = 1))
                  : const _LeadFormEditor(),
            ),
          ],
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  const _Segmented(
      {required this.labels, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: RedesignColors.primario700,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                key: Key('leads-tab-$i'),
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: i == selected
                        ? RedesignColors.actionPrimary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    labels[i],
                    style: RedesignType.label.copyWith(
                      fontWeight: FontWeight.w600,
                      color: i == selected
                          ? RedesignColors.onActionPrimary
                          : RedesignColors.primario300,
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

// ═══════════════════════════ INBOX ═══════════════════════════════════════

class _LeadsInbox extends ConsumerStatefulWidget {
  final VoidCallback onOpenForm;
  const _LeadsInbox({required this.onOpenForm});

  @override
  ConsumerState<_LeadsInbox> createState() => _LeadsInboxState();
}

class _LeadsInboxState extends ConsumerState<_LeadsInbox> {
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final leadsAsync = ref.watch(myLeadsProvider);
    return leadsAsync.when(
      loading: () => const Center(
          child: CircularProgressIndicator(color: RedesignColors.actionPrimary)),
      error: (e, _) => _Empty(
        icon: Icons.error_outline_rounded,
        title: 'No se pudieron cargar las solicitudes',
        subtitle: '$e',
      ),
      data: (all) {
        final archived = all.where((l) => l.status == LeadStatus.archived).length;
        final leads = all
            .where((l) => _showArchived
                ? l.status == LeadStatus.archived
                : l.status != LeadStatus.archived)
            .toList();
        if (all.isEmpty) {
          return _Empty(
            icon: Icons.inbox_rounded,
            title: 'Todavía no tenés solicitudes',
            subtitle:
                'Compartí el link de tu formulario (por ejemplo en la bio de Instagram) y acá te van a llegar los datos de quienes quieran entrenar con vos.',
            actionLabel: 'Ver mi formulario',
            onAction: widget.onOpenForm,
          );
        }
        return RefreshIndicator(
          color: RedesignColors.actionPrimary,
          onRefresh: () => ref.refresh(myLeadsProvider.future),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
            children: [
              for (final l in leads) _LeadCard(lead: l),
              if (leads.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Text(
                      _showArchived
                          ? 'No hay solicitudes archivadas'
                          : 'No hay solicitudes pendientes',
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario300),
                    ),
                  ),
                ),
              if (archived > 0 || _showArchived)
                Center(
                  child: TextButton(
                    onPressed: () =>
                        setState(() => _showArchived = !_showArchived),
                    child: Text(
                      _showArchived
                          ? 'Volver a las solicitudes'
                          : 'Ver archivadas ($archived)',
                      style: const TextStyle(
                          color: RedesignColors.primario300, fontSize: 13),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

String _shortDate(DateTime? d) {
  if (d == null) return '';
  final now = DateTime.now();
  final hm =
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return 'Hoy $hm';
  }
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} $hm';
}

Color _statusColor(LeadStatus s) => switch (s) {
      LeadStatus.newLead => RedesignColors.actionPrimary,
      LeadStatus.contacted => RedesignColors.warning,
      LeadStatus.converted => RedesignColors.success,
      LeadStatus.archived => RedesignColors.primario400,
    };

class _LeadCard extends ConsumerWidget {
  final Lead lead;
  const _LeadCard({required this.lead});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contact = [
      if (lead.phone != null) lead.phone!,
      if (lead.instagram != null)
        '@${instagramHandle(lead.instagram) ?? lead.instagram}',
    ].join(' · ');
    final initial = lead.displayName.characters.first.toUpperCase();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: RedesignColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => _LeadDetailSheet(lead: lead),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: RedesignColors.primario700,
                  child: Text(initial,
                      style: const TextStyle(
                          color: RedesignColors.actionPrimary,
                          fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        lead.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RedesignType.bodySm.copyWith(
                          color: RedesignColors.primario50,
                          fontWeight: lead.status == LeadStatus.newLead
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        contact.isEmpty ? _shortDate(lead.createdAt) : contact,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RedesignType.label
                            .copyWith(color: RedesignColors.primario300),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _StatusPill(status: lead.status),
                    const SizedBox(height: 6),
                    Text(_shortDate(lead.createdAt),
                        style: const TextStyle(
                            color: RedesignColors.primario400, fontSize: 11)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final LeadStatus status;
  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final c = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(status.label,
          style: TextStyle(
              color: c, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _Empty({
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: RedesignColors.primario400, size: 44),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: RedesignType.bodyMd.copyWith(
                    color: RedesignColors.primario50,
                    fontWeight: FontWeight.w600)),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!,
                  textAlign: TextAlign.center,
                  style: RedesignType.label
                      .copyWith(color: RedesignColors.primario300)),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: 20),
              ElevatedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════ DETAIL ══════════════════════════════════════

class _LeadDetailSheet extends ConsumerStatefulWidget {
  final Lead lead;
  const _LeadDetailSheet({required this.lead});

  @override
  ConsumerState<_LeadDetailSheet> createState() => _LeadDetailSheetState();
}

class _LeadDetailSheetState extends ConsumerState<_LeadDetailSheet> {
  late LeadStatus _status = widget.lead.status;
  bool _busy = false;

  Lead get lead => widget.lead;

  Future<void> _setStatus(LeadStatus s, {bool close = false}) async {
    setState(() => _busy = true);
    try {
      await ref.read(leadServiceProvider).setStatus(lead.id, s);
      ref.invalidate(myLeadsProvider);
      if (!mounted) return;
      setState(() {
        _status = s;
        _busy = false;
      });
      if (close) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showRedesignToast(context,
          title: 'No se pudo actualizar',
          subtitle: '$e',
          icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _open(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      showRedesignToast(context,
          title: 'No se pudo abrir', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _whatsapp({String? text}) async {
    final d = whatsappDigits(lead.phone);
    if (d == null) return;
    final q = text == null ? '' : '?text=${Uri.encodeComponent(text)}';
    await _open(Uri.parse('https://wa.me/$d$q'));
    if (_status == LeadStatus.newLead) _setStatus(LeadStatus.contacted);
  }

  Future<void> _invite() async {
    if (await blockIfAtStudentLimit(context, ref)) return;
    String link;
    try {
      link = await ref.read(trainerServiceProvider).getMyInviteLink();
    } catch (e) {
      if (mounted) {
        showRedesignToast(context,
            title: 'No se pudo obtener tu link de invitación',
            icon: Icons.error_outline_rounded);
      }
      return;
    }
    final first = lead.name?.trim().split(' ').first;
    final msg =
        '¡Hola${first == null || first.isEmpty ? '' : ' $first'}! Te paso el link para crear tu cuenta en PRGS y empezar a entrenar juntos: $link';
    if (whatsappDigits(lead.phone) != null) {
      await _open(Uri.parse(
          'https://wa.me/${whatsappDigits(lead.phone)}?text=${Uri.encodeComponent(msg)}'));
    } else if (lead.email != null) {
      await _open(Uri(
        scheme: 'mailto',
        path: lead.email,
        query:
            'subject=${Uri.encodeComponent('Tu cuenta en PRGS')}&body=${Uri.encodeComponent(msg)}',
      ));
    } else {
      await Share.share(msg);
    }
    await _setStatus(LeadStatus.converted);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RedesignColors.primario800,
        title: const Text('¿Eliminar solicitud?',
            style: TextStyle(color: Colors.white)),
        content: const Text('Se borran los datos de esta persona.',
            style: TextStyle(color: RedesignColors.primario300)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar',
                style: TextStyle(color: RedesignColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(leadServiceProvider).deleteLead(lead.id);
      ref.invalidate(myLeadsProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        showRedesignToast(context,
            title: 'No se pudo eliminar', icon: Icons.error_outline_rounded);
      }
    }
  }

  String _labelFor(String key, Map<String, String> labels) {
    if (labels[key] != null) return labels[key]!;
    return key.replaceAll('_', ' ');
  }

  @override
  Widget build(BuildContext context) {
    // Field labels come from the trainer's current form (falls back to key).
    final form = ref.watch(_myLeadFormProvider).valueOrNull;
    final labels = {for (final f in form?.fields ?? <IntakeFieldDto>[]) f.key: f.label};
    final ig = instagramHandle(lead.instagram);
    final wa = whatsappDigits(lead.phone);

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (context, controller) => Container(
        decoration: const BoxDecoration(
          color: RedesignColors.primario900,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: RedesignColors.primario600,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(lead.displayName,
                      style: RedesignType.headingMd.copyWith(
                          color: RedesignColors.primario50, fontSize: 24)),
                ),
                _StatusPill(status: _status),
              ],
            ),
            const SizedBox(height: 4),
            Text('Recibida ${_shortDate(lead.createdAt)}',
                style: RedesignType.label
                    .copyWith(color: RedesignColors.primario300)),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (wa != null)
                  _ActionChip(
                      icon: Icons.chat_rounded,
                      label: 'WhatsApp',
                      onTap: () => _whatsapp()),
                if (ig != null)
                  _ActionChip(
                      icon: Icons.camera_alt_outlined,
                      label: 'Instagram',
                      onTap: () =>
                          _open(Uri.parse('https://instagram.com/$ig'))),
                if (lead.email != null)
                  _ActionChip(
                      icon: Icons.mail_outline_rounded,
                      label: 'Email',
                      onTap: () =>
                          _open(Uri(scheme: 'mailto', path: lead.email))),
                if (lead.phone != null)
                  _ActionChip(
                      icon: Icons.copy_rounded,
                      label: 'Copiar celular',
                      onTap: () async {
                        await Clipboard.setData(
                            ClipboardData(text: lead.phone!));
                        if (context.mounted) {
                          showRedesignToast(context, title: 'Celular copiado');
                        }
                      }),
              ],
            ),
            const SizedBox(height: 22),
            for (final e in lead.responses.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_labelFor(e.key, labels),
                        style: RedesignType.label
                            .copyWith(color: RedesignColors.primario300)),
                    const SizedBox(height: 3),
                    SelectableText(
                      e.value is List
                          ? (e.value as List).join(', ')
                          : '${e.value}',
                      style: RedesignType.bodySm
                          .copyWith(color: RedesignColors.primario50),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('lead-invite'),
                onPressed: _busy ? null : _invite,
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 20),
                label: const Text('Invitar como alumno'),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (_status != LeadStatus.contacted &&
                    _status != LeadStatus.converted)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _setStatus(LeadStatus.contacted),
                      child: const Text('Marcar contactado'),
                    ),
                  ),
                if (_status != LeadStatus.contacted &&
                    _status != LeadStatus.converted)
                  const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _status == LeadStatus.archived
                            ? _setStatus(LeadStatus.newLead)
                            : _setStatus(LeadStatus.archived, close: true),
                    child: Text(_status == LeadStatus.archived
                        ? 'Desarchivar'
                        : 'Archivar'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: _busy ? null : _delete,
                child: const Text('Eliminar solicitud',
                    style: TextStyle(color: RedesignColors.danger)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ActionChip(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: RedesignColors.primario700,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: RedesignColors.actionPrimary),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(
                      color: RedesignColors.primario50,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════ FORM EDITOR ═════════════════════════════════

final _myLeadFormProvider = FutureProvider.autoDispose<LeadForm>(
  (ref) => ref.watch(leadServiceProvider).getOrCreateMyForm(),
);

class _LeadFormEditor extends ConsumerStatefulWidget {
  const _LeadFormEditor();

  @override
  ConsumerState<_LeadFormEditor> createState() => _LeadFormEditorState();
}

class _LeadFormEditorState extends ConsumerState<_LeadFormEditor> {
  LeadForm? _form;
  final _slug = TextEditingController();
  final _title = TextEditingController();
  final _desc = TextEditingController();
  List<IntakeFieldDto> _fields = [];
  bool _active = true;
  bool _saving = false;
  bool _dirty = false;

  void _hydrate(LeadForm f) {
    _form = f;
    _slug.text = f.slug;
    _title.text = f.title;
    _desc.text = f.description ?? '';
    // Keys are the persisted contract for past leads: never editable here.
    _fields = f.fields.map((x) => x.copyWith(keyLocked: true)).toList();
    _active = f.isActive;
    _dirty = false;
  }

  @override
  void dispose() {
    _slug.dispose();
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  void _touch() => setState(() => _dirty = true);

  String get _savedUrl => _form?.publicUrl ?? '';

  Future<void> _save() async {
    final form = _form;
    if (form == null) return;
    final slug = _slug.text.trim().toLowerCase();
    String? error;
    if (!isValidSlug(slug)) {
      error =
          'El link solo puede tener letras minúsculas, números y guiones (3 a 40).';
    } else if (_title.text.trim().isEmpty) {
      error = 'Poné un título';
    } else if (_fields.isEmpty) {
      error = 'Agregá al menos una pregunta';
    } else if (_fields.any((f) => f.label.trim().isEmpty)) {
      error = 'Hay preguntas sin texto';
    }
    if (error != null) {
      showRedesignToast(context,
          title: 'Revisá el formulario',
          subtitle: error,
          icon: Icons.error_outline_rounded);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(leadServiceProvider).saveMyForm(
            id: form.id,
            slug: slug,
            title: _title.text.trim(),
            description: _desc.text.trim().isEmpty ? null : _desc.text.trim(),
            fields: _fields
                .map((f) => (f.copyWith(allowAudio: false).toMap())
                  ..remove('allow_audio'))
                .toList(),
            isActive: _active,
          );
      ref.invalidate(_myLeadFormProvider);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _dirty = false;
      });
      showRedesignToast(context, title: 'Formulario guardado');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showRedesignToast(context,
          title: 'No se pudo guardar',
          subtitle: e.toString().replaceFirst('Exception: ', ''),
          icon: Icons.error_outline_rounded);
    }
  }

  void _addField() {
    setState(() {
      _fields = [
        ..._fields,
        IntakeFieldDto(
          key: 'campo_${DateTime.now().millisecondsSinceEpoch}',
          label: 'Nueva pregunta',
          type: IntakeFieldTypeDtoEnum.text,
          keyLocked: true,
        ),
      ];
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_myLeadFormProvider);
    return async.when(
      loading: () => const Center(
          child: CircularProgressIndicator(color: RedesignColors.actionPrimary)),
      error: (e, _) => _Empty(
        icon: Icons.error_outline_rounded,
        title: 'No se pudo cargar tu formulario',
        subtitle: e.toString().replaceFirst('Exception: ', ''),
      ),
      data: (f) {
        if (_form == null || (!_dirty && _form!.id == f.id && _form != f)) {
          _hydrate(f);
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
          children: [
            _LinkCard(
              url: _savedUrl,
              active: _active,
              onActiveChanged: (v) {
                setState(() => _active = v);
                _touch();
              },
            ),
            const SizedBox(height: 20),
            _sectionLabel('Link'),
            TextField(
              key: const Key('lead-form-slug'),
              controller: _slug,
              onChanged: (_) => _touch(),
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(prefixText: 'prgs.app/s/'),
            ),
            const SizedBox(height: 16),
            _sectionLabel('Título'),
            TextField(
              controller: _title,
              maxLength: 120,
              onChanged: (_) => _touch(),
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 8),
            _sectionLabel('Descripción'),
            TextField(
              controller: _desc,
              maxLength: 1000,
              minLines: 2,
              maxLines: 5,
              onChanged: (_) => _touch(),
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            _sectionLabel('Preguntas'),
            for (var i = 0; i < _fields.length; i++)
              TrainerFieldTile(
                key: ValueKey(_fields[i].key),
                field: _fields[i],
                allowAudioToggle: false,
                onChanged: (nf) => setState(() {
                  _fields[i] = nf;
                  _dirty = true;
                }),
                onRemove: () => setState(() {
                  _fields = [..._fields]..removeAt(i);
                  _dirty = true;
                }),
              ),
            OutlinedButton.icon(
              onPressed: _fields.length >= 30 ? null : _addField,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Agregar pregunta'),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key('lead-form-save'),
                onPressed: (_saving || !_dirty) ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: RedesignColors.onActionPrimary))
                    : Text(_dirty ? 'Guardar cambios' : 'Guardado'),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sectionLabel(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t,
            style: RedesignType.label.copyWith(
                color: RedesignColors.primario300,
                fontWeight: FontWeight.w600)),
      );
}

class _LinkCard extends StatelessWidget {
  final String url;
  final bool active;
  final ValueChanged<bool> onActiveChanged;
  const _LinkCard(
      {required this.url, required this.active, required this.onActiveChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: RedesignColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Tu link para Instagram',
              style: RedesignType.label
                  .copyWith(color: RedesignColors.primario300)),
          const SizedBox(height: 6),
          SelectableText(url,
              style: RedesignType.bodySm.copyWith(
                  color: RedesignColors.actionPrimary,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            'Pegalo en la bio en lugar del Google Form. Las respuestas te llegan acá y por email.',
            style: RedesignType.label.copyWith(
                color: RedesignColors.primario400, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) {
                      showRedesignToast(context, title: 'Link copiado');
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copiar'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri.parse(url),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Ver'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  active ? 'Formulario activo' : 'Formulario pausado',
                  style: RedesignType.bodySm
                      .copyWith(color: RedesignColors.primario50),
                ),
              ),
              Switch(
                value: active,
                activeThumbColor: RedesignColors.actionPrimary,
                onChanged: onActiveChanged,
              ),
            ],
          ),
          if (!active)
            Text('Pausado: quien abra el link ve "Formulario no disponible". Guardá para aplicar.',
                style: RedesignType.label.copyWith(
                    color: RedesignColors.warning, fontSize: 12)),
        ],
      ),
    );
  }
}

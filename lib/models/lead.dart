import '../core/utils/billing_format.dart';
import 'intake_schema.dart';

/// A trainer's public request form (`lead_forms`), shown at `prgs.app/s/<slug>`.
class LeadForm {
  final String id;
  final String slug;
  final String title;
  final String? description;
  final List<IntakeFieldDto> fields;
  final bool isActive;

  const LeadForm({
    required this.id,
    required this.slug,
    required this.title,
    required this.description,
    required this.fields,
    required this.isActive,
  });

  String get publicUrl => 'https://prgs.app/s/$slug';

  factory LeadForm.fromMap(Map<String, dynamic> m) => LeadForm(
        id: asStr(m['id']) ?? '',
        slug: asStr(m['slug']) ?? '',
        title: asStr(m['title']) ?? '',
        description: asStr(m['description']),
        fields: (m['fields'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => IntakeFieldDto.fromMap(Map<String, dynamic>.from(e)))
            .toList(),
        isActive: asBool(m['is_active']),
      );
}

enum LeadStatus {
  newLead('new', 'Nueva'),
  contacted('contacted', 'Contactado'),
  converted('converted', 'Invitado'),
  archived('archived', 'Archivado');

  final String db;
  final String label;
  const LeadStatus(this.db, this.label);

  static LeadStatus fromDb(String? v) =>
      LeadStatus.values.firstWhere((s) => s.db == v, orElse: () => newLead);
}

/// One submission of a trainer's lead form (`leads`).
class Lead {
  final String id;
  final Map<String, dynamic> responses;
  final String? name;
  final String? email;
  final String? phone;
  final String? instagram;
  final LeadStatus status;
  final DateTime? createdAt;

  const Lead({
    required this.id,
    required this.responses,
    required this.name,
    required this.email,
    required this.phone,
    required this.instagram,
    required this.status,
    required this.createdAt,
  });

  String get displayName => (name?.trim().isNotEmpty ?? false) ? name!.trim() : 'Sin nombre';

  factory Lead.fromMap(Map<String, dynamic> m) => Lead(
        id: asStr(m['id']) ?? '',
        responses: m['responses'] is Map
            ? Map<String, dynamic>.from(m['responses'] as Map)
            : const {},
        name: asStr(m['name']),
        email: asStr(m['email']),
        phone: asStr(m['phone']),
        instagram: asStr(m['instagram']),
        status: LeadStatus.fromDb(asStr(m['status'])),
        createdAt: asDate(m['created_at']),
      );
}

/// wa.me needs digits only (country code included). Argentine numbers typed
/// locally ("11 2345-6789") get 549 prepended.
String? whatsappDigits(String? phone) {
  if (phone == null) return null;
  var d = phone.replaceAll(RegExp(r'\D'), '');
  if (d.isEmpty) return null;
  if (d.startsWith('00')) d = d.substring(2);
  if (d.startsWith('0')) d = d.substring(1);
  if (d.length == 10) d = '549$d'; // AR local mobile without country code
  return d.length >= 8 ? d : null;
}

/// "@ana.fit" / "instagram.com/ana.fit/" -> "ana.fit".
String? instagramHandle(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  final m = RegExp(r'instagram\.com/([A-Za-z0-9._]+)').firstMatch(s);
  if (m != null) s = m.group(1)!;
  s = s.replaceFirst(RegExp(r'^@'), '');
  return RegExp(r'^[A-Za-z0-9._]{1,30}$').hasMatch(s) ? s : null;
}

/// URL-safe slug from a trainer name ("Alan Gabriel" -> "alan-gabriel").
String slugify(String input) {
  const from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const to = 'aaaaaeeeeiiiiooooouuuunc';
  var s = input.toLowerCase();
  for (var i = 0; i < from.length; i++) {
    s = s.replaceAll(from[i], to[i]);
  }
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (s.length > 40) s = s.substring(0, 40).replaceAll(RegExp(r'-+$'), '');
  return s.length >= 3 ? s : 'coach-$s'.replaceAll(RegExp(r'-+$'), '');
}

/// Same rule as the DB check / Edge Function SLUG_RE.
bool isValidSlug(String s) =>
    RegExp(r'^[a-z0-9](?:[a-z0-9-]{1,38})[a-z0-9]$').hasMatch(s);

/// Default fields for a new lead form: name, cellphone, Instagram, email.
/// Keys are the contact columns the Edge Function denormalizes.
const List<IntakeFieldDto> kDefaultLeadFields = [
  IntakeFieldDto(
    key: 'full_name',
    label: 'Nombre y Apellido',
    type: IntakeFieldTypeDtoEnum.text,
    required: true,
    placeholder: 'Tu nombre',
  ),
  IntakeFieldDto(
    key: 'phone',
    label: 'Celular (WhatsApp)',
    type: IntakeFieldTypeDtoEnum.text,
    required: true,
    placeholder: 'Ej. 11 2345 6789',
  ),
  IntakeFieldDto(
    key: 'instagram',
    label: 'Instagram',
    type: IntakeFieldTypeDtoEnum.text,
    placeholder: '@usuario',
  ),
  IntakeFieldDto(
    key: 'email',
    label: 'E-Mail',
    type: IntakeFieldTypeDtoEnum.text,
    placeholder: 'correo@gmail.com',
  ),
];

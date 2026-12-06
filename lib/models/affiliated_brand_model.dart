/// Affiliated brand offering a discount, shown in the student "Beneficios" tab.
class AffiliatedBrand {
  final String id;
  final String name;
  final String? discountCode;
  final String? bannerText;
  final String? websiteUrl;
  final String? instagramUrl;
  final String? logoUrl;
  final bool isActive;
  final int displayOrder;
  final String? benefitDescription;
  /// Category slug: 'ropa' | 'nutricion' | 'salud' | null (uncategorised).
  final String? category;
  /// Free-text discount headline, e.g. "15% OFF", "2x1", "Envío gratis".
  final String? discountLabel;
  /// Owning trainer (`trainers.id`). null = global PRGS brand; set = private
  /// brand visible only to that trainer's students.
  final String? trainerId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  AffiliatedBrand({
    required this.id,
    required this.name,
    this.discountCode,
    this.bannerText,
    this.websiteUrl,
    this.instagramUrl,
    this.logoUrl,
    this.isActive = true,
    this.displayOrder = 0,
    this.benefitDescription,
    this.category,
    this.discountLabel,
    this.trainerId,
    this.createdAt,
    this.updatedAt,
  });

  /// True for a trainer-private brand (not part of the global PRGS list).
  bool get isTrainerPrivate => trainerId != null;

  bool get hasWebsite => (websiteUrl?.trim().isNotEmpty ?? false);
  bool get hasInstagram => (instagramUrl?.trim().isNotEmpty ?? false);

  /// Returns a normalised instagram.com URL regardless of what was stored.
  /// Handles: bare handle (@foo or foo), full URL, partial URL.
  String? get instagramDisplayUrl {
    final raw = instagramUrl?.trim() ?? '';
    if (raw.isEmpty) return null;
    if (raw.startsWith('https://') || raw.startsWith('http://')) return raw;
    // Strip leading @ if present.
    final handle = raw.startsWith('@') ? raw.substring(1) : raw;
    return 'https://instagram.com/$handle';
  }

  factory AffiliatedBrand.fromJson(Map<String, dynamic> json) {
    // Coerce instead of bare `as String` — Supabase JS on web can hand back
    // non-String dynamics and a hard cast throws (see the exercise-list crash).
    String? asStr(Object? v) =>
        v == null ? null : (v is String ? v : v.toString());
    DateTime? asDate(Object? v) =>
        v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

    return AffiliatedBrand(
      id: json['id']?.toString() ?? '',
      name: asStr(json['name']) ?? '',
      discountCode: asStr(json['discount_code']),
      bannerText: asStr(json['banner_text']),
      websiteUrl: asStr(json['website_url']),
      instagramUrl: asStr(json['instagram_url']),
      logoUrl: asStr(json['logo_url']),
      isActive: (json['is_active'] as bool?) ?? true,
      displayOrder: (json['display_order'] as num?)?.toInt() ?? 0,
      benefitDescription: asStr(json['benefit_description']),
      category: asStr(json['category']),
      discountLabel: asStr(json['discount_label']),
      trainerId: asStr(json['trainer_id']),
      createdAt: asDate(json['created_at']),
      updatedAt: asDate(json['updated_at']),
    );
  }

  AffiliatedBrand copyWith({
    String? name,
    String? discountCode,
    String? bannerText,
    String? websiteUrl,
    String? instagramUrl,
    String? logoUrl,
    bool? isActive,
    int? displayOrder,
    String? benefitDescription,
    String? category,
    String? discountLabel,
  }) {
    return AffiliatedBrand(
      id: id,
      name: name ?? this.name,
      discountCode: discountCode ?? this.discountCode,
      bannerText: bannerText ?? this.bannerText,
      websiteUrl: websiteUrl ?? this.websiteUrl,
      instagramUrl: instagramUrl ?? this.instagramUrl,
      logoUrl: logoUrl ?? this.logoUrl,
      isActive: isActive ?? this.isActive,
      displayOrder: displayOrder ?? this.displayOrder,
      benefitDescription: benefitDescription ?? this.benefitDescription,
      category: category ?? this.category,
      discountLabel: discountLabel ?? this.discountLabel,
      trainerId: trainerId,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}

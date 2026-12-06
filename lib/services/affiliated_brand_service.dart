import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/affiliated_brand_model.dart';
import 'supabase_service.dart';
import 'trainer_service.dart';

/// Service for managing affiliated brands (discount store).
class AffiliatedBrandService {
  final SupabaseClient _client;

  AffiliatedBrandService(this._client);

  static const _columns =
      'id, name, discount_code, banner_text, website_url, instagram_url, '
      'logo_url, is_active, display_order, benefit_description, '
      'category, discount_label, trainer_id, created_at, updated_at';

  /// Active GLOBAL PRGS brands (students). Trainer-private brands
  /// (trainer_id not null) are never part of this list.
  Future<List<AffiliatedBrand>> getActiveBrands() async {
    try {
      final response = await _client
          .from('affiliated_brands')
          .select(_columns)
          .isFilter('trainer_id', null)
          .eq('is_active', true)
          .order('display_order', ascending: true)
          .order('created_at', ascending: false);

      return (response as List)
          .map((json) => AffiliatedBrand.fromJson(json))
          .toList();
    } catch (e) {
      debugPrint('Error fetching active brands: $e');
      return [];
    }
  }

  /// All GLOBAL brands (admin). Private trainer brands are excluded.
  Future<List<AffiliatedBrand>> getAllBrands() async {
    try {
      final response = await _client
          .from('affiliated_brands')
          .select(_columns)
          .isFilter('trainer_id', null)
          .order('display_order', ascending: true)
          .order('created_at', ascending: false);

      return (response as List)
          .map((json) => AffiliatedBrand.fromJson(json))
          .toList();
    } catch (e) {
      debugPrint('Error fetching all brands: $e');
      return [];
    }
  }

  /// Active private brands of the caller's own trainer (student view). RLS
  /// already limits rows to the student's trainer; the `not null` filter keeps
  /// globals out of this list.
  Future<List<AffiliatedBrand>> getMyTrainerPrivateBrands() async {
    try {
      final response = await _client
          .from('affiliated_brands')
          .select(_columns)
          .not('trainer_id', 'is', null)
          .eq('is_active', true)
          .order('display_order', ascending: true)
          .order('created_at', ascending: false);
      return (response as List)
          .map((json) => AffiliatedBrand.fromJson(json))
          .toList();
    } catch (e) {
      debugPrint('Error fetching trainer private brands: $e');
      return [];
    }
  }

  /// All (active + hidden) private brands owned by [trainerId] (trainer view).
  Future<List<AffiliatedBrand>> getOwnBrands(String trainerId) async {
    try {
      final response = await _client
          .from('affiliated_brands')
          .select(_columns)
          .eq('trainer_id', trainerId)
          .order('display_order', ascending: true)
          .order('created_at', ascending: false);
      return (response as List)
          .map((json) => AffiliatedBrand.fromJson(json))
          .toList();
    } catch (e) {
      debugPrint('Error fetching own brands: $e');
      return [];
    }
  }

  /// Creates a brand. Pass [trainerId] to create a trainer-private brand;
  /// omit for a global PRGS brand (admin only, enforced by RLS).
  Future<AffiliatedBrand?> createBrand({
    required String name,
    String? discountCode,
    String? bannerText,
    String? websiteUrl,
    String? instagramUrl,
    String? logoUrl,
    bool isActive = true,
    int displayOrder = 0,
    String? benefitDescription,
    String? category,
    String? discountLabel,
    String? trainerId,
  }) async {
    try {
      final response = await _client
          .from('affiliated_brands')
          .insert({
            'trainer_id': trainerId,
            'name': name,
            'discount_code': discountCode,
            'banner_text': bannerText,
            'website_url': websiteUrl,
            'instagram_url': instagramUrl,
            'logo_url': logoUrl,
            'is_active': isActive,
            'display_order': displayOrder,
            'benefit_description': benefitDescription,
            'category': category,
            'discount_label': discountLabel,
          })
          .select(_columns)
          .single();

      return AffiliatedBrand.fromJson(response);
    } catch (e) {
      debugPrint('Error creating brand: $e');
      return null;
    }
  }

  Future<bool> updateBrand(
    String id, {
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
  }) async {
    try {
      final updates = <String, dynamic>{
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      // Nullable text fields are always written so admins can clear them;
      // name/is_active/display_order only when provided.
      if (name != null) updates['name'] = name;
      updates['discount_code'] = discountCode;
      updates['banner_text'] = bannerText;
      updates['website_url'] = websiteUrl;
      updates['instagram_url'] = instagramUrl;
      updates['logo_url'] = logoUrl;
      updates['benefit_description'] = benefitDescription;
      updates['category'] = category;
      updates['discount_label'] = discountLabel;
      if (isActive != null) updates['is_active'] = isActive;
      if (displayOrder != null) updates['display_order'] = displayOrder;

      await _client.from('affiliated_brands').update(updates).eq('id', id);
      return true;
    } catch (e) {
      debugPrint('Error updating brand: $e');
      return false;
    }
  }

  Future<bool> deleteBrand(String id) async {
    try {
      await _client.from('affiliated_brands').delete().eq('id', id);
      return true;
    } catch (e) {
      debugPrint('Error deleting brand: $e');
      return false;
    }
  }

  /// Persist new display_order values after a reorder operation.
  Future<void> reorderBrands(List<AffiliatedBrand> ordered) async {
    for (var i = 0; i < ordered.length; i++) {
      if (ordered[i].displayOrder != i) {
        await _client
            .from('affiliated_brands')
            .update({'display_order': i})
            .eq('id', ordered[i].id);
      }
    }
  }
}

final affiliatedBrandServiceProvider = Provider<AffiliatedBrandService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AffiliatedBrandService(client);
});

/// Active brands (students).
final activeBrandsProvider = FutureProvider<List<AffiliatedBrand>>((ref) async {
  return ref.read(affiliatedBrandServiceProvider).getActiveBrands();
});

/// All brands (admin).
final allBrandsProvider = FutureProvider<List<AffiliatedBrand>>((ref) async {
  return ref.read(affiliatedBrandServiceProvider).getAllBrands();
});

/// Active private brands of the student's own trainer (RLS-scoped).
final trainerPrivateBrandsProvider =
    FutureProvider<List<AffiliatedBrand>>((ref) async {
  return ref.read(affiliatedBrandServiceProvider).getMyTrainerPrivateBrands();
});

/// The signed-in trainer's own brands (active and hidden).
final myOwnBrandsProvider = FutureProvider<List<AffiliatedBrand>>((ref) async {
  final trainerId = await ref.watch(myTrainerIdProvider.future);
  if (trainerId == null) return [];
  return ref.read(affiliatedBrandServiceProvider).getOwnBrands(trainerId);
});

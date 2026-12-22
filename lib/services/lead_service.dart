import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/lead.dart';
import 'supabase_service.dart';
import 'trainer_service.dart';

/// Trainer side of the public lead form: the form itself (`lead_forms`, one per
/// trainer) and the submissions (`leads`). Public reads/submits never come
/// through here — they go through the `lead-form` Edge Function.
class LeadService {
  final SupabaseClient _client;
  final TrainerService _trainers;

  LeadService(this._client, this._trainers);

  static const _formCols = 'id, slug, title, description, fields, is_active';
  static const _leadCols =
      'id, responses, name, email, phone, instagram, status, created_at';

  Future<String> _trainerId() async {
    final id = await _trainers.getTrainerId();
    if (id == null) throw Exception('No se encontró tu perfil de entrenador');
    return id;
  }

  /// The trainer's form, created with the default fields on first open.
  Future<LeadForm> getOrCreateMyForm() async {
    final trainerId = await _trainerId();
    final existing = await _client
        .from('lead_forms')
        .select(_formCols)
        .eq('trainer_id', trainerId)
        .maybeSingle();
    if (existing != null) return LeadForm.fromMap(existing);

    final t = await _client
        .from('trainers')
        .select('name')
        .eq('id', trainerId)
        .maybeSingle();
    final name = (t?['name'] ?? '').toString();
    final base = slugify(name.isEmpty || name.contains('@') ? 'coach' : name);
    for (var attempt = 0; attempt < 5; attempt++) {
      final slug = attempt == 0 ? base : '$base-${attempt + 1}';
      try {
        final row = await _client
            .from('lead_forms')
            .insert({
              'trainer_id': trainerId,
              'slug': slug,
              'title': 'Solicitá más información',
              'description':
                  'Dejame tus datos y me contacto con vos para empezar a entrenar juntos.',
              'fields': kDefaultLeadFields.map((f) => f.toMap()).toList(),
            })
            .select(_formCols)
            .single();
        return LeadForm.fromMap(row);
      } on PostgrestException catch (e) {
        if (e.code != '23505') rethrow; // only retry on a taken slug
      }
    }
    throw Exception('No se pudo crear el formulario');
  }

  /// Saves the form. Throws a Spanish message when the slug is taken.
  Future<void> saveMyForm({
    required String id,
    required String slug,
    required String title,
    required String? description,
    required List<Map<String, dynamic>> fields,
    required bool isActive,
  }) async {
    try {
      await _client.from('lead_forms').update({
        'slug': slug,
        'title': title,
        'description': description,
        'fields': fields,
        'is_active': isActive,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        throw Exception('Ese link ya está en uso, probá con otro');
      }
      rethrow;
    }
  }

  Future<List<Lead>> getMyLeads() async {
    final trainerId = await _trainerId();
    final rows = await _client
        .from('leads')
        .select(_leadCols)
        .eq('trainer_id', trainerId)
        .order('created_at', ascending: false)
        .limit(300);
    return rows.map(Lead.fromMap).toList();
  }

  Future<void> setStatus(String leadId, LeadStatus status) async {
    await _client.from('leads').update({
      'status': status.db,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', leadId);
  }

  Future<void> deleteLead(String leadId) async {
    await _client.from('leads').delete().eq('id', leadId);
  }
}

final leadServiceProvider = Provider<LeadService>((ref) => LeadService(
      ref.watch(supabaseClientProvider),
      ref.watch(trainerServiceProvider),
    ));

final myLeadsProvider = FutureProvider.autoDispose<List<Lead>>(
  (ref) => ref.watch(leadServiceProvider).getMyLeads(),
);

/// Count of untriaged leads, for the home / menu badges.
final newLeadsCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final leads = await ref.watch(myLeadsProvider.future);
  return leads.where((l) => l.status == LeadStatus.newLead).length;
});

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:north_star/features/trainer/trainer_leads_screen.dart';
import 'package:north_star/models/intake_schema.dart';
import 'package:north_star/models/lead.dart';
import 'package:north_star/services/lead_service.dart';

class _FakeLeadService implements LeadService {
  final List<Lead> leads;
  final saved = <Map<String, dynamic>>[];
  final statuses = <String, LeadStatus>{};
  _FakeLeadService(this.leads);

  @override
  Future<List<Lead>> getMyLeads() async => leads;

  @override
  Future<LeadForm> getOrCreateMyForm() async => LeadForm(
        id: 'form-1',
        slug: 'alan-gabriel',
        title: 'Solicitá más información',
        description: null,
        fields: kDefaultLeadFields.toList(),
        isActive: true,
      );

  @override
  Future<void> saveMyForm({
    required String id,
    required String slug,
    required String title,
    required String? description,
    required List<Map<String, dynamic>> fields,
    required bool isActive,
  }) async {
    saved.add({'slug': slug, 'title': title, 'fields': fields});
  }

  @override
  Future<void> setStatus(String leadId, LeadStatus status) async {
    statuses[leadId] = status;
  }

  @override
  Future<void> deleteLead(String leadId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Lead _lead(String id, String name, {LeadStatus status = LeadStatus.newLead}) =>
    Lead(
      id: id,
      responses: {'full_name': name, 'phone': '11 2345 6789', 'objetivo': 'Volumen'},
      name: name,
      email: null,
      phone: '11 2345 6789',
      instagram: '@ana.fit',
      status: status,
      createdAt: DateTime(2026, 12, 20, 10, 30),
    );

Future<_FakeLeadService> _pump(WidgetTester tester, List<Lead> leads,
    {int tab = 0}) async {
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final fake = _FakeLeadService(leads);
  await tester.pumpWidget(ProviderScope(
    overrides: [leadServiceProvider.overrideWithValue(fake)],
    child: MaterialApp(home: TrainerLeadsScreen(initialTab: tab)),
  ));
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('inbox lists active leads, hides archived behind a toggle',
      (tester) async {
    await _pump(tester, [
      _lead('1', 'Ana Pérez'),
      _lead('2', 'Bruno Díaz', status: LeadStatus.archived),
    ]);
    expect(find.text('Recibidas (1)'), findsOneWidget);
    expect(find.text('Ana Pérez'), findsOneWidget);
    expect(find.text('Bruno Díaz'), findsNothing);
    await tester.tap(find.text('Ver archivadas (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Bruno Díaz'), findsOneWidget);
  });

  testWidgets('empty inbox points to the form', (tester) async {
    await _pump(tester, []);
    expect(find.text('Todavía no tenés solicitudes'), findsOneWidget);
    await tester.tap(find.text('Ver mi formulario'));
    await tester.pumpAndSettle();
    expect(find.text('https://prgs.app/s/alan-gabriel'), findsOneWidget);
  });

  testWidgets('detail shows answers with form labels and archives',
      (tester) async {
    final fake = await _pump(tester, [_lead('1', 'Ana Pérez')]);
    await tester.tap(find.text('Ana Pérez'));
    await tester.pumpAndSettle();
    expect(find.text('Celular (WhatsApp)'), findsOneWidget); // label, not key
    expect(find.text('objetivo'), findsOneWidget); // unknown key falls back
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Instagram'), findsOneWidget);
    await tester.tap(find.text('Archivar'));
    await tester.pumpAndSettle();
    expect(fake.statuses['1'], LeadStatus.archived);
  });

  testWidgets('editor validates the slug and saves without audio flags',
      (tester) async {
    final fake = await _pump(tester, [], tab: 1);
    expect(find.text('Guardado'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('lead-form-slug')), 'Alan Gabriel');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('lead-form-save')));
    await tester.tap(find.byKey(const Key('lead-form-save')));
    await tester.pump();
    expect(fake.saved, isEmpty); // invalid slug rejected client-side
    await tester.pump(const Duration(seconds: 2));

    await tester.enterText(find.byKey(const Key('lead-form-slug')), 'alan-coach');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('lead-form-save')));
    await tester.tap(find.byKey(const Key('lead-form-save')));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(fake.saved.single['slug'], 'alan-coach');
    final fields = fake.saved.single['fields'] as List;
    expect(fields.map((f) => f['key']),
        ['full_name', 'phone', 'instagram', 'email']);
    expect(fields.every((f) => !(f as Map).containsKey('allow_audio')), isTrue);
  });

  test('whatsappDigits / instagramHandle / slugify', () {
    expect(whatsappDigits('11 2345-6789'), '5491123456789');
    expect(whatsappDigits('+54 9 11 2345 6789'), '5491123456789');
    expect(whatsappDigits('abc'), isNull);
    expect(instagramHandle('https://instagram.com/ana.fit/'), 'ana.fit');
    expect(instagramHandle('@ana.fit'), 'ana.fit');
    expect(instagramHandle('ana fit'), isNull);
    expect(slugify('Alan Gabriel - Online Coach'), 'alan-gabriel-online-coach');
    expect(slugify('Ñandú'), 'nandu');
    expect(isValidSlug('alan-gabriel'), isTrue);
    expect(isValidSlug('Alan'), isFalse);
    expect(kDefaultLeadFields.first.type, IntakeFieldTypeDtoEnum.text);
  });
}

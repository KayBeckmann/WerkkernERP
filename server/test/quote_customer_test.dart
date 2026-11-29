import 'dart:convert';

import 'package:test/test.dart';
import 'package:werkkern_client/werkkern_client.dart';

import 'support/module_harness.dart';

void main() => runQuoteCustomerTests(inMemoryRepositories);

void runQuoteCustomerTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'];
  const items = [
    {'kind': 'text', 'description': 'Montage', 'quantity': '2', 'unitPriceCents': 12000, 'vatRatePercent': 19},
  ];
  Future<CompanyClient> company(String email) =>
      h.company(email, permissions: permissions, modules: {'quotes', 'orders'});
  Future<Map<String, Object?>> quote(
    CompanyClient c,
    String customerId, {
    String kind = 'quote',
    bool finalize = true,
    String? contactId,
  }) async {
    final draft = await c.post('/documents', {
      'kind': kind,
      'customerId': customerId,
      'items': items,
      'notes': 'Vereinbarte Konditionen',
      'contactId': ?contactId,
    });
    return finalize ? c.post('/documents/${draft['id']}/finalize', {'version': draft['version']}) : draft;
  }

  test('Kundenwechsel aktualisiert Empfänger, erhält Angebot/PDF-Archiv und gilt für Folgeauftrag', () async {
    final c = await company('quote@example.org');
    final old = await c.post('/customers', {
      'name': 'Falsch',
      'address': 'Alte Anschrift',
      'vatId': 'DE123',
      'contacts': [
        {'name': 'Alter Kontakt', 'email': 'alt@example.org'},
      ],
    });
    final target = await c.post('/customers', {'name': 'Richtig', 'address': 'Neue Anschrift', 'vatId': 'DE456'});
    final q = await quote(c, old['id'] as String, contactId: ((old['contacts'] as List).single as Map)['id'] as String);
    final path = '/documents/${q['id']}/quote-customer';
    final archivePath = '/pdf-archive/document/${q['id']}/versions';
    final archived = await c.post(archivePath, {'pdfBase64': base64Encode(utf8.encode('%PDF-1.4\nOriginal'))});
    final updated = await c.client.changeQuoteCustomer(
      q['id'] as String,
      version: q['version'] as int,
      customerId: target['id'] as String,
    );
    final data = await c.get('/documents/${q['id']}');
    expect(updated.customerId, target['id']);
    expect(data['customerSnapshot'], {'name': 'Richtig', 'address': 'Neue Anschrift', 'vatId': 'DE456'});
    expect(data['contactId'], isNull);
    for (final key in [
      'number',
      'numberYear',
      'status',
      'issueDate',
      'serviceDate',
      'finalizedAt',
      'quoteValidFrom',
      'quoteValidUntil',
      'quoteValidityDays',
      'items',
      'totals',
      'notes',
      'companySnapshot',
      'paymentTerm',
    ]) {
      expect(data[key], q[key], reason: '$key bleibt erhalten');
    }
    expect(data['version'], (q['version'] as int) + 1);
    expect((await c.get(archivePath))['versions'], [archived]);
    await expectLater(c.put(path, {'version': q['version'], 'customerId': old['id']}), throwsStatus(409));
    // Fehlende optionale Stammdaten müssen alte Werte wirklich entfernen.
    final blank = await c.post('/customers', {'name': 'Ohne Adresse'});
    final cleared = await c.put(path, {'version': data['version'], 'customerId': blank['id']});
    expect(cleared['customerSnapshot'], {'name': 'Ohne Adresse', 'address': null, 'vatId': null});
    final order = await c.post('/documents/${q['id']}/convert', {'kind': 'order'});
    expect(order['customerId'], blank['id']);
    expect((await c.get('/documents/${q['id']}'))['editable'], isFalse);
    await expectLater(c.put(path, {'version': cleared['version'], 'customerId': target['id']}), throwsStatus(409));
  });

  test('Nur finalisierte Angebote, nur eigene Firma und mit Schreibrecht/Modul', () async {
    final c = await company('a@example.org');
    final b = await company('b@example.org');
    final old = await c.post('/customers', {'name': 'Alt'});
    final next = await c.post('/customers', {'name': 'Neu'});
    final foreign = await b.post('/customers', {'name': 'Fremd'});
    for (final kind in ['quote', 'invoice', 'order']) {
      final d = await quote(c, old['id'] as String, kind: kind, finalize: kind != 'quote');
      await expectLater(
        c.put('/documents/${d['id']}/quote-customer', {'version': d['version'], 'customerId': next['id']}),
        throwsStatus(409),
      );
    }
    final q = await quote(c, old['id'] as String);
    final path = '/documents/${q['id']}/quote-customer';
    await expectLater(c.put(path, {'version': q['version'], 'customerId': foreign['id']}), throwsStatus(404));
    await expectLater(b.put(path, {'version': q['version'], 'customerId': foreign['id']}), throwsStatus(404));
    await expectLater(c.put(path, {'customerId': next['id']}), throwsStatus(400));
    await c.client.setGroupPermission(c.ownGroup, 'invoices.write', granted: false);
    await expectLater(c.put(path, {'version': q['version'], 'customerId': next['id']}), throwsStatus(403));
    await c.client.setGroupPermission(c.ownGroup, 'invoices.write', granted: true);
    await c.client.setModules({'orders'});
    await expectLater(c.put(path, {'version': q['version'], 'customerId': next['id']}), throwsStatus(403));
    expect((await h.business.findDocument(c.companyId, q['id'] as String))!.customerId, old['id']);
  });

  test('Gleichzeitige Umwandlung und Kundenwechsel ergeben keinen abweichenden Empfänger', () async {
    final c = await company('race@example.org');
    final old = await c.post('/customers', {'name': 'Alt'});
    final next = await c.post('/customers', {'name': 'Neu'});
    final q = await quote(c, old['id'] as String);
    Future<Object> attempt(Future<Map<String, Object?>> f) async {
      try {
        return await f;
      } on ApiException catch (e) {
        expect(e.statusCode, 409);
        return e;
      }
    }

    final results = await Future.wait([
      attempt(c.post('/documents/${q['id']}/convert', {'kind': 'order'})),
      attempt(c.put('/documents/${q['id']}/quote-customer', {'version': q['version'], 'customerId': next['id']})),
    ]);
    expect(results.any((r) => r is Map), isTrue);
    final current = await c.get('/documents/${q['id']}');
    final converted = await h.business.listConvertedFrom(c.companyId, q['id'] as String);
    for (final order in converted) {
      expect(order.customerId, current['customerId']);
    }
  });
}

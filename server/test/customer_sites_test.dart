import 'package:test/test.dart';
import 'package:werkkern_client/werkkern_client.dart';
import 'package:werkkernerp_server/src/business/recurring_job.dart';

import 'support/module_harness.dart';

void main() => runCustomerSiteTests(inMemoryRepositories);

/// Abweichende Rechnungsanschrift und Standorte je Kunde (Kay,
/// 07.12.2026): Vermieter mit Mietobjekten, Hauptverwaltung mit
/// Niederlassungen.
void runCustomerSiteTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = [
    'customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize', //
    'projects.read', 'projects.write',
  ];
  const modules = {'quotes', 'orders', 'deliveryNotes', 'projects', 'recurringInvoices', 'creditNotes'};
  Matcher status(int code) => throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', code));

  const item = {'kind': 'text', 'description': 'Prüfung E-Check', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19};

  Future<Map<String, Object?>> landlord(CompanyClient c) => c.post('/customers', {
        'name': 'Vermietung Nord GmbH',
        'address': 'Am Markt 1\n23966 Wismar',
        'street': 'Am Markt 1',
        'postalCode': '23966',
        'city': 'Wismar',
        'billingRecipient': 'c/o Hausverwaltung Ostsee',
        'billingStreet': 'Postfach 12',
        'billingPostalCode': '24103',
        'billingCity': 'Kiel',
      });

  Future<Map<String, Object?>> site(CompanyClient c, String customerId, String name, {String? reference}) =>
      c.post('/customers/$customerId/sites', {
        'name': name,
        'reference': ?reference,
        'street': 'Hauptstraße 5',
        'postalCode': '24103',
        'city': 'Kiel',
      });

  test('Rechnungsanschrift: nur vollständig, ältere Clients löschen nichts, leeren geht', () async {
    final c = await h.company('r@example.com', permissions: permissions);
    await expectLater(c.post('/customers', {'name': 'Halb', 'billingStreet': 'Postfach 1'}), status(400));
    final created = await landlord(c);
    expect(created['billingCity'], 'Kiel');
    expect(created['billingCountryCode'], 'DE');
    final legacy = await c.put('/customers/${created['id']}', {'name': 'Vermietung Nord GmbH'});
    expect(legacy['billingStreet'], 'Postfach 12', reason: 'nicht genannt = unverändert');
    final cleared = await c.put('/customers/${created['id']}', {
      'name': 'Vermietung Nord GmbH',
      'billingRecipient': null,
      'billingStreet': null,
      'billingPostalCode': null,
      'billingCity': null,
    });
    expect(cleared['billingStreet'], isNull);
    expect(cleared['billingCountryCode'], isNull);
  });

  test('Standorte anlegen, ändern, firmen- und kundengebunden; Ansprechpartner vor Ort', () async {
    final c = await h.company('s@example.com', permissions: permissions);
    final other = await h.company('fremd@example.com', permissions: permissions);
    final customer = await landlord(c);
    final id = customer['id'] as String;
    final kiel = await site(c, id, 'MFH Hauptstraße 5', reference: 'O-12');
    await expectLater(c.post('/customers/$id/sites', {'name': ' '}), status(400));
    final renamed = await c.put('/customers/$id/sites/${kiel['id']}', {'name': 'MFH Hauptstr. 5', 'notes': 'Schlüssel beim Hausmeister'});
    expect(renamed['reference'], 'O-12', reason: 'nicht genannt = unverändert');
    expect(renamed['notes'], 'Schlüssel beim Hausmeister');

    // Fremde Firma und fremder Kunde sehen den Standort nicht.
    await expectLater(other.get('/customers/$id/sites'), status(404));
    final second = await c.post('/customers', {'name': 'Andere GmbH'});
    await expectLater(c.put('/customers/${second['id']}/sites/${kiel['id']}', {'name': 'X'}), status(404));

    // Ansprechpartner vor Ort: nur Standorte dieses Kunden.
    final withContacts = await c.put('/customers/$id', {
      'name': 'Vermietung Nord GmbH',
      'contacts': [
        {'name': 'Hausmeister Krause', 'phone': '0431 1', 'siteId': kiel['id']},
        {'name': 'Erika', 'role': 'Buchhaltung', 'siteId': 'erfunden'},
      ],
    });
    final contacts = (withContacts['contacts'] as List).cast<Map>();
    expect(contacts.first['siteId'], kiel['id']);
    expect(contacts.last['siteId'], isNull);
    expect(((withContacts['sites'] as List).single as Map)['name'], 'MFH Hauptstr. 5');
    expect(((await c.get('/sites'))['sites'] as List), hasLength(1));
  });

  test('Beleg: Vorschau, Schnappschuss, E-Rechnung mit Lieferanschrift', () async {
    final c = await h.company('b@example.com', permissions: permissions, modules: modules);
    await c.put('/company/profile', {'address': 'Musterstraße 1, 23966 Wismar', 'taxNumber': '079/123/45678'});
    final customer = await landlord(c);
    final id = customer['id'] as String;
    final kiel = await site(c, id, 'MFH Hauptstraße 5', reference: 'O-12');
    await c.put('/customers/$id', {
      'name': 'Vermietung Nord GmbH',
      'contacts': [
        {'name': 'Hausmeister Krause', 'phone': '0431 1', 'siteId': kiel['id']},
      ],
    });

    final draft = await c.post('/documents', {
      'kind': 'invoice',
      'customerId': id,
      'siteId': kiel['id'],
      'siteDetail': 'Whg. 3, 2. OG',
      'items': [item],
    });
    expect(draft['addressPreview'], 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');
    expect((draft['sitePreview'] as Map)['detail'], 'Whg. 3, 2. OG');
    expect(draft['usesBillingAddress'], isTrue);

    final finalized = await c.post('/documents/${draft['id']}/finalize', {'version': draft['version']});
    expect((finalized['customerSnapshot'] as Map)['name'], 'Vermietung Nord GmbH');
    expect((finalized['customerSnapshot'] as Map)['address'], 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');
    final snapshot = finalized['siteSnapshot'] as Map;
    expect(snapshot['name'], 'MFH Hauptstraße 5');
    expect(snapshot['reference'], 'O-12');
    expect(snapshot['contactName'], 'Hausmeister Krause');
    final eInvoice = finalized['eInvoiceSnapshot'] as Map;
    expect(((eInvoice['buyer'] as Map)['address'] as Map)['additionalLine'], 'c/o Hausverwaltung Ostsee');
    expect(((eInvoice['buyer'] as Map)['address'] as Map)['city'], 'Kiel');
    expect((eInvoice['shipTo'] as Map)['name'], 'MFH Hauptstraße 5, Whg. 3, 2. OG');
    expect((eInvoice['shipTo'] as Map)['locationId'], 'O-12');

    // Spätere Stammdatenänderung ändert den finalisierten Beleg nicht.
    await c.put('/customers/$id/sites/${kiel['id']}', {'name': 'Umbenannt'});
    final reread = await c.get('/documents/${draft['id']}');
    expect((reread['siteSnapshot'] as Map)['name'], 'MFH Hauptstraße 5');

    // Angebot geht automatisch an die Hauptanschrift, je Beleg umschaltbar.
    final quote = await c.post('/documents', {'kind': 'quote', 'customerId': id, 'items': [item]});
    expect(quote['addressPreview'], 'Am Markt 1\n23966 Wismar');
    expect(quote['usesBillingAddress'], isFalse);
    final switched = await c.put('/documents/${quote['id']}', {'version': quote['version'], 'items': [item], 'addressChoice': 'billing'});
    expect(switched['addressChoice'], 'billing');
    expect(switched['usesBillingAddress'], isTrue);
    await expectLater(
      c.put('/documents/${quote['id']}', {'version': switched['version'], 'items': [item], 'addressChoice': 'irgendwo'}),
      status(400),
    );
  });

  test('Standort nur vom Belegkunden, Projekt belegt vor, Umwandlung übernimmt ihn', () async {
    final c = await h.company('p@example.com', permissions: permissions, modules: modules);
    final customer = await landlord(c);
    final id = customer['id'] as String;
    final kiel = await site(c, id, 'Niederlassung Kiel');
    final stranger = await c.post('/customers', {'name': 'Andere GmbH'});
    final foreign = await site(c, stranger['id'] as String, 'Fremdes Werk');
    await expectLater(
      c.post('/documents', {'kind': 'invoice', 'customerId': id, 'siteId': foreign['id'], 'items': [item]}),
      status(400),
    );
    await expectLater(c.post('/projects', {'name': 'Sanierung', 'customerId': id, 'siteId': foreign['id']}), status(400));

    final project = await c.post('/projects', {'name': 'Sanierung', 'customerId': id, 'siteId': kiel['id']});
    expect(project['siteId'], kiel['id']);
    final quote = await c.post('/documents', {'kind': 'quote', 'customerId': id, 'projectId': project['id'], 'items': [item]});
    expect(quote['siteId'], kiel['id'], reason: 'Vorbelegung aus dem Projekt');
    final withChoice = await c.put('/documents/${quote['id']}', {
      'version': quote['version'],
      'items': [item],
      'siteDetail': 'Halle 4',
      'addressChoice': 'main',
    });
    final finalQuote = await c.post('/documents/${quote['id']}/finalize', {'version': withChoice['version']});
    final invoice = await c.post('/documents/${quote['id']}/convert', {'kind': 'invoice', 'version': finalQuote['version']});
    expect(invoice['siteId'], kiel['id']);
    expect(invoice['siteDetail'], 'Halle 4');
    expect(invoice['addressChoice'], isNull, reason: 'Dokumentart wechselt — wieder automatisch');
    expect(invoice['usesBillingAddress'], isTrue);

    // Kundenwechsel im Entwurf nimmt den Standort des alten Kunden mit.
    final moved = await c.put('/documents/${invoice['id']}', {'version': invoice['version'], 'items': [item], 'customerId': stranger['id']});
    expect(moved['siteId'], isNull);
  });

  test('Löschen: benutzt wird archiviert, unbenutzt gelöscht; archiviert nicht neu wählbar', () async {
    final c = await h.company('d@example.com', permissions: permissions, modules: modules);
    final id = (await landlord(c))['id'] as String;
    final used = await site(c, id, 'Objekt A');
    final unused = await site(c, id, 'Objekt B');
    await c.post('/documents', {'kind': 'invoice', 'customerId': id, 'siteId': used['id'], 'items': [item]});
    expect(await c.client.deleteSite(id, used['id'] as String), isFalse);
    expect(await c.client.deleteSite(id, unused['id'] as String), isTrue);
    final sites = ((await c.get('/customers/$id/sites'))['sites'] as List).cast<Map>();
    expect([for (final s in sites) (s['name'], s['archived'])], [('Objekt A', true)]);
    await expectLater(
      c.post('/documents', {'kind': 'invoice', 'customerId': id, 'siteId': used['id'], 'items': [item]}),
      status(400),
    );
  });

  test('Suche findet Kunde und Belege über den Standort; Filter je Standort', () async {
    final c = await h.company('q@example.com', permissions: permissions, modules: modules);
    final id = (await landlord(c))['id'] as String;
    await c.post('/customers', {'name': 'Zweiter Kunde'});
    final kiel = await site(c, id, 'MFH Hauptstraße 5', reference: 'O-12');
    final luebeck = await c.post('/customers/$id/sites', {'name': 'Laden Lübeck', 'city': 'Lübeck'});
    await c.post('/documents', {'kind': 'invoice', 'customerId': id, 'siteId': kiel['id'], 'items': [item]});
    await c.post('/documents', {'kind': 'invoice', 'customerId': id, 'siteId': luebeck['id'], 'items': [item]});

    final found = ((await c.get('/customers', query: {'q': 'hauptstraße'}))['customers'] as List).cast<Map>();
    expect([for (final x in found) x['name']], ['Vermietung Nord GmbH']);
    expect(((await c.get('/customers', query: {'q': 'o-12'}))['customers'] as List), hasLength(1));
    expect(((await c.get('/documents', query: {'q': 'lübeck'}))['documents'] as List), hasLength(1));
    final filtered = ((await c.get('/documents', query: {'siteId': kiel['id'] as String}))['documents'] as List).cast<Map>();
    expect([for (final d in filtered) d['siteId']], [kiel['id']]);
  });

  test('Wiederkehrende Rechnung je Objekt: Entwurf trägt Standort und Bereich', () async {
    final c = await h.company('w@example.com', permissions: permissions, modules: modules);
    final id = (await landlord(c))['id'] as String;
    final kiel = await site(c, id, 'MFH Hauptstraße 5');
    final stranger = await c.post('/customers', {'name': 'Andere GmbH'});
    final foreign = await site(c, stranger['id'] as String, 'Fremd');
    final body = {
      'label': 'Wartung Aufzug',
      'customerId': id,
      'interval': 'monthly',
      'nextDueDate': '2026-12-01',
      'siteId': kiel['id'],
      'siteDetail': 'Aufzug Haus B',
      'items': [item],
    };
    await expectLater(c.post('/recurring-templates', {...body, 'siteId': foreign['id']}), status(400));
    final template = await c.post('/recurring-templates', body);
    expect(template['siteId'], kiel['id']);
    await runRecurringInvoiceJob(repository: h.repository, business: h.business, now: DateTime.utc(2026, 12, 7, 9));
    final drafts = ((await c.get('/documents'))['documents'] as List).cast<Map>();
    expect(drafts.single['siteId'], kiel['id']);
    expect(drafts.single['siteDetail'], 'Aufzug Haus B');
  });
}

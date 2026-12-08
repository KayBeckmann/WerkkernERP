import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';
import 'package:werkkernerp_server/src/business/company_import.dart';
import 'package:werkkernerp_server/src/business/models.dart';

import 'support/migration_fixture.dart';
import 'support/module_harness.dart';

void main() => runCompanyImportTests(inMemoryRepositories);

/// B4 Umzug Einzelplatz → Online-Firma (`POST /company/import`).
void runCompanyImportTests(RepositoryFactory create, {bool transactional = false}) {
  final h = ModuleHarness(create)..install();
  const permissions = [
    'customers.read',
    'customers.write',
    'invoices.read',
    'invoices.write',
    'invoices.finalize',
    'projects.read',
    'projects.write',
    'timeTracking.read',
    'timeTracking.write',
  ];
  final year = DateTime.now().toUtc().year;
  final yy = (year % 100).toString().padLeft(2, '0');

  Future<Map<String, Object?>> dryRun(CompanyClient company, Map<String, Object?> body) async =>
      await company.client.request('POST', '/company/import', query: {'dryRun': '1'}, body: body)
          as Map<String, Object?>;

  Future<String> membershipOf(CompanyClient company, String email) async =>
      (await company.client.members()).firstWhere((m) => m.email == email).id;

  test('Umzug übernimmt Lieferanten-Bestelltexte getrennt vom Kundenauftrag', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    final package = sampleMigrationPackage();
    final profile = package['company'] as Map<String, Object?>;
    final texts = profile['documentTexts'] as Map<String, Object?>;
    texts['purchaseOrder'] = {'intro': 'Bitte liefern', 'closing': 'Danke'};
    final result = await dryRun(chef, {'package': package});
    expect(result['errors'], isEmpty);
    expect(result['warnings'], isNot(contains(contains('purchaseOrder'))));
  });

  // Parität offline/online (26.11.2026): Logo, Layout und dreispaltige
  // Fußzeile der lokalen Firma ziehen samt Belegschnappschüssen mit um.
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==';

  Map<String, Object?> brandedPackage() {
    final package = sampleMigrationPackage();
    (package['company'] as Map<String, Object?>)
      ..['pdfLayout'] = 'nordLetterhead'
      ..['pdfLogoBase64'] = png
      ..['footerColumns'] = {'left': '{{companyName}}', 'center': null, 'right': 'StNr {{taxNumber}}'};
    final invoice = (package['documents']! as List).cast<Map<String, Object?>>().firstWhere((d) => d['number'] == 'R-${yy}003');
    invoice
      ..['pdfLayoutSnapshot'] = 'nordLetterhead'
      ..['pdfLogoSnapshot'] = png
      ..['footerColumnsSnapshot'] = {'left': 'Alt', 'center': null, 'right': null};
    return package;
  }

  test('Umzug übernimmt Logo, Layout und Fußzeilenspalten samt Belegschnappschüssen', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    await h.member(chef, 'monteur@example.com');
    await chef.post('/company/import', {
      'package': brandedPackage(),
      'roleAssignments': {
        'r1': await membershipOf(chef, 'monteur@example.com'),
        migrationNoRoleKey: await membershipOf(chef, 'chef@example.com'),
      },
    });
    final profile = await chef.get('/company/profile');
    expect(profile['pdfLayout'], 'nordLetterhead');
    expect(profile['pdfLogoBase64'], png);
    expect(profile['footerColumns'], {'left': '{{companyName}}', 'center': null, 'right': 'StNr {{taxNumber}}'});
    final documents = ((await chef.get('/company/export'))['documents']! as List).cast<Map<String, Object?>>();
    final invoice = documents.firstWhere((d) => d['number'] == 'R-${yy}003');
    expect(invoice['pdfLayoutSnapshot'], 'nordLetterhead');
    expect(invoice['pdfLogoSnapshot'], png);
    expect((invoice['textSnapshot']! as Map)['footerColumns'], {'left': 'Alt', 'center': null, 'right': null});
    // Altbelege ohne Schnappschuss bleiben klassisch.
    final order = documents.firstWhere((d) => d['number'] == 'A-${yy}001');
    expect(order['pdfLayoutSnapshot'], 'classic');
    expect(order['pdfLogoSnapshot'], isNull);
  });

  test('Umzug weist kaputtes Logo und unbekanntes Layout ab', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    final package = brandedPackage();
    (package['company'] as Map<String, Object?>)['pdfLayout'] = 'fancy';
    final invoice = (package['documents']! as List).cast<Map<String, Object?>>().firstWhere((d) => d['number'] == 'R-${yy}003');
    invoice['pdfLogoSnapshot'] = 'R0lGODlhAQABAAAAACw=';
    final result = await dryRun(chef, {'package': package});
    expect(result['errors'], contains(contains('unbekanntes PDF-Layout fancy')));
    expect(result['errors'], contains(contains('pdfLogoSnapshot: kein gültiges PNG/JPEG')));
  });

  test('Probelauf zählt, nennt offene Rollen-Zuordnungen und schreibt nichts', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    final result = await dryRun(chef, {'package': sampleMigrationPackage()});
    expect(result['dryRun'], true);
    expect(result['errors'], isEmpty);
    final counts = result['counts']! as Map<String, Object?>;
    expect(counts['documents'], 3);
    expect(counts['timeEntries'], 2);
    expect(counts['staffRoles'], 2);
    expect(
      result['roles'],
      containsAll([
        {'id': 'r1', 'name': 'Monteur', 'timeEntries': 1},
        {'id': migrationNoRoleKey, 'name': 'Ohne Rolle', 'timeEntries': 1},
      ]),
    );
    expect(result['missingAssignments'], unorderedEquals(['r1', migrationNoRoleKey]));
    expect(result['warnings'], contains(contains('SMTP')));
    expect(await h.business.companyHasBusinessData(chef.companyId), isFalse);
    expect((await chef.get('/customers'))['customers'], isEmpty);
  });

  test('Umzug übernimmt alles unverändert; Nummernkreise laufen weiter; nur einmal', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    await h.member(chef, 'monteur@example.com');
    // Vorschlags-Rollen (vom ersten Öffnen) werden ersetzt, nicht verdoppelt.
    expect(((await chef.get('/staff-roles', query: const {'seed': '1'}))['staffRoles'] as List), hasLength(3));
    final monteur = await membershipOf(chef, 'monteur@example.com');
    final admin = await membershipOf(chef, 'chef@example.com');

    final migrationPackage = sampleMigrationPackage();
    ((migrationPackage['company'] as Map)['documentTexts'] as Map)['purchaseOrder'] =
        {'intro': 'Bitte liefern', 'closing': 'Danke'};
    final result = await chef.post('/company/import', {
      'package': migrationPackage,
      'roleAssignments': {'r1': monteur, migrationNoRoleKey: admin},
    });
    expect(result['dryRun'], false);

    final export = await chef.get('/company/export');
    final documents = (export['documents']! as List).cast<Map<String, Object?>>();
    final invoice = documents.firstWhere((d) => d['number'] == 'R-${yy}003');
    final order = documents.firstWhere((d) => d['number'] == 'A-${yy}001');
    expect(invoice['status'], 'finalized');
    expect(invoice['paymentStatus'], 'paid');
    expect(invoice['dueDate'], '$year-02-03');
    expect(invoice['convertedFromId'], order['id']);
    expect(invoice['customerSnapshot'], {'name': 'Meyer', 'address': 'Weg 2', 'vatId': null});
    expect((invoice['companySnapshot']! as Map)['iban'], 'DE02120300000000202051');
    expect((invoice['textSnapshot']! as Map)['intro'], 'Wir berechnen:');
    expect(invoice['stockBooked'], true);
    expect((invoice['items']! as List).map((i) => (i as Map)['quantity']), ['2.5', '2']);
    expect(((invoice['items']! as List).last as Map)['groupLabel'], 'Arbeit');
    expect(documents.where((d) => d['status'] == 'draft'), hasLength(1));

    final projects = (export['projects']! as List).cast<Map<String, Object?>>();
    expect(projects.map((p) => p['displayNumber']), unorderedEquals(['$yy/01', '$yy/02']));
    expect(invoice['projectId'], projects.firstWhere((p) => p['name'] == 'Neubau')['id']);

    // Formatversion 4: Packungseinheit am Lieferantenpreis.
    final cablePrice = ((export['articlePrices']! as List).cast<Map<String, Object?>>()).single;
    expect((cablePrice['orderUnit'], cablePrice['packQuantity'], cablePrice['purchasePriceCents']), ('Ring', '100', 12000));

    // Formatversion 3: Rechnungsanschrift, Standort, Ansprechpartner vor Ort.
    final customer = ((export['customers']! as List).cast<Map<String, Object?>>()).single;
    expect(customer['billingCity'], 'Kiel');
    final site = (customer['sites']! as List).cast<Map<String, Object?>>().single;
    expect(site['name'], 'Objekt Hafen');
    expect(site['id'], isNot('site1'), reason: 'IDs werden neu vergeben');
    expect(((customer['contacts']! as List).single as Map)['siteId'], site['id']);
    expect(invoice['siteId'], site['id']);
    expect(invoice['siteDetail'], 'Whg. 3');
    expect((invoice['siteSnapshot']! as Map)['reference'], 'O-7');
    expect(projects.firstWhere((p) => p['name'] == 'Neubau')['siteId'], site['id']);

    final articles = (export['articles']! as List).cast<Map<String, Object?>>();
    expect(articles.firstWhere((a) => a['name'] == 'NYM 3x1,5')['stockQuantity'], '7.5');
    expect(articles.firstWhere((a) => a['name'] == 'Alte Dose')['active'], false);
    expect(export['articlePrices'], hasLength(1));
    expect(((export['articlePrices']! as List).single as Map)['supplierArticleNumber'], '0060903');
    expect(export['stockMovements'], hasLength(2));
    expect(((export['inventoryCounts']! as List).single as Map)['status'], 'completed');
    // C5.4: Lagerort, Platz, Bestand je Platz (Rest „nicht zugeordnet“), Standardplatz.
    final location = (export['storageLocations']! as List).single as Map;
    final bin = (location['bins']! as List).single as Map;
    expect((location['name'], bin['label']), ('Lager', 'Reihe 1 / Regal A / Fach 3'));
    final nym = articles.firstWhere((a) => a['name'] == 'NYM 3x1,5')['id'];
    expect(
      {for (final s in (export['articleBinStocks']! as List).cast<Map>()) if (s['articleId'] == nym) s['binKey']: s['quantity']},
      {bin['id']: '5', '': '2.5'},
    );
    expect((export['articleDefaultBins']! as Map)[nym], bin['id']);
    expect(((export['stockMovements']! as List).cast<Map>()).map((m) => m['binKey']).toSet(), {bin['id'], null});
    final po = (export['purchaseOrders']! as List).single as Map<String, Object?>;
    expect(po['number'], 'B-${yy}001');
    expect(po['sourceOrderId'], order['id']);
    expect(((po['items']! as List).single as Map)['receivedQuantity'], '10');
    expect(((po['items']! as List).single as Map)['supplierArticleNumber'], '0060903');
    expect(((export['bankTransactions']! as List).single as Map)['matchedDocumentId'], invoice['id']);
    // P4-Parität: Der Duplikat-Schlüssel wird beim Umzug neu berechnet —
    // derselbe Umsatz aus einem späteren Online-Import gilt als vorhanden.
    await chef.client.setGroupPermission(chef.ownGroup, 'accounting.write', granted: true);
    final reimport = await chef.post('/bank-transactions/import', {
      'transactions': [
        {'date': '$year-01-25', 'amountCents': 11053, 'purpose': 'R-${yy}003', 'counterparty': 'Meyer'},
      ],
    });
    expect((reimport['imported'], reimport['skippedDuplicates']), (0, 1));
    expect(export['expenses'], hasLength(1));
    expect(export['vehicleCosts'], hasLength(1));
    expect(((export['recurringTemplates']! as List).single as Map)['items'], hasLength(1));

    final roles = (export['staffRoles']! as List).cast<Map<String, Object?>>();
    expect(roles.map((r) => r['name']), unorderedEquals(['Monteur', 'Meister']));
    // C3.4 (Umzugsformat 2): Verrechnungssatz und Rolle an der Position.
    final monteurRole = roles.firstWhere((r) => r['name'] == 'Monteur');
    expect(monteurRole['hourlyBillingCents'], 6800);
    expect(roles.firstWhere((r) => r['name'] == 'Meister')['hourlyBillingCents'], 0);
    expect(((order['items']! as List).single as Map)['staffRoleId'], monteurRole['id']);
    // Format 5: Kundensatz mit neuen IDs für Kunde und Rolle.
    expect(export['customerHourlyRates'], [
      {
        'customerId': ((export['customers']! as List).single as Map)['id'],
        'staffRoleId': roles.firstWhere((r) => r['name'] == 'Meister')['id'],
        'billingRateCents': 7900,
      },
    ]);
    final monteurUser = (await h.repository.findUserByEmail('monteur@example.com'))!.id;
    final chefUser = (await h.repository.findUserByEmail('chef@example.com'))!.id;
    final entries = (export['timeEntries']! as List).cast<Map<String, Object?>>();
    final withRole = entries.firstWhere((e) => e['staffRoleId'] != null);
    expect(withRole['userId'], monteurUser);
    expect(withRole['hourlyCostCents'], 4500, reason: 'Satz der Rolle eingefroren');
    expect(withRole['documentId'], order['id']);
    final withoutRole = entries.firstWhere((e) => e['staffRoleId'] == null);
    expect(withoutRole['userId'], chefUser);
    expect(withoutRole['hourlyCostCents'], isNull);
    final sheet = (export['timeSheets']! as List).single as Map<String, Object?>;
    expect(sheet['status'], 'signed');
    expect(sheet['signaturePng'], migrationSignaturePng);
    expect(sheet['signerName'], 'Frau Meyer');
    expect(sheet['entryIds'], [withRole['id']]);

    final company = export['company']! as Map<String, Object?>;
    expect(company['iban'], 'DE02120300000000202051');
    expect(company['footerText'], 'Danke für Ihren Auftrag.');
    expect(company['quoteValidityDays'], 21, reason: 'A5-Nachtrag: Bindefrist-Standard zieht mit um');
    expect((company['documentTexts']! as Map)['invoice'], {'intro': 'Wir berechnen:', 'closing': 'Zahlbar sofort.'});
    expect((company['documentTexts']! as Map)['purchaseOrder'], {'intro': 'Bitte liefern', 'closing': 'Danke'});
    expect(company['modules'], containsAll(['orders', 'projects', 'timeTracking', 'lagerbestand']));
    expect(company['modules'], isNot(contains('smtp')));
    final settings = export['settings']! as Map<String, Object?>;
    expect((settings['dunning']! as Map)['feeLevel1Cents'], 500);
    expect((settings['datev']! as Map)['beraterNummer'], '1234');

    // Nahtlos weiter: nächste Rechnung R-JJ004, nächstes Projekt JJ/03.
    final customerId = invoice['customerId'];
    final draft = await chef.post('/documents', {
      'kind': 'invoice',
      'customerId': customerId,
      'items': [
        {'kind': 'text', 'description': 'Nachtrag', 'quantity': '1', 'unitPriceCents': 100, 'vatRatePercent': 19},
      ],
    });
    final finalized = await chef.post('/documents/${draft['id']}/finalize', {'version': draft['version']});
    expect(finalized['number'], 'R-${yy}004');
    final project = await chef.post('/projects', {'name': 'Nach dem Umzug'});
    expect(project['displayNumber'], '$yy/03');

    // Nur einmal, nur in eine leere Firma.
    await expectLater(
      chef.post('/company/import', {
        'package': sampleMigrationPackage(),
        'roleAssignments': {'r1': monteur, '-': admin},
      }),
      throwsStatus(409),
    );
  });

  test('Ablehnung: Firma mit Daten, kein Admin, fehlende/fremde Zuordnung, kaputtes Paket', () async {
    final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
    final monteurClient = await h.member(chef, 'monteur@example.com');
    final admin = await membershipOf(chef, 'chef@example.com');
    final all = {'r1': admin, migrationNoRoleKey: admin};

    await expectLater(
      CompanyClient(
        monteurClient,
        chef.companyId,
        '',
        const {},
      ).post('/company/import', {'package': sampleMigrationPackage(), 'roleAssignments': all}),
      throwsStatus(403),
    );
    await expectLater(
      chef.post('/company/import', {
        'package': sampleMigrationPackage(),
        'roleAssignments': {'r1': admin},
      }),
      throwsStatus(422),
      reason: 'Buchungen ohne Rolle brauchen ebenfalls ein Mitglied',
    );
    await expectLater(
      chef.post('/company/import', {
        'package': sampleMigrationPackage(),
        'roleAssignments': {'r1': 'fremd', '-': admin},
      }),
      throwsStatus(422),
    );

    final broken = sampleMigrationPackage();
    ((broken['documents']! as List).first as Map<String, Object?>)['customerId'] = 'gibt-es-nicht';
    final dry = await dryRun(chef, {'package': broken, 'roleAssignments': all});
    expect(dry['errors'], [contains('gibt-es-nicht')]);
    await expectLater(chef.post('/company/import', {'package': broken, 'roleAssignments': all}), throwsStatus(422));

    final duplicate = sampleMigrationPackage();
    ((duplicate['documents']! as List)[1] as Map<String, Object?>)['number'] = 'R-${yy}003';
    await expectLater(chef.post('/company/import', {'package': duplicate, 'roleAssignments': all}), throwsStatus(422));

    await expectLater(
      chef.post('/company/import', {
        'package': {...sampleMigrationPackage(), 'formatVersion': 99},
        'roleAssignments': all,
      }),
      throwsStatus(422),
    );
    // Umzugsformat 1 (App vor C3.4) wird weiter angenommen.
    final v1 = await dryRun(chef, {'package': {...sampleMigrationPackage(), 'formatVersion': 1}, 'roleAssignments': all});
    expect(v1['errors'], isEmpty);
    await expectLater(chef.post('/company/import', {'roleAssignments': all}), throwsStatus(400));
    expect(await h.business.companyHasBusinessData(chef.companyId), isFalse, reason: 'nichts halb geschrieben');

    await chef.post('/customers', {'name': 'Schon da'});
    await expectLater(
      chef.post('/company/import', {'package': sampleMigrationPackage(), 'roleAssignments': all}),
      throwsStatus(409),
    );
  });

  if (transactional) {
    test('Scheitert eine Zeile in der Datenbank, bleibt die Firma leer (eine Transaktion)', () async {
      final chef = await h.company('chef@example.com', permissions: permissions, modules: const {'timeTracking'});
      final chefUser = (await h.repository.findUserByEmail('chef@example.com'))!.id;
      final parsed = parseCompanyImport(
        sampleMigrationPackage(),
        companyId: chef.companyId,
        userId: chefUser,
        roleAssignments: {'r1': chefUser, migrationNoRoleKey: chefUser},
        memberUserIds: {chefUser},
        newId: () => 'id-${_counter++}',
        now: DateTime.now().toUtc(),
      );
      expect(parsed.errors, isEmpty);
      // Kaputter Verweis, den erst die Datenbank bemerkt (Fremdschlüssel).
      parsed.data.documentItems.add(
        const DocumentItem(
          id: 'kaputt',
          documentId: 'gibt-es-nicht',
          kind: 'text',
          description: 'x',
          quantity: '1',
          unitPriceCents: 1,
          vatRatePercent: 19,
          sortOrder: 0,
        ),
      );
      await expectLater(h.business.importCompanyData(chef.companyId, parsed.data), throwsA(anything));
      expect(await h.business.companyHasBusinessData(chef.companyId), isFalse);
    });
  }
}

var _counter = 0;

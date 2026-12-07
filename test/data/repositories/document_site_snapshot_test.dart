import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkern_core/werkkern_core.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/domain/services/einvoice_builder.dart';
import 'package:werkkernerp/pdf/invoice_pdf_builder.dart';

import '../../pdf/nord_letterhead_test.dart' show pages;

/// Rechnungsanschrift und Standort am Offline-Beleg (Kay, 07.12.2026).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late InvoiceRepository invoices;
  late Company company;
  late Customer landlord;
  late CustomerSite kiel;

  final item = InvoiceItemInput(
    kind: InvoiceItemKind.text,
    description: 'E-Check',
    quantity: Decimal.one,
    unitPriceCents: 10000,
    vatRatePercent: 19,
  );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final companies = CompanyRepository(db);
    company = await companies.create(name: 'Elektro Beckmann');
    company = company.copyWith(
      ordersEnabled: true,
      quotesEnabled: true,
      projectsEnabled: true,
      eInvoiceEnabled: true,
      address: const Value('Musterstraße 1, 23966 Wismar'),
      taxNumber: const Value('079/123/45678'),
    );
    await companies.update(company);
    final customers = CustomerRepository(db);
    landlord = await customers.create(
      companyId: company.id,
      name: 'Vermietung Nord GmbH',
      address: 'Am Markt 1\n23966 Wismar',
      street: 'Am Markt 1',
      postalCode: '23966',
      city: 'Wismar',
    );
    landlord = landlord.copyWith(
      billingRecipient: const Value('c/o Hausverwaltung Ostsee'),
      billingStreet: const Value('Postfach 12'),
      billingPostalCode: const Value('24103'),
      billingCity: const Value('Kiel'),
    );
    await customers.update(companyId: company.id, customer: landlord);
    kiel = await CustomerSiteRepository(db).create(
      companyId: company.id,
      customerId: landlord.id,
      name: 'MFH Hauptstraße 5',
      reference: 'O-12',
      street: 'Hauptstraße 5',
      postalCode: '24103',
      city: 'Kiel',
    );
    await CustomerContactRepository(db).replaceForCustomer(
      companyId: company.id,
      customerId: landlord.id,
      contacts: [(id: null, name: 'Hausmeister Krause', role: null, email: null, phone: '0431 1', siteId: kiel.id)],
    );
  });
  tearDown(() => db.close());

  test('Rechnung: Rechnungsanschrift, Standort-Schnappschuss, E-Rechnung mit Lieferanschrift', () async {
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: landlord.id,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 1),
      siteId: Value(kiel.id),
      siteDetail: 'Whg. 3',
      items: [item],
    );
    final preview = await invoices.addressingFor(draft);
    expect(preview.customerAddress, 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');

    final finalized = (await invoices.finalize(companyId: company.id, id: draft.id))!;
    expect(finalized.customerSnapshotName, 'Vermietung Nord GmbH');
    expect(finalized.customerSnapshotAddress, 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');
    final site = SiteSnapshot.decode(finalized.siteSnapshot)!;
    expect(site.line, 'MFH Hauptstraße 5 (Nr. O-12) · Hauptstraße 5, 24103 Kiel · Whg. 3');
    expect(site.contactName, 'Hausmeister Krause');
    final snapshot = EInvoiceSnapshot.fromJson((jsonDecode(finalized.eInvoiceSnapshot!) as Map).cast());
    expect(snapshot.buyer.address.additionalLine, 'c/o Hausverwaltung Ostsee');
    expect(snapshot.shipTo!.locationId, 'O-12');

    // Spätere Stammdatenänderung lässt den Beleg unverändert.
    await CustomerSiteRepository(db).update(companyId: company.id, site: kiel.copyWith(name: 'Umbenannt'));
    final reread = (await invoices.findById(companyId: company.id, id: draft.id))!;
    expect(SiteSnapshot.decode(reread.siteSnapshot)!.name, 'MFH Hauptstraße 5');

    final items = await invoices.itemsFor(draft.id);
    final data = eInvoiceDataForInvoice(invoice: reread, items: items, company: company)!;
    expect(buildEInvoiceXml(data), contains('<ram:ShipToTradeParty>'));
    final text = (await pages(await buildInvoicePdf(invoice: reread, items: items, company: company), 'site-invoice')).join(' ');
    expect(text, contains('Leistungsort: MFH Hauptstraße 5 (Nr. O-12)'));
    expect(text, contains('c/o Hausverwaltung Ostsee'));
    expect(text, isNot(contains('Ansprechpartner vor Ort')), reason: 'nicht auf der Rechnung');
  });

  test('Auftrag: Hauptanschrift, Ansprechpartner vor Ort im PDF; umschaltbar', () async {
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: landlord.id,
      kind: DocumentKind.order,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      siteId: Value(kiel.id),
      items: [item],
    );
    expect((await invoices.addressingFor(draft)).customerAddress, 'Am Markt 1\n23966 Wismar');
    final switched = (await invoices.update(companyId: company.id, id: draft.id, addressChoice: const Value('billing')))!;
    expect(switched.addressChoice, 'billing');
    expect((await invoices.addressingFor(switched)).customerAddress, startsWith('c/o Hausverwaltung Ostsee'));
    await invoices.update(companyId: company.id, id: draft.id, addressChoice: const Value('auto'));
    final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;
    expect(order.addressChoice, isNull);
    final text = (await pages(
      await buildInvoicePdf(invoice: order, items: await invoices.itemsFor(order.id), company: company),
      'site-order',
    )).join(' ');
    expect(text, contains('Ansprechpartner vor Ort: Hausmeister Krause, 0431 1'));

    // Umwandlung in die Rechnung: Standort ja, Anschriftwahl automatisch.
    final invoice = await invoices.convertTo(companyId: company.id, sourceId: order.id, targetKind: DocumentKind.invoice);
    expect(invoice.siteId, kiel.id);
    expect((await invoices.addressingFor(invoice)).billingAddress, isNotNull);
  });

  test('Projekt belegt den Standort vor; fremder oder archivierter Standort wird abgelehnt', () async {
    final project = await ProjectRepository(db, NumberSequenceRepository(db))
        .create(companyId: company.id, name: 'Sanierung', customerId: landlord.id, siteId: kiel.id);
    final fromProject = await invoices.createDraft(
      companyId: company.id,
      customerId: landlord.id,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      projectId: project.id,
    );
    expect(fromProject.siteId, kiel.id);

    final other = await CustomerRepository(db).create(companyId: company.id, name: 'Andere GmbH');
    await expectLater(
      invoices.createDraft(
        companyId: company.id,
        customerId: other.id,
        issueDate: DateTime(2026, 12, 7),
        serviceDate: DateTime(2026, 12, 7),
        siteId: Value(kiel.id),
      ),
      throwsArgumentError,
    );
    await CustomerSiteRepository(db).setArchived(companyId: company.id, id: kiel.id, archived: true);
    await expectLater(
      invoices.createDraft(
        companyId: company.id,
        customerId: landlord.id,
        issueDate: DateTime(2026, 12, 7),
        serviceDate: DateTime(2026, 12, 7),
        siteId: Value(kiel.id),
      ),
      throwsArgumentError,
    );
    // Schon gesetzt bleibt er beim Speichern erhalten.
    final kept = await invoices.update(companyId: company.id, id: fromProject.id, siteId: Value(kiel.id));
    expect(kept!.siteId, kiel.id);
  });
}

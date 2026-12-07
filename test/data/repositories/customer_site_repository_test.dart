import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';

/// Standorte je Kunde (Kay, 07.12.2026).
void main() {
  late AppDatabase db;
  late CustomerSiteRepository sites;
  late Company company;
  late Customer landlord;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    sites = CustomerSiteRepository(db);
    company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
    landlord = await CustomerRepository(db).create(companyId: company.id, name: 'Vermietung Nord');
  });
  tearDown(() => db.close());

  test('Anlegen, sortieren, ändern — Kunde und Firma bleiben', () async {
    final b = await sites.create(companyId: company.id, customerId: landlord.id, name: 'Objekt B', reference: '2');
    await sites.create(companyId: company.id, customerId: landlord.id, name: 'Objekt A');
    expect([for (final s in await sites.listForCustomer(companyId: company.id, customerId: landlord.id)) s.name],
        ['Objekt A', 'Objekt B']);
    final other = await CustomerRepository(db).create(companyId: company.id, name: 'Anderer');
    expect(
      await sites.update(
        companyId: company.id,
        site: b.copyWith(name: 'Objekt B neu', customerId: other.id, street: const Value('Hauptstr. 5')),
      ),
      isTrue,
    );
    final updated = (await sites.findById(companyId: company.id, id: b.id))!;
    expect(updated.name, 'Objekt B neu');
    expect(updated.customerId, landlord.id, reason: 'Kunde bleibt');
    expect(updated.street, 'Hauptstr. 5');
    await sites.setArchived(companyId: company.id, id: updated.id, archived: true);
    expect(
      [for (final s in await sites.listForCustomer(companyId: company.id, customerId: landlord.id, includeArchived: false)) s.name],
      ['Objekt A'],
    );
  });

  test('Firmengebunden: fremde Firma sieht und ändert nichts', () async {
    final fremd = await CompanyRepository(db).create(name: 'Fremd');
    final site = await sites.create(companyId: company.id, customerId: landlord.id, name: 'Objekt A');
    expect(await sites.findById(companyId: fremd.id, id: site.id), isNull);
    expect(await sites.update(companyId: fremd.id, site: site.copyWith(name: 'X')), isFalse);
    expect(await sites.deleteOrArchive(companyId: fremd.id, id: site.id), isNull);
    await expectLater(sites.create(companyId: fremd.id, customerId: landlord.id, name: 'X'), throwsStateError);
  });

  test('Löschen: benutzt wird archiviert, unbenutzt gelöscht; Kontakte verlieren nur die Zuordnung', () async {
    final used = await sites.create(companyId: company.id, customerId: landlord.id, name: 'Benutzt');
    final byProject = await sites.create(companyId: company.id, customerId: landlord.id, name: 'Projekt');
    final unused = await sites.create(companyId: company.id, customerId: landlord.id, name: 'Frei');
    await InvoiceRepository(db, NumberSequenceRepository(db)).createDraft(
      companyId: company.id,
      customerId: landlord.id,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      siteId: Value(used.id),
    );
    await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Sanierung', customerId: landlord.id, siteId: byProject.id);
    final contacts = await CustomerContactRepository(db).replaceForCustomer(
      companyId: company.id,
      customerId: landlord.id,
      contacts: [(id: null, name: 'Hausmeister', role: null, email: null, phone: null, siteId: unused.id)],
    );
    expect(contacts.single.siteId, unused.id);

    expect(await sites.deleteOrArchive(companyId: company.id, id: used.id), isFalse);
    expect(await sites.deleteOrArchive(companyId: company.id, id: byProject.id), isFalse);
    expect(await sites.deleteOrArchive(companyId: company.id, id: unused.id), isTrue);
    expect((await sites.findById(companyId: company.id, id: used.id))!.archived, isTrue);
    expect(await sites.findById(companyId: company.id, id: unused.id), isNull);
    final after = await CustomerContactRepository(db).listForCustomer(companyId: company.id, customerId: landlord.id);
    expect(after.single.siteId, isNull);
  });

  test('Kontaktperson nur an Standorte desselben Kunden', () async {
    final other = await CustomerRepository(db).create(companyId: company.id, name: 'Anderer');
    final foreign = await sites.create(companyId: company.id, customerId: other.id, name: 'Fremdes Werk');
    final contacts = await CustomerContactRepository(db).replaceForCustomer(
      companyId: company.id,
      customerId: landlord.id,
      contacts: [(id: null, name: 'Max', role: null, email: null, phone: null, siteId: foreign.id)],
    );
    expect(contacts.single.siteId, isNull);
  });
}

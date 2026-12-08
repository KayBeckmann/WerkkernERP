import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/migration/migration_package_builder.dart';
import 'package:werkkernerp/data/repositories/article_repository.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/expense_repository.dart';
import 'package:werkkernerp/data/repositories/inventory_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/data/repositories/purchase_order_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';
import 'package:werkkernerp/data/repositories/time_sheet_repository.dart';
import 'package:werkkernerp/data/repositories/vehicle_repository.dart';

/// P4-Paritätsdurchgang (08.12.2026): Prüfungen, die online der Server
/// macht, gelten offline genauso.
void main() {
  late AppDatabase db;
  late Company company;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
  });
  tearDown(() => db.close());

  test('Zeitbuchung: mehr als 0 und höchstens 24 Stunden, auch beim Ändern', () async {
    final project =
        await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbau');
    final times = TimeEntryRepository(db);
    for (final hours in [0.0, -1.0, 24.5]) {
      await expectLater(
        times.create(companyId: company.id, date: DateTime(2026, 12, 8), hours: hours, projectId: project.id),
        throwsArgumentError,
      );
    }
    final entry = await times.create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 24, projectId: project.id);
    await expectLater(times.update(companyId: company.id, id: entry.id, hours: 30), throwsArgumentError);
  });

  test('Fuhrpark: kein negativer Betrag, Tilgung + Zins nicht über der Rate', () async {
    final vehicles = VehicleRepository(db);
    final car = await vehicles.create(companyId: company.id, name: 'Caddy');
    Future<void> add(int amount, {int? principal, int? interest}) => vehicles.addCostEntry(
          companyId: company.id,
          vehicleId: car.id,
          date: DateTime(2026, 12, 8),
          amountCents: amount,
          category: VehicleCostCategory.leasing,
          principalAmountCents: principal,
          interestAmountCents: interest,
        );
    await expectLater(add(-5000), throwsArgumentError);
    await expectLater(add(30000, principal: 25000, interest: 10000), throwsArgumentError);
    await add(30000, principal: 25000, interest: 5000);
    expect(await vehicles.listAllCostsForCompany(company.id), hasLength(1));
  });

  test('Ausgabe: kein negativer Bruttobetrag', () async {
    final expenses = ExpenseRepository(db);
    await expectLater(
      expenses.create(
        companyId: company.id,
        date: DateTime(2026, 12, 8),
        description: 'Gutschrift',
        amountGrossCents: -2000,
        vatRatePercent: 19,
      ),
      throwsArgumentError,
    );
    final ok = await expenses.create(
      companyId: company.id,
      date: DateTime(2026, 12, 8),
      description: 'Kabel',
      amountGrossCents: 2000,
      vatRatePercent: 19,
    );
    await expectLater(
      expenses.update(companyId: company.id, id: ok.id, amountGrossCents: -1),
      throwsArgumentError,
    );
  });

  test('Einkauf: kein negativer Preis; Teillieferungen dezimal genau', () async {
    final supplier = await SupplierRepository(db).create(companyId: company.id, name: 'Großhandel');
    final article = await ArticleRepository(db).create(companyId: company.id, name: 'Kupferdraht', unit: 'kg');
    await expectLater(
      ArticleRepository(db).setSupplierPrice(
        companyId: company.id,
        articleId: article.id,
        supplierId: supplier.id,
        purchasePriceCents: -500,
      ),
      throwsArgumentError,
    );

    final orders = PurchaseOrderRepository(db, NumberSequenceRepository(db));
    await expectLater(
      orders.createDraft(
        companyId: company.id,
        supplierId: supplier.id,
        issueDate: DateTime(2026, 12, 8),
        items: [const PurchaseOrderItemInput(description: 'Draht', quantity: 1, purchasePriceCents: -1)],
      ),
      throwsArgumentError,
    );

    final draft = await orders.createDraft(
      companyId: company.id,
      supplierId: supplier.id,
      issueDate: DateTime(2026, 12, 8),
      items: [PurchaseOrderItemInput(articleId: article.id, description: 'Draht', quantity: 0.3)],
    );
    await orders.finalize(companyId: company.id, id: draft.id);
    final itemId = (await orders.itemsFor(draft.id)).single.id;
    await orders.receiveGoods(companyId: company.id, id: draft.id, receipts: {itemId: 0.1});
    final done = await orders.receiveGoods(companyId: company.id, id: draft.id, receipts: {itemId: 0.2});
    expect(done!.status, PurchaseOrderStatus.fullyReceived);
    expect((await orders.itemsFor(draft.id)).single.receivedQuantity, 0.3);
  });

  test('Inventur: geleertes Feld gilt wieder als ungezählt', () async {
    final article = await ArticleRepository(db).create(companyId: company.id, name: 'Dose');
    final inventory = InventoryRepository(db);
    final count = await inventory.startCount(companyId: company.id, label: 'Jahresinventur');
    await inventory.addArticles(companyId: company.id, inventoryCountId: count.id, articleIds: [article.id]);
    final item = (await inventory.itemsFor(count.id)).single;
    await inventory.setCountedQuantity(itemId: item.id, countedQuantity: 5);
    await inventory.setCountedQuantity(itemId: item.id, countedQuantity: null);
    await inventory.complete(companyId: company.id, id: count.id);
    final after = await (db.select(db.articles)..where((a) => a.id.equals(article.id))).getSingle();
    expect(after.stockQuantity, 0);
    expect((await inventory.itemsFor(count.id)).single.countedAt, isNull);
  });

  test('§ 19 UStG: Finalisieren mit USt-Positionen abgelehnt', () async {
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: customer.id,
      issueDate: DateTime(2026, 12, 8),
      serviceDate: DateTime(2026, 12, 8),
      items: [
        InvoiceItemInput(
          kind: InvoiceItemKind.text,
          description: 'Montage',
          quantity: Decimal.one,
          unitPriceCents: 10000,
          vatRatePercent: 19,
        ),
      ],
    );
    company = company.copyWith(isSmallBusinessExempt: true);
    await CompanyRepository(db).update(company);
    await expectLater(invoices.finalize(companyId: company.id, id: draft.id), throwsStateError);
    expect((await invoices.findById(companyId: company.id, id: draft.id))!.status, InvoiceStatus.draft);
  });

  test('Projekt mit Zeitbuchungen lässt sich nicht löschen', () async {
    final projects = ProjectRepository(db, NumberSequenceRepository(db));
    final project = await projects.create(companyId: company.id, name: 'Altbau');
    await TimeEntryRepository(db).create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, projectId: project.id);
    await expectLater(projects.delete(companyId: company.id, id: project.id), throwsStateError);
    expect(await projects.findById(companyId: company.id, id: project.id), isNotNull);
  });

  test('Stundenzettel: kein Umhängen von anderem Zettel, nur Buchungen zum eigenen Projekt', () async {
    final projects = ProjectRepository(db, NumberSequenceRepository(db));
    final altbau = await projects.create(companyId: company.id, name: 'Altbau');
    final neubau = await projects.create(companyId: company.id, name: 'Neubau');
    final times = TimeEntryRepository(db);
    final own = await times.create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, projectId: altbau.id);
    final foreign = await times.create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 3, projectId: neubau.id);
    final sheets = TimeSheetRepository(db);
    final first = await sheets.createDraft(companyId: company.id, date: DateTime(2026, 12, 8), projectId: altbau.id);
    final second = await sheets.createDraft(companyId: company.id, date: DateTime(2026, 12, 8), projectId: altbau.id);
    await expectLater(
      sheets.addEntries(companyId: company.id, timeSheetId: first.id, entryIds: {foreign.id}),
      throwsStateError,
    );
    await sheets.addEntries(companyId: company.id, timeSheetId: first.id, entryIds: {own.id});
    await expectLater(
      sheets.addEntries(companyId: company.id, timeSheetId: second.id, entryIds: {own.id}),
      throwsStateError,
    );
    expect((await times.findById(companyId: company.id, id: own.id))!.timeSheetId, first.id);
  });

  test('Stundenzettel-Entwurf löschen gibt die Buchungen frei, unterschriebene bleiben', () async {
    final project =
        await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbau');
    final times = TimeEntryRepository(db);
    final entry = await times.create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, projectId: project.id);
    final sheets = TimeSheetRepository(db);
    final draft = await sheets.createDraft(
      companyId: company.id,
      date: DateTime(2026, 12, 8),
      projectId: project.id,
      initialEntryIds: {entry.id},
    );
    expect(await sheets.deleteDraft(companyId: company.id, id: draft.id), isTrue);
    expect(await sheets.findById(companyId: company.id, id: draft.id), isNull);
    expect((await times.findById(companyId: company.id, id: entry.id))!.timeSheetId, isNull);

    final signed = await sheets.createDraft(
      companyId: company.id,
      date: DateTime(2026, 12, 8),
      projectId: project.id,
      initialEntryIds: {entry.id},
    );
    await sheets.sign(
      companyId: company.id,
      id: signed.id,
      signatureImage: Uint8List.fromList([1, 2, 3]),
      signerName: 'Frau Meyer',
    );
    await expectLater(sheets.deleteDraft(companyId: company.id, id: signed.id), throwsStateError);
    // Unterzeichner wandert mit ins Umzugspaket (wie online erfasst).
    final package = await MigrationPackageBuilder(db).build(company.id);
    expect(((package['timeSheets'] as List).single as Map)['signerName'], 'Frau Meyer');
  });

  test('Lieferant löschen: mit Bestellung gesperrt, sonst Preise weg und Standardlieferant gelöst', () async {
    final suppliers = SupplierRepository(db);
    final articles = ArticleRepository(db);
    final used = await suppliers.create(companyId: company.id, name: 'Großhandel');
    final unused = await suppliers.create(companyId: company.id, name: 'Baumarkt');
    final article = await articles.create(companyId: company.id, name: 'Dose', defaultSupplierId: unused.id);
    await articles.setSupplierPrice(companyId: company.id, articleId: article.id, supplierId: unused.id, purchasePriceCents: 50);
    await articles.setSupplierPrice(companyId: company.id, articleId: article.id, supplierId: used.id, purchasePriceCents: 40);
    await PurchaseOrderRepository(db, NumberSequenceRepository(db)).createDraft(
      companyId: company.id,
      supplierId: used.id,
      issueDate: DateTime(2026, 12, 8),
      items: const [PurchaseOrderItemInput(description: 'Dosen', quantity: 10)],
    );
    await expectLater(suppliers.delete(companyId: company.id, id: used.id), throwsStateError);
    expect(await suppliers.delete(companyId: company.id, id: unused.id), isTrue);
    expect((await articles.supplierPricesFor(article.id)).map((p) => p.supplierId), [used.id]);
    final after = await (db.select(db.articles)..where((a) => a.id.equals(article.id))).getSingle();
    expect(after.defaultSupplierId, isNull);

    expect(await articles.removeSupplierPrice(companyId: company.id, articleId: article.id, supplierId: used.id), isTrue);
    expect(await articles.supplierPricesFor(article.id), isEmpty);
  });
}

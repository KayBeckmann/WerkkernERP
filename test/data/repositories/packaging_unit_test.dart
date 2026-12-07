import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/article_group_repository.dart';
import 'package:werkkernerp/data/repositories/article_repository.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/purchase_order_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';

/// A1/C5-Nachtrag (Kay, 07.12.2026): Packung beim Lieferanten, Stück im
/// Lager und auf dem Kundenbeleg. Inhalt je Lieferant; Preise netto oder
/// brutto erfasst.
void main() {
  late AppDatabase db;
  late Company company;
  late ArticleRepository articles;
  late PurchaseOrderRepository purchaseOrders;
  late Supplier bauhaus;
  late Supplier wuerth;
  late Article duebel;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
    company = company.copyWith(lagerbestandEnabled: true, bestellwesenEnabled: true);
    await CompanyRepository(db).update(company);
    articles = ArticleRepository(db);
    purchaseOrders = PurchaseOrderRepository(db, NumberSequenceRepository(db));
    bauhaus = await SupplierRepository(db).create(companyId: company.id, name: 'Baumarkt');
    wuerth = await SupplierRepository(db).create(companyId: company.id, name: 'Großhandel');
    final group = await ArticleGroupRepository(db).create(companyId: company.id, name: 'Befestigung', markupPercent: 25);
    duebel = await articles.create(
      companyId: company.id,
      name: 'Dübel 6 mm',
      unit: 'Stk',
      articleGroupId: group.id,
      defaultSupplierId: bauhaus.id,
    );
    // Baumarkt: 100er-Packung, Kassenbon brutto 5,95 €.
    await articles.setSupplierPrice(
      companyId: company.id,
      articleId: duebel.id,
      supplierId: bauhaus.id,
      purchasePriceCents: 595,
      orderUnit: const Value('Packung'),
      packQuantity: const Value('100'),
      priceIsGross: const Value(true),
      vatRatePercent: const Value(19),
    );
    // Großhandel: 50er-Packung, netto 2,40 € (= 4,8 ct/Stk, günstiger).
    await articles.setSupplierPrice(
      companyId: company.id,
      articleId: duebel.id,
      supplierId: wuerth.id,
      purchasePriceCents: 240,
      orderUnit: const Value('Karton'),
      packQuantity: const Value('50'),
    );
  });
  tearDown(() => db.close());

  test('VK je Stück aus Packungspreis: brutto → netto, Aufschlag, gerundet erst am Ende', () async {
    // 595 / 1,19 = 500 ct je Packung → 5 ct/Stk × 1,25 = 6,25 → 6 ct.
    expect((await articles.effectiveSalePrice(companyId: company.id, articleId: duebel.id))!.cents, 6);
    // Kleinunternehmer: brutto ist die Kostenbasis → 5,95 ct × 1,25 = 7,44 → 7 ct.
    await CompanyRepository(db).update(company.copyWith(isSmallBusinessExempt: true));
    expect((await articles.effectiveSalePrice(companyId: company.id, articleId: duebel.id))!.cents, 7);
  });

  test('Bestellung 1 Packung, Wareneingang +100 Stück, Verkauf von 3 Stück −3', () async {
    final draft = await purchaseOrders.createDraft(
      companyId: company.id,
      supplierId: bauhaus.id,
      issueDate: DateTime(2026, 12, 7),
      items: [PurchaseOrderItemInput(articleId: duebel.id, description: 'Dübel 6 mm', quantity: 1, purchasePriceCents: 595)],
    );
    final item = (await purchaseOrders.itemsFor(draft.id)).single;
    expect((item.orderUnit, item.packQuantity, item.priceIsGross), ('Packung', '100', true),
        reason: 'aus der Lieferantenzuordnung übernommen');
    await purchaseOrders.finalize(companyId: company.id, id: draft.id);
    await purchaseOrders.receiveGoods(companyId: company.id, id: draft.id, receipts: {item.id: 1});
    expect((await articles.findById(companyId: company.id, id: duebel.id))!.stockQuantity, 100);

    // Beleg: brutto 5,95 € mit 19 %.
    final expense = (await db.select(db.expenses).get()).single;
    expect((expense.amountGrossCents, expense.vatRatePercent), (595, 19.0));

    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final invoice = await invoices.createDraft(
      companyId: company.id,
      customerId: customer.id,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      items: [
        InvoiceItemInput(
          kind: InvoiceItemKind.article,
          articleId: duebel.id,
          description: 'Dübel 6 mm',
          quantity: Decimal.fromInt(3),
          unitPriceCents: 6,
          vatRatePercent: 19,
          unit: 'Stk',
        ),
      ],
    );
    await invoices.finalize(companyId: company.id, id: invoice.id);
    expect((await articles.findById(companyId: company.id, id: duebel.id))!.stockQuantity, 97);
  });

  test('Bedarf aus Mindestbestand: günstigster je Stück, Menge in ganzen Packungen', () async {
    await (db.update(db.articles)..where((a) => a.id.equals(duebel.id)))
        .write(const ArticlesCompanion(minimumStock: Value(120), defaultSupplierId: Value(null)));
    final suggestions = await purchaseOrders.suggestFromLowStock(company.id);
    final suggestion = suggestions.bySupplier.single;
    expect(suggestion.supplierId, wuerth.id, reason: '4,8 ct/Stk netto statt 5 ct/Stk');
    final input = suggestion.items.single;
    expect(input.quantity, 3, reason: '120 Stück = 3 Kartons à 50 (aufgerundet)');
    expect((input.orderUnit, input.packQuantity), ('Karton', '50'));
  });

  test('ohne Inhalt bleibt alles 1:1 wie bisher; ungültiger Inhalt abgelehnt', () async {
    final kabel = await articles.create(companyId: company.id, name: 'NYM', unit: 'm', defaultSupplierId: wuerth.id);
    await articles.setSupplierPrice(companyId: company.id, articleId: kabel.id, supplierId: wuerth.id, purchasePriceCents: 90);
    expect((await articles.effectiveSalePrice(companyId: company.id, articleId: kabel.id))!.cents, 90);
    await expectLater(
      articles.setSupplierPrice(
        companyId: company.id,
        articleId: kabel.id,
        supplierId: wuerth.id,
        purchasePriceCents: 90,
        packQuantity: const Value('0'),
      ),
      throwsArgumentError,
    );
  });
}

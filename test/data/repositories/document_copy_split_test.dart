import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkern_core/werkkern_core.dart' show SplitTarget;
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';

/// Dokumentfluss-Nachtrag (Kay 12.12.2026): Kopie als neuen Entwurf und
/// Angebot auf mehrere Nachfolger aufteilen.
void main() {
  late AppDatabase db;
  late InvoiceRepository invoices;
  late String companyId;
  late String customerId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final companies = CompanyRepository(db);
    final company = await companies.create(name: 'Elektro Beckmann');
    await companies.update(company.copyWith(ordersEnabled: true, quotesEnabled: true));
    companyId = company.id;
    customerId = (await CustomerRepository(db).create(companyId: companyId, name: 'Meyer')).id;
  });

  tearDown(() async => db.close());

  InvoiceItemInput item(String description, String quantity, String group, {int price = 1000}) => InvoiceItemInput(
        kind: InvoiceItemKind.article,
        description: description,
        quantity: Decimal.parse(quantity),
        unitPriceCents: price,
        vatRatePercent: 19,
        groupLabel: group,
      );

  Future<Invoice> finalizedQuote() async {
    final draft = await invoices.createDraft(
      companyId: companyId,
      customerId: customerId,
      kind: DocumentKind.quote,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
      items: [item('Kabel', '10', 'Halle A'), item('Leuchte', '4', 'Halle A'), item('Mast', '2', 'Halle B')],
    );
    return (await invoices.finalize(companyId: companyId, id: draft.id))!;
  }

  Map<String, String> qty(List<InvoiceItem> items) => {for (final i in items) i.description: i.quantity};

  test('Kopie: eigener Entwurf ab heute, gewählte Positionen, kein Bezug, Original unverändert', () async {
    final quote = await finalizedQuote();
    final items = await invoices.itemsFor(quote.id);
    final copy = await invoices.copyAsDraft(
      companyId: companyId,
      sourceId: quote.id,
      itemIds: {items[0].id, items[2].id},
    );
    final today = DateTime.now();
    expect((copy.kind, copy.status, copy.invoiceNumber, copy.convertedFromId), (DocumentKind.quote, InvoiceStatus.draft, null, null));
    expect((copy.issueDate.year, copy.issueDate.month, copy.issueDate.day), (today.year, today.month, today.day));
    expect(copy.quoteValidityDays, quote.quoteValidityDays);
    expect(copy.quoteValidUntil, isNull);
    final copied = await invoices.itemsFor(copy.id);
    expect(copied.map((i) => i.description), ['Kabel', 'Mast']);
    expect(copied.every((i) => i.sourceItemId == null), isTrue, reason: 'Kopie ist keine Umwandlung');
    expect(await invoices.allocationFor(companyId: companyId, sourceId: quote.id),
        {for (final i in items) i.id: Decimal.zero}, reason: 'Kopie verteilt nichts');
    await invoices.update(companyId: companyId, id: copy.id, notes: 'geändert');
    expect((await invoices.findById(companyId: companyId, id: quote.id))!.notes, isNull);

    // Auch Entwürfe und Aufträge lassen sich kopieren, Gutschriften nicht.
    final orderDraft = await invoices.createDraft(
      companyId: companyId,
      customerId: customerId,
      kind: DocumentKind.order,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
      items: [item('Kabel', '1', 'A')],
    );
    expect((await invoices.copyAsDraft(companyId: companyId, sourceId: orderDraft.id)).kind, DocumentKind.order);
    await expectLater(
      invoices.copyAsDraft(companyId: companyId, sourceId: quote.id, itemIds: {}),
      throwsArgumentError,
    );
  });

  test('Aufteilen: zwei Aufträge mit Teilmengen und Rückverweis, Rest sichtbar, Doppelung nur bewusst', () async {
    final quote = await finalizedQuote();
    final items = await invoices.itemsFor(quote.id);
    final [kabel, leuchte, mast] = items;
    final created = await invoices.splitDocument(
      companyId: companyId,
      sourceId: quote.id,
      targets: [
        SplitTarget(kind: 'order', quantities: {kabel.id: Decimal.parse('6'), leuchte.id: Decimal.parse('4')}),
        SplitTarget(kind: 'order', quantities: {kabel.id: Decimal.parse('3'), mast.id: Decimal.parse('2')}),
      ],
    );
    expect(created.map((d) => (d.kind, d.status, d.convertedFromId)), [
      (DocumentKind.order, InvoiceStatus.draft, quote.id),
      (DocumentKind.order, InvoiceStatus.draft, quote.id),
    ]);
    final first = await invoices.itemsFor(created[0].id);
    expect(qty(first), {'Kabel': '6', 'Leuchte': '4'});
    expect(first.map((i) => i.groupLabel), ['Halle A', 'Halle A']);
    expect(first.every((i) => !i.sourceReused), isTrue);
    expect(qty(await invoices.itemsFor(created[1].id)), {'Kabel': '3', 'Mast': '2'});
    expect(await invoices.listConvertedFrom(quote.id), hasLength(2));

    var allocated = await invoices.allocationFor(companyId: companyId, sourceId: quote.id);
    expect(allocated, {kabel.id: Decimal.parse('9'), leuchte.id: Decimal.parse('4'), mast.id: Decimal.parse('2')});

    // Ein geänderter Nachfolger zählt weiter über seine Herkunft.
    await invoices.update(
      companyId: companyId,
      id: created[0].id,
      items: [
        for (final i in first)
          InvoiceItemInput(
            id: i.id,
            kind: i.kind,
            description: '${i.description} (geändert)',
            quantity: Decimal.parse(i.quantity),
            unitPriceCents: i.unitPriceCents + 1,
            vatRatePercent: i.vatRatePercent,
            groupLabel: i.groupLabel,
          ),
      ],
    );
    allocated = await invoices.allocationFor(companyId: companyId, sourceId: quote.id);
    expect(allocated[kabel.id], Decimal.parse('9'));

    // Mehr als der Rest (1 Kabel) nur bewusst; abgelehnt entsteht nichts.
    final over = [SplitTarget(kind: 'invoice', quantities: {kabel.id: Decimal.parse('2')})];
    await expectLater(
      invoices.splitDocument(companyId: companyId, sourceId: quote.id, targets: over),
      throwsArgumentError,
    );
    expect(await invoices.listConvertedFrom(quote.id), hasLength(2), reason: 'kein halber Stand');
    final reused = await invoices.splitDocument(companyId: companyId, sourceId: quote.id, targets: over, reuse: true);
    expect((await invoices.itemsFor(reused.single.id)).single.sourceReused, isTrue);
    expect(reused.single.kind, DocumentKind.invoice);

    // Das Angebot selbst bleibt unverändert und gesperrt.
    expect(await invoices.isEditable((await invoices.findById(companyId: companyId, id: quote.id))!), isFalse);
    expect(qty(await invoices.itemsFor(quote.id)), {'Kabel': '10', 'Leuchte': '4', 'Mast': '2'});
  });

  test('Aufteilen nach bisheriger Umwandlung: der bestehende Auftrag zählt, auch ohne Herkunft', () async {
    final quote = await finalizedQuote();
    final order = await invoices.convertTo(companyId: companyId, sourceId: quote.id, targetKind: DocumentKind.order);
    final [kabel, leuchte, mast] = await invoices.itemsFor(quote.id);
    expect((await invoices.itemsFor(order.id)).map((i) => i.sourceItemId), [kabel.id, leuchte.id, mast.id]);
    // Altbestand simulieren: Umwandlung vor dem 12.12.2026, ohne Herkunft.
    await (db.update(db.invoiceItems)..where((i) => i.invoiceId.equals(order.id)))
        .write(const InvoiceItemsCompanion(sourceItemId: Value(null)));
    expect(await invoices.allocationFor(companyId: companyId, sourceId: quote.id),
        {kabel.id: Decimal.parse('10'), leuchte.id: Decimal.parse('4'), mast.id: Decimal.parse('2')});
    await expectLater(
      invoices.splitDocument(
        companyId: companyId,
        sourceId: quote.id,
        targets: [SplitTarget(kind: 'order', quantities: {mast.id: Decimal.one})],
      ),
      throwsArgumentError,
    );
  });

  test('Aufteilen: nur finalisierte Angebote der eigenen Firma, keine anderen Arten', () async {
    final quote = await finalizedQuote();
    final [kabel, ..._] = await invoices.itemsFor(quote.id);
    final other = await CompanyRepository(db).create(name: 'Fremd');
    final target = [SplitTarget(kind: 'order', quantities: {kabel.id: Decimal.one})];
    await expectLater(invoices.splitDocument(companyId: other.id, sourceId: quote.id, targets: target), throwsStateError);
    await expectLater(
      invoices.splitDocument(
          companyId: companyId,
          sourceId: quote.id,
          targets: [SplitTarget(kind: 'deliveryNote', quantities: {kabel.id: Decimal.one})]),
      throwsArgumentError,
    );
    final draft = await invoices.createDraft(
      companyId: companyId,
      customerId: customerId,
      kind: DocumentKind.quote,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
      items: [item('Kabel', '1', 'A')],
    );
    final draftItem = (await invoices.itemsFor(draft.id)).single;
    await expectLater(
      invoices.splitDocument(
          companyId: companyId,
          sourceId: draft.id,
          targets: [SplitTarget(kind: 'order', quantities: {draftItem.id: Decimal.one})]),
      throwsStateError,
    );
  });
}

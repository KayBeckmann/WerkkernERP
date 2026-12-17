import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/staff_role_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';

/// C3.2 Festpreis-Kennzeichen + Materialabschlagsrechnung (Nachtrag
/// 2026-10-20, Kay-Entscheidung auf Rückfrage: "Fester Schalter je
/// Auftrag" + "Bestehende Abschlagsrechnung wiederverwenden").
void main() {
  late AppDatabase db;
  late CompanyRepository companies;
  late CustomerRepository customers;
  late InvoiceRepository invoices;
  late TimeEntryRepository timeEntries;

  setUp(() {
    db = AppDatabase.forTesting(
      NativeDatabase.memory(setup: (rawDb) => rawDb.execute('PRAGMA foreign_keys = ON;')),
    );
    companies = CompanyRepository(db);
    customers = CustomerRepository(db);
    invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    timeEntries = TimeEntryRepository(db);
  });

  tearDown(() async => db.close());

  /// Offener Auftrag — Zeiten werden gebucht, solange er noch nicht
  /// finalisiert ist (C3-Nachtrag, Kay 08.12.2026).
  Future<Invoice> orderDraft(
    String companyId,
    String customerId, {
    required bool isFixedPrice,
    String hoursQuantity = '10',
  }) =>
      invoices.createDraft(
      companyId: companyId,
      customerId: customerId,
      kind: DocumentKind.order,
      issueDate: DateTime.now(),
      serviceDate: DateTime.now(),
      isFixedPrice: isFixedPrice,
      items: [
        InvoiceItemInput(
          kind: InvoiceItemKind.hours,
          description: 'Montagearbeiten',
          quantity: Decimal.parse(hoursQuantity),
          unitPriceCents: 6000,
          vatRatePercent: 19,
          unit: 'h',
        ),
        InvoiceItemInput(
          kind: InvoiceItemKind.article,
          description: 'Steckdose',
          quantity: Decimal.parse('5'),
          unitPriceCents: 250,
          vatRatePercent: 19,
        ),
      ],
    );

  Future<Invoice> finalizedOrder(
    String companyId,
    String customerId, {
    required bool isFixedPrice,
    String hoursQuantity = '10',
  }) async {
    final draft = await orderDraft(companyId, customerId, isFixedPrice: isFixedPrice, hoursQuantity: hoursQuantity);
    return (await invoices.finalize(companyId: companyId, id: draft.id))!;
  }

  group('Festpreis vs. Zeit-und-Material beim Umwandeln Auftrag->Rechnung', () {
    test(
      'Festpreis vereinbart: convertTo() übernimmt die geplante (Angebots-)Menge unverändert, '
      'auch wenn abweichend gebuchte Ist-Stunden existieren',
      () async {
        final company = await companies.create(name: 'Elektro Beckmann');
        await companies.update(company.copyWith(ordersEnabled: true, timeTrackingEnabled: true));
        final customer = await customers.create(companyId: company.id, name: 'Kunde');
        final draft = await orderDraft(company.id, customer.id, isFixedPrice: true, hoursQuantity: '10');
        await timeEntries.create(
          companyId: company.id,
          date: DateTime.now(),
          hours: 7,
          invoiceId: draft.id,
        );
        final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;

        final invoiceDraft = await invoices.convertTo(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
        );
        final items = await invoices.itemsFor(invoiceDraft.id);
        final hoursItem = items.singleWhere((i) => i.kind == InvoiceItemKind.hours);
        expect(hoursItem.quantity, '10', reason: 'Festpreis -> geplante Menge bleibt unverändert');
      },
    );

    test(
      'Kein Festpreis: standardmäßig bleiben die geplanten Stunden in ihren Gruppen; die gebuchten '
      'Ist-Stunden werden nur auf Wunsch übernommen (Kay 17.12.2026)',
      () async {
        final company = await companies.create(name: 'Elektro Beckmann');
        await companies.update(company.copyWith(ordersEnabled: true, timeTrackingEnabled: true));
        final customer = await customers.create(companyId: company.id, name: 'Kunde');
        InvoiceItemInput hours(String group, String qty) => InvoiceItemInput(
              kind: InvoiceItemKind.hours,
              description: 'Montage $group',
              quantity: Decimal.parse(qty),
              unitPriceCents: 6000,
              vatRatePercent: 19,
              unit: 'h',
              groupLabel: group,
            );
        final draft = await invoices.createDraft(
          companyId: company.id,
          customerId: customer.id,
          kind: DocumentKind.order,
          issueDate: DateTime(2026, 12, 1),
          serviceDate: DateTime(2026, 12, 1),
          items: [
            hours('Halle A', '6'),
            InvoiceItemInput(
              kind: InvoiceItemKind.article,
              description: 'Kabel',
              quantity: Decimal.one,
              unitPriceCents: 1000,
              vatRatePercent: 19,
              groupLabel: 'Halle A',
            ),
            hours('Halle B', '4'),
          ],
        );
        await timeEntries.create(companyId: company.id, date: DateTime.now(), hours: 3, invoiceId: draft.id);
        await timeEntries.create(companyId: company.id, date: DateTime.now(), hours: 4.5, invoiceId: draft.id);
        final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;

        final standard = await invoices.convertTo(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
        );
        expect(
          [for (final i in await invoices.itemsFor(standard.id)) '${i.groupLabel}:${i.description}:${i.quantity}'],
          ['Halle A:Montage Halle A:6', 'Halle A:Kabel:1', 'Halle B:Montage Halle B:4'],
          reason: 'Alles übernommen, Stunden-Gruppen bleiben erhalten',
        );

        final preview = await invoices.bookedHoursPreview(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
        );
        expect([for (final l in preview) (l.selectionKey, l.hours.toString())], [('', '7.5')]);

        // Nach Ist abrechnen: geplante Stunden abwählen, Ist-Stunden wählen.
        final items = await invoices.itemsFor(order.id);
        final ist = await invoices.convertTo(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
          itemIds: {for (final i in items) if (i.kind != InvoiceItemKind.hours) i.id},
          bookedHourRoles: {''},
        );
        final istItems = await invoices.itemsFor(ist.id);
        expect(istItems.where((i) => i.kind == InvoiceItemKind.hours).single.quantity, '7.5');
        expect(istItems.where((i) => i.kind == InvoiceItemKind.article), hasLength(1));
      },
    );

    test(
      'C3.4: Ist-Stunden je Rolle — Preis aus Auftrags-Position der Rolle, sonst Verrechnungssatz; '
      'ohne Rolle eigene Position; Rolle bleibt an der Position',
      () async {
        final company = await companies.create(name: 'Elektro Beckmann');
        await companies.update(company.copyWith(ordersEnabled: true, timeTrackingEnabled: true));
        final customer = await customers.create(companyId: company.id, name: 'Kunde');
        final roles = StaffRoleRepository(db);
        final monteur = await roles.create(companyId: company.id, name: 'Monteur', hourlyBillingRateCents: 6500);
        final meister = await roles.create(
          companyId: company.id,
          name: 'Meister',
          hourlyCostRateCents: 5000,
          hourlyBillingRateCents: 8500,
        );
        final draft = await invoices.createDraft(
          companyId: company.id,
          customerId: customer.id,
          kind: DocumentKind.order,
          issueDate: DateTime.now(),
          serviceDate: DateTime.now(),
          items: [
            InvoiceItemInput(
              kind: InvoiceItemKind.hours,
              description: 'Monteur',
              quantity: Decimal.parse('6'),
              unitPriceCents: 6000, // angeboten, abweichend vom Satz
              vatRatePercent: 19,
              unit: 'h',
              staffRoleId: monteur.id,
            ),
          ],
        );
        for (final (hours, roleId) in [(4.0, monteur.id), (3.5, monteur.id), (2.0, meister.id)]) {
          await timeEntries.create(
            companyId: company.id,
            date: DateTime.now(),
            hours: hours,
            staffRoleId: roleId,
            invoiceId: draft.id,
          );
        }
        final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;
        expect((await invoices.itemsFor(order.id)).single.staffRoleId, monteur.id);
        // Altbestand ohne Rolle (vor C3.4 gebucht).
        await db.into(db.timeEntries).insert(TimeEntriesCompanion.insert(
              id: 'alt-ohne-rolle',
              companyId: company.id,
              date: DateTime.now(),
              hours: 1,
              invoiceId: Value(order.id),
              createdAt: DateTime.now(),
            ));

        // Nach Ist: geplante Position abgewählt, alle Ist-Rollen gewählt.
        final preview = await invoices.bookedHoursPreview(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
        );
        final invoiceDraft = await invoices.convertTo(
          companyId: company.id,
          sourceId: order.id,
          targetKind: DocumentKind.invoice,
          timeEntryRepository: timeEntries,
          itemIds: const {},
          bookedHourRoles: {for (final l in preview) l.selectionKey},
        );
        final items = await invoices.itemsFor(invoiceDraft.id);
        expect(items.map((i) => (i.staffRoleId, i.quantity, i.unitPriceCents)), [
          (monteur.id, '7.5', 6000),
          (meister.id, '2', 8500),
          (null, '1', 6000),
        ]);
        expect(items.first.description, 'Monteur – geleistete Stunden (Ist-Zeit)');
        expect(items[1].unit, 'h');
        expect((await invoices.totalsFor(invoiceDraft.id)).totalGross.cents, 80920); // 680 € netto + 19 %
      },
    );

    test('Ohne timeEntryRepository verhält sich convertTo() wie bisher (reine Kopie)', () async {
      final company = await companies.create(name: 'Elektro Beckmann');
      await companies.update(company.copyWith(ordersEnabled: true));
      final customer = await customers.create(companyId: company.id, name: 'Kunde');
      final order = await finalizedOrder(company.id, customer.id, isFixedPrice: false);

      final invoiceDraft = await invoices.convertTo(
        companyId: company.id,
        sourceId: order.id,
        targetKind: DocumentKind.invoice,
      );
      final hoursItem =
          (await invoices.itemsFor(invoiceDraft.id)).singleWhere((i) => i.kind == InvoiceItemKind.hours);
      expect(hoursItem.quantity, '10', reason: 'Ohne Zeiterfassungs-Modul keine Ersetzung');
    });

    test('isFixedPrice wandert beim Umwandeln mit, wie projectId', () async {
      final company = await companies.create(name: 'Elektro Beckmann');
      await companies.update(company.copyWith(ordersEnabled: true, deliveryNotesEnabled: true));
      final customer = await customers.create(companyId: company.id, name: 'Kunde');
      final order = await finalizedOrder(company.id, customer.id, isFixedPrice: true);

      final deliveryNoteDraft = await invoices.convertTo(
        companyId: company.id,
        sourceId: order.id,
        targetKind: DocumentKind.deliveryNote,
      );
      expect(deliveryNoteDraft.isFixedPrice, isTrue);
    });
  });

  group('createMaterialAdvanceDraft()', () {
    test(
      'übernimmt alle Artikel und ausgewählte Freitexte als Abschlagsrechnung, lässt Stunden '
      'und nicht ausgewählte Freitexte weg',
      () async {
        final company = await companies.create(name: 'Elektro Beckmann');
        await companies.update(company.copyWith(ordersEnabled: true, advancePaymentInvoicesEnabled: true));
        final customer = await customers.create(companyId: company.id, name: 'Kunde');

        final draft = await invoices.createDraft(
          companyId: company.id,
          customerId: customer.id,
          kind: DocumentKind.order,
          issueDate: DateTime.now(),
          serviceDate: DateTime.now(),
          items: [
            InvoiceItemInput(
              kind: InvoiceItemKind.article,
              description: 'Steckdose',
              quantity: Decimal.parse('5'),
              unitPriceCents: 250,
              vatRatePercent: 19,
            ),
            InvoiceItemInput(
              kind: InvoiceItemKind.text,
              description: 'Sonderanfertigung Schaltschrank',
              quantity: Decimal.one,
              unitPriceCents: 50000,
              vatRatePercent: 19,
            ),
            InvoiceItemInput(
              kind: InvoiceItemKind.text,
              description: 'Anfahrtspauschale',
              quantity: Decimal.one,
              unitPriceCents: 3000,
              vatRatePercent: 19,
            ),
            InvoiceItemInput(
              kind: InvoiceItemKind.hours,
              description: 'Montage',
              quantity: Decimal.parse('8'),
              unitPriceCents: 6000,
              vatRatePercent: 19,
            ),
          ],
        );
        final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;
        final sourceItems = await invoices.itemsFor(order.id);
        final schaltschrankId =
            sourceItems.singleWhere((i) => i.description == 'Sonderanfertigung Schaltschrank').id;

        final advance = await invoices.createMaterialAdvanceDraft(
          companyId: company.id,
          sourceOrderId: order.id,
          includeAllArticles: true,
          selectedFreetextItemIds: {schaltschrankId},
        );

        expect(advance.kind, DocumentKind.invoice);
        expect(advance.isAdvancePayment, isTrue);
        expect(advance.convertedFromId, order.id);

        final items = await invoices.itemsFor(advance.id);
        expect(items, hasLength(2));
        expect(items.any((i) => i.description == 'Steckdose'), isTrue);
        expect(items.any((i) => i.description == 'Sonderanfertigung Schaltschrank'), isTrue);
        expect(items.any((i) => i.description == 'Anfahrtspauschale'), isFalse);
        expect(items.any((i) => i.kind == InvoiceItemKind.hours), isFalse);
      },
    );

    test('wirft ArgumentError, wenn keine Position ausgewählt wurde', () async {
      final company = await companies.create(name: 'Elektro Beckmann');
      await companies.update(company.copyWith(ordersEnabled: true));
      final customer = await customers.create(companyId: company.id, name: 'Kunde');
      final draft = await invoices.createDraft(
        companyId: company.id,
        customerId: customer.id,
        kind: DocumentKind.order,
        issueDate: DateTime.now(),
        serviceDate: DateTime.now(),
        items: [
          InvoiceItemInput(
            kind: InvoiceItemKind.text,
            description: 'Freitext',
            quantity: Decimal.one,
            unitPriceCents: 1000,
            vatRatePercent: 19,
          ),
        ],
      );
      final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;

      expect(
        () => invoices.createMaterialAdvanceDraft(companyId: company.id, sourceOrderId: order.id),
        throwsArgumentError,
      );
    });

    test('wirft ArgumentError für einen falschen Dokumenttyp (kein Auftrag)', () async {
      final company = await companies.create(name: 'Elektro Beckmann');
      final customer = await customers.create(companyId: company.id, name: 'Kunde');
      final invoiceDraft = await invoices.createDraft(
        companyId: company.id,
        customerId: customer.id,
        kind: DocumentKind.invoice,
        issueDate: DateTime.now(),
        serviceDate: DateTime.now(),
      );

      expect(
        () => invoices.createMaterialAdvanceDraft(
          companyId: company.id,
          sourceOrderId: invoiceDraft.id,
          includeAllArticles: true,
        ),
        throwsArgumentError,
        reason: 'kind == invoice ist kein Auftrag',
      );
    });

    test('wirft StateError für einen noch nicht finalisierten Auftrag', () async {
      final company = await companies.create(name: 'Elektro Beckmann');
      await companies.update(company.copyWith(ordersEnabled: true));
      final customer = await customers.create(companyId: company.id, name: 'Kunde');
      final orderDraft = await invoices.createDraft(
        companyId: company.id,
        customerId: customer.id,
        kind: DocumentKind.order,
        issueDate: DateTime.now(),
        serviceDate: DateTime.now(),
      );

      expect(
        () => invoices.createMaterialAdvanceDraft(
          companyId: company.id,
          sourceOrderId: orderDraft.id,
          includeAllArticles: true,
        ),
        throwsStateError,
      );
    });
  });
}

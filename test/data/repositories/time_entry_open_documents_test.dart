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
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';

/// C3-Nachtrag (Kay 08.12.2026): neu gebucht wird nur auf offene
/// Aufträge und Rechnungen der Firma; bestehende Buchungen an inzwischen
/// finalisierten Vorgängen bleiben erhalten.
void main() {
  late AppDatabase db;
  late InvoiceRepository invoices;
  late TimeEntryRepository timeEntries;
  late String companyId;
  late String customerId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    timeEntries = TimeEntryRepository(db);
    final companies = CompanyRepository(db);
    final company = await companies.create(name: 'Elektro Beckmann');
    await companies.update(company.copyWith(ordersEnabled: true, quotesEnabled: true, timeTrackingEnabled: true));
    companyId = company.id;
    customerId = (await CustomerRepository(db).create(companyId: companyId, name: 'Meyer')).id;
  });

  tearDown(() async => db.close());

  Future<Invoice> draft(DocumentKind kind, {String? company, String? customer}) => invoices.createDraft(
        companyId: company ?? companyId,
        customerId: customer ?? customerId,
        kind: kind,
        issueDate: DateTime(2026, 12, 8),
        serviceDate: DateTime(2026, 12, 8),
        items: [
          InvoiceItemInput(
            kind: InvoiceItemKind.hours,
            description: 'Montage',
            quantity: Decimal.fromInt(4),
            unitPriceCents: 6000,
            vatRatePercent: 19,
            unit: 'h',
          ),
        ],
      );

  Future<TimeEntry> book(String invoiceId) =>
      timeEntries.create(companyId: companyId, date: DateTime(2026, 12, 8), hours: 2, invoiceId: invoiceId);

  test('offener Auftrag und offene Rechnung sind buchbar, Angebot nicht', () async {
    final order = await draft(DocumentKind.order);
    final invoice = await draft(DocumentKind.invoice);
    final quote = await draft(DocumentKind.quote);
    expect((await book(order.id)).invoiceId, order.id);
    expect((await book(invoice.id)).invoiceId, invoice.id);
    expect(TimeEntryRepository.isBookableDocument(quote), isFalse);
    expect(() => book(quote.id), throwsArgumentError);
  });

  test('Dokument einer fremden Firma ist nicht buchbar', () async {
    final other = await CompanyRepository(db).create(name: 'Fremd');
    final otherCustomer = await CustomerRepository(db).create(companyId: other.id, name: 'X');
    final foreign = await draft(DocumentKind.order, company: other.id, customer: otherCustomer.id);
    expect(() => book(foreign.id), throwsArgumentError);
  });

  test('nach dem Finalisieren: keine neuen Buchungen, bestehende bleiben und lassen sich ändern', () async {
    final order = await draft(DocumentKind.order);
    final entry = await book(order.id);
    final finalized = (await invoices.finalize(companyId: companyId, id: order.id))!;
    expect(TimeEntryRepository.isBookableDocument(finalized), isFalse);

    // Veraltete Auswahl: Status wird beim Speichern erneut geprüft.
    expect(() => book(order.id), throwsStateError);

    final edited = await timeEntries.update(
      companyId: companyId,
      id: entry.id,
      hours: 3,
      invoiceId: Value(order.id),
      note: const Value('nachgetragen'),
    );
    expect((edited!.invoiceId, edited.hours), (order.id, 3.0));
    expect(await timeEntries.listForInvoice(order.id), hasLength(1));

    // Eine andere Buchung lässt sich nicht auf den finalisierten Auftrag umhängen.
    final open = await draft(DocumentKind.invoice);
    final other = await book(open.id);
    expect(
      () => timeEntries.update(companyId: companyId, id: other.id, invoiceId: Value(order.id)),
      throwsStateError,
    );
  });
}

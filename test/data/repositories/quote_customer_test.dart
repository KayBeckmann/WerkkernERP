import 'dart:io';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/pdf_archive_repository.dart';
import 'package:werkkernerp/pdf/invoice_pdf_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late InvoiceRepository repo;
  late Company company;
  late Customer old;
  late Customer target;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (d) => d.execute('PRAGMA foreign_keys = ON')));
    repo = InvoiceRepository(db, NumberSequenceRepository(db));
    company = await CompanyRepository(db).create(name: 'Firma');
    old = await CustomerRepository(
      db,
    ).create(companyId: company.id, name: 'Falscher Kunde', address: 'Altstrasse 1', vatId: 'DE123');
    target = await CustomerRepository(
      db,
    ).create(companyId: company.id, name: 'Richtiger Kunde', address: 'Neustrasse 2');
  });
  tearDown(() => db.close());
  Future<Invoice> quote({DocumentKind kind = DocumentKind.quote, bool finalize = true}) async {
    final contacts = await CustomerContactRepository(db).replaceForCustomer(
      companyId: company.id,
      customerId: old.id,
      contacts: [(id: null, name: 'Alter Kontakt', role: null, email: 'alt@example.org', phone: null, siteId: null)],
    );
    final d = await repo.createDraft(
      contactId: contacts.single.id,
      companyId: company.id,
      customerId: old.id,
      kind: kind,
      issueDate: DateTime(2026, 11, 29),
      serviceDate: DateTime(2026, 12, 1),
      notes: 'Vereinbarte Konditionen',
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
    return finalize ? (await repo.finalize(companyId: company.id, id: d.id))! : d;
  }

  test('Kundenwechsel erneuert Snapshot/PDF, erhält Nummer/Frist/Positionen und Archiv', () async {
    final q = await quote();
    expect(q.contactId, isNotNull);
    final beforeItems = await repo.itemsFor(q.id);
    final archive = PdfArchiveRepository(db);
    final artifact = await archive.storeGenerated(
      companyId: company.id,
      sourceType: PdfArchiveSource.customerDocument,
      sourceId: q.id,
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    final changed = await repo.changeQuoteCustomer(companyId: company.id, id: q.id, customerId: target.id);
    expect(changed.customerId, target.id);
    expect(changed.customerSnapshotName, target.name);
    expect(changed.customerSnapshotAddress, target.address);
    expect(changed.customerSnapshotVatId, isNull);
    expect(changed.contactId, isNull);
    expect(changed.invoiceNumber, q.invoiceNumber);
    expect(changed.status, q.status);
    expect(changed.finalizedAt, q.finalizedAt);
    expect(changed.quoteValidUntil, q.quoteValidUntil);
    expect(changed.quoteValidFrom, q.quoteValidFrom);
    expect(changed.notes, q.notes);
    expect(changed.companySnapshotName, q.companySnapshotName);
    expect(await repo.itemsFor(q.id), beforeItems);
    expect(await archive.readBytes(companyId: company.id, artifactId: artifact.id), [1, 2, 3]);
    if ((await Process.run('which', ['pdftotext'])).exitCode == 0) {
      final dir = await Directory.systemTemp.createTemp('quote-customer-');
      try {
        final file = File('${dir.path}/quote.pdf');
        await file.writeAsBytes(await buildInvoicePdf(invoice: changed, items: beforeItems, company: company));
        final text = (await Process.run('pdftotext', [file.path, '-'])).stdout as String;
        expect(text, contains('Richtiger Kunde'));
        expect(text, contains('Neustrasse 2'));
        expect(text, isNot(contains('Falscher Kunde')));
      } finally {
        await dir.delete(recursive: true);
      }
    }
    final order = await repo.convertTo(companyId: company.id, sourceId: q.id, targetKind: DocumentKind.order);
    expect(order.customerId, target.id);
    await expectLater(repo.changeQuoteCustomer(companyId: company.id, id: q.id, customerId: old.id), throwsStateError);
  });
  test('Entwurf, Rechnung, Auftrag und fremde Firma werden nicht verändert', () async {
    for (final kind in [DocumentKind.quote, DocumentKind.invoice, DocumentKind.order]) {
      final d = await quote(kind: kind, finalize: kind != DocumentKind.quote);
      await expectLater(
        repo.changeQuoteCustomer(companyId: company.id, id: d.id, customerId: target.id),
        throwsStateError,
      );
      expect((await repo.findById(companyId: company.id, id: d.id))!.customerId, old.id);
    }
    final other = await CompanyRepository(db).create(name: 'Fremde Firma');
    final foreign = await CustomerRepository(db).create(companyId: other.id, name: 'Fremd');
    final q = await quote();
    await expectLater(
      repo.changeQuoteCustomer(companyId: company.id, id: q.id, customerId: foreign.id),
      throwsStateError,
    );
    await expectLater(
      repo.changeQuoteCustomer(companyId: other.id, id: q.id, customerId: foreign.id),
      throwsStateError,
    );
    expect((await repo.findById(companyId: company.id, id: q.id))!.customerId, old.id);
  });
}

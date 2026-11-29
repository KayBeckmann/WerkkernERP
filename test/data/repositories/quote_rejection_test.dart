import 'dart:io';
import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';

void main() {
  test('Migration 46→47 erhält Angebot; Ablehnung bleibt beim Neustart, Wiederöffnung erlaubt Umwandlung', () async {
    final dir = await Directory.systemTemp.createTemp('quote-rejection-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/data.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    final company = await CompanyRepository(db).create(name: 'Firma');
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Kunde');
    var repo = InvoiceRepository(db, NumberSequenceRepository(db));
    final draft = await repo.createDraft(
      companyId: company.id,
      customerId: customer.id,
      kind: DocumentKind.quote,
      issueDate: DateTime(2026, 11, 1),
      serviceDate: DateTime(2026, 11, 1),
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
    final quote = (await repo.finalize(companyId: company.id, id: draft.id))!;
    await db.customStatement('ALTER TABLE invoices DROP COLUMN quote_rejected');
    await db.customStatement('PRAGMA user_version = 46');
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    repo = InvoiceRepository(db, NumberSequenceRepository(db));
    expect((await repo.findById(companyId: company.id, id: quote.id))!.quoteRejected, isFalse);
    final rejected = await repo.setQuoteRejected(companyId: company.id, id: quote.id, rejected: true);
    expect(rejected.invoiceNumber, quote.invoiceNumber);
    expect(rejected.quoteValidUntil, quote.quoteValidUntil);
    await expectLater(
      repo.convertTo(companyId: company.id, sourceId: quote.id, targetKind: DocumentKind.order),
      throwsStateError,
    );
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    repo = InvoiceRepository(db, NumberSequenceRepository(db));
    expect((await repo.findById(companyId: company.id, id: quote.id))!.quoteRejected, isTrue);
    await expectLater(repo.setQuoteRejected(companyId: 'fremd', id: quote.id, rejected: false), throwsStateError);
    await repo.setQuoteRejected(companyId: company.id, id: quote.id, rejected: false);
    await repo.convertTo(companyId: company.id, sourceId: quote.id, targetKind: DocumentKind.order);
    await expectLater(repo.setQuoteRejected(companyId: company.id, id: quote.id, rejected: true), throwsStateError);
  });
}

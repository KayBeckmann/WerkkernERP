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

/// A5/C15-Nachtrag: Der Beleg friert die Anschrift aus Straße/PLZ/Ort
/// ein, nicht einen abweichenden alten Freitext.
void main() {
  test('Schnappschuss nutzt die strukturierte Firmenanschrift', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    addTearDown(db.close);
    final companies = CompanyRepository(db);
    var company = await companies.create(name: 'Elektro Beckmann');
    company = company.copyWith(
      address: const Value('Veraltet 9\n10115 Berlin'),
      street: const Value('Musterstraße 1'),
      postalCode: const Value('23966'),
      city: const Value('Wismar'),
    );
    await companies.update(company);
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: customer.id,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      items: [
        InvoiceItemInput(
          kind: InvoiceItemKind.text,
          description: 'Prüfung',
          quantity: Decimal.one,
          unitPriceCents: 1000,
          vatRatePercent: 19,
        ),
      ],
    );
    final finalized = (await invoices.finalize(companyId: company.id, id: draft.id))!;
    expect(finalized.companySnapshotAddress, 'Musterstraße 1\n23966 Wismar');
  });
}

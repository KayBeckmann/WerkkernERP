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

/// Leistungszeitraum und änderbares Belegdatum offline (Kay, 02.12.2026).
void main() {
  late AppDatabase db;
  late InvoiceRepository invoices;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (raw) => raw.execute('PRAGMA foreign_keys = ON;')));
    invoices = InvoiceRepository(db, NumberSequenceRepository(db));
  });
  tearDown(() => db.close());

  test('Zeitraum speichern, Belegdatum ändern, zurück auf Datum, Umwandlung übernimmt', () async {
    final company = await CompanyRepository(db).create(name: 'Firma');
    await CompanyRepository(db).update(company.copyWith(ordersEnabled: true));
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Kunde');
    final item = InvoiceItemInput(
      kind: InvoiceItemKind.text,
      description: 'Montage',
      quantity: Decimal.one,
      unitPriceCents: 10000,
      vatRatePercent: 19,
    );
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: customer.id,
      kind: DocumentKind.order,
      issueDate: DateTime(2026, 12, 2),
      serviceDate: DateTime(2026, 12, 1),
      serviceDateEnd: DateTime(2026, 12, 5),
      items: [item],
    );
    expect(draft.serviceDateEnd, DateTime(2026, 12, 5));

    final changed = await invoices.update(
      companyId: company.id,
      id: draft.id,
      issueDate: DateTime(2026, 12, 3),
      serviceDateEnd: const Value(null),
      items: [item],
    );
    expect(changed!.issueDate, DateTime(2026, 12, 3));
    expect(changed.serviceDateEnd, isNull);

    await invoices.update(companyId: company.id, id: draft.id, serviceDateEnd: Value(DateTime(2026, 12, 4)), items: [item]);
    final order = await invoices.finalize(companyId: company.id, id: draft.id);
    final invoice = await invoices.convertTo(companyId: company.id, sourceId: order!.id, targetKind: DocumentKind.invoice);
    expect(invoice.serviceDate, DateTime(2026, 12, 1));
    expect(invoice.serviceDateEnd, DateTime(2026, 12, 4));
  });
}

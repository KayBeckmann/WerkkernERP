import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkern_client/werkkern_client.dart';
import 'package:werkkern_core/werkkern_core.dart' show SplitTarget;
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/migration/migration_package_builder.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';

import '../ui/online/online_test_server.dart';

/// Dokumentfluss-Nachtrag (Kay 12.12.2026): Herkunft der Positionen
/// übersteht den Umzug offline → online; der Verteilungsstand eines
/// aufgeteilten Angebots ist danach online derselbe.
void main() {
  test('Umzug: aufgeteiltes Angebot behält Verteilungsstand und Markierung', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    addTearDown(db.close);
    final companies = CompanyRepository(db);
    final created = await companies.create(name: 'Elektro Kay GmbH');
    await companies.update(created.copyWith(ordersEnabled: true, quotesEnabled: true));
    final customer = await CustomerRepository(db).create(companyId: created.id, name: 'Meyer');
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    InvoiceItemInput item(String d, String q) =>
        InvoiceItemInput(kind: InvoiceItemKind.article, description: d, quantity: Decimal.parse(q), unitPriceCents: 1000, vatRatePercent: 19);
    final draft = await invoices.createDraft(
      companyId: created.id,
      customerId: customer.id,
      kind: DocumentKind.quote,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
      items: [item('Kabel', '10'), item('Mast', '2')],
    );
    final quote = (await invoices.finalize(companyId: created.id, id: draft.id))!;
    final [kabel, mast] = await invoices.itemsFor(quote.id);
    await invoices.splitDocument(companyId: created.id, sourceId: quote.id, targets: [
      SplitTarget(kind: 'order', quantities: {kabel.id: Decimal.parse('6')}),
      SplitTarget(kind: 'order', quantities: {mast.id: Decimal.parse('3')}),
    ], reuse: true);

    final package = await MigrationPackageBuilder(db).build(created.id);
    final server = OnlineTestServer();
    final client = server.client()
      ..token = await server.seedCompany(
        email: 'kay@example.com',
        companyName: 'Elektro Kay GmbH',
        permissions: ['customers.read', 'invoices.read', 'invoices.write'],
      );
    final result = await client.importCompany(package, roleAssignments: const {});
    expect(result.errors, isEmpty);

    final online = (await client.documents()).firstWhere((d) => d.number == quote.invoiceNumber);
    final onlineQuote = await client.document(online.id);
    final allocation = await client.documentAllocation(online.id);
    expect({for (final i in onlineQuote.items) i.description: allocation[i.id]}, {'Kabel': '6', 'Mast': '3'});
    final orders = [for (final c in onlineQuote.convertedTo) await client.document(c.id)];
    final mastLine = orders.expand((o) => o.items).firstWhere((i) => i.description == 'Mast');
    expect(mastLine.sourceReused, isTrue);
  });
}

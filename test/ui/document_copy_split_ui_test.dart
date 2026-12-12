import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// Dokumentfluss-Nachtrag (Kay 12.12.2026), offline: Angebot mit Gruppen
/// A/B in zwei Auftragsentwürfe aufteilen und als neuen Entwurf kopieren.
void main() {
  testWidgets('Angebot aufteilen (Gruppe B in Nachfolger 2) und kopieren', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    late String quoteId;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(ordersEnabled: true, quotesEnabled: true));
      final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
      final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
      InvoiceItemInput item(String d, String q, String g) => InvoiceItemInput(
          kind: InvoiceItemKind.article, description: d, quantity: Decimal.parse(q), unitPriceCents: 1000, vatRatePercent: 19, groupLabel: g);
      final draft = await invoices.createDraft(
        companyId: company.id,
        customerId: customer.id,
        kind: DocumentKind.quote,
        issueDate: DateTime(2026, 12, 1),
        serviceDate: DateTime(2026, 12, 1),
        items: [item('Kabel Halle A', '10', 'Halle A'), item('Mast Halle B', '2', 'Halle B')],
      );
      quoteId = (await invoices.finalize(companyId: company.id, id: draft.id))!.id;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Angebote'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Meyer').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Aufteilen'));
    await tester.pumpAndSettle();
    expect(find.text('Angebot aufteilen'), findsOneWidget);
    // Gruppe B in den zweiten Nachfolger.
    final groupB = find.ancestor(of: find.text('Halle B').last, matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: groupB, matching: find.text('Gruppe zuordnen')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ganze Gruppe → Nachfolger 2'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('split-unassigned')), findsNothing);
    await tester.tap(find.text('Entwürfe anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Folgedokumente'), findsOneWidget);
    expect(find.text('Auftrag (Entwurf)'), findsNWidgets(2));

    final orders = await tester.runAsync(() async {
      final docs = await (db.select(db.invoices)..where((i) => i.convertedFromId.equals(quoteId))).get();
      return [
        for (final d in docs)
          [
            for (final i in await (db.select(db.invoiceItems)
                  ..where((x) => x.invoiceId.equals(d.id))
                  ..orderBy([(x) => OrderingTerm.asc(x.sortOrder)]))
                .get())
              '${i.description}:${i.quantity}',
          ],
      ];
    });
    expect(orders, unorderedEquals([
      ['Kabel Halle A:10'],
      ['Mast Halle B:2'],
    ]));

    // Kopie als neuen Entwurf: Gruppe B abwählen, nur Gruppe A übernehmen.
    await tester.tap(find.byTooltip('Kopie als neuen Entwurf'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('copy-group-Halle B')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kopie anlegen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Angebot (Entwurf)'), findsWidgets);
    expect(find.text('Kabel Halle A'), findsOneWidget);
    expect(find.text('Mast Halle B'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

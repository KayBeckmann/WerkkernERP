import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/purchase_order_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Entwürfe lassen sich offline löschen
/// wie online.
void main() {
  testWidgets('Rechnungsentwurf löschen', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma anlegen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Elektro Beckmann');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      final company = (await db.select(db.companies).get()).single;
      final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Hausverwaltung');
      await InvoiceRepository(db, NumberSequenceRepository(db)).createDraft(
        companyId: company.id,
        customerId: customer.id,
        issueDate: DateTime(2026, 12, 8),
        serviceDate: DateTime(2026, 12, 8),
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
    });

    await tester.tap(find.text('Rechnungen'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Hausverwaltung').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invoice-delete-draft')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();

    final left = await tester.runAsync(() => db.select(db.invoices).get());
    expect(left, isEmpty);
    await tester.runAsync(db.close);
  });

  testWidgets('Bestellentwurf löschen', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(bestellwesenEnabled: true));
      final supplier = await SupplierRepository(db).create(companyId: company.id, name: 'Großhandel');
      await PurchaseOrderRepository(db, NumberSequenceRepository(db)).createDraft(
        companyId: company.id,
        supplierId: supplier.id,
        issueDate: DateTime(2026, 12, 8),
        items: const [PurchaseOrderItemInput(description: 'Kabel', quantity: 5)],
      );
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Bestellungen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entwurf').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('purchase-order-delete-draft')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('purchase-order-delete-draft')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();

    expect(await tester.runAsync(() => db.select(db.purchaseOrders).get()), isEmpty);
    expect(await tester.runAsync(() => db.select(db.purchaseOrderItems).get()), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

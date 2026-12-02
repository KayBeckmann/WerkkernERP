import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/purchase_order_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// Kay 02.12.2026: Bestellung als geliefert abschließen; gelieferte
/// Bestellungen sind ausgeblendet und per Filter wieder sichtbar.
void main() {
  testWidgets('Offline: als geliefert abschließen, ausblenden, per Filter einblenden', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    late String number;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(bestellwesenEnabled: true));
      final supplier = await SupplierRepository(db).create(companyId: company.id, name: 'Großhandel');
      final repo = PurchaseOrderRepository(db, NumberSequenceRepository(db));
      final draft = await repo.createDraft(
        companyId: company.id,
        supplierId: supplier.id,
        issueDate: DateTime(2026, 12, 1),
        items: const [
          PurchaseOrderItemInput(description: 'Kabel', quantity: 5),
          PurchaseOrderItemInput(description: 'Dosen', quantity: 60),
        ],
      );
      number = (await repo.finalize(companyId: company.id, id: draft.id))!.orderNumber!;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Bestellungen'));
    await tester.pumpAndSettle();
    expect(find.text(number), findsOneWidget);
    expect(find.text('Gelieferte anzeigen (0)'), findsOneWidget);

    await tester.tap(find.text(number));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Als geliefert abschließen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abschließen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Vollständig erhalten'), findsOneWidget);
    expect(find.text('Als geliefert abschließen'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(number), findsNothing);
    expect(find.text('Keine offenen Bestellungen.'), findsOneWidget);
    await tester.tap(find.text('Gelieferte anzeigen (1)'));
    await tester.pumpAndSettle();
    expect(find.text(number), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

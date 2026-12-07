import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/staff_role_repository.dart';
import 'package:werkkernerp/main.dart';

/// A5/C15-Nachtrag (Kay, 07.12.2026): eigene Stundensätze im Kunden
/// pflegen; die Stunden-Position schlägt dann den Kundensatz vor.
AppDatabase _inMemoryDb() =>
    AppDatabase.forTesting(NativeDatabase.memory(setup: (db) => db.execute('PRAGMA foreign_keys = ON;')));

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(find.widgetWithText(TextField, label)).controller!.text;

void main() {
  testWidgets('Kundensatz pflegen und in der Stunden-Position vorschlagen', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = _inMemoryDb();
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma anlegen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Elektro Beckmann');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    final ids = (await tester.runAsync(() async {
      final company = (await db.select(db.companies).get()).single;
      final monteur =
          await StaffRoleRepository(db).create(companyId: company.id, name: 'Monteur', hourlyBillingRateCents: 6500);
      final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Hausverwaltung');
      return (company: company.id, customer: customer.id, monteur: monteur.id);
    }))!;

    await tester.tap(find.text('Kunden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hausverwaltung'));
    await tester.pumpAndSettle();
    expect(find.text('Keine eigenen Stundensätze.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('customer-rates-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Rollensatz 65,00 €'), findsOneWidget);
    await tester.enterText(find.byKey(Key('customer-rate-field-${ids.monteur}')), 'abc');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Monteur: kein gültiger Betrag.'), findsOneWidget);
    await tester.enterText(find.byKey(Key('customer-rate-field-${ids.monteur}')), '58,50');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Monteur: 58,50 € / h'), findsOneWidget);

    final stored = await tester.runAsync(
      () => CustomerHourlyRateRepository(db).ratesFor(companyId: ids.company, customerId: ids.customer),
    );
    expect(stored, {ids.monteur: 5850});

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rechnungen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Neue Rechnung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hausverwaltung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Position hinzufügen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stunden'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('item-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Monteur').last);
    await tester.pumpAndSettle();
    expect(_text(tester, 'Einzelpreis (€) *'), '58,50');
  });
}

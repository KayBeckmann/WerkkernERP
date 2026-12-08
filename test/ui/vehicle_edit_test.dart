import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/vehicle_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Fahrzeug bearbeiten und
/// Kostenbuchung löschen wie online.
void main() {
  testWidgets('Kennzeichen ändern, Fehlbuchung löschen', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    late String costId;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(fleetEnabled: true));
      final vehicles = VehicleRepository(db);
      final car = await vehicles.create(companyId: company.id, name: 'Caddy', licensePlate: 'HH-AB 1');
      costId = (await vehicles.addCostEntry(
        companyId: company.id,
        vehicleId: car.id,
        date: DateTime(2026, 12, 8),
        amountCents: 8000,
        category: VehicleCostCategory.fuel,
      ))
          .id;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Fuhrpark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caddy'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('vehicle-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'HH-AB 1'), 'HH-XY 99');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('HH-XY 99'), findsOneWidget);

    await tester.tap(find.byKey(Key('vehicle-cost-delete-$costId')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Noch keine Kosten erfasst.'), findsOneWidget);

    final car = await tester.runAsync(() => db.select(db.vehicles).getSingle());
    expect(car!.licensePlate, 'HH-XY 99');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

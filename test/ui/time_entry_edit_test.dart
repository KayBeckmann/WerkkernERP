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
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Zeitbuchungen offline ändern wie online.
void main() {
  testWidgets('Zeitbuchung ändern: Stunden und Notiz', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    late String entryId;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(timeTrackingEnabled: true, projectsEnabled: true));
      final project = await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbau');
      entryId = (await TimeEntryRepository(db)
              .create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, projectId: project.id, note: 'Kabel'))
          .id;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Zeiterfassung'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('2 Std.'));
    await tester.pumpAndSettle();
    expect(find.text('Speichern'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '2'), '3,5');
    await tester.enterText(find.widgetWithText(TextField, 'Kabel'), 'Kabel verlegt');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final entry = await tester.runAsync(() => (db.select(db.timeEntries)..where((t) => t.id.equals(entryId))).getSingle());
    expect((entry!.hours, entry.note), (3.5, 'Kabel verlegt'));
    expect(find.textContaining('3.5 Std.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });

  testWidgets('C3-Nachtrag: Filter blendet Finalisierte aus, alter Bezug bleibt beim Ändern', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    late String finalizedId;
    late String entryId;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(timeTrackingEnabled: true, ordersEnabled: true, quotesEnabled: true));
      final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
      final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
      Future<Invoice> draft(DocumentKind kind, DateTime date) => invoices.createDraft(
            companyId: company.id,
            customerId: customer.id,
            kind: kind,
            issueDate: date,
            serviceDate: date,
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
      await draft(DocumentKind.order, DateTime(2026, 12, 1));
      await draft(DocumentKind.invoice, DateTime(2026, 12, 2));
      await draft(DocumentKind.quote, DateTime(2026, 12, 3));
      final closed = await draft(DocumentKind.order, DateTime(2026, 12, 4));
      entryId = (await TimeEntryRepository(db)
              .create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, invoiceId: closed.id))
          .id;
      finalizedId = (await invoices.finalize(companyId: company.id, id: closed.id))!.id;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Zeiterfassung'));
    await tester.pumpAndSettle();

    List<String> choices() => [
          for (final item in tester
              .widget<DropdownButton<String?>>(find.descendant(
                of: find.widgetWithText(DropdownButtonFormField<String?>, 'Auftrag/Rechnung *'),
                matching: find.byType(DropdownButton<String?>),
              ))
              .items!)
            ((item.child as Text).data!),
        ];

    await tester.tap(find.text('Zeit buchen'));
    await tester.pumpAndSettle();
    expect(choices(), unorderedEquals(['Auftrag (Entwurf) · Meyer · 01.12.2026', 'Rechnung (Entwurf) · Meyer · 02.12.2026']));
    // Filter aus: finalisierter Auftrag wählbar (Zeit und Material), Angebot nie.
    await tester.tap(find.byKey(const Key('time-entry-hide-finalized')));
    await tester.pumpAndSettle();
    expect(choices(), hasLength(3));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    // Bestehende Buchung am finalisierten Auftrag: Bezug bleibt wählbar und erhalten.
    await tester.tap(find.textContaining('2 Std.'));
    await tester.pumpAndSettle();
    expect(choices(), hasLength(3));
    await tester.enterText(find.widgetWithText(TextField, '2'), '3');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final entry = await tester.runAsync(() => (db.select(db.timeEntries)..where((t) => t.id.equals(entryId))).getSingle());
    expect((entry!.invoiceId, entry.hours), (finalizedId, 3.0));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

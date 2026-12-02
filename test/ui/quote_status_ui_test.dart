import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/screens/online/online_login_screen.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';
import 'online/online_test_server.dart';

void main() {
  Future<void> workflow(WidgetTester tester) async {
    expect(find.textContaining('Bindefrist abgelaufen'), findsOneWidget);
    await tester.tap(find.text('Kunde'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Als abgelehnt markieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(find.text('Kunde'), findsOneWidget);
    await tester.tap(find.byTooltip('Als abgelehnt markieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Als abgelehnt markieren'));
    await tester.pumpAndSettle();
    expect(find.text('Kunde'), findsNothing);
    expect(find.textContaining('Bindefrist abgelaufen'), findsNothing);
    await tester.tap(find.widgetWithText(FilterChip, 'Abgelehnte anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Kunde'), findsOneWidget);
    expect(find.textContaining('\nAbgelehnt'), findsOneWidget);
    await tester.tap(find.text('Kunde'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Umwandeln'), findsNothing);
    await tester.tap(find.byTooltip('Ablehnung aufheben'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ablehnung aufheben'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Abgelehnte anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Kunde'), findsOneWidget);
    expect(find.textContaining('Bindefrist abgelaufen'), findsWidgets);
  }

  void screen(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('Offline: abgelaufene Angebote markieren, ablehnen, filtern und wieder öffnen', (tester) async {
    screen(tester);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(quotesEnabled: true));
      final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Kunde');
      final repo = InvoiceRepository(db, NumberSequenceRepository(db));
      final draft = await repo.createDraft(
        companyId: company.id,
        customerId: customer.id,
        kind: DocumentKind.quote,
        issueDate: DateTime(2020),
        serviceDate: DateTime(2020),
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
      await repo.finalize(companyId: company.id, id: draft.id);
      await (db.update(
        db.invoices,
      )..where((d) => d.id.equals(draft.id))).write(InvoicesCompanion(quoteValidUntil: Value(DateTime(2020, 2, 1))));
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Angebote'));
    await tester.pumpAndSettle();
    await workflow(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
  testWidgets('Online: abgelaufene Angebote markieren, ablehnen, filtern und wieder öffnen', (tester) async {
    screen(tester);
    SharedPreferences.setMockInitialValues({});
    final server = OnlineTestServer();
    await tester.runAsync(() async {
      final token = await server.seedCompany(
        email: 'kay@example.com',
        companyName: 'Firma',
        permissions: ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'],
      );
      await server.put('/company/modules', {
        'modules': ['quotes'],
      }, token);
      final customer = await server.post('/customers', {'name': 'Kunde'}, token);
      final d = await server.post('/documents', {
        'kind': 'quote',
        'customerId': customer['id'],
        'items': [
          {'kind': 'text', 'description': 'Montage', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
        ],
      }, token);
      await server.post('/documents/${d['id']}/finalize', {'version': d['version']}, token);
      final user = (await server.repository.findUserByEmail('kay@example.com'))!;
      final companyId = (await server.repository.listMembershipsForUser(user.id)).single.companyId;
      final q = (await server.business.findDocument(companyId, d['id'] as String))!;
      await server.business.updateDraft(
        companyId: companyId,
        id: q.id,
        expectedVersion: q.version,
        customerId: q.customerId,
        issueDate: q.issueDate,
        serviceDate: q.serviceDate,
        serviceDateEnd: q.serviceDateEnd,
        paymentTerms: q.paymentTerms,
        notes: q.notes,
        items: await server.business.itemsFor(companyId, q.id),
        now: DateTime.now(),
        quoteValidity: () => (days: 14, from: DateTime(2020, 1, 18), until: DateTime(2020, 2, 1)),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: OnlineLoginScreen(clientFactory: (_) => server.client(), offlineStoreFactory: () => null),
      ),
    );
    await tester.enterText(find.byKey(const Key('online-server')), 'erp.example.org');
    await tester.enterText(find.byKey(const Key('online-email')), 'kay@example.com');
    await tester.enterText(find.byKey(const Key('online-password')), 'passwort-12345');
    await tester.tap(find.text('Anmelden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await openTab(tester, 'Angebote');
    await workflow(tester);
  });
}

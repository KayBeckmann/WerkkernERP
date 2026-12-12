import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:werkkernerp/ui/screens/online/online_login_screen.dart';

import 'online_test_server.dart';

/// Dokumentfluss-Nachtrag (Kay 12.12.2026), online: Angebot mit Gruppen
/// A/B in zwei Auftragsentwürfe aufteilen und als neuen Entwurf kopieren.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Angebot aufteilen (Gruppe B in Nachfolger 2) und kopieren', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = OnlineTestServer();
    late String token;
    late String quoteId;
    await tester.runAsync(() async {
      token = await server.seedCompany(
        email: 'kay@example.com',
        companyName: 'Elektro Kay',
        permissions: ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'],
      );
      await server.put('/company/modules', {'modules': ['quotes', 'orders']}, token);
      final customer = await server.post('/customers', {'name': 'Meyer'}, token);
      final quote = await server.post('/documents', {
        'kind': 'quote',
        'customerId': customer['id'],
        'items': [
          {'kind': 'article', 'description': 'Kabel Halle A', 'quantity': '10', 'unitPriceCents': 1000, 'vatRatePercent': 19, 'groupLabel': 'Halle A'},
          {'kind': 'article', 'description': 'Mast Halle B', 'quantity': '2', 'unitPriceCents': 9000, 'vatRatePercent': 19, 'groupLabel': 'Halle B'},
        ],
      }, token);
      quoteId = quote['id'] as String;
      await server.post('/documents/$quoteId/finalize', {'version': quote['version']}, token);
    });
    await tester.pumpWidget(MaterialApp(
      home: OnlineLoginScreen(clientFactory: (_) => server.client(), offlineStoreFactory: () => null),
    ));
    await tester.enterText(find.byKey(const Key('online-server')), 'erp.example.org');
    await tester.enterText(find.byKey(const Key('online-email')), 'kay@example.com');
    await tester.enterText(find.byKey(const Key('online-password')), 'passwort-12345');
    await tester.tap(find.text('Anmelden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elektro Kay'));
    await tester.pumpAndSettle();
    await openTab(tester, 'Angebote');
    await tester.tap(find.textContaining('Meyer').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Aufteilen'));
    await tester.pumpAndSettle();
    final groupB = find.ancestor(of: find.text('Halle B').last, matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: groupB, matching: find.text('Gruppe zuordnen')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ganze Gruppe → Nachfolger 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entwürfe anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Folgedokumente'), findsOneWidget);

    final orders = await tester.runAsync(() async {
      final client = server.client()..token = token;
      final quote = await client.document(quoteId);
      return [
        for (final c in quote.convertedTo)
          [for (final i in (await client.document(c.id)).items) '${i.description}:${i.quantity}'],
      ];
    });
    expect(orders, unorderedEquals([
      ['Kabel Halle A:10'],
      ['Mast Halle B:2'],
    ]));

    await tester.tap(find.byTooltip('Kopie als neuen Entwurf'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Mast Halle B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kopie anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Kabel Halle A'), findsOneWidget);
    expect(find.text('Mast Halle B'), findsNothing);
    final quotes = await tester.runAsync(() async => (server.client()..token = token).documents(kind: 'quote'));
    expect(quotes!.where((d) => d.isDraft), hasLength(1));
  });
}

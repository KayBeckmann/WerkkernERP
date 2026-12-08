import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:werkkernerp/ui/screens/online/online_login_screen.dart';

import 'online_test_server.dart';

/// C3-Nachtrag (Kay 08.12.2026): Online wie offline blendet ein Filter
/// (standardmäßig an) finalisierte Aufträge und Rechnungen aus; eine
/// bestehende Buchung behält ihren Bezug.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Filter blendet Finalisierte aus, alter Bezug bleibt beim Ändern', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = OnlineTestServer();
    late String token;
    late String closedId;
    await tester.runAsync(() async {
      token = await server.seedCompany(
        email: 'kay@example.com',
        companyName: 'Elektro Kay',
        permissions: [
          'customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize',
          'timeTracking.read', 'timeTracking.write',
        ],
      );
      await server.put('/company/modules', {'modules': ['timeTracking', 'orders', 'quotes']}, token);
      final customer = await server.post('/customers', {'name': 'Meyer'}, token);
      Future<Map<String, Object?>> draft(String kind) => server.post('/documents', {
            'kind': kind,
            'customerId': customer['id'],
            'items': [
              {'kind': 'text', 'description': 'Leistung', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
            ],
          }, token);
      await draft('order');
      await draft('invoice');
      await draft('quote');
      final closed = await draft('order');
      closedId = closed['id'] as String;
      await server.post('/time-entries', {'date': '2026-12-08', 'hours': '2', 'documentId': closedId}, token);
      await server.post('/documents/$closedId/finalize', {'version': closed['version']}, token);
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

    List<String> choices() => [
          for (final item in tester
              .widget<DropdownButton<String?>>(find.descendant(
                of: find.byKey(const Key('online-time-document')),
                matching: find.byType(DropdownButton<String?>),
              ))
              .items!)
            ((item.child as Text).data!),
        ];

    await openTab(tester, 'Zeiterfassung');
    await tester.tap(find.text('Zeit buchen'));
    await tester.pumpAndSettle();
    expect(choices(), unorderedEquals(['Auftrag (Entwurf) · Meyer', 'Rechnung (Entwurf) · Meyer']));
    // Filter aus: finalisierter Auftrag wählbar (Zeit und Material), Angebot nie.
    await tester.tap(find.byKey(const Key('online-time-hide-finalized')));
    await tester.pumpAndSettle();
    expect(choices(), hasLength(3));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('2 Std. · '));
    await tester.pumpAndSettle();
    expect(choices(), hasLength(3), reason: 'bisheriger Bezug bleibt wählbar');
    await tester.enterText(find.byKey(const Key('online-time-hours')), '3');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final entries = await tester.runAsync(() async => (await (server.client()..token = token).timeEntries()).entries);
    expect((entries!.single.documentId, entries.single.hours), (closedId, '3'));
  });
}

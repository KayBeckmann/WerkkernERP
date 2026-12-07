import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:werkkern_client/werkkern_client.dart';
import 'package:werkkern_core/werkkern_core.dart' show SiteSnapshot;
import 'package:werkkernerp/pdf/online_document_pdf.dart';
import 'package:werkkernerp/ui/screens/online/online_login_screen.dart';

import 'online_test_server.dart';

/// Kay, 07.12.2026 online: Rechnungsanschrift und Standorte in der
/// Kundenansicht, Standort am Beleg, Schnappschuss und PDF-Daten.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Standort anlegen, Kunden darüber finden, am Beleg wählen und finalisieren', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final server = OnlineTestServer();
    late String token;
    late String customerId;
    late String documentId;
    await tester.runAsync(() async {
      token = await server.seedCompany(
        email: 'kay@example.com',
        companyName: 'Elektro Kay',
        permissions: ['invoices.read', 'invoices.write', 'invoices.finalize', 'customers.read', 'customers.write'],
      );
      final customer = await server.post('/customers', {
        'name': 'Vermietung Nord',
        'address': 'Am Markt 1\n23966 Wismar',
        'billingRecipient': 'c/o Hausverwaltung Ostsee',
        'billingStreet': 'Postfach 12',
        'billingPostalCode': '24103',
        'billingCity': 'Kiel',
      }, token);
      customerId = customer['id'] as String;
      final document = await server.post('/documents', {
        'kind': 'invoice',
        'customerId': customerId,
        'items': [
          {'kind': 'text', 'description': 'E-Check', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
        ],
      }, token);
      documentId = document['id'] as String;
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

    // Kundenansicht: Rechnungsanschrift, Standort anlegen.
    await openTab(tester, 'Kunden');
    await tester.tap(find.text('Vermietung Nord'));
    await tester.pumpAndSettle();
    expect(find.text('c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel'), findsOneWidget);
    await tester.tap(find.byKey(const Key('site-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('site-name')), 'Niederlassung Kiel');
    await tester.enterText(find.byKey(const Key('site-reference')), '4711');
    await tester.enterText(find.byKey(const Key('site-street')), 'Hafenstraße 2');
    await tester.enterText(find.byKey(const Key('site-city')), 'Kiel');
    await tester.tap(find.byKey(const Key('site-save')));
    await tester.pumpAndSettle();
    expect(find.text('Niederlassung Kiel (Nr. 4711)'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Suche über die Standortnummer.
    await tester.enterText(find.widgetWithText(TextField, 'Kunden suchen (auch Standort/Anschrift)'), '4711');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('Standort: Niederlassung Kiel'), findsOneWidget);

    // Rechnung: Standort wählen, Bereich, speichern, finalisieren.
    await openTab(tester, 'Rechnungen');
    await tester.tap(find.textContaining('Vermietung Nord').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('document-site')));
    await tester.tap(find.byKey(const Key('document-site')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Niederlassung Kiel (Nr. 4711)').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('document-site-detail')), 'Halle 4');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Entwurf speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Finalisieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finalisieren'));
    await tester.pumpAndSettle();
    expect(find.text('Leistungsort: Niederlassung Kiel (Nr. 4711) · Hafenstraße 2, Kiel · Halle 4'), findsOneWidget);

    late OnlineDocument finalized;
    await tester.runAsync(() async {
      finalized = OnlineDocument.fromJson(await server.get('/documents/$documentId', token));
    });
    expect(finalized.customerSnapshotAddress, 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');
    final pdf = onlineDocumentPdfData(finalized);
    expect(pdf.site!.line, SiteSnapshot.fromJson(finalized.siteSnapshot!).line);
    expect(pdf.customerSnapshotAddress, startsWith('c/o Hausverwaltung Ostsee'));
  });
}

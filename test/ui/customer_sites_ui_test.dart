import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// Kay, 07.12.2026: abweichende Rechnungsanschrift und Standorte
/// (Vermieter mit Mietobjekten, Hauptverwaltung mit Niederlassungen).
Future<void> _field(WidgetTester tester, String label, String text) async {
  await tester.enterText(find.widgetWithText(TextField, label).last, text);
}

void main() {
  testWidgets('Rechnungsanschrift und Standort pflegen, finden und am Beleg wählen', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));

    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma anlegen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Elektro Beckmann');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    // Kunde mit abweichender Rechnungsanschrift; unvollständig wird abgelehnt.
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Kunden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kunde anlegen'));
    await tester.pumpAndSettle();
    await _field(tester, 'Name *', 'Vermietung Nord');
    await _field(tester, 'Anschrift', 'Am Markt 1\n23966 Wismar');
    await tester.ensureVisible(find.byKey(const Key('customer-billing-switch')));
    await tester.tap(find.byKey(const Key('customer-billing-switch')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('customer-billing-recipient')), 'c/o Hausverwaltung Ostsee');
    await tester.enterText(find.byKey(const Key('customer-billing-street')), 'Postfach 12');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Die Rechnungsanschrift braucht Straße, PLZ und Ort.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('customer-billing-postal-code')), '24103');
    await tester.enterText(find.byKey(const Key('customer-billing-city')), 'Kiel');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    // Detail: Rechnungsanschrift sichtbar, Standort anlegen.
    await tester.tap(find.text('Vermietung Nord'));
    await tester.pumpAndSettle();
    expect(find.text('c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel'), findsOneWidget);
    expect(find.text('Keine Standorte hinterlegt.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('site-add')));
    await tester.tap(find.byKey(const Key('site-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('site-name')), 'MFH Hauptstraße 5');
    await tester.enterText(find.byKey(const Key('site-reference')), 'O-12');
    await tester.enterText(find.byKey(const Key('site-street')), 'Hauptstraße 5');
    await tester.enterText(find.byKey(const Key('site-postal-code')), '24103');
    await tester.enterText(find.byKey(const Key('site-city')), 'Kiel');
    await tester.tap(find.byKey(const Key('site-save')));
    await tester.pumpAndSettle();
    expect(find.text('MFH Hauptstraße 5 (Nr. O-12)'), findsOneWidget);
    expect(find.text('Hauptstraße 5, 24103 Kiel'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Suche über die Standortanschrift findet den Vermieter.
    await tester.enterText(find.byKey(const Key('customer-search')), 'hauptstraße');
    await tester.pumpAndSettle();
    expect(find.text('Am Markt 1\n23966 Wismar\nStandort: MFH Hauptstraße 5'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('customer-search')), 'lübeck');
    await tester.pumpAndSettle();
    expect(find.text('Keine Kunden gefunden.'), findsOneWidget);

    // Rechnung mit Standort und Bereich; Anschrift automatisch = Rechnungsanschrift.
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Rechnungen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Neue Rechnung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vermietung Nord'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('document-site')));
    await tester.tap(find.byKey(const Key('document-site')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('MFH Hauptstraße 5 (Nr. O-12)').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('document-site-detail')), 'Whg. 3');
    expect(find.text('Automatisch (Rechnungsanschrift)'), findsOneWidget);
    await tester.tap(find.text('Position hinzufügen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Beschreibung *'), 'E-Check');
    await tester.enterText(find.widgetWithText(TextField, 'Einzelpreis (€) *'), '100');
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Entwurf speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Finalisieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finalisieren'));
    await tester.pumpAndSettle();
    expect(find.text('Leistungsort: MFH Hauptstraße 5 (Nr. O-12) · Hauptstraße 5, 24103 Kiel · Whg. 3'), findsOneWidget);
    expect(find.text('Anschrift: Rechnungsanschrift'), findsOneWidget);
    final invoice = (await db.select(db.invoices).get()).single;
    expect(invoice.customerSnapshotAddress, 'c/o Hausverwaltung Ostsee\nPostfach 12\n24103 Kiel');

    // Standortübersicht: Beleg und Umsatz.
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Kunden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vermietung Nord'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MFH Hauptstraße 5 (Nr. O-12)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rechnung R-'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('site-revenue')), matching: find.text('119,00 €')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Benutzter Standort wird beim Entfernen archiviert.
    await tester.tap(find.byTooltip('Standort entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entfernen'));
    await tester.pumpAndSettle();
    expect(find.text('MFH Hauptstraße 5 (Nr. O-12) (archiviert)'), findsOneWidget);
    expect(find.byTooltip('Standort entfernen'), findsNothing);
    final site = (await db.select(db.customerSites).get()).single;
    expect(site.archived, isTrue);
  });
}

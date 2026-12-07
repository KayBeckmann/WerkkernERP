import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// A5/C15-Nachtrag: Die Freitext-Firmenanschrift ist abgeschafft. Ein
/// Altbestand wird als Hinweis mit Übernahmevorschlag gezeigt und erst
/// mit „Speichern“ übernommen; danach gilt nur noch Straße/PLZ/Ort.
void main() {
  testWidgets('Alte Freitext-Anschrift: Hinweis, Übernahme, danach nur noch strukturiert', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
    await CompanyRepository(db).update(company.copyWith(address: const Value('Musterstraße 1, 23966 Wismar')));

    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elektro Beckmann'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Einstellungen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firmendaten'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('legacy-company-address')), findsOneWidget);
    await tester.tap(find.byKey(const Key('legacy-company-address-apply')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('legacy-company-address')), findsNothing, reason: 'Felder gefüllt');
    await tester.tap(find.text('Firmendaten speichern'));
    await tester.pumpAndSettle();

    final saved = await (db.select(db.companies)..where((c) => c.id.equals(company.id))).getSingle();
    expect((saved.street, saved.postalCode, saved.city), ('Musterstraße 1', '23966', 'Wismar'));
    expect(saved.address, 'Musterstraße 1\n23966 Wismar', reason: 'nur noch die abgeleitete Anzeige');
  });
}

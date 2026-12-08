import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): manueller Verkaufspreis offline wie online.
void main() {
  testWidgets('Artikel mit festem Verkaufspreis anlegen, ungültigen Preis abweisen', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    await tester.runAsync(() => CompanyRepository(db).create(name: 'Firma'));
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Artikel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Artikel anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Manueller Verkaufspreis (netto)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Name *'), 'Steckdose');
    await tester.enterText(find.byKey(const Key('article-sale-price')), '-1');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();
    expect(find.text('Der Preis darf nicht negativ sein.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('article-sale-price')), '49,90');
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    final article = await tester.runAsync(() => db.select(db.articles).getSingle());
    expect(article!.manualSalePriceCents, 4990);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

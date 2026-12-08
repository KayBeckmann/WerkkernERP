import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/article_repository.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Inventur offline wie online —
/// alle aktiven Artikel aufnehmen, Position entfernen.
void main() {
  testWidgets('Volle Inventur anlegen, Position entfernen', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(lagerbestandEnabled: true));
      final articles = ArticleRepository(db);
      await articles.create(companyId: company.id, name: 'Dose');
      await articles.create(companyId: company.id, name: 'Schalter');
      final old = await articles.create(companyId: company.id, name: 'Altbestand');
      await articles.setActive(companyId: company.id, id: old.id, active: false);
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Inventur'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Neue Inventur'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Bezeichnung *'), 'Jahresinventur');
    await tester.tap(find.byKey(const Key('inventory-all-articles')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Starten'));
    await tester.pumpAndSettle();

    expect(find.text('Dose'), findsOneWidget);
    expect(find.text('Schalter'), findsOneWidget);
    expect(find.text('Altbestand'), findsNothing);

    final items = await tester.runAsync(() => db.select(db.inventoryCountItems).get());
    expect(items, hasLength(2));
    final articles = await tester.runAsync(() => db.select(db.articles).get());
    final doseId = articles!.firstWhere((a) => a.name == 'Dose').id;
    final doseItem = items!.firstWhere((i) => i.articleId == doseId);
    await tester.tap(find.byKey(Key('inventory-remove-${doseItem.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Dose'), findsNothing);
    expect(await tester.runAsync(() => db.select(db.inventoryCountItems).get()), hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

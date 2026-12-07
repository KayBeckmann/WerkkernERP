import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/article_repository.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/screens/article_detail_screen.dart';

/// A1/C5-Nachtrag: Einkaufspreis je Packung mit Inhalt und brutto/netto;
/// der Dialog zeigt den Stückpreis, die Detailansicht die Bestelleinheit.
void main() {
  testWidgets('Einkaufspreis je Packung erfassen, Stückpreis sehen, Verkaufspreis je Stück', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
    final supplier = await SupplierRepository(db).create(companyId: company.id, name: 'Baumarkt');
    final article = await ArticleRepository(db)
        .create(companyId: company.id, name: 'Dübel 6 mm', unit: 'Stk', defaultSupplierId: supplier.id);

    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elektro Beckmann'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArticleDetailScreen(article: article)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Einkaufspreis setzen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Baumarkt').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('supplier-price')), '5,95');
    await tester.tap(find.text('Brutto'));
    await tester.enterText(find.byKey(const Key('supplier-order-unit')), 'Packung');
    await tester.enterText(find.byKey(const Key('supplier-pack-quantity')), '100');
    await tester.pumpAndSettle();
    expect(find.textContaining('≙ 0,05 € je Stk netto'), findsOneWidget);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final price = (await db.select(db.articleSupplierPrices).get()).single;
    expect((price.purchasePriceCents, price.orderUnit, price.packQuantity, price.priceIsGross), (595, 'Packung', '100', true));
    expect(find.textContaining('je Packung (100 Stk) brutto'), findsOneWidget);
    expect((await ArticleRepository(db).effectiveSalePrice(companyId: company.id, articleId: article.id))!.cents, 5);
  });
}

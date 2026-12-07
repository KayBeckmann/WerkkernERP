import 'package:decimal/decimal.dart';
import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

/// A1/C5-Nachtrag: Packungseinheit und Verbrauchseinheit.
void main() {
  Decimal d(String s) => Decimal.parse(s);

  test('100 Dübel für 4,99 € netto: Stück-EK und VK centgenau, gerundet erst am Ende', () {
    final basis = SupplierPriceBasis(priceCents: 499, packQuantity: d('100'));
    expect(basis.unitCostCents(smallBusinessExempt: false), d('4.99'));
    expect(basis.unitCost(smallBusinessExempt: false).cents, 5);
    // 4,99 ct × 1,25 = 6,2375 ct → 6 ct (nicht 5 ct × 1,25 = 6,25 → 6).
    expect(calculateUnitSalePrice(basis: basis, articleGroupMarkupPercent: 25)!.cents, 6);
    // 30 % Aufschlag: 6,487 ct → 6 ct.
    expect(calculateUnitSalePrice(basis: basis, articleGroupMarkupPercent: 30)!.cents, 6);
  });

  test('Brutto-Eingabe: netto für Regelbesteuerte, brutto als Kosten bei § 19', () {
    final basis = SupplierPriceBasis(priceCents: 11900, packQuantity: d('10'), isGross: true);
    expect(basis.packNetCents, d('10000'));
    expect(basis.unitCostCents(smallBusinessExempt: false), d('1000'));
    expect(basis.unitCostCents(smallBusinessExempt: true), d('1190'));
    final net = SupplierPriceBasis(priceCents: 10000, packQuantity: d('10'));
    expect(net.unitCostCents(smallBusinessExempt: true), d('1190'), reason: 'kein Vorsteuerabzug unterstellt');
  });

  test('ohne Inhalt verhält sich alles wie bisher (1:1)', () {
    const basis = SupplierPriceBasis(priceCents: 150);
    expect(basis.packSize, Decimal.one);
    expect(calculateUnitSalePrice(basis: basis, articleGroupMarkupPercent: 20)!.cents, 180);
    expect(calculateUnitSalePrice(basis: null, articleGroupMarkupPercent: 20), isNull);
    expect(SupplierPriceBasis(priceCents: 1, packQuantity: d('0')).packSize, Decimal.one);
  });

  test('Bestellmenge in Packungen aufgerundet, Wareneingang in Stück', () {
    expect(packsForUnits(d('250'), d('100')), d('3'));
    expect(packsForUnits(d('100'), d('100')), d('1'));
    expect(packsForUnits(d('0'), d('100')), Decimal.zero);
    expect(unitsForPacks(d('2'), d('100')), d('200'));
    expect(unitsForPacks(d('2.5'), null), d('2.5'));
  });

  test('Anzeige der Bestelleinheit', () {
    expect(orderUnitLabel(orderUnit: 'Karton', packQuantity: d('100'), articleUnit: 'Stk'), 'Karton (100 Stk)');
    expect(orderUnitLabel(packQuantity: d('2.5'), articleUnit: 'm'), 'Packung (2,5 m)');
    expect(orderUnitLabel(articleUnit: 'm'), 'm');
  });
}

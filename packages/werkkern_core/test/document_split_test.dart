import 'package:decimal/decimal.dart';
import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

Decimal d(String v) => Decimal.parse(v);

void main() {
  final kabel = SplitSourceItem(id: 'k', description: 'Kabel', quantity: d('10'), groupLabel: 'A', unitPriceCents: 100);
  final dose = SplitSourceItem(id: 'd', description: 'Dose', quantity: d('4'), groupLabel: 'B', unitPriceCents: 500);

  test('Nachfolger mit Herkunft zählen genau für ihre Position', () {
    final allocated = allocatedQuantities([kabel, dose], [
      SuccessorItem(sourceItemId: 'k', description: 'Kabel geändert', quantity: d('6')),
      SuccessorItem(sourceItemId: 'fremd', description: 'Kabel', quantity: d('1')),
    ]);
    expect(allocated, {'k': d('6'), 'd': Decimal.zero});
    expect(remainingQuantities([kabel, dose], allocated), {'k': d('4'), 'd': d('4')});
  });

  test('ältere Nachfolger ohne Herkunft werden über Bezeichnung, Gruppe und Preis zugeordnet', () {
    final allocated = allocatedQuantities([kabel, dose], [
      SuccessorItem(description: 'Kabel', quantity: d('10'), groupLabel: 'A', unitPriceCents: 100),
      SuccessorItem(description: 'Dose', quantity: d('4'), groupLabel: 'X', unitPriceCents: 500),
    ]);
    expect(allocated, {'k': d('10'), 'd': Decimal.zero}, reason: 'andere Gruppe passt nicht');
  });

  test('gleiche Quellpositionen werden der Reihe nach gefüllt', () {
    final a = SplitSourceItem(id: 'a', description: 'Dose', quantity: d('4'));
    final b = SplitSourceItem(id: 'b', description: 'Dose', quantity: d('4'));
    final allocated = allocatedQuantities([a, b], [SuccessorItem(description: 'Dose', quantity: d('6'))]);
    expect(allocated, {'a': d('4'), 'b': d('2')});
  });

  test('Aufteilung: Rest ist frei, mehr nur bewusst', () {
    final allocated = {'k': d('6'), 'd': Decimal.zero};
    final ok = [
      SplitTarget(kind: 'order', quantities: {'k': d('4')}),
      SplitTarget(kind: 'invoice', quantities: {'d': d('4')}),
    ];
    expect(validateSplit(sourceKind: 'quote', source: [kabel, dose], allocated: allocated, targets: ok, reuse: false), isNull);

    final over = [
      SplitTarget(kind: 'order', quantities: {'k': d('5')}),
    ];
    expect(validateSplit(sourceKind: 'quote', source: [kabel, dose], allocated: allocated, targets: over, reuse: false),
        contains('Kabel'));
    expect(validateSplit(sourceKind: 'quote', source: [kabel, dose], allocated: allocated, targets: over, reuse: true), isNull);
    expect(reusedItemIds(source: [kabel, dose], allocated: allocated, targets: over), {'k'});
  });

  test('Aufteilung: nur erlaubte Arten, keine leeren Nachfolger', () {
    final empty = {'k': Decimal.zero, 'd': Decimal.zero};
    expect(
        validateSplit(sourceKind: 'order', source: [kabel], allocated: empty, targets: const [], reuse: false), isNotNull);
    expect(
        validateSplit(
            sourceKind: 'quote',
            source: [kabel],
            allocated: empty,
            targets: [SplitTarget(kind: 'deliveryNote', quantities: {'k': d('1')})],
            reuse: false),
        contains('Zielart'));
    expect(
        validateSplit(
            sourceKind: 'quote',
            source: [kabel],
            allocated: empty,
            targets: [SplitTarget(kind: 'order', quantities: {'k': Decimal.zero})],
            reuse: false),
        contains('keine Positionen'));
  });
}

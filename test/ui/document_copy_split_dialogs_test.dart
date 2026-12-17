import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/ui/widgets/document_copy_split_dialogs.dart';

/// Gruppen an/aus in den Dialogen (Kay 12.12.2026): die Gruppe nimmt
/// ihre Positionen mit.
void main() {
  DialogItem item(String id, String group) =>
      DialogItem(id: id, description: 'Pos $id', quantity: Decimal.one, groupLabel: group);
  final items = [item('a1', 'A'), item('a2', 'A'), item('b1', 'B')];

  Future<void> open(WidgetTester tester, Future<void> Function(BuildContext) show) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => TextButton(onPressed: () => show(context), child: const Text('öffnen'))),
    ));
    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
  }

  bool? groupValue(WidgetTester tester, String label) =>
      tester.widget<CheckboxListTile>(find.byKey(Key('copy-group-$label'))).value;

  testWidgets('Kopie: Gruppe wählt ihre Positionen mit ab und an', (tester) async {
    Set<String>? result;
    await open(tester, (c) async => result = await showCopyItemsDialog(c, title: 'Kopie', items: items));

    expect(groupValue(tester, 'A'), isTrue);
    // Eine Position abgewählt → Gruppe teilweise.
    await tester.tap(find.byKey(const Key('copy-item-a1')));
    await tester.pump();
    expect(groupValue(tester, 'A'), isNull);
    // Teilweise → Gruppe an wählt alle.
    await tester.tap(find.byKey(const Key('copy-group-A')));
    await tester.pump();
    expect(groupValue(tester, 'A'), isTrue);
    // Gruppe aus nimmt alle Positionen heraus.
    await tester.tap(find.byKey(const Key('copy-group-A')));
    await tester.pump();
    expect(groupValue(tester, 'A'), isFalse);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('copy-item-a2'))).value, isFalse);

    await tester.tap(find.text('Kopie anlegen'));
    await tester.pumpAndSettle();
    expect(result, {'b1'});
  });

  testWidgets('Aufteilen: Gruppe nicht übernehmen leert sie in allen Nachfolgern', (tester) async {
    SplitDialogResult? result;
    await open(
      tester,
      (c) async => result = await showSplitDialog(c, items: items, allocated: const {}, targetLabels: const {'order': 'Auftrag'}),
    );
    // Vorbelegt: alles im ersten Nachfolger.
    expect(tester.widget<TextField>(find.byKey(const Key('split-qty-0-a1'))).controller!.text, '1');

    final groupA = find.ancestor(of: find.text('A'), matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: groupA, matching: find.text('Gruppe zuordnen')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gruppe nicht übernehmen'));
    await tester.pumpAndSettle();
    for (final id in ['a1', 'a2']) {
      for (final t in [0, 1]) {
        expect(tester.widget<TextField>(find.byKey(Key('split-qty-$t-$id'))).controller!.text, isEmpty);
      }
    }
    // Zweiten, leeren Nachfolger entfernen, dann anlegen.
    await tester.tap(find.byTooltip('Nachfolger entfernen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entwürfe anlegen'));
    await tester.pumpAndSettle();
    final quantities = result!.targets.single.quantities;
    expect({for (final e in quantities.entries) if (e.value > Decimal.zero) e.key}, {'b1'});
  });

  testWidgets('Umwandeln: alles angehakt, Ist-Stunden zusätzlich und nicht angehakt', (tester) async {
    ConvertSelection? result;
    await open(
      tester,
      (c) async => result = await showConvertItemsDialog(
        c,
        targetLabel: 'Rechnung',
        items: items,
        bookedHours: [DialogItem(id: 'rolle-1', description: 'Monteur – Ist', quantity: Decimal.parse('7.5'), unit: 'h')],
      ),
    );
    expect(groupValue(tester, 'A'), isTrue);
    expect(groupValue(tester, 'B'), isTrue);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('select-extra-booked:rolle-1'))).value, isFalse);

    await tester.tap(find.byKey(const Key('item-selection-confirm')));
    await tester.pumpAndSettle();
    expect(result!.itemIds, {'a1', 'a2', 'b1'});
    expect(result!.bookedHours, isEmpty);
  });
}

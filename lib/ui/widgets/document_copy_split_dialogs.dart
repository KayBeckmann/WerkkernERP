import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart'
    show
        InvoiceLineInput,
        SplitSourceItem,
        SplitTarget,
        calculateInvoiceTotals,
        orderedItemGroups,
        reusedItemIds,
        validateSplit;

/// Dokumentfluss-Nachtrag (Kay 12.12.2026): Dialoge für „Kopie als neuen
/// Entwurf“, „Umwandeln“ (17.12.2026) und „Angebot aufteilen“ — offline und online gleich, die
/// Bildschirme liefern nur die Positionen und führen das Ergebnis aus.

/// Eine Position, wie die Dialoge sie anzeigen.
class DialogItem {
  const DialogItem({
    required this.id,
    required this.description,
    required this.quantity,
    this.unit,
    this.groupLabel,
    this.unitPriceCents = 0,
    this.vatRatePercent = 0,
    this.discountPercent = 0,
  });
  final String id;
  final String description;
  final Decimal quantity;
  final String? unit;
  final String? groupLabel;
  final int unitPriceCents;
  final double vatRatePercent;
  final double discountPercent;

  String get quantityLabel => _formatQuantity(quantity, unit);
}

String _formatQuantity(Decimal quantity, String? unit) {
  final text = quantity.toString().replaceAll('.', ',');
  return unit == null ? text : '$text $unit';
}

/// Positionen für die Kopie wählen. `null` = abgebrochen.
Future<Set<String>?> showCopyItemsDialog(BuildContext context, {required String title, required List<DialogItem> items}) =>
    showItemSelectionDialog(
      context,
      title: title,
      intro: 'Neuer Entwurf ab heute, ohne Nummer und ohne Bezug zum Original. '
          'Kunde, Projekt, Mengen und Preise lassen sich danach ändern.',
      confirmLabel: 'Kopie anlegen',
      items: items,
    );

/// Auswahl beim Umwandeln: Quellpositionen und Ist-Stunden-Schlüssel.
typedef ConvertSelection = ({Set<String> itemIds, Set<String> bookedHours});

const _bookedPrefix = 'booked:';

/// Umwandeln nach [targetLabel] (Kay 17.12.2026): alle Positionen
/// angehakt, [bookedHours] (ID = `BookedHoursLine.selectionKey`)
/// zusätzlich und nicht angehakt. `null` = abgebrochen.
Future<ConvertSelection?> showConvertItemsDialog(
  BuildContext context, {
  required String targetLabel,
  required List<DialogItem> items,
  List<DialogItem> bookedHours = const [],
}) async {
  final selected = await showItemSelectionDialog(
    context,
    title: 'In $targetLabel umwandeln',
    intro: 'Neuer Entwurf mit allen angehakten Positionen. Abwählen, was nicht übernommen werden soll — '
        'eine Gruppe nimmt ihre Positionen mit.',
    confirmLabel: 'Umwandeln',
    items: items,
    extras: [
      for (final b in bookedHours)
        DialogItem(
          id: '$_bookedPrefix${b.id}',
          description: b.description,
          quantity: b.quantity,
          unit: b.unit,
          groupLabel: b.groupLabel,
        ),
    ],
    extrasTitle: 'Gebuchte Ist-Stunden (zusätzlich)',
    extrasHint: 'Aus der Zeiterfassung, eine Zeile je Rolle. Nur anhaken, wenn nach Ist abgerechnet wird — '
        'dann die geplanten Stunden oben abwählen.',
  );
  if (selected == null) return null;
  return (
    itemIds: {for (final id in selected) if (!id.startsWith(_bookedPrefix)) id},
    bookedHours: {for (final id in selected) if (id.startsWith(_bookedPrefix)) id.substring(_bookedPrefix.length)},
  );
}

/// Positionen fürs Umwandeln wählen (Kay 17.12.2026): alles ist angehakt
/// und wird nur durch aktives Abwählen weggelassen. [extras] (gebuchte
/// Ist-Stunden) stehen darunter und sind **nicht** angehakt. Liefert die
/// gewählten IDs aus beiden Listen; `null` = abgebrochen.
Future<Set<String>?> showItemSelectionDialog(
  BuildContext context, {
  required String title,
  required String intro,
  required String confirmLabel,
  required List<DialogItem> items,
  List<DialogItem> extras = const [],
  String extrasTitle = '',
  String extrasHint = '',
}) =>
    showDialog<Set<String>>(
      context: context,
      builder: (_) => _ItemSelectionDialog(
        title: title,
        intro: intro,
        confirmLabel: confirmLabel,
        items: items,
        extras: extras,
        extrasTitle: extrasTitle,
        extrasHint: extrasHint,
      ),
    );

class _ItemSelectionDialog extends StatefulWidget {
  const _ItemSelectionDialog({
    required this.title,
    required this.intro,
    required this.confirmLabel,
    required this.items,
    required this.extras,
    required this.extrasTitle,
    required this.extrasHint,
  });
  final String title;
  final String intro;
  final String confirmLabel;
  final List<DialogItem> items;
  final List<DialogItem> extras;
  final String extrasTitle;
  final String extrasHint;

  @override
  State<_ItemSelectionDialog> createState() => _ItemSelectionDialogState();
}

class _ItemSelectionDialogState extends State<_ItemSelectionDialog> {
  late final Set<String> _selected = {for (final i in widget.items) i.id};

  /// `true` alle, `false` keine, `null` ein Teil der Positionen gewählt.
  bool? _groupValue(List<DialogItem> items) {
    final chosen = items.where((i) => _selected.contains(i.id)).length;
    return chosen == items.length ? true : (chosen == 0 ? false : null);
  }

  @override
  Widget build(BuildContext context) {
    final groups = orderedItemGroups(widget.items, (DialogItem i) => i.groupLabel);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.intro),
              for (final group in groups) ...[
                // Gruppe an/aus nimmt alle ihre Positionen mit (Kay
                // 12.12.2026); teilweise gewählt zeigt „–“.
                if (group.label != null || groups.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: CheckboxListTile(
                      key: Key('copy-group-${group.label ?? ''}'),
                      contentPadding: EdgeInsets.zero,
                      tristate: true,
                      value: _groupValue(group.items),
                      title: Text(group.label ?? 'Ohne Gruppe', style: Theme.of(context).textTheme.titleSmall),
                      onChanged: (_) => setState(() {
                        final ids = group.items.map((i) => i.id);
                        _groupValue(group.items) == true ? _selected.removeAll(ids) : _selected.addAll(ids);
                      }),
                    ),
                  ),
                for (final item in group.items)
                  CheckboxListTile(
                    key: Key('copy-item-${item.id}'),
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 24),
                    value: _selected.contains(item.id),
                    title: Text(item.description),
                    subtitle: Text(item.quantityLabel),
                    onChanged: (v) => setState(() => v! ? _selected.add(item.id) : _selected.remove(item.id)),
                  ),
              ],
              if (widget.extras.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(widget.extrasTitle, style: Theme.of(context).textTheme.titleSmall),
                ),
                if (widget.extrasHint.isNotEmpty) Text(widget.extrasHint, style: Theme.of(context).textTheme.bodySmall),
                for (final item in widget.extras)
                  CheckboxListTile(
                    key: Key('select-extra-${item.id}'),
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 24),
                    value: _selected.contains(item.id),
                    title: Text(item.description),
                    subtitle: Text([item.quantityLabel, if (item.groupLabel != null) 'Gruppe ${item.groupLabel}'].join(' · ')),
                    onChanged: (v) => setState(() => v! ? _selected.add(item.id) : _selected.remove(item.id)),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          key: const Key('item-selection-confirm'),
          onPressed: _selected.isEmpty ? null : () => Navigator.pop(context, {..._selected}),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Ergebnis des Aufteilen-Dialogs.
class SplitDialogResult {
  const SplitDialogResult({required this.targets, required this.reuse});
  final List<SplitTarget> targets;
  final bool reuse;
}

/// Angebot auf mehrere Nachfolger aufteilen. [allocated] ist die schon in
/// Aufträgen/Rechnungen verteilte Menge je Position; [targetLabels] die
/// erlaubten Zielarten (`order` → „Auftrag“ …). `null` = abgebrochen.
Future<SplitDialogResult?> showSplitDialog(
  BuildContext context, {
  required List<DialogItem> items,
  required Map<String, Decimal> allocated,
  required Map<String, String> targetLabels,
}) =>
    showDialog<SplitDialogResult>(
      context: context,
      builder: (_) => _SplitDialog(items: items, allocated: allocated, targetLabels: targetLabels),
    );

class _SplitDialog extends StatefulWidget {
  const _SplitDialog({required this.items, required this.allocated, required this.targetLabels});
  final List<DialogItem> items;
  final Map<String, Decimal> allocated;
  final Map<String, String> targetLabels;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitTargetState {
  _SplitTargetState(this.kind);
  String kind;
  final Map<String, TextEditingController> quantities = {};
}

class _SplitDialogState extends State<_SplitDialog> {
  final List<_SplitTargetState> _targets = [];
  bool _reuse = false;
  String? _error;

  Decimal _allocated(DialogItem item) => widget.allocated[item.id] ?? Decimal.zero;
  Decimal _rest(DialogItem item) {
    final rest = item.quantity - _allocated(item);
    return rest > Decimal.zero ? rest : Decimal.zero;
  }

  @override
  void initState() {
    super.initState();
    final firstKind = widget.targetLabels.keys.first;
    // Vorbelegt ist nur der Rest (Kay 12.12.2026), alles im ersten
    // Nachfolger; der zweite startet leer.
    _addTarget(firstKind, prefillRest: true);
    _addTarget(firstKind);
  }

  @override
  void dispose() {
    for (final t in _targets) {
      for (final c in t.quantities.values) {
        c.dispose();
      }
    }
    super.dispose();
  }

  void _addTarget(String kind, {bool prefillRest = false}) {
    final target = _SplitTargetState(kind);
    for (final item in widget.items) {
      final rest = _rest(item);
      target.quantities[item.id] = TextEditingController(
        text: prefillRest && rest > Decimal.zero ? rest.toString().replaceAll('.', ',') : '',
      );
    }
    _targets.add(target);
  }

  Decimal _quantity(_SplitTargetState target, DialogItem item) =>
      Decimal.tryParse(target.quantities[item.id]!.text.trim().replaceAll(',', '.')) ?? Decimal.zero;

  List<SplitTarget> get _plan => [
        for (final t in _targets)
          SplitTarget(kind: t.kind, quantities: {for (final item in widget.items) item.id: _quantity(t, item)}),
      ];

  List<SplitSourceItem> get _source => [
        for (final i in widget.items) SplitSourceItem(id: i.id, description: i.description, quantity: i.quantity),
      ];

  /// Ganze Gruppe (offene Menge) einem Nachfolger zuordnen, aus den
  /// übrigen herausnehmen. Ein Index außerhalb der Nachfolger (−1) nimmt
  /// die Gruppe aus allen heraus.
  void _assignGroup(List<DialogItem> items, int targetIndex) {
    setState(() {
      for (final item in items) {
        for (final (index, t) in _targets.indexed) {
          final rest = _rest(item);
          t.quantities[item.id]!.text = index == targetIndex && rest > Decimal.zero ? rest.toString().replaceAll('.', ',') : '';
        }
      }
    });
  }

  String _total(_SplitTargetState target) {
    final totals = calculateInvoiceTotals([
      for (final item in widget.items)
        if (_quantity(target, item) > Decimal.zero)
          InvoiceLineInput(
            quantity: _quantity(target, item),
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            discountPercent: item.discountPercent,
          ),
    ]);
    return totals.totalGross.toString();
  }

  void _submit() {
    final error = validateSplit(
      sourceKind: 'quote',
      source: _source,
      allocated: widget.allocated,
      targets: _plan,
      reuse: _reuse,
    );
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, SplitDialogResult(targets: _plan, reuse: _reuse));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = orderedItemGroups(widget.items, (DialogItem i) => i.groupLabel);
    final plan = _plan;
    final over = reusedItemIds(source: _source, allocated: widget.allocated, targets: plan);
    final unassigned = [
      for (final item in widget.items)
        if (item.quantity - _allocated(item) - plan.fold(Decimal.zero, (sum, t) => sum + (t.quantities[item.id] ?? Decimal.zero)) >
            Decimal.zero)
          item,
    ];
    return AlertDialog(
      title: const Text('Angebot aufteilen'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Je Nachfolger die Menge jeder Position. Es entstehen nur Entwürfe — nichts wird '
                  'finalisiert, gebucht oder versendet.'),
              const SizedBox(height: 12),
              for (final (index, target) in _targets.indexed)
                Card(
                  child: ListTile(
                    title: Row(
                      children: [
                        Text('Nachfolger ${index + 1}: '),
                        DropdownButton<String>(
                          key: Key('split-kind-$index'),
                          value: target.kind,
                          items: [
                            for (final e in widget.targetLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                          ],
                          onChanged: (v) => setState(() => target.kind = v!),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      '${plan[index].quantities.values.where((q) => q > Decimal.zero).length} Positionen · ${_total(target)}',
                      key: Key('split-summary-$index'),
                    ),
                    trailing: _targets.length > 1
                        ? IconButton(
                            tooltip: 'Nachfolger entfernen',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              for (final c in _targets.removeAt(index).quantities.values) {
                                c.dispose();
                              }
                            }),
                          )
                        : null,
                  ),
                ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Nachfolger hinzufügen'),
                onPressed: () => setState(() => _addTarget(widget.targetLabels.keys.first)),
              ),
              for (final group in groups) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(group.label ?? 'Ohne Gruppe', style: theme.textTheme.titleSmall)),
                      PopupMenuButton<int>(
                        tooltip: 'Gruppe zuordnen',
                        onSelected: (i) => setState(() {
                          _assignGroup(group.items, i);
                          _error = null;
                        }),
                        itemBuilder: (_) => [
                          for (var i = 0; i < _targets.length; i++)
                            PopupMenuItem(value: i, child: Text('Ganze Gruppe → Nachfolger ${i + 1}')),
                          const PopupMenuItem(value: -1, child: Text('Gruppe nicht übernehmen')),
                        ],
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Text('Gruppe zuordnen'),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final item in group.items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.description),
                        Text(
                          'Angebot ${item.quantityLabel} · schon verteilt ${_formatQuantity(_allocated(item), item.unit)}'
                          ' · offen ${_formatQuantity(_rest(item), item.unit)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: over.contains(item.id) ? theme.colorScheme.error : null,
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final (index, target) in _targets.indexed)
                              SizedBox(
                                width: 110,
                                child: TextField(
                                  key: Key('split-qty-$index-${item.id}'),
                                  controller: target.quantities[item.id],
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(labelText: 'Nachfolger ${index + 1}', isDense: true),
                                  onChanged: (_) => setState(() => _error = null),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
              if (unassigned.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Noch nicht zugeordnet: ${unassigned.map((i) => i.description).join(', ')}',
                    key: const Key('split-unassigned'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (over.isNotEmpty)
                CheckboxListTile(
                  key: const Key('split-reuse'),
                  contentPadding: EdgeInsets.zero,
                  value: _reuse,
                  title: const Text('Bewusst erneut verwenden'),
                  subtitle: Text('Mehr als offen: ${[
                    for (final i in widget.items)
                      if (over.contains(i.id)) i.description,
                  ].join(', ')}. Wird am Nachfolger vermerkt.'),
                  onChanged: (v) => setState(() {
                    _reuse = v!;
                    _error = null;
                  }),
                ),
              if (_error != null)
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: _submit, child: const Text('Entwürfe anlegen')),
      ],
    );
  }
}

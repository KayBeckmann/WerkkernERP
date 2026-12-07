import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show Money, SupplierPriceBasis;

/// Eingaben der Packungseinheit eines Lieferantenpreises (A1/C5-Nachtrag,
/// Kay 07.12.2026): Bestelleinheit, Inhalt, Preis netto oder brutto mit
/// Steuersatz. Offline und online gleich.
class SupplierPackagingValues {
  const SupplierPackagingValues({
    this.orderUnit,
    this.packQuantity,
    this.priceIsGross = false,
    this.vatRatePercent = 19,
  });
  final String? orderUnit;

  /// Dezimaltext („100“, „2.5“); `null` = 1.
  final String? packQuantity;
  final bool priceIsGross;
  final double vatRatePercent;
}

/// Zustand der Eingabefelder; [read] liefert die Werte oder einen
/// Fehlertext.
class SupplierPackagingController {
  SupplierPackagingController([SupplierPackagingValues initial = const SupplierPackagingValues()])
      : orderUnit = TextEditingController(text: initial.orderUnit),
        packQuantity = TextEditingController(text: initial.packQuantity?.replaceAll('.', ',')),
        vatRate = TextEditingController(text: _fmt(initial.vatRatePercent)),
        priceIsGross = initial.priceIsGross;

  final TextEditingController orderUnit;
  final TextEditingController packQuantity;
  final TextEditingController vatRate;
  bool priceIsGross;

  static String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString().replaceAll('.', ',');

  ({SupplierPackagingValues? values, String? error}) read() {
    final qtyText = packQuantity.text.trim().replaceAll(',', '.');
    final qty = qtyText.isEmpty ? null : Decimal.tryParse(qtyText);
    if (qtyText.isNotEmpty && (qty == null || qty <= Decimal.zero)) {
      return (values: null, error: 'Inhalt muss eine Zahl größer 0 sein (leer = 1).');
    }
    final vat = double.tryParse(vatRate.text.trim().replaceAll(',', '.'));
    if (vat == null || vat < 0 || vat >= 100) return (values: null, error: 'USt-Satz von 0 bis 99 %.');
    final unit = orderUnit.text.trim();
    return (
      values: SupplierPackagingValues(
        orderUnit: unit.isEmpty ? null : unit,
        packQuantity: qty == null || qty == Decimal.one ? null : qty.toString(),
        priceIsGross: priceIsGross,
        vatRatePercent: vat,
      ),
      error: null,
    );
  }

  void dispose() {
    orderUnit.dispose();
    packQuantity.dispose();
    vatRate.dispose();
  }
}

/// Felder unter dem Preisfeld; [priceText] ist der eingegebene Preis je
/// Bestelleinheit (für die Stückpreis-Anzeige).
class SupplierPackagingFields extends StatefulWidget {
  const SupplierPackagingFields({
    super.key,
    required this.controller,
    required this.priceText,
    this.articleUnit,
    this.smallBusinessExempt = false,
    this.error,
  });
  final SupplierPackagingController controller;
  final String priceText;
  final String? articleUnit;
  final bool smallBusinessExempt;
  final String? error;

  @override
  State<SupplierPackagingFields> createState() => _SupplierPackagingFieldsState();
}

class _SupplierPackagingFieldsState extends State<SupplierPackagingFields> {
  SupplierPackagingController get _c => widget.controller;

  String? get _unitHint {
    final values = _c.read().values;
    if (values == null || widget.priceText.trim().isEmpty) return null;
    final basis = SupplierPriceBasis(
      priceCents: Money.fromEuroString(widget.priceText).cents,
      packQuantity: values.packQuantity == null ? null : Decimal.parse(values.packQuantity!),
      isGross: values.priceIsGross,
      vatRatePercent: values.vatRatePercent,
    );
    final unit = widget.articleUnit ?? 'Einheit';
    return '≙ ${basis.unitCost(smallBusinessExempt: widget.smallBusinessExempt)} je $unit '
        '${widget.smallBusinessExempt ? 'brutto (Kleinunternehmer, ohne Vorsteuer)' : 'netto'}';
  }

  @override
  Widget build(BuildContext context) {
    final hint = _unitHint;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SegmentedButton<bool>(
            key: const Key('supplier-price-gross'),
            segments: const [
              ButtonSegment(value: false, label: Text('Netto')),
              ButtonSegment(value: true, label: Text('Brutto')),
            ],
            selected: {_c.priceIsGross},
            onSelectionChanged: (value) => setState(() => _c.priceIsGross = value.single),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('supplier-order-unit'),
                controller: _c.orderUnit,
                decoration: const InputDecoration(labelText: 'Bestelleinheit', hintText: 'z. B. Packung'),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 110,
              child: TextField(
                key: const Key('supplier-pack-quantity'),
                controller: _c.packQuantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: 'Inhalt', suffixText: widget.articleUnit),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 80,
              child: TextField(
                key: const Key('supplier-vat-rate'),
                controller: _c.vatRate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'USt', suffixText: '%'),
              ),
            ),
          ],
        ),
        if (widget.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(widget.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          )
        else if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(hint, key: const Key('supplier-unit-cost'), style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}

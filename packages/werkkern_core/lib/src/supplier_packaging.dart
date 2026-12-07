/// A1/C5-Nachtrag: Bestell-/Verpackungseinheit und Verbrauchseinheit
/// trennen. Ein Artikel wird je Lieferant in einer Bestelleinheit (z. B.
/// „Packung“ mit 100 Stück) zu einem Preis je Bestelleinheit eingekauft,
/// im Lager, Auftrag und Kundenbeleg aber in der Verbrauchseinheit des
/// Artikels gezählt. Kay, 07.12.2026: Der Inhalt hängt am Lieferanten;
/// Einkaufspreise kommen netto oder brutto vor und werden bei der Eingabe
/// so gekennzeichnet. Reines Dart — Offline-App und Server rechnen gleich.
library;

import 'package:decimal/decimal.dart';

import 'money.dart';

/// Einkaufspreis eines Lieferanten für einen Artikel.
class SupplierPriceBasis {
  const SupplierPriceBasis({
    required this.priceCents,
    this.packQuantity,
    this.isGross = false,
    this.vatRatePercent = 19,
  });

  /// Preis je Bestelleinheit in Cent, so wie eingegeben (netto oder brutto).
  final int priceCents;

  /// Inhalt einer Bestelleinheit in Verbrauchseinheiten; `null` = 1
  /// (Bestelleinheit = Artikeleinheit, das Verhalten vor diesem Nachtrag).
  final Decimal? packQuantity;

  /// `true`: [priceCents] enthält die Umsatzsteuer des Lieferanten.
  final bool isGross;
  final double vatRatePercent;

  /// Inhalt, mindestens 1 Verbrauchseinheit (unbekannt/ungültig = 1).
  Decimal get packSize {
    final q = packQuantity;
    return q == null || q <= Decimal.zero ? Decimal.one : q;
  }

  Decimal get _vatFactor =>
      Decimal.one + (Decimal.parse(vatRatePercent.toString()) / Decimal.fromInt(100)).toDecimal(scaleOnInfinitePrecision: 10);

  /// Nettopreis der Bestelleinheit in Cent (ungerundet).
  Decimal get packNetCents => isGross
      ? (Decimal.fromInt(priceCents) / _vatFactor).toDecimal(scaleOnInfinitePrecision: 10)
      : Decimal.fromInt(priceCents);

  /// Bruttopreis der Bestelleinheit in Cent (ungerundet).
  Decimal get packGrossCents => isGross ? Decimal.fromInt(priceCents) : Decimal.fromInt(priceCents) * _vatFactor;

  /// Kostenbasis der Bestelleinheit: netto, bei Kleinunternehmern (§ 19
  /// UStG, kein Vorsteuerabzug) brutto — nie automatisch Vorsteuerabzug
  /// unterstellen.
  Decimal packCostCents({required bool smallBusinessExempt}) => smallBusinessExempt ? packGrossCents : packNetCents;

  /// Kosten je Verbrauchseinheit in Cent (ungerundet, für Vergleiche und
  /// die Kalkulation — gerundet wird erst der Verkaufspreis).
  Decimal unitCostCents({required bool smallBusinessExempt}) =>
      (packCostCents(smallBusinessExempt: smallBusinessExempt) / packSize).toDecimal(scaleOnInfinitePrecision: 10);

  /// Kosten je Verbrauchseinheit, kaufmännisch auf Cent gerundet (Anzeige).
  Money unitCost({required bool smallBusinessExempt}) =>
      Money.fromCents(unitCostCents(smallBusinessExempt: smallBusinessExempt).round().toBigInt().toInt());
}

/// Netto-Verkaufspreis je Verbrauchseinheit: Stückkosten × (1 + Aufschlag
/// der Artikelgruppe / 100), **einmal** am Ende kaufmännisch gerundet
/// (der Restcent einer Packung verschwindet so nicht in jedem Zwischenschritt).
/// `null` ohne Einkaufspreis — ein manueller VK hat Vorrang (Aufrufer).
Money? calculateUnitSalePrice({
  required SupplierPriceBasis? basis,
  required double? articleGroupMarkupPercent,
  bool smallBusinessExempt = false,
}) {
  if (basis == null) return null;
  final unit = basis.unitCostCents(smallBusinessExempt: smallBusinessExempt);
  final markup = articleGroupMarkupPercent == null
      ? Decimal.one
      : Decimal.one +
          (Decimal.parse(articleGroupMarkupPercent.toString()) / Decimal.fromInt(100)).toDecimal(scaleOnInfinitePrecision: 10);
  return Money.fromCents((unit * markup).round().toBigInt().toInt());
}

/// Wie viele Bestelleinheiten für [units] Verbrauchseinheiten nötig sind
/// (aufgerundet; 250 Stück bei 100er-Packung = 3 Packungen).
Decimal packsForUnits(Decimal units, Decimal packSize) {
  if (units <= Decimal.zero) return Decimal.zero;
  final exact = (units / packSize).toDecimal(scaleOnInfinitePrecision: 10);
  return exact.ceil();
}

/// Verbrauchseinheiten, die ein Wareneingang von [packs] Bestelleinheiten
/// dem Bestand zubucht.
Decimal unitsForPacks(Decimal packs, Decimal? packQuantity) =>
    packs * (packQuantity == null || packQuantity <= Decimal.zero ? Decimal.one : packQuantity);

/// Anzeige der Bestelleinheit, z. B. „Packung (100 Stk)“; ohne Inhalt die
/// Artikeleinheit.
String orderUnitLabel({String? orderUnit, Decimal? packQuantity, String? articleUnit}) {
  final unit = (orderUnit == null || orderUnit.trim().isEmpty) ? null : orderUnit.trim();
  final size = packQuantity == null || packQuantity <= Decimal.one ? null : packQuantity;
  if (size == null) return unit ?? articleUnit ?? 'Einheit';
  final content = '${size.toString().replaceAll('.', ',')}${articleUnit == null ? '' : ' $articleUnit'}';
  return '${unit ?? 'Packung'} ($content)';
}

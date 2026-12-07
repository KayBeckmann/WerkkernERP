/// Abweichende Rechnungsanschrift und Standorte eines Kunden (Kay,
/// 07.12.2026): „Kunden mit abweichender Rechnungsadresse und mit
/// mehreren Standorten (Vermieter … Baustelle sind dann die
/// Mietobjekte)“ — ausdrücklich allgemein, genauso für Hauptverwaltung
/// mit Niederlassungen. Reines Dart, damit Offline-App und Server Beleg-
/// Anschrift, Standortzeile und E-Rechnung gleich bilden.
library;

import 'dart:convert';

import 'einvoice_party.dart';
import 'recipient.dart';

bool _has(String? s) => s != null && s.trim().isNotEmpty;
String? _trim(String? s) => _has(s) ? s!.trim() : null;

/// Abweichende Rechnungsanschrift je Kunde; `null`, solange Straße, PLZ
/// oder Ort fehlen (dann gilt die Hauptanschrift). [recipient] ist die
/// optionale Empfängerzeile unter dem Kundennamen, z. B. „Buchhaltung“
/// oder „c/o Hausverwaltung Muster“.
PostalAddress? billingAddressFromFields({
  String? recipient,
  String? street,
  String? postalCode,
  String? city,
  String? countryCode,
}) {
  if (!_has(street) || !_has(postalCode) || !_has(city)) return null;
  return PostalAddress(
    additionalLine: _trim(recipient),
    street: street!.trim(),
    postalCode: postalCode!.trim(),
    city: city!.trim(),
    countryCode: _has(countryCode) ? countryCode!.trim().toUpperCase() : 'DE',
  );
}

/// Welche Anschrift ein Beleg trägt. `auto`: Rechnungsdokumente
/// (Rechnung, Proforma, Gutschrift — wie beim Mailversand,
/// [billingDocumentKinds]) gehen an die Rechnungsanschrift, Angebot,
/// Auftrag und Lieferschein an die Hauptanschrift. `main`/`billing`
/// legen es je Beleg fest.
enum DocumentAddressChoice {
  auto,
  main,
  billing;

  static DocumentAddressChoice parse(String? value) =>
      DocumentAddressChoice.values.where((c) => c.name == value).firstOrNull ?? DocumentAddressChoice.auto;

  /// Wert für die Datenbank: `null` = [auto].
  String? get stored => this == DocumentAddressChoice.auto ? null : name;

  String get label => switch (this) {
        DocumentAddressChoice.auto => 'Automatisch',
        DocumentAddressChoice.main => 'Hauptanschrift',
        DocumentAddressChoice.billing => 'Rechnungsanschrift',
      };
}

/// `true`, wenn der Beleg an die abweichende Rechnungsanschrift geht.
bool usesBillingAddress({required String kind, String? choice, required bool hasBillingAddress}) {
  if (!hasBillingAddress) return false;
  return switch (DocumentAddressChoice.parse(choice)) {
    DocumentAddressChoice.auto => billingDocumentKinds.contains(kind),
    DocumentAddressChoice.main => false,
    DocumentAddressChoice.billing => true,
  };
}

/// Auf welchen Belegen der Ansprechpartner vor Ort steht (Kay: nicht auf
/// der Rechnung). Der Stundenzettel zeigt ihn ebenfalls.
const siteContactDocumentKinds = {'order', 'deliveryNote'};

/// Standort eines Kunden zum Finalisierungszeitpunkt — Leistungsort auf
/// allen Belegen und Lieferanschrift der E-Rechnung. Spätere Änderungen
/// am Standort ändern finalisierte Belege nicht.
class SiteSnapshot {
  const SiteSnapshot({
    required this.name,
    this.reference,
    this.address = const PostalAddress(),
    this.detail,
    this.contactName,
    this.contactPhone,
  });

  /// Bezeichnung, z. B. „Niederlassung Kiel“ oder „MFH Hauptstraße 5“.
  final String name;

  /// Standort- oder Kostenstellennummer des Kunden.
  final String? reference;
  final PostalAddress address;

  /// Bereich am Beleg, z. B. „Whg. 3, 2. OG links“ oder „Halle 4“.
  final String? detail;
  final String? contactName;
  final String? contactPhone;

  /// „Niederlassung Kiel (Nr. 4711)“
  String get title => _has(reference) ? '${name.trim()} (Nr. ${reference!.trim()})' : name.trim();

  /// Eine Zeile fürs PDF: Titel · Anschrift · Bereich.
  String get line => [title, ?address.inline, ?_trim(detail)].join(' · ');

  /// „Name, Telefon“; `null` ohne Ansprechpartner.
  String? get contactLine {
    final parts = [?_trim(contactName), ?_trim(contactPhone)];
    return parts.isEmpty ? null : parts.join(', ');
  }

  EInvoiceShipTo get shipTo => EInvoiceShipTo(
        name: _has(detail) ? '${name.trim()}, ${detail!.trim()}' : name.trim(),
        locationId: _trim(reference),
        address: address,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'reference': reference,
        'address': address.toJson(),
        'detail': detail,
        'contactName': contactName,
        'contactPhone': contactPhone,
      };

  factory SiteSnapshot.fromJson(Map<String, Object?> j) => SiteSnapshot(
        name: j['name'] as String? ?? '',
        reference: j['reference'] as String?,
        address: j['address'] is Map ? PostalAddress.fromJson((j['address'] as Map).cast()) : const PostalAddress(),
        detail: j['detail'] as String?,
        contactName: j['contactName'] as String?,
        contactPhone: j['contactPhone'] as String?,
      );

  String encode() => jsonEncode(toJson());

  /// `null` bei leerem oder kaputtem Wert (Altbelege, Entwürfe).
  static SiteSnapshot? decode(String? json) {
    if (json == null || json.isEmpty) return null;
    try {
      return SiteSnapshot.fromJson((jsonDecode(json) as Map).cast());
    } on FormatException {
      return null;
    }
  }
}

/// Baut den Schnappschuss aus Stammdaten; `null` ohne Standort. Ein
/// Bereich ohne Standort wird als eigener Leistungsort gedruckt, damit
/// eine Angabe wie „Whg. 3“ nicht verloren geht.
SiteSnapshot? siteSnapshotFrom({
  String? name,
  String? reference,
  String? street,
  String? postalCode,
  String? city,
  String? countryCode,
  String? detail,
  String? contactName,
  String? contactPhone,
}) {
  if (!_has(name)) {
    return _has(detail) ? SiteSnapshot(name: detail!.trim()) : null;
  }
  return SiteSnapshot(
    name: name!.trim(),
    reference: _trim(reference),
    address: PostalAddress(
      street: _trim(street),
      postalCode: _trim(postalCode),
      city: _trim(city),
      countryCode: _has(countryCode) ? countryCode!.trim().toUpperCase() : 'DE',
    ),
    detail: _trim(detail),
    contactName: _trim(contactName),
    contactPhone: _trim(contactPhone),
  );
}

/// Suchtext eines Standorts (Name, Nummer, Anschrift) — Kunden- und
/// Belegsuche finden damit z. B. „Hauptstr. 5“ → Vermieter.
bool siteMatches(String query, {String? name, String? reference, String? street, String? postalCode, String? city}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return [name, reference, street, postalCode, city].any((v) => v != null && v.toLowerCase().contains(q));
}

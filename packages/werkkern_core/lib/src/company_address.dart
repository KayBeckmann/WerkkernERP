/// Eindeutige Firmenanschrift (A5/C15-Nachtrag „Redundante Firmenadresse
/// abschaffen“): Straße, PLZ und Ort sind die einzige Quelle. Der alte
/// Freitext gilt nur noch als Rückfall, solange keines der strukturierten
/// Felder gepflegt ist (Altbestand vor der Übernahme).
library;

import 'einvoice_party.dart';

bool _has(String? s) => s != null && s.trim().isNotEmpty;

/// Anzeige fürs PDF („Straße\nPLZ Ort“, Land nur außerhalb DE).
String? companyAddressDisplay({
  String? street,
  String? postalCode,
  String? city,
  String? countryCode,
  String? legacy,
}) {
  if (_has(street) || _has(postalCode) || _has(city)) {
    return PostalAddress(
      street: street,
      postalCode: postalCode,
      city: city,
      countryCode: _has(countryCode) ? countryCode!.trim().toUpperCase() : 'DE',
    ).display;
  }
  return _has(legacy) ? legacy!.trim() : null;
}

/// Fehlende Pflichtteile der Firmenanschrift als Feldnamen (leer = vollständig).
List<String> missingCompanyAddressFields({String? street, String? postalCode, String? city}) => [
      if (!_has(street)) 'Straße und Hausnummer',
      if (!_has(postalCode)) 'PLZ',
      if (!_has(city)) 'Ort',
    ];

/// Übernahmevorschlag aus dem alten Freitext — nur, solange die
/// strukturierten Felder leer sind und der Freitext eindeutig zerlegbar
/// ist (PLZ-Zeile erkannt). `null` = nichts vorzuschlagen.
PostalAddress? legacyCompanyAddressProposal({String? street, String? postalCode, String? city, String? legacy}) {
  if (_has(street) || _has(postalCode) || _has(city) || !_has(legacy)) return null;
  final parsed = parsePostalAddress(legacy);
  return _has(parsed.postalCode) && _has(parsed.city) ? parsed : null;
}

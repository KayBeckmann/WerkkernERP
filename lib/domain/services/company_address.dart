import 'package:werkkern_client/werkkern_client.dart' show OnlineCompanyProfile;
import 'package:werkkern_core/werkkern_core.dart' show companyAddressDisplay;

import '../../data/database/database.dart';

/// Eindeutige Firmenanschrift einer Offline-Firma (A5/C15-Nachtrag):
/// Straße/PLZ/Ort, der alte Freitext nur ohne diese Felder.
String? companyAddressOf(Company company) => companyAddressDisplay(
      street: company.street,
      postalCode: company.postalCode,
      city: company.city,
      countryCode: company.countryCode,
      legacy: company.address,
    );

/// Dasselbe für die Online-Firma (`OnlineCompanyProfile`); ein Beleg-
/// Schnappschuss trägt nur den Text und bleibt damit unverändert.
extension OnlineCompanyAddress on OnlineCompanyProfile {
  String? get displayAddress =>
      companyAddressDisplay(street: street, postalCode: postalCode, city: city, countryCode: countryCode, legacy: address);
}

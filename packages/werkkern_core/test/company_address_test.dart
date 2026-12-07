import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

/// A5/C15-Nachtrag: Firmenanschrift nur noch aus Straße/PLZ/Ort.
void main() {
  test('strukturiert hat Vorrang vor dem alten Freitext', () {
    expect(
      companyAddressDisplay(street: 'Musterstraße 1', postalCode: '23966', city: 'Wismar', legacy: 'Alt 9, 10115 Berlin'),
      'Musterstraße 1\n23966 Wismar',
    );
    expect(companyAddressDisplay(street: 'Rue 1', postalCode: '1000', city: 'Bruxelles', countryCode: 'be'), 'Rue 1\n1000 Bruxelles\nBelgien');
  });

  test('ohne strukturierte Felder gilt der Freitext, ohne beides nichts', () {
    expect(companyAddressDisplay(legacy: ' Alt 9\n10115 Berlin '), 'Alt 9\n10115 Berlin');
    expect(companyAddressDisplay(), isNull);
    expect(companyAddressDisplay(street: ' ', legacy: ''), isNull);
  });

  test('fehlende Felder werden benannt', () {
    expect(missingCompanyAddressFields(street: 'A 1', postalCode: '', city: null), ['PLZ', 'Ort']);
    expect(missingCompanyAddressFields(street: 'A 1', postalCode: '1', city: 'X'), isEmpty);
  });

  test('Übernahmevorschlag nur bei leeren Feldern und eindeutigem Freitext', () {
    final p = legacyCompanyAddressProposal(legacy: 'Musterstraße 1, 23966 Wismar')!;
    expect((p.street, p.postalCode, p.city), ('Musterstraße 1', '23966', 'Wismar'));
    expect(legacyCompanyAddressProposal(city: 'Wismar', legacy: 'Musterstraße 1, 23966 Wismar'), isNull);
    expect(legacyCompanyAddressProposal(legacy: 'irgendwo'), isNull);
  });
}

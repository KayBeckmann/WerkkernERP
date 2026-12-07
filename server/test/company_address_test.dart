import 'package:test/test.dart';

import 'support/module_harness.dart';

void main() => runCompanyAddressTests(inMemoryRepositories);

/// A5/C15-Nachtrag: Straße/PLZ/Ort sind die einzige Firmenanschrift; der
/// alte Freitext gilt nur noch ohne strukturierte Felder.
void runCompanyAddressTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'];

  test('Strukturierte Anschrift ersetzt den Freitext, auch im Beleg-Schnappschuss', () async {
    final c = await h.company('a@example.com', permissions: permissions);
    // Altbestand: nur Freitext.
    final legacy = await c.put('/company/profile', {'address': 'Alt 9\n10115 Berlin', 'taxNumber': '1/2/3'});
    expect(legacy['address'], 'Alt 9\n10115 Berlin');
    // Strukturierte Felder gepflegt: ein mitgesandter Freitext älterer Clients zählt nicht.
    final profile = await c.put('/company/profile', {
      'address': 'Veraltet 1, 99999 Irgendwo',
      'street': 'Musterstraße 1',
      'postalCode': '23966',
      'city': 'Wismar',
      'taxNumber': '1/2/3',
    });
    expect(profile['address'], 'Musterstraße 1\n23966 Wismar');

    final customer = await c.post('/customers', {'name': 'Meyer', 'address': 'Weg 2\n23966 Wismar'});
    final draft = await c.post('/documents', {
      'kind': 'invoice',
      'customerId': customer['id'],
      'items': [
        {'kind': 'text', 'description': 'Prüfung', 'quantity': '1', 'unitPriceCents': 1000, 'vatRatePercent': 19},
      ],
    });
    final finalized = await c.post('/documents/${draft['id']}/finalize', {'version': draft['version']});
    expect((finalized['companySnapshot'] as Map)['address'], 'Musterstraße 1\n23966 Wismar');
  });
}

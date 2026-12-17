import 'package:test/test.dart';
import 'package:werkkern_client/werkkern_client.dart';

import 'support/module_harness.dart';

void main() => runCustomerHourlyRateTests(inMemoryRepositories);

/// A5/C15-Nachtrag online (Kay, 07.12.2026): eigene Stundensätze je Kunde
/// und Rolle — Vorrang vor dem Verrechnungssatz der Rolle, wie offline.
void runCustomerHourlyRateTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = [
    'customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize',
    'timeTracking.read', 'timeTracking.write',
  ];
  const modules = {'orders', 'timeTracking'};

  test('pflegen, entfernen, Rechte; Umwandlung nutzt den Kundensatz', () async {
    final c = await h.company('rates@example.com', permissions: permissions, modules: modules);
    final api = c.client;
    final monteur = await api.saveStaffRole(name: 'Monteur', hourlyCostCents: 0, hourlyBillingCents: 6500);
    final meister = await api.saveStaffRole(name: 'Meister', hourlyCostCents: 0, hourlyBillingCents: 8500);
    final meyer = (await c.post('/customers', {'name': 'Meyer'}))['id'] as String;
    final schulz = (await c.post('/customers', {'name': 'Schulz'}))['id'] as String;

    await api.setCustomerHourlyRate(meyer, meister.id, 7900);
    await api.setCustomerHourlyRate(meyer, monteur.id, 5500);
    await api.setCustomerHourlyRate(meyer, monteur.id, 5600);
    expect(await api.customerHourlyRates(meyer), {meister.id: 7900, monteur.id: 5600});
    expect(await api.customerHourlyRates(schulz), isEmpty);
    await api.setCustomerHourlyRate(schulz, monteur.id, 6000);
    await api.setCustomerHourlyRate(schulz, monteur.id, null);
    expect(await api.customerHourlyRates(schulz), isEmpty);

    await expectLater(c.put('/customers/$meyer/hourly-rates/fremd', {'billingRateCents': 1}), throwsStatus(404));
    await expectLater(c.put('/customers/fremd/hourly-rates/${monteur.id}', {'billingRateCents': 1}), throwsStatus(404));
    await expectLater(c.put('/customers/$meyer/hourly-rates/${monteur.id}', {'billingRateCents': -1}), throwsStatus(400));
    // Nicht-Admins dürfen lesen, aber nicht pflegen.
    final member = await h.member(c, 'monteur@example.com');
    expect(await member.customerHourlyRates(meyer), {meister.id: 7900, monteur.id: 5600});
    await expectLater(member.setCustomerHourlyRate(meyer, monteur.id, 1), throwsStatus(403));

    final order = await c.post('/documents', {
      'kind': 'order',
      'customerId': meyer,
      'items': [
        {
          'kind': 'hours',
          'description': 'Monteur',
          'quantity': '4',
          'unitPriceCents': 6000,
          'vatRatePercent': 19,
          'unit': 'h',
          'staffRoleId': monteur.id,
        },
      ],
    });
    for (final (hours, role) in [('3', monteur.id), ('2', meister.id)]) {
      await c.post('/time-entries', {'date': '2026-12-07', 'hours': hours, 'documentId': order['id'], 'staffRoleId': role});
    }
    await c.post('/documents/${order['id']}/finalize', {'version': order['version']});
    final preview = await c.get('/documents/${order['id']}/convert-preview', query: {'kind': 'invoice'});
    final invoice = await c.post('/documents/${order['id']}/convert', {
      'kind': 'invoice',
      'itemIds': <String>[],
      'bookedHours': [for (final l in (preview['bookedHours'] as List).cast<Map>()) l['key']],
    });
    final prices = {
      for (final i in (invoice['items'] as List).cast<Map>())
        if (i['kind'] == 'hours') i['staffRoleId']: i['unitPriceCents'],
    };
    expect(prices[monteur.id], 6000, reason: 'im Auftrag vereinbart');
    expect(prices[meister.id], 7900, reason: 'Kundensatz statt 85 € Rollensatz');

    // Rolle gelöscht: Kundensatz verschwindet mit.
    await api.deleteStaffRole(meister.id);
    expect(await api.customerHourlyRates(meyer), {monteur.id: 5600});
  });

  test('ohne Modul Zeiterfassung kein Pflegen', () async {
    final c = await h.company('ohne@example.com', permissions: permissions, modules: {'orders'});
    final customer = (await c.post('/customers', {'name': 'Meyer'}))['id'] as String;
    await expectLater(c.put('/customers/$customer/hourly-rates/x', {'billingRateCents': 1}), throwsStatus(403));
  });
}

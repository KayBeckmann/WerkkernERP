import 'package:test/test.dart';
import 'support/module_harness.dart';

void main() => runServicePeriodTests(inMemoryRepositories);

/// Leistungszeitraum und änderbares Belegdatum (Kay, 02.12.2026).
void runServicePeriodTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'];
  const items = [
    {'kind': 'text', 'description': 'Montage', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
  ];

  test('Zeitraum anlegen, ändern, auf Datum zurückführen; Ende vor Beginn abgelehnt', () async {
    final c = await h.company('period@example.org', permissions: permissions, modules: {'orders'});
    final customer = await c.post('/customers', {'name': 'Kunde'});
    final d = await c.post('/documents', {
      'kind': 'order',
      'customerId': customer['id'],
      'issueDate': '2026-12-02',
      'serviceDate': '2026-12-01',
      'serviceDateEnd': '2026-12-05',
      'items': items,
    });
    expect([d['issueDate'], d['serviceDate'], d['serviceDateEnd']], ['2026-12-02', '2026-12-01', '2026-12-05']);
    final id = d['id'] as String;

    await expectLater(
      c.put('/documents/$id', {'version': d['version'], 'items': items, 'serviceDate': '2026-12-09'}),
      throwsStatus(400),
      reason: 'Ende vor Beginn',
    );
    final same = await c.put('/documents/$id', {
      'version': d['version'],
      'items': items,
      'issueDate': '2026-12-03',
      'serviceDateEnd': '2026-12-01',
    });
    expect([same['issueDate'], same['serviceDate'], same['serviceDateEnd']], ['2026-12-03', '2026-12-01', null],
        reason: 'gleiche Daten = Leistungsdatum');

    final ranged = await c.put('/documents/$id', {'version': same['version'], 'items': items, 'serviceDateEnd': '2026-12-04'});
    expect(ranged['serviceDateEnd'], '2026-12-04');
    final order = await c.post('/documents/$id/finalize', {'version': ranged['version']});
    final invoice = await c.post('/documents/${order['id']}/convert', {'kind': 'invoice'});
    expect([invoice['serviceDate'], invoice['serviceDateEnd']], ['2026-12-01', '2026-12-04'], reason: 'Umwandlung übernimmt den Zeitraum');
  });

  test('nur das Ende angegeben = Leistungsdatum', () async {
    final c = await h.company('end@example.org', permissions: permissions, modules: {'orders'});
    final customer = await c.post('/customers', {'name': 'Kunde'});
    final d = await c.post('/documents', {
      'kind': 'invoice',
      'customerId': customer['id'],
      'issueDate': '2026-12-02',
      'serviceDateEnd': '2026-11-28',
      'items': items,
    });
    expect([d['serviceDate'], d['serviceDateEnd']], ['2026-11-28', null]);
  });
}

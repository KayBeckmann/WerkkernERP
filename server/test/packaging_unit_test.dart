import 'package:test/test.dart';

import 'support/module_harness.dart';

void main() => runPackagingUnitTests(inMemoryRepositories);

/// A1/C5-Nachtrag online (Kay, 07.12.2026): Packung beim Lieferanten,
/// Stück im Lager; Preise netto oder brutto. Gleiche Regeln wie offline.
void runPackagingUnitTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = [
    'customers.read', 'customers.write', 'articles.read', 'articles.write', 'invoices.read', 'invoices.write',
    'invoices.finalize', 'stock.read', 'stock.write', 'purchaseOrders.read', 'purchaseOrders.write',
    'accounting.read', 'accounting.write',
  ];
  const modules = {'bestellwesen', 'lagerbestand', 'buchhaltung', 'orders'};

  Future<({CompanyClient c, String baumarkt, String gross, String duebel})> setup(String email) async {
    final c = await h.company(email, permissions: permissions, modules: modules);
    final baumarkt = (await c.post('/suppliers', {'name': 'Baumarkt'}))['id'] as String;
    final gross = (await c.post('/suppliers', {'name': 'Großhandel'}))['id'] as String;
    final group = await c.post('/article-groups', {'name': 'Befestigung', 'markupPercent': 25});
    final duebel = (await c.post('/articles', {
      'name': 'Dübel 6 mm',
      'unit': 'Stk',
      'articleGroupId': group['id'],
      'defaultSupplierId': baumarkt,
      'minimumStock': '120',
    }))['id'] as String;
    await c.put('/articles/$duebel/prices/$baumarkt', {
      'purchasePriceCents': 595,
      'orderUnit': 'Packung',
      'packQuantity': '100',
      'priceIsGross': true,
      'vatRatePercent': 19,
    });
    await c.put('/articles/$duebel/prices/$gross', {'purchasePriceCents': 240, 'orderUnit': 'Karton', 'packQuantity': '50'});
    return (c: c, baumarkt: baumarkt, gross: gross, duebel: duebel);
  }

  test('Kalkulation je Stück, ungültiger Inhalt abgelehnt, ältere Clients löschen nichts', () async {
    final s = await setup('a@example.com');
    final article = await s.c.get('/articles/${s.duebel}');
    expect(article['calculatedSalePriceCents'], 6, reason: '595/1,19/100 × 1,25 = 6,25 → 6 ct');
    await expectLater(s.c.put('/articles/${s.duebel}/prices/${s.gross}', {'purchasePriceCents': 1, 'packQuantity': '0'}), throwsStatus(400));
    // Altes Format ohne Packungsfelder: Inhalt bleibt.
    final kept = await s.c.put('/articles/${s.duebel}/prices/${s.baumarkt}', {'purchasePriceCents': 595});
    expect((kept['packQuantity'], kept['priceIsGross']), ('100', true));
  });

  test('Bestellung in Packungen, Wareneingang in Stück, Beleg brutto; Vorschlag nach Stückkosten', () async {
    final s = await setup('b@example.com');
    final c = s.c;
    // Vorschlag: 120 Stück Fehlmenge → Standardlieferant Baumarkt → 2 Packungen.
    final suggestions = ((await c.get('/purchase-orders/suggestions'))['suggestions'] as List).cast<Map<String, Object?>>();
    final item = ((suggestions.single['items'] as List).single as Map);
    expect((item['quantity'], item['units'], item['orderUnit']), ('2', '120', 'Packung'));

    final draft = await c.post('/purchase-orders', {
      'supplierId': s.baumarkt,
      'items': [
        {'articleId': s.duebel, 'description': 'Dübel 6 mm', 'quantity': '1', 'purchasePriceCents': 595},
      ],
    });
    final line = (draft['items'] as List).single as Map;
    expect((line['packQuantity'], line['priceIsGross']), ('100', true), reason: 'aus der Lieferantenzuordnung');
    final finalized = await c.post('/purchase-orders/${draft['id']}/finalize', {'version': draft['version']});
    await c.post('/purchase-orders/${finalized['id']}/receive', {'receipts': {line['id']: '1'}});
    expect((await c.get('/articles/${s.duebel}'))['stockQuantity'], '100');
    final expenses = ((await c.get('/expenses'))['expenses'] as List).cast<Map<String, Object?>>();
    expect((expenses.single['amountGrossCents'], expenses.single['vatRatePercent']), (595, 19));
  });

  test('Bestellungen aus Auftrag: günstigster je Stück, ganze Packungen', () async {
    final s = await setup('c@example.com');
    final c = s.c;
    final customer = await c.post('/customers', {'name': 'Meyer'});
    final order = await c.post('/documents', {
      'kind': 'order',
      'customerId': customer['id'],
      'items': [
        {'kind': 'article', 'articleId': s.duebel, 'description': 'Dübel', 'quantity': '75', 'unitPriceCents': 6, 'vatRatePercent': 19},
      ],
    });
    await c.post('/documents/${order['id']}/finalize', {'version': order['version']});
    final result = await c.post('/documents/${order['id']}/purchase-orders', {'mode': 'cheapest'});
    final po = await c.get('/purchase-orders/${(result['purchaseOrderIds'] as List).single}');
    expect(po['supplierId'], s.gross, reason: '4,8 ct/Stk netto statt 5 ct/Stk');
    final line = (po['items'] as List).single as Map;
    expect((line['quantity'], line['orderUnit']), ('2', 'Karton'), reason: '75 Stück = 2 Kartons à 50');
  });
}

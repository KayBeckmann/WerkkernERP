import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:werkkern_client/werkkern_client.dart';

import 'package:werkkernerp_server/src/business/repository.dart';
import 'package:werkkernerp_server/src/business/repository_memory.dart';
import 'package:werkkernerp_server/src/repository.dart';
import 'package:werkkernerp_server/src/repository_memory.dart';
import 'package:werkkernerp_server/src/router.dart';

import 'support/starter_groups.dart';

void main() => runDocumentSplitTests(() async => (InMemoryPhaseBRepository(), InMemoryBusinessRepository()));

/// Dokumentfluss-Nachtrag (Kay 12.12.2026) online: Kopie als neuen
/// Entwurf, Verteilungsstand und Angebot aufteilen — wie offline.
void runDocumentSplitTests(Future<(PhaseBRepository, BusinessRepository)> Function() create) {
  late HttpServer server;
  late WerkkernApiClient c;
  late String customerId;
  late String baseUrl;
  Matcher status(int code) => throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', code));

  setUp(() async {
    final (repository, business) = await create();
    server = await shelf_io.serve(PhaseBRouter(repository: repository, business: business).handler.call, InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}';
    c = WerkkernApiClient(baseUrl: Uri.parse(baseUrl));
    await c.register('chef@example.com', 'passwort-12345');
    final companyId = await c.createCompany((await c.login('chef@example.com', 'passwort-12345')).identityToken, 'Firma');
    await c.selectCompany((await c.login('chef@example.com', 'passwort-12345')).identityToken, companyId);
    await clearGroupPermissions(c);
    final own = (await c.groups()).firstWhere((g) => g.name == 'Projektleiter').id;
    for (final p in ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize']) {
      await c.setGroupPermission(own, p, granted: true);
    }
    await c.setModules({'quotes', 'orders', 'creditNotes'});
    customerId = (await c.createCustomer(const OnlineCustomer(id: '', name: 'Meyer'))).id;
  });
  tearDown(() => server.close(force: true));

  Future<OnlineDocument> finalizedQuote() async {
    final draft = await c.request('POST', '/documents', body: {
      'kind': 'quote',
      'customerId': customerId,
      'items': [
        {'kind': 'article', 'description': 'Kabel', 'quantity': '10', 'unitPriceCents': 1000, 'vatRatePercent': 19, 'groupLabel': 'Halle A'},
        {'kind': 'article', 'description': 'Leuchte', 'quantity': '4', 'unitPriceCents': 5000, 'vatRatePercent': 19, 'groupLabel': 'Halle A'},
        {'kind': 'article', 'description': 'Mast', 'quantity': '2', 'unitPriceCents': 90000, 'vatRatePercent': 19, 'groupLabel': 'Halle B'},
      ],
    }) as Map<String, Object?>;
    return c.finalizeDocument(draft['id'] as String, version: draft['version'] as int);
  }

  Map<String, String> qty(OnlineDocument d) => {for (final i in d.items) i.description: i.quantity};

  test('Kopie: gewählte Positionen, neuer Entwurf ohne Bezug, Gutschrift nicht kopierbar', () async {
    final quote = await finalizedQuote();
    final ids = [for (final i in quote.items) i.id!];
    final copy = await c.copyDocument(quote.id, itemIds: {ids[0], ids[2]});
    expect((copy.kind, copy.isDraft, copy.number, copy.convertedFromId), ('quote', true, null, null));
    expect(copy.items.map((i) => i.description), ['Kabel', 'Mast']);
    expect(copy.items.every((i) => i.sourceItemId == null), isTrue);
    expect((await c.copyDocument(quote.id)).items, hasLength(3));
    await expectLater(c.copyDocument(quote.id, itemIds: {}), status(400));
    expect((await c.documentAllocation(quote.id)).values.toSet(), {'0'}, reason: 'Kopie verteilt nichts');
  });

  test('Aufteilen: zwei Aufträge mit Teilmengen, Herkunft bleibt beim Bearbeiten, Doppelung nur bewusst', () async {
    final quote = await finalizedQuote();
    final [kabel, leuchte, mast] = [for (final i in quote.items) i.id!];
    final created = await c.splitDocument(quote.id, targets: [
      (kind: 'order', quantities: {kabel: '6', leuchte: '4'}),
      (kind: 'order', quantities: {kabel: '3', mast: '2'}),
    ]);
    expect(created, hasLength(2));
    final first = await c.document(created[0]);
    expect((first.kind, first.isDraft, first.convertedFromId), ('order', true, quote.id));
    expect(qty(first), {'Kabel': '6', 'Leuchte': '4'});
    expect(first.items.map((i) => i.sourceItemId), [kabel, leuchte]);
    expect(qty(await c.document(created[1])), {'Kabel': '3', 'Mast': '2'});
    expect((await c.document(quote.id)).convertedTo, hasLength(2));
    expect(await c.documentAllocation(quote.id), {kabel: '9', leuchte: '4', mast: '2'});

    // Bearbeiten mit geänderter Bezeichnung: Herkunft reist im JSON mit.
    await c.request('PUT', '/documents/${first.id}', body: {
      'version': first.version,
      'items': [
        for (final i in first.items) {...i.toJson(), 'description': '${i.description} neu'},
      ],
    });
    expect((await c.documentAllocation(quote.id))[kabel], '9');

    // Mehr als der Rest (1 Kabel) nur bewusst; abgelehnt entsteht nichts.
    final over = [(kind: 'invoice', quantities: {kabel: '2'})];
    await expectLater(c.splitDocument(quote.id, targets: over), status(409));
    expect((await c.document(quote.id)).convertedTo, hasLength(2));
    final reused = await c.splitDocument(quote.id, targets: over, reuse: true);
    final invoice = await c.document(reused.single);
    expect((invoice.kind, invoice.items.single.sourceReused), ('invoice', true));
    expect((await c.document(quote.id)).editable, isFalse);
  });

  test('Aufteilen: Altbestand ohne Herkunft zählt, Regeln, Rechte, Firmentrennung, kein Doppel bei Wiederholung', () async {
    final quote = await finalizedQuote();
    final [kabel, _, mast] = [for (final i in quote.items) i.id!];
    final order = await c.convertDocument(quote.id, 'order');
    expect(order.items.map((i) => i.sourceItemId), [for (final i in quote.items) i.id]);
    await expectLater(c.splitDocument(quote.id, targets: [(kind: 'order', quantities: {mast: '1'})]), status(409));

    final draft = await c.request('POST', '/documents', body: {
      'kind': 'quote',
      'customerId': customerId,
      'items': [
        {'kind': 'text', 'description': 'X', 'quantity': '1', 'unitPriceCents': 100, 'vatRatePercent': 19},
      ],
    }) as Map<String, Object?>;
    final draftItem = ((draft['items'] as List).single as Map)['id'] as String;
    await expectLater(c.splitDocument(draft['id'] as String, targets: [(kind: 'order', quantities: {draftItem: '1'})]), status(409));

    final fresh = await finalizedQuote();
    final freshKabel = fresh.items.first.id!;
    await expectLater(
        c.splitDocument(fresh.id, targets: [(kind: 'deliveryNote', quantities: {freshKabel: '1'})]), status(409));

    // Wiederholter Versuch mit derselben Operations-ID legt nichts doppelt an.
    final once = await c.splitDocument(fresh.id,
        targets: [(kind: 'order', quantities: {freshKabel: '1'})], idempotencyKey: 'split-1');
    final again = await c.splitDocument(fresh.id,
        targets: [(kind: 'order', quantities: {freshKabel: '1'})], idempotencyKey: 'split-1');
    expect(again, once);
    expect((await c.document(fresh.id)).convertedTo, hasLength(1));

    // Fremde Firma sieht und teilt nichts.
    final other = WerkkernApiClient(baseUrl: Uri.parse(baseUrl));
    await other.register('fremd@example.com', 'passwort-12345');
    final otherCompany = await other.createCompany((await other.login('fremd@example.com', 'passwort-12345')).identityToken, 'Fremd');
    await other.selectCompany((await other.login('fremd@example.com', 'passwort-12345')).identityToken, otherCompany);
    await other.setModules({'quotes', 'orders'});
    await expectLater(other.splitDocument(fresh.id, targets: [(kind: 'order', quantities: {freshKabel: '1'})]), status(404));
    await expectLater(other.copyDocument(fresh.id), status(404));
    await expectLater(other.documentAllocation(fresh.id), status(404));

    // Ohne Auftragsmodul kein Auftrag als Ziel.
    await c.setModules({'quotes'});
    await expectLater(c.splitDocument(fresh.id, targets: [(kind: 'order', quantities: {freshKabel: '1'})]), status(403));
    expect(kabel, isNotEmpty);
  });
}

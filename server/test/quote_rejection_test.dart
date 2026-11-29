import 'package:test/test.dart';
import 'package:werkkern_client/werkkern_client.dart';
import 'support/module_harness.dart';

void main() => runQuoteRejectionTests(inMemoryRepositories);

void runQuoteRejectionTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = ['customers.read', 'customers.write', 'invoices.read', 'invoices.write', 'invoices.finalize'];
  Future<CompanyClient> company(String email) =>
      h.company(email, permissions: permissions, modules: {'quotes', 'orders'});
  Future<Map<String, Object?>> document(CompanyClient c, {String kind = 'quote', bool finalize = true}) async {
    final customer = await c.post('/customers', {'name': 'Kunde'});
    final d = await c.post('/documents', {
      'kind': kind,
      'customerId': customer['id'],
      'items': [
        {'kind': 'text', 'description': 'Montage', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
      ],
    });
    return finalize ? c.post('/documents/${d['id']}/finalize', {'version': d['version']}) : d;
  }

  test('Ablehnen, persistieren, wieder öffnen; keine Umwandlung bis zur Wiederöffnung', () async {
    final c = await company('reject@example.org');
    final q = await document(c);
    final id = q['id'] as String;
    final rejected = await c.client.setQuoteRejected(id, version: q['version'] as int, rejected: true);
    expect(rejected.quoteRejected, isTrue);
    final reread = await c.get('/documents/$id');
    for (final key in ['number', 'status', 'items', 'quoteValidUntil', 'customerSnapshot']) {
      expect(reread[key], q[key]);
    }
    expect((await c.client.documents(kind: 'quote')).single.quoteRejected, isTrue);
    await expectLater(c.post('/documents/$id/convert', {'kind': 'order'}), throwsStatus(409));
    await expectLater(c.client.setQuoteRejected(id, version: q['version'] as int, rejected: false), throwsStatus(409));
    final reopened = await c.client.setQuoteRejected(id, version: rejected.version, rejected: false);
    expect(reopened.quoteRejected, isFalse);
    await c.post('/documents/$id/convert', {'kind': 'order'});
    expect((await c.client.documents(kind: 'quote')).single.hasConversions, isTrue);
    await expectLater(c.client.setQuoteRejected(id, version: reopened.version, rejected: true), throwsStatus(409));
  });
  test('Firmentrennung, Rechte, Modul und Dokumentart werden geprüft', () async {
    final c = await company('a@example.org');
    final b = await company('b@example.org');
    final q = await document(c);
    final path = '/documents/${q['id']}/quote-rejected';
    final body = {'version': q['version'], 'rejected': true};
    await expectLater(b.put(path, body), throwsStatus(404));
    await expectLater(c.put(path, {'version': q['version'], 'rejected': 'true'}), throwsStatus(400));
    for (final kind in ['quote', 'invoice', 'order']) {
      final d = await document(c, kind: kind, finalize: kind != 'quote');
      await expectLater(
        c.put('/documents/${d['id']}/quote-rejected', {'version': d['version'], 'rejected': true}),
        throwsStatus(409),
      );
    }
    await c.client.setGroupPermission(c.ownGroup, 'invoices.write', granted: false);
    await expectLater(c.put(path, body), throwsStatus(403));
    await c.client.setGroupPermission(c.ownGroup, 'invoices.write', granted: true);
    await c.client.setModules({'orders'});
    await expectLater(c.put(path, body), throwsStatus(403));
  });
  test('Gleichzeitige Ablehnung und Umwandlung erzeugen keinen abgelehnten Quellbeleg', () async {
    final c = await company('race@example.org');
    final q = await document(c);
    Future<Object> attempt(Future<Map<String, Object?>> call) async {
      try {
        return await call;
      } on ApiException catch (e) {
        expect(e.statusCode, 409);
        return e;
      }
    }

    await Future.wait([
      attempt(c.put('/documents/${q['id']}/quote-rejected', {'version': q['version'], 'rejected': true})),
      attempt(c.post('/documents/${q['id']}/convert', {'kind': 'order'})),
    ]);
    final current = await c.get('/documents/${q['id']}');
    expect(current['quoteRejected'] == true && (current['convertedTo'] as List).isNotEmpty, isFalse);
  });
}

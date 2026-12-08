import 'dart:convert';

import 'package:test/test.dart';

import 'support/module_harness.dart';

void main() => runParityValidationTests(inMemoryRepositories);

/// P4-Paritätsdurchgang (08.12.2026): Regeln, die offline das Repository
/// durchsetzt, prüft auch der Server — nicht nur die Online-Oberfläche.
void runParityValidationTests(RepositoryFactory create) {
  final h = ModuleHarness(create)..install();
  const permissions = [
    'customers.read', 'customers.write',
    'invoices.read', 'invoices.write', 'invoices.finalize',
  ];
  final pdf = base64Encode(utf8.encode('%PDF-1.4\n% Test\n'));

  test('Lieferschein ohne Stunden-Positionen, auch beim Ändern', () async {
    final c = await h.company('a@example.com', permissions: permissions, modules: const {'deliveryNotes'});
    final customer = await c.post('/customers', {'name': 'Meyer'});
    final hours = {'kind': 'hours', 'description': 'Montage', 'quantity': '2', 'unitPriceCents': 6500, 'vatRatePercent': 19};
    final text = {'kind': 'text', 'description': 'Kabel', 'quantity': '1', 'unitPriceCents': 0, 'vatRatePercent': 19};
    await expectLater(
      c.post('/documents', {'kind': 'deliveryNote', 'customerId': customer['id'], 'items': [hours]}),
      throwsStatus(400),
    );
    final note = await c.post('/documents', {'kind': 'deliveryNote', 'customerId': customer['id'], 'items': [text]});
    await expectLater(
      c.put('/documents/${note['id']}', {'version': note['version'], 'items': [text, hours]}),
      throwsStatus(400),
    );
  });

  test('Eigenes Skonto am Kunden braucht Prozentsatz und Frist', () async {
    final c = await h.company('a@example.com', permissions: permissions);
    await expectLater(c.post('/customers', {'name': 'Meyer', 'skontoMode': 'custom'}), throwsStatus(400));
    await expectLater(
      c.post('/customers', {'name': 'Meyer', 'skontoMode': 'custom', 'skontoPercent': 120, 'skontoDays': 10}),
      throwsStatus(400),
    );
    final ok = await c.post('/customers', {'name': 'Meyer', 'skontoMode': 'custom', 'skontoPercent': 2, 'skontoDays': 10});
    await expectLater(c.put('/customers/${ok['id']}', {'name': 'Meyer', 'skontoDays': -1}), throwsStatus(400));
  });

  test('Entwürfe werden nicht archiviert', () async {
    final c = await h.company('a@example.com', permissions: permissions);
    final customer = await c.post('/customers', {'name': 'Meyer'});
    final draft = await c.post('/documents', {
      'kind': 'invoice',
      'customerId': customer['id'],
      'items': [
        {'kind': 'text', 'description': 'Montage', 'quantity': '1', 'unitPriceCents': 1000, 'vatRatePercent': 19},
      ],
    });
    await expectLater(c.post('/pdf-archive/document/${draft['id']}/versions', {'pdfBase64': pdf}), throwsStatus(409));
    final finalized = await c.post('/documents/${draft['id']}/finalize', {'version': draft['version']});
    await c.post('/pdf-archive/document/${finalized['id']}/versions', {'pdfBase64': pdf});
    expect((await c.get('/pdf-archive/document/${draft['id']}/versions'))['versions'], hasLength(1));
  });

  test('Kunde mit Vorlage für wiederkehrende Rechnungen bleibt (409)', () async {
    final c = await h.company('a@example.com', permissions: permissions, modules: const {'recurringInvoices'});
    final customer = await c.post('/customers', {'name': 'Meyer'});
    await c.post('/recurring-templates', {
      'label': 'Wartung',
      'customerId': customer['id'],
      'interval': 'monthly',
      'nextDueDate': '2027-01-01',
      'items': [
        {'kind': 'text', 'description': 'Pauschale', 'quantity': '1', 'unitPriceCents': 9900, 'vatRatePercent': 19},
      ],
    });
    await expectLater(c.delete('/customers/${customer['id']}'), throwsStatus(409));
    expect((await c.get('/customers/${customer['id']}'))['name'], 'Meyer');
  });

  test('Stundenzettel nimmt nur Buchungen zum eigenen Auftrag bzw. Projekt', () async {
    final c = await h.company('a@example.com',
        permissions: [...permissions, 'projects.read', 'projects.write', 'timeTracking.read', 'timeTracking.write'],
        modules: const {'projects', 'timeTracking', 'orders'});
    final customer = await c.post('/customers', {'name': 'Meyer'});
    final p1 = await c.post('/projects', {'name': 'Altbau', 'customerId': customer['id']});
    final p2 = await c.post('/projects', {'name': 'Neubau', 'customerId': customer['id']});
    final own = await c.post('/time-entries', {'date': '2026-12-08', 'hours': '2', 'projectId': p1['id']});
    final foreign = await c.post('/time-entries', {'date': '2026-12-08', 'hours': '3', 'projectId': p2['id']});
    final sheet = await c.post('/time-sheets', {'projectId': p1['id']});
    await expectLater(
      c.post('/time-sheets/${sheet['id']}/entries', {'entryIds': [foreign['id']]}),
      throwsStatus(409),
    );
    await expectLater(
      c.post('/time-sheets', {'projectId': p1['id'], 'entryIds': [foreign['id']]}),
      throwsStatus(409),
    );
    final updated = await c.post('/time-sheets/${sheet['id']}/entries', {'entryIds': [own['id']]});
    expect(updated['entries'], hasLength(1));
  });

  test('Bankabgleich: nur Zahlungseingänge an eine Rechnung', () async {
    final c = await h.company('a@example.com',
        permissions: [...permissions, 'accounting.read', 'accounting.write'], modules: const {'buchhaltung'});
    final customer = await c.post('/customers', {'name': 'Meyer'});
    final draft = await c.post('/documents', {
      'kind': 'invoice',
      'customerId': customer['id'],
      'items': [
        {'kind': 'text', 'description': 'Montage', 'quantity': '1', 'unitPriceCents': 10000, 'vatRatePercent': 19},
      ],
    });
    final invoice = await c.post('/documents/${draft['id']}/finalize', {'version': draft['version']});
    await c.post('/bank-transactions/import', {
      'transactions': [
        {'date': '2026-12-08', 'amountCents': -11900, 'purpose': 'Lastschrift'},
        {'date': '2026-12-08', 'amountCents': 11900, 'purpose': 'Zahlung'},
      ],
    });
    final rows = ((await c.get('/bank-transactions'))['transactions'] as List).cast<Map<String, Object?>>();
    final debit = rows.firstWhere((r) => r['amountCents'] == -11900);
    final credit = rows.firstWhere((r) => r['amountCents'] == 11900);
    await expectLater(c.put('/bank-transactions/${debit['id']}/match', {'documentId': invoice['id']}), throwsStatus(409));
    final matched = await c.put('/bank-transactions/${credit['id']}/match', {'documentId': invoice['id']});
    expect(matched['matchedDocumentId'], invoice['id']);
  });
}

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/staff_role_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';

/// A5/C15-Nachtrag (Kay, 07.12.2026): eigene Stundensätze je Kunde und
/// Rolle — Vorrang vor dem Verrechnungssatz der Rolle.
void main() {
  late AppDatabase db;
  late Company company;
  late Customer meyer;
  late Customer schulz;
  late StaffRole monteur;
  late StaffRole meister;
  late CustomerHourlyRateRepository rates;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    company = await CompanyRepository(db).create(name: 'Elektro Beckmann');
    company = company.copyWith(ordersEnabled: true, timeTrackingEnabled: true);
    await CompanyRepository(db).update(company);
    meyer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    schulz = await CustomerRepository(db).create(companyId: company.id, name: 'Schulz');
    monteur = await StaffRoleRepository(db).create(companyId: company.id, name: 'Monteur', hourlyBillingRateCents: 6500);
    meister = await StaffRoleRepository(db).create(companyId: company.id, name: 'Meister', hourlyBillingRateCents: 8500);
    rates = CustomerHourlyRateRepository(db);
  });
  tearDown(() => db.close());

  test('setzen, überschreiben, entfernen — je Kunde getrennt', () async {
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: 5900);
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: 6100);
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: meister.id, billingRateCents: 7900);
    expect(await rates.ratesFor(companyId: company.id, customerId: meyer.id), {monteur.id: 6100, meister.id: 7900});
    expect(await rates.ratesFor(companyId: company.id, customerId: schulz.id), isEmpty);

    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: meister.id, billingRateCents: null);
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: 0);
    expect(await rates.ratesFor(companyId: company.id, customerId: meyer.id), isEmpty);
  });

  test('fremde Firma, unbekannte Rolle und negative Sätze abgelehnt', () async {
    final other = await CompanyRepository(db).create(name: 'Andere');
    await expectLater(
      rates.setRate(companyId: other.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: 5000),
      throwsStateError,
    );
    await expectLater(
      rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: 'gibt-es-nicht', billingRateCents: 5000),
      throwsStateError,
    );
    await expectLater(
      rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: -1),
      throwsArgumentError,
    );
  });

  test('Rolle gelöscht: Kundensatz verschwindet mit', () async {
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: meister.id, billingRateCents: 7900);
    await StaffRoleRepository(db).delete(companyId: company.id, id: meister.id);
    expect(await rates.ratesFor(companyId: company.id, customerId: meyer.id), isEmpty);
  });

  test('Auftrag → Rechnung: Ist-Stunden ohne Auftrags-Position zum Kundensatz', () async {
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: meister.id, billingRateCents: 7900);
    await rates.setRate(companyId: company.id, customerId: meyer.id, staffRoleId: monteur.id, billingRateCents: 5500);
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: meyer.id,
      kind: DocumentKind.order,
      issueDate: DateTime(2026, 12, 7),
      serviceDate: DateTime(2026, 12, 7),
      items: [
        InvoiceItemInput(
          kind: InvoiceItemKind.hours,
          description: 'Monteur',
          quantity: Decimal.parse('4'),
          unitPriceCents: 6000,
          vatRatePercent: 19,
          unit: 'h',
          staffRoleId: monteur.id,
        ),
      ],
    );
    final times = TimeEntryRepository(db);
    await times.create(companyId: company.id, date: DateTime(2026, 12, 7), hours: 3, staffRoleId: monteur.id, invoiceId: draft.id);
    await times.create(companyId: company.id, date: DateTime(2026, 12, 7), hours: 2, staffRoleId: meister.id, invoiceId: draft.id);
    final order = (await invoices.finalize(companyId: company.id, id: draft.id))!;

    // Nach Ist abrechnen: geplante Position abgewählt, alle Ist-Rollen gewählt.
    final preview = await invoices.bookedHoursPreview(
      companyId: company.id,
      sourceId: order.id,
      targetKind: DocumentKind.invoice,
      timeEntryRepository: times,
    );
    final invoice = await invoices.convertTo(
      companyId: company.id,
      sourceId: order.id,
      targetKind: DocumentKind.invoice,
      timeEntryRepository: times,
      itemIds: const {},
      bookedHourRoles: {for (final l in preview) l.selectionKey},
    );
    final hours = {
      for (final i in await invoices.itemsFor(invoice.id))
        if (i.kind == InvoiceItemKind.hours) i.staffRoleId: i.unitPriceCents,
    };
    expect(hours[monteur.id], 6000, reason: 'im Auftrag vereinbarter Preis bleibt');
    expect(hours[meister.id], 7900, reason: 'Kundensatz statt 85 € Rollensatz');
  });
}

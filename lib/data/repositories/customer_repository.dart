import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';

/// Kundenstammdaten je Firma. **Jede** Lesemethode filtert zwingend auf
/// [companyId] — es gibt keinen Pfad, der einen Kunden ohne passende
/// companyId zurückgibt, selbst wenn die ID einer anderen Firma bekannt
/// ist (Roadmap A0: "Tests versuchen ausdrücklich, Datensatz-IDs einer
/// anderen Firma aufzurufen").
class CustomerRepository {
  CustomerRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Future<List<Customer>> listForCompany(String companyId) =>
      (_db.select(_db.customers)..where((c) => c.companyId.equals(companyId))).get();

  /// `null`, wenn kein Kunde mit [id] existiert **oder** er einer anderen
  /// Firma gehört — beide Fälle sind von außen ununterscheidbar (deny-by-
  /// default, kein Informationsleck über Existenz in fremder Firma).
  Future<Customer?> findById({required String companyId, required String id}) =>
      (_db.select(_db.customers)
            ..where((c) => c.id.equals(id) & c.companyId.equals(companyId)))
          .getSingleOrNull();

  Future<Customer> create({
    required String companyId,
    required String name,
    String? address,
    String? email,
    String? phone,
    String? vatId,
    String? contactPerson,
    String? notes,
    String? invoiceEmail,
    String? street,
    String? postalCode,
    String? city,
    String? countryCode,
    String? leitwegId,
    String? eInvoiceFormat,
    String? paymentTermId,
    String skontoMode = 'company',
    double? skontoPercent,
    int? skontoDays,
  }) async {
    final id = _uuid.v4();
    await _db.into(_db.customers).insert(
          CustomersCompanion.insert(
            id: id,
            companyId: companyId,
            name: name,
            address: Value(address),
            email: Value(email),
            phone: Value(phone),
            vatId: Value(vatId),
            contactPerson: Value(contactPerson),
            notes: Value(notes),
            invoiceEmail: Value(invoiceEmail),
            street: Value(street),
            postalCode: Value(postalCode),
            city: Value(city),
            countryCode: Value(countryCode ?? 'DE'),
            leitwegId: Value(leitwegId),
            eInvoiceFormat: Value(eInvoiceFormat ?? 'zugferd'),
            paymentTermId: Value(paymentTermId),
            skontoMode: Value(skontoMode),
            skontoPercent: Value(skontoPercent),
            skontoDays: Value(skontoDays),
            createdAt: DateTime.now(),
          ),
        );
    return (await findById(companyId: companyId, id: id))!;
  }

  /// Aktualisiert nur, wenn der Kunde tatsächlich zu [companyId] gehört —
  /// sonst betrifft die WHERE-Klausel keine Zeile (kein Cross-Tenant-
  /// Schreibzugriff über eine erratene ID).
  Future<bool> update({required String companyId, required Customer customer}) async {
    if (customer.companyId != companyId) return false;
    final rows = await (_db.update(_db.customers)
          ..where((c) => c.id.equals(customer.id) & c.companyId.equals(companyId)))
        .write(customer.toCompanion(false));
    return rows > 0;
  }

  Future<bool> delete({required String companyId, required String id}) async {
    final rows = await (_db.delete(_db.customers)
          ..where((c) => c.id.equals(id) & c.companyId.equals(companyId)))
        .go();
    return rows > 0;
  }
}

/// Eingabe für eine Kontaktperson; [id] `null` = neu. `siteId` ordnet
/// sie einem Standort zu (Ansprechpartner vor Ort), `null` = ganzer Kunde.
typedef ContactInput = ({String? id, String name, String? role, String? email, String? phone, String? siteId});

/// Kontaktpersonen je Kunde (Kay 2026-11-09) — wie [CustomerRepository]
/// zwingend firmengebunden.
class CustomerContactRepository {
  CustomerContactRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Future<List<CustomerContact>> listForCustomer({required String companyId, required String customerId}) =>
      (_db.select(_db.customerContacts)
            ..where((c) => c.companyId.equals(companyId) & c.customerId.equals(customerId))
            ..orderBy([(c) => OrderingTerm.asc(c.sortOrder), (c) => OrderingTerm.asc(c.name)]))
          .get();

  Future<CustomerContact?> findById({required String companyId, required String id}) =>
      (_db.select(_db.customerContacts)..where((c) => c.id.equals(id) & c.companyId.equals(companyId)))
          .getSingleOrNull();

  /// Ersetzt die Kontaktpersonen des Kunden in [contacts]-Reihenfolge:
  /// bekannte IDs werden aktualisiert, neue angelegt, fehlende gelöscht
  /// (Dokumente verlieren dann nur die Zuordnung, `onDelete: setNull`).
  /// Fremde oder unbekannte IDs werden wie neue behandelt.
  Future<List<CustomerContact>> replaceForCustomer({
    required String companyId,
    required String customerId,
    required List<ContactInput> contacts,
  }) =>
      _db.transaction(() async {
        final existing = {
          for (final c in await listForCustomer(companyId: companyId, customerId: customerId)) c.id,
        };
        final keep = {for (final c in contacts) if (c.id != null && existing.contains(c.id)) c.id!};
        // Nur Standorte desselben Kunden zulassen.
        final sites = {
          for (final site in await CustomerSiteRepository(_db).listForCustomer(companyId: companyId, customerId: customerId))
            site.id,
        };
        await (_db.delete(_db.customerContacts)
              ..where((c) =>
                  c.companyId.equals(companyId) & c.customerId.equals(customerId) & c.id.isNotIn(keep)))
            .go();
        for (final (index, c) in contacts.indexed) {
          final companion = CustomerContactsCompanion(
            name: Value(c.name),
            role: Value(c.role),
            email: Value(c.email),
            phone: Value(c.phone),
            sortOrder: Value(index),
            siteId: Value(sites.contains(c.siteId) ? c.siteId : null),
          );
          if (c.id != null && keep.contains(c.id)) {
            await (_db.update(_db.customerContacts)..where((x) => x.id.equals(c.id!))).write(companion);
          } else {
            await _db.into(_db.customerContacts).insert(
                  companion.copyWith(
                    id: Value(_uuid.v4()),
                    companyId: Value(companyId),
                    customerId: Value(customerId),
                  ),
                );
          }
        }
        return listForCustomer(companyId: companyId, customerId: customerId);
      });
}

/// Standorte je Kunde (Kay, 07.12.2026) — wie [CustomerRepository]
/// zwingend firmengebunden. Ein Standort, auf den Belege, Projekte oder
/// wiederkehrende Rechnungen zeigen, wird beim Löschen archiviert.
class CustomerSiteRepository {
  CustomerSiteRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// Aktive zuerst, dann nach Name.
  Future<List<CustomerSite>> listForCustomer({
    required String companyId,
    required String customerId,
    bool includeArchived = true,
  }) =>
      (_db.select(_db.customerSites)
            ..where((s) =>
                s.companyId.equals(companyId) &
                s.customerId.equals(customerId) &
                (includeArchived ? const Constant(true) : s.archived.equals(false)))
            ..orderBy([(s) => OrderingTerm.asc(s.archived), (s) => OrderingTerm.asc(s.name)]))
          .get();

  Future<List<CustomerSite>> listForCompany(String companyId) =>
      (_db.select(_db.customerSites)
            ..where((s) => s.companyId.equals(companyId))
            ..orderBy([(s) => OrderingTerm.asc(s.name)]))
          .get();

  Future<CustomerSite?> findById({required String companyId, required String id}) =>
      (_db.select(_db.customerSites)..where((s) => s.id.equals(id) & s.companyId.equals(companyId)))
          .getSingleOrNull();

  /// Wirft [StateError], wenn der Kunde nicht zu [companyId] gehört.
  Future<CustomerSite> create({
    required String companyId,
    required String customerId,
    required String name,
    String? reference,
    String? street,
    String? postalCode,
    String? city,
    String? countryCode,
    String? notes,
  }) async {
    final customer = await CustomerRepository(_db).findById(companyId: companyId, id: customerId);
    if (customer == null) throw StateError('Kunde nicht gefunden.');
    if (name.trim().isEmpty) throw ArgumentError('Der Standort braucht eine Bezeichnung.');
    final id = _uuid.v4();
    await _db.into(_db.customerSites).insert(
          CustomerSitesCompanion.insert(
            id: id,
            companyId: companyId,
            customerId: customerId,
            name: name.trim(),
            reference: Value(reference),
            street: Value(street),
            postalCode: Value(postalCode),
            city: Value(city),
            countryCode: Value(countryCode ?? 'DE'),
            notes: Value(notes),
            createdAt: DateTime.now(),
          ),
        );
    return (await findById(companyId: companyId, id: id))!;
  }

  /// Kunde und Firma bleiben unverändert, auch wenn [site] andere Werte trägt.
  Future<bool> update({required String companyId, required CustomerSite site}) async {
    final existing = await findById(companyId: companyId, id: site.id);
    if (existing == null || site.name.trim().isEmpty) return false;
    final rows = await (_db.update(_db.customerSites)
          ..where((s) => s.id.equals(site.id) & s.companyId.equals(companyId)))
        .write(site.copyWith(companyId: existing.companyId, customerId: existing.customerId, name: site.name.trim()).toCompanion(false));
    return rows > 0;
  }

  Future<bool> setArchived({required String companyId, required String id, required bool archived}) async {
    final rows = await (_db.update(_db.customerSites)..where((s) => s.id.equals(id) & s.companyId.equals(companyId)))
        .write(CustomerSitesCompanion(archived: Value(archived)));
    return rows > 0;
  }

  /// Ob Belege, Projekte oder wiederkehrende Rechnungen auf den Standort zeigen.
  Future<bool> isInUse({required String companyId, required String id}) async {
    final invoice = await (_db.select(_db.invoices)
          ..where((i) => i.companyId.equals(companyId) & i.siteId.equals(id))
          ..limit(1))
        .getSingleOrNull();
    if (invoice != null) return true;
    final project = await (_db.select(_db.projects)
          ..where((p) => p.companyId.equals(companyId) & p.siteId.equals(id))
          ..limit(1))
        .getSingleOrNull();
    if (project != null) return true;
    final template = await (_db.select(_db.recurringInvoiceTemplates)
          ..where((t) => t.companyId.equals(companyId) & t.siteId.equals(id))
          ..limit(1))
        .getSingleOrNull();
    return template != null;
  }

  /// Löscht einen unbenutzten Standort; ein benutzter wird archiviert.
  /// `null` = nicht gefunden, `true` = gelöscht, `false` = archiviert.
  Future<bool?> deleteOrArchive({required String companyId, required String id}) => _db.transaction(() async {
        if (await findById(companyId: companyId, id: id) == null) return null;
        if (await isInUse(companyId: companyId, id: id)) {
          await setArchived(companyId: companyId, id: id, archived: true);
          return false;
        }
        await (_db.delete(_db.customerSites)..where((s) => s.id.equals(id) & s.companyId.equals(companyId))).go();
        return true;
      });
}

/// Eigene Stundensätze eines Kunden je Rolle (Kay, 07.12.2026) — wie die
/// übrigen Kunden-Repositories zwingend firmengebunden.
class CustomerHourlyRateRepository {
  CustomerHourlyRateRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// Rollen-ID → Satz in Cent.
  Future<Map<String, int>> ratesFor({required String companyId, required String customerId}) async => {
        for (final r in await (_db.select(_db.customerHourlyRates)
              ..where((r) => r.companyId.equals(companyId) & r.customerId.equals(customerId)))
            .get())
          r.staffRoleId: r.billingRateCents,
      };

  /// Setzt den Satz; `null` oder 0 entfernt ihn (dann gilt der Rollensatz).
  /// Wirft [StateError], wenn Kunde oder Rolle nicht zu [companyId] gehören.
  Future<void> setRate({
    required String companyId,
    required String customerId,
    required String staffRoleId,
    required int? billingRateCents,
  }) async {
    final customer = await CustomerRepository(_db).findById(companyId: companyId, id: customerId);
    final role = await (_db.select(_db.staffRoles)
          ..where((r) => r.id.equals(staffRoleId) & r.companyId.equals(companyId)))
        .getSingleOrNull();
    if (customer == null || role == null) throw StateError('Kunde oder Rolle nicht gefunden.');
    if (billingRateCents != null && billingRateCents < 0) throw ArgumentError('Stundensatz darf nicht negativ sein.');
    await _db.transaction(() async {
      await (_db.delete(_db.customerHourlyRates)
            ..where((r) => r.customerId.equals(customerId) & r.staffRoleId.equals(staffRoleId)))
          .go();
      if (billingRateCents != null && billingRateCents > 0) {
        await _db.into(_db.customerHourlyRates).insert(CustomerHourlyRatesCompanion.insert(
              id: _uuid.v4(),
              companyId: companyId,
              customerId: customerId,
              staffRoleId: staffRoleId,
              billingRateCents: billingRateCents,
            ));
      }
    });
  }
}

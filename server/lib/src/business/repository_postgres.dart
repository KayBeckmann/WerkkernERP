import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'pdf_archive.dart';

import 'package:postgres/postgres.dart';
import 'package:decimal/decimal.dart';
import 'package:uuid/uuid.dart';
import 'package:werkkern_core/werkkern_core.dart';

import 'models.dart';
import 'invoice_correction.dart';
import 'repository.dart';
import 'suppliers.dart';
import 'accounting.dart';
import 'dunning.dart';
import 'fleet.dart';
import 'purchasing.dart';
import 'recurring.dart';
import 'payment_terms.dart';
import 'staff_roles.dart';
import 'timesheets.dart';
import 'stock.dart';
import 'company_import.dart';

part 'postgres/pdf_archive.dart';
part 'postgres/suppliers.dart';
part 'postgres/fleet.dart';
part 'postgres/stock.dart';
part 'postgres/accounting.dart';
part 'postgres/purchasing.dart';
part 'postgres/dunning.dart';
part 'postgres/staff_roles.dart';
part 'postgres/recurring.dart';
part 'postgres/timesheets.dart';
part 'postgres/payment_terms.dart';
part 'postgres/company_import.dart';

/// Postgres-Fassung. Nimmt einen [SessionExecutor] (im Betrieb ein
/// `Pool`, in Tests eine einzelne `Connection`), damit Finalisierung
/// und Entwurfs-Update echte Transaktionen mit Zeilensperre bekommen.
class PostgresBusinessRepository with _PostgresPdfArchive, _PostgresSuppliers, _PostgresFleet, _PostgresStock, _PostgresAccounting, _PostgresPurchasing, _PostgresDunning, _PostgresRecurring, _PostgresTimeSheets, _PostgresStaffRoles, _PostgresCompanyImport, _PostgresPaymentTerms implements BusinessRepository {
  PostgresBusinessRepository(this._db);
  @override
  final SessionExecutor _db;

  @override
  Future<Result> _q(String sql, [Map<String, Object?> parameters = const {}]) =>
      _db.run((s) => s.execute(Sql.named(sql), parameters: parameters));

  // ---- Kunden -------------------------------------------------------------

  /// Suchbedingung über einen Standort `s` (Name, Nummer, Anschrift).
  static const _siteSearch = "position(lower(@q) in lower(s.name || ' ' || coalesce(s.reference, '') || ' ' || "
      "coalesce(s.street, '') || ' ' || coalesce(s.postal_code, '') || ' ' || coalesce(s.city, ''))) > 0";

  static const _customerColumns =
      'id, company_id, name, address, email, phone, vat_id, contact_person, notes, created_at, invoice_email, '
      'street, postal_code, city, country_code, leitweg_id, e_invoice_format, payment_term_id, skonto_mode, '
      'skonto_percent, skonto_days, billing_recipient, billing_street, billing_postal_code, billing_city, '
      'billing_country_code';

  Customer _toCustomer(ResultRow r) => Customer(
        id: r[0] as String,
        companyId: r[1] as String,
        name: r[2] as String,
        address: r[3] as String?,
        email: r[4] as String?,
        phone: r[5] as String?,
        vatId: r[6] as String?,
        contactPerson: r[7] as String?,
        notes: r[8] as String?,
        createdAt: r[9] as DateTime,
        invoiceEmail: r[10] as String?,
        street: r[11] as String?,
        postalCode: r[12] as String?,
        city: r[13] as String?,
        countryCode: r[14] as String? ?? 'DE',
        leitwegId: r[15] as String?,
        eInvoiceFormat: r[16] as String? ?? 'zugferd',
        paymentTermId: r[17] as String?,
        skontoMode: r[18] as String? ?? 'company',
        skontoPercent: (r[19] as num?)?.toDouble(),
        skontoDays: r[20] as int?,
        billingRecipient: r[21] as String?,
        billingStreet: r[22] as String?,
        billingPostalCode: r[23] as String?,
        billingCity: r[24] as String?,
        billingCountryCode: r[25] as String?,
      );

  static const _siteColumns =
      'id, company_id, customer_id, name, reference, street, postal_code, city, country_code, notes, archived, created_at';

  CustomerSite _toSite(ResultRow r) => CustomerSite(
        id: r[0] as String,
        companyId: r[1] as String,
        customerId: r[2] as String,
        name: r[3] as String,
        reference: r[4] as String?,
        street: r[5] as String?,
        postalCode: r[6] as String?,
        city: r[7] as String?,
        countryCode: r[8] as String? ?? 'DE',
        notes: r[9] as String?,
        archived: r[10] as bool,
        createdAt: r[11] as DateTime,
      );

  Future<Map<String, List<CustomerSite>>> _sitesByCustomer(String companyId, {String? customerId}) async {
    final grouped = <String, List<CustomerSite>>{};
    for (final site in await listSites(companyId, customerId: customerId)) {
      (grouped[site.customerId] ??= []).add(site);
    }
    return grouped;
  }

  @override
  Future<List<CustomerSite>> listSites(String companyId, {String? customerId}) async {
    final result = await _q(
      'SELECT $_siteColumns FROM customer_sites WHERE company_id = @companyId '
      "AND (@customerId = '' OR customer_id = @customerId) ORDER BY archived, lower(name)",
      {'companyId': companyId, 'customerId': customerId ?? ''},
    );
    return [for (final r in result) _toSite(r)];
  }

  @override
  Future<CustomerSite?> findSite(String companyId, String id) async {
    final result = await _q(
      'SELECT $_siteColumns FROM customer_sites WHERE company_id = @companyId AND id = @id',
      {'companyId': companyId, 'id': id},
    );
    return result.isEmpty ? null : _toSite(result.first);
  }

  Map<String, Object?> _siteParams(CustomerSite site) => {
        'id': site.id,
        'companyId': site.companyId,
        'customerId': site.customerId,
        'name': site.name,
        'reference': site.reference,
        'street': site.street,
        'postalCode': site.postalCode,
        'city': site.city,
        'countryCode': site.countryCode,
        'notes': site.notes,
        'archived': site.archived,
        'createdAt': site.createdAt,
      };

  @override
  Future<void> createSite(CustomerSite site) async {
    await _q(
      'INSERT INTO customer_sites ($_siteColumns) VALUES (@id, @companyId, @customerId, @name, @reference, @street, '
      '@postalCode, @city, @countryCode, @notes, @archived, @createdAt)',
      _siteParams(site),
    );
  }

  @override
  Future<bool> updateSite(CustomerSite site) async {
    final result = await _q(
      'UPDATE customer_sites SET name = @name, reference = @reference, street = @street, postal_code = @postalCode, '
      'city = @city, country_code = @countryCode, notes = @notes, archived = @archived '
      'WHERE company_id = @companyId AND id = @id',
      _siteParams(site)
        ..remove('customerId')
        ..remove('createdAt'),
    );
    return result.affectedRows > 0;
  }

  @override
  Future<bool?> deleteOrArchiveSite(String companyId, String id) => _db.runTx((s) async {
        final params = {'companyId': companyId, 'id': id};
        final found = await s.execute(
          Sql.named('SELECT 1 FROM customer_sites WHERE company_id = @companyId AND id = @id FOR UPDATE'),
          parameters: params,
        );
        if (found.isEmpty) return null;
        final used = await s.execute(
          Sql.named(
            'SELECT EXISTS (SELECT 1 FROM documents WHERE company_id = @companyId AND site_id = @id) '
            'OR EXISTS (SELECT 1 FROM projects WHERE company_id = @companyId AND site_id = @id) '
            'OR EXISTS (SELECT 1 FROM recurring_templates WHERE company_id = @companyId AND site_id = @id)',
          ),
          parameters: params,
        );
        if (used.first.first as bool) {
          await s.execute(
            Sql.named('UPDATE customer_sites SET archived = TRUE WHERE company_id = @companyId AND id = @id'),
            parameters: params,
          );
          return false;
        }
        await s.execute(
          Sql.named('DELETE FROM customer_sites WHERE company_id = @companyId AND id = @id'),
          parameters: params,
        );
        return true;
      });

  /// Kontaktpersonen der Firma, optional nur eines Kunden, gruppiert nach
  /// Kunde und in Anzeigereihenfolge.
  Future<Map<String, List<CustomerContact>>> _contactsByCustomer(String companyId, {String? customerId}) async {
    final result = await _q(
      'SELECT id, customer_id, name, role, email, phone, sort_order, site_id FROM customer_contacts '
      "WHERE company_id = @companyId AND (@customerId = '' OR customer_id = @customerId) "
      'ORDER BY sort_order, lower(name)',
      {'companyId': companyId, 'customerId': customerId ?? ''},
    );
    final grouped = <String, List<CustomerContact>>{};
    for (final r in result) {
      (grouped[r[1] as String] ??= []).add(CustomerContact(
        id: r[0] as String,
        companyId: companyId,
        customerId: r[1] as String,
        name: r[2] as String,
        role: r[3] as String?,
        email: r[4] as String?,
        phone: r[5] as String?,
        sortOrder: r[6] as int,
        siteId: r[7] as String?,
      ));
    }
    return grouped;
  }

  @override
  Future<List<Customer>> listCustomers(String companyId, {String? query}) async {
    // position() statt LIKE: Nutzereingaben mit % oder _ werden nicht
    // als Platzhalter interpretiert.
    // Standorte (Kay, 07.12.2026): „Hauptstr. 5“ findet den Vermieter.
    final result = await _q(
      'SELECT $_customerColumns FROM customers WHERE company_id = @companyId '
      "AND (@q = '' OR position(lower(@q) in lower(name)) > 0 OR EXISTS (SELECT 1 FROM customer_sites s "
      'WHERE s.company_id = customers.company_id AND s.customer_id = customers.id AND ($_siteSearch))) '
      'ORDER BY lower(name)',
      {'companyId': companyId, 'q': query ?? ''},
    );
    final contacts = await _contactsByCustomer(companyId);
    final sites = await _sitesByCustomer(companyId);
    return [
      for (final r in result)
        _toCustomer(r).withContacts(contacts[r[0] as String] ?? const [], sites: sites[r[0] as String] ?? const []),
    ];
  }

  @override
  Future<Customer?> findCustomer(String companyId, String id) async {
    final result = await _q(
      'SELECT $_customerColumns FROM customers WHERE company_id = @companyId AND id = @id',
      {'companyId': companyId, 'id': id},
    );
    if (result.isEmpty) return null;
    final contacts = await _contactsByCustomer(companyId, customerId: id);
    return _toCustomer(result.first).withContacts(contacts[id] ?? const [], sites: await listSites(companyId, customerId: id));
  }

  Map<String, Object?> _customerParams(Customer c) => {
        'id': c.id,
        'companyId': c.companyId,
        'name': c.name,
        'address': c.address,
        'email': c.email,
        'phone': c.phone,
        'vatId': c.vatId,
        'contactPerson': c.contactPerson,
        'notes': c.notes,
        'createdAt': c.createdAt,
        'invoiceEmail': c.invoiceEmail,
        'street': c.street,
        'postalCode': c.postalCode,
        'city': c.city,
        'countryCode': c.countryCode,
        'leitwegId': c.leitwegId,
        'eInvoiceFormat': c.eInvoiceFormat,
        'termId': c.paymentTermId,
        'skontoMode': c.skontoMode,
        'skontoPercent': TypedValue(Type.double, c.skontoPercent),
        'skontoDays': TypedValue(Type.integer, c.skontoDays),
        'billingRecipient': c.billingRecipient,
        'billingStreet': c.billingStreet,
        'billingPostalCode': c.billingPostalCode,
        'billingCity': c.billingCity,
        'billingCountryCode': c.billingCountryCode,
      };

  @override
  Future<void> createCustomer(Customer customer) async {
    await _q(
      'INSERT INTO customers ($_customerColumns) VALUES '
      '(@id, @companyId, @name, @address, @email, @phone, @vatId, @contactPerson, @notes, @createdAt, @invoiceEmail, '
      '@street, @postalCode, @city, @countryCode, @leitwegId, @eInvoiceFormat, @termId, @skontoMode, @skontoPercent, @skontoDays, '
      '@billingRecipient, @billingStreet, @billingPostalCode, @billingCity, @billingCountryCode)',
      _customerParams(customer),
    );
  }

  @override
  Future<bool> updateCustomer(Customer customer) async {
    final result = await _q(
      'UPDATE customers SET name = @name, address = @address, email = @email, phone = @phone, vat_id = @vatId, '
      'contact_person = @contactPerson, notes = @notes, invoice_email = @invoiceEmail, street = @street, '
      'postal_code = @postalCode, city = @city, country_code = @countryCode, leitweg_id = @leitwegId, '
      'e_invoice_format = @eInvoiceFormat, payment_term_id = @termId, skonto_mode = @skontoMode, '
      'skonto_percent = @skontoPercent, skonto_days = @skontoDays, billing_recipient = @billingRecipient, '
      'billing_street = @billingStreet, billing_postal_code = @billingPostalCode, billing_city = @billingCity, '
      'billing_country_code = @billingCountryCode WHERE company_id = @companyId AND id = @id',
      // createdAt ist unveränderlich — der Treiber lehnt überzählige
      // Parameter ab, daher explizit entfernen.
      _customerParams(customer)..remove('createdAt'),
    );
    return result.affectedRows > 0;
  }

  @override
  Future<void> replaceContacts(String companyId, String customerId, List<CustomerContact> contacts) =>
      _db.runTx((s) async {
        // Gelöschte Kontakte: Dokumente verlieren per ON DELETE SET NULL
        // nur die Zuordnung.
        await s.execute(
          Sql.named(
            'DELETE FROM customer_contacts WHERE company_id = @companyId AND customer_id = @customerId '
            'AND NOT (id = ANY(@keep))',
          ),
          parameters: {
            'companyId': companyId,
            'customerId': customerId,
            'keep': TypedValue(Type.textArray, [for (final c in contacts) c.id]),
          },
        );
        for (final c in contacts) {
          await s.execute(
            Sql.named(
              'INSERT INTO customer_contacts (id, company_id, customer_id, name, role, email, phone, sort_order, site_id) '
              'VALUES (@id, @companyId, @customerId, @name, @role, @email, @phone, @sortOrder, @siteId) '
              'ON CONFLICT (id) DO UPDATE SET name = excluded.name, role = excluded.role, email = excluded.email, '
              'phone = excluded.phone, sort_order = excluded.sort_order, site_id = excluded.site_id '
              'WHERE customer_contacts.company_id = excluded.company_id '
              'AND customer_contacts.customer_id = excluded.customer_id',
            ),
            parameters: {
              'id': c.id,
              'companyId': companyId,
              'customerId': customerId,
              'name': c.name,
              'role': c.role,
              'email': c.email,
              'phone': c.phone,
              'sortOrder': c.sortOrder,
              'siteId': c.siteId,
            },
          );
        }
      });

  @override
  Future<bool> deleteCustomer(String companyId, String id) async {
    if (await findCustomer(companyId, id) == null) return false;
    final referenced = await _q(
      'SELECT 1 FROM documents WHERE company_id = @companyId AND customer_id = @id LIMIT 1',
      {'companyId': companyId, 'id': id},
    );
    if (referenced.isNotEmpty) {
      throw const BusinessConflict('Kunde ist noch Dokumenten zugeordnet und kann nicht gelöscht werden.');
    }
    final templates = await _q(
      'SELECT 1 FROM recurring_templates WHERE company_id = @companyId AND customer_id = @id LIMIT 1',
      {'companyId': companyId, 'id': id},
    );
    if (templates.isNotEmpty) {
      throw const BusinessConflict('Kunde hat noch Vorlagen für wiederkehrende Rechnungen und kann nicht gelöscht werden.');
    }
    final result = await _q('DELETE FROM customers WHERE company_id = @companyId AND id = @id', {
      'companyId': companyId,
      'id': id,
    });
    return result.affectedRows > 0;
  }

  // ---- Artikel --------------------------------------------------------------

  static const _articleColumns = 'id, company_id, name, unit, sale_price_cents, active, created_at, article_group_id, '
      'default_supplier_id, stock_quantity, minimum_stock, barcode';

  Article _toArticle(ResultRow r) => Article(
        id: r[0] as String,
        companyId: r[1] as String,
        name: r[2] as String,
        unit: r[3] as String?,
        salePriceCents: r[4] as int?,
        active: r[5] as bool,
        createdAt: r[6] as DateTime,
        articleGroupId: r[7] as String?,
        defaultSupplierId: r[8] as String?,
        stockQuantity: r[9] as String,
        minimumStock: r[10] as String?,
        barcode: r[11] as String?,
      );

  @override
  Future<List<Article>> listArticles(String companyId, {String? query, bool includeInactive = false}) async {
    final result = await _q(
      'SELECT $_articleColumns FROM articles WHERE company_id = @companyId AND (@all OR active) '
      "AND (@q = '' OR position(lower(@q) in lower(name)) > 0) ORDER BY lower(name)",
      {'companyId': companyId, 'q': query ?? '', 'all': includeInactive},
    );
    return [for (final r in result) _toArticle(r)];
  }

  @override
  Future<Article?> findArticle(String companyId, String id) async {
    final result = await _q(
      'SELECT $_articleColumns FROM articles WHERE company_id = @companyId AND id = @id',
      {'companyId': companyId, 'id': id},
    );
    return result.isEmpty ? null : _toArticle(result.first);
  }

  Map<String, Object?> _articleParams(Article a) => {
        'id': a.id,
        'companyId': a.companyId,
        'name': a.name,
        'unit': a.unit,
        'price': a.salePriceCents,
        'active': a.active,
        'createdAt': a.createdAt,
        'groupId': a.articleGroupId,
        'supplierId': a.defaultSupplierId,
        'stock': a.stockQuantity,
        'minimumStock': a.minimumStock,
        'barcode': a.barcode,
      };

  @override
  Future<void> createArticle(Article article) async {
    await _q(
      'INSERT INTO articles ($_articleColumns) VALUES (@id, @companyId, @name, @unit, @price, @active, @createdAt, @groupId, @supplierId, '
      '@stock, @minimumStock, @barcode)',
      _articleParams(article),
    );
  }

  @override
  Future<bool> updateArticle(Article article) async {
    final result = await _q(
      'UPDATE articles SET name = @name, unit = @unit, sale_price_cents = @price, active = @active, '
      'article_group_id = @groupId, default_supplier_id = @supplierId, minimum_stock = @minimumStock, barcode = @barcode '
      'WHERE company_id = @companyId AND id = @id',
      _articleParams(article)
        ..remove('createdAt')
        ..remove('stock'),
    );
    return result.affectedRows > 0;
  }

  // ---- Dokumente --------------------------------------------------------------

  static const _documentColumns =
      'd.id, d.company_id, d.customer_id, d.kind, d.status, d.number, d.number_year, d.issue_date, d.service_date, '
      'd.payment_terms, d.notes, d.customer_snapshot_name, d.customer_snapshot_address, d.customer_snapshot_vat_id, '
      'd.company_snapshot_name, d.created_by_user_id, d.created_at, d.updated_at, d.finalized_at, d.version, '
      'd.company_snapshot_address, d.company_snapshot_tax_number, d.company_snapshot_vat_id, d.company_snapshot_iban, '
      'd.converted_from_id, d.payment_status, d.paid_at, d.due_date, d.project_id, d.is_advance_payment, d.is_fixed_price, '
      'd.intro_text_snapshot, d.closing_text_snapshot, d.footer_text_snapshot, d.small_business_exempt_snapshot, d.stock_booked, '
      'd.contact_id, d.e_invoice_snapshot, d.payment_term_id, d.payment_term_label, d.payment_net_days, '
      'd.skonto_percent, d.skonto_days, d.quote_validity_days, d.quote_valid_from, d.quote_valid_until, d.pdf_layout_snapshot, d.footer_columns_snapshot, d.pdf_logo_snapshot, d.company_snapshot_bic, d.is_cancellation, d.quote_rejected, d.service_date_end, '
      'd.site_id, d.site_detail, d.site_snapshot, d.address_choice';

  Document _toDocument(ResultRow r) => Document(
        id: r[0] as String,
        companyId: r[1] as String,
        customerId: r[2] as String,
        kind: r[3] as String,
        status: r[4] as String,
        number: r[5] as String?,
        numberYear: r[6] as int?,
        issueDate: r[7] as DateTime,
        serviceDate: r[8] as DateTime,
        serviceDateEnd: r[52] as DateTime?,
        paymentTerms: r[9] as String?,
        notes: r[10] as String?,
        customerSnapshotName: r[11] as String?,
        customerSnapshotAddress: r[12] as String?,
        customerSnapshotVatId: r[13] as String?,
        companySnapshotName: r[14] as String?,
        createdByUserId: r[15] as String,
        createdAt: r[16] as DateTime,
        updatedAt: r[17] as DateTime,
        finalizedAt: r[18] as DateTime?,
        version: r[19] as int,
        companySnapshotAddress: r[20] as String?,
        companySnapshotTaxNumber: r[21] as String?,
        companySnapshotVatId: r[22] as String?,
        companySnapshotIban: r[23] as String?,
        companySnapshotBic: r[49] as String?,
        isCancellation: r[50] as bool,
        quoteRejected: r[51] as bool,
        convertedFromId: r[24] as String?,
        paymentStatus: r[25] as String,
        paidAt: r[26] as DateTime?,
        dueDate: r[27] as DateTime?,
        projectId: r[28] as String?,
        isAdvancePayment: r[29] as bool,
        isFixedPrice: r[30] as bool,
        introTextSnapshot: r[31] as String?,
        closingTextSnapshot: r[32] as String?,
        footerTextSnapshot: r[33] as String?,
        footerColumnsSnapshot: r[47] == null ? null : (jsonDecode(r[47] as String) as Map<String, dynamic>).cast<String, String?>(),
        smallBusinessExemptSnapshot: r[34] as bool,
        stockBooked: r[35] as bool,
        contactId: r[36] as String?,
        eInvoiceSnapshot: r[37] as String?,
        paymentTermId: r[38] as String?,
        paymentTermLabel: r[39] as String?,
        paymentNetDays: r[40] as int?,
        skontoPercent: (r[41] as num?)?.toDouble(),
        skontoDays: r[42] as int?,
        quoteValidityDays: r[43] as int?,
        quoteValidFrom: r[44] as DateTime?,
        quoteValidUntil: r[45] as DateTime?,
        pdfLayoutSnapshot: r[46] as String?,
        pdfLogoSnapshot: r[48] as String?,
        siteId: r[53] as String?,
        siteDetail: r[54] as String?,
        siteSnapshot: r[55] as String?,
        addressChoice: r[56] as String?,
      );

  @override
  Future<List<Document>> listDocuments(String companyId, {String? kind, String? status, String? query, String? siteId}) async {
    final result = await _q(
      'SELECT $_documentColumns FROM documents d JOIN customers c ON c.id = d.customer_id '
      'LEFT JOIN customer_sites s ON s.id = d.site_id '
      'WHERE d.company_id = @companyId AND (@kind = \'\' OR d.kind = @kind) AND (@status = \'\' OR d.status = @status) '
      "AND (@siteId = '' OR d.site_id = @siteId) "
      "AND (@q = '' OR position(lower(@q) in lower(coalesce(d.number, ''))) > 0 "
      'OR position(lower(@q) in lower(c.name)) > 0 OR (s.id IS NOT NULL AND $_siteSearch)) ORDER BY d.created_at DESC',
      {'companyId': companyId, 'kind': kind ?? '', 'status': status ?? '', 'q': query ?? '', 'siteId': siteId ?? ''},
    );
    return [for (final r in result) _toDocument(r)];
  }

  @override
  Future<Document?> findDocument(String companyId, String id) async {
    final result = await _q(
      'SELECT $_documentColumns FROM documents d WHERE d.company_id = @companyId AND d.id = @id',
      {'companyId': companyId, 'id': id},
    );
    return result.isEmpty ? null : _toDocument(result.first);
  }

  static const _itemColumns =
      'i.id, i.document_id, i.kind, i.article_id, i.description, i.quantity, i.unit_price_cents, i.vat_rate_percent, '
      'i.unit, i.discount_percent, i.group_label, i.sort_order, i.staff_role_id, i.source_item_id, i.source_reused';

  DocumentItem _toItem(ResultRow r) => DocumentItem(
        id: r[0] as String,
        documentId: r[1] as String,
        kind: r[2] as String,
        articleId: r[3] as String?,
        description: r[4] as String,
        quantity: r[5] as String,
        unitPriceCents: r[6] as int,
        vatRatePercent: r[7] as double,
        unit: r[8] as String?,
        discountPercent: r[9] as double,
        groupLabel: r[10] as String?,
        sortOrder: r[11] as int,
        staffRoleId: r[12] as String?,
        sourceItemId: r[13] as String?,
        sourceReused: r[14] as bool,
      );

  @override
  Future<List<DocumentItem>> itemsFor(String companyId, String documentId) async {
    // JOIN auf documents erzwingt die Firmenbindung auch für Positionen.
    final result = await _q(
      'SELECT $_itemColumns FROM document_items i JOIN documents d ON d.id = i.document_id '
      'WHERE d.company_id = @companyId AND d.id = @documentId ORDER BY i.sort_order',
      {'companyId': companyId, 'documentId': documentId},
    );
    return [for (final r in result) _toItem(r)];
  }

  Future<void> _insertItems(Session s, List<DocumentItem> items) async {
    for (final i in items) {
      await s.execute(
        Sql.named(
          'INSERT INTO document_items (id, document_id, kind, article_id, description, quantity, unit_price_cents, '
          'vat_rate_percent, unit, discount_percent, group_label, sort_order, staff_role_id, source_item_id, source_reused) '
          'VALUES (@id, @documentId, @kind, @articleId, @description, @quantity, @price, @vat, @unit, @discount, '
          '@groupLabel, @sortOrder, @role, @sourceItemId, @sourceReused)',
        ),
        parameters: {
          'id': i.id,
          'documentId': i.documentId,
          'kind': i.kind,
          'articleId': i.articleId,
          'description': i.description,
          'quantity': i.quantity,
          'price': i.unitPriceCents,
          'vat': i.vatRatePercent,
          'unit': i.unit,
          'discount': i.discountPercent,
          'groupLabel': i.groupLabel,
          'sortOrder': i.sortOrder,
          'role': i.staffRoleId,
          'sourceItemId': i.sourceItemId,
          'sourceReused': i.sourceReused,
        },
      );
    }
  }

  @override
  Future<void> createDocument(Document d, List<DocumentItem> items, {int? expectedSourceVersion}) async {
    await _db.runTx((s) async {
      if (expectedSourceVersion != null) {
        final source = await s.execute(
          Sql.named('SELECT version, quote_rejected FROM documents WHERE company_id = @companyId AND id = @id FOR UPDATE'),
          parameters: {'companyId': d.companyId, 'id': d.convertedFromId},
        );
        if (source.isEmpty || source.first[0] != expectedSourceVersion || source.first[1] == true) {
          throw const BusinessConflict('Quelle wurde zwischenzeitlich geändert — bitte neu laden.');
        }
      }
      if (d.kind == 'creditNote' && d.convertedFromId != null) {
        await s.execute(Sql.named('SELECT id FROM documents WHERE company_id = @company AND id = @id FOR UPDATE'),
          parameters: {'company': d.companyId, 'id': d.convertedFromId});
        final cancellations = await s.execute(Sql.named('SELECT id FROM documents WHERE company_id = @company '
          'AND converted_from_id = @id AND is_cancellation'), parameters: {'company': d.companyId, 'id': d.convertedFromId});
        if (cancellations.isNotEmpty) throw const BusinessConflict('Diese Rechnung wurde bereits storniert.');
      }
      await _insertDocumentTx(s, d, items);
    });
  }

  @override
  Future<void> createDocuments(
    List<(Document, List<DocumentItem>)> documents, {
    required String companyId,
    required String sourceId,
    required int expectedSourceVersion,
  }) async {
    await _db.runTx((s) async {
      final source = await s.execute(
        Sql.named('SELECT version, quote_rejected FROM documents WHERE company_id = @companyId AND id = @id FOR UPDATE'),
        parameters: {'companyId': companyId, 'id': sourceId},
      );
      if (source.isEmpty || source.first[0] != expectedSourceVersion || source.first[1] == true) {
        throw const BusinessConflict('Quelle wurde zwischenzeitlich geändert — bitte neu laden.');
      }
      for (final (d, items) in documents) {
        await _insertDocumentTx(s, d, items);
      }
    });
  }

  /// Fügt Dokument + Positionen in eine laufende Transaktion ein (auch
  /// für den Tagesjob wiederkehrender Rechnungen).
  @override
  Future<void> _insertDocumentTx(TxSession s, Document d, List<DocumentItem> items) async {
    await s.execute(
      Sql.named(
        'INSERT INTO documents (id, company_id, customer_id, kind, status, issue_date, service_date, payment_terms, '
        'notes, created_by_user_id, created_at, updated_at, version, converted_from_id, project_id, '
        'is_advance_payment, is_fixed_price, contact_id, due_date, payment_term_id, payment_term_label, payment_net_days, '
        'skonto_percent, skonto_days, quote_validity_days, is_cancellation, quote_rejected, service_date_end, '
        'site_id, site_detail, site_snapshot, address_choice) VALUES (@id, @companyId, @customerId, @kind, @status, '
        '@issueDate, @serviceDate, @paymentTerms, @notes, @createdBy, @createdAt, @updatedAt, @version, '
        '@convertedFromId, @projectId, @advance, @fixed, @contactId, @due, @termId, @termLabel, @termDays, '
        '@skontoPercent, @skontoDays, @quoteValidityDays, @cancellation, @quoteRejected, @serviceDateEnd, '
        '@siteId, @siteDetail, @siteSnapshot, @addressChoice)',
      ),
      parameters: {
        'id': d.id,
        'companyId': d.companyId,
        'customerId': d.customerId,
        'kind': d.kind,
        'status': d.status,
        'issueDate': TypedValue(Type.date, d.issueDate),
        'serviceDate': TypedValue(Type.date, d.serviceDate),
        'serviceDateEnd': TypedValue(Type.date, d.serviceDateEnd),
        'paymentTerms': d.paymentTerms,
        'notes': d.notes,
        'createdBy': d.createdByUserId,
        'createdAt': d.createdAt,
        'updatedAt': d.updatedAt,
        'version': d.version,
        'convertedFromId': d.convertedFromId,
        'projectId': d.projectId,
        'advance': d.isAdvancePayment,
        'fixed': d.isFixedPrice,
        'contactId': d.contactId,
        'due': TypedValue(Type.date, d.dueDate),
        'termId': d.paymentTermId,
        'termLabel': d.paymentTermLabel,
        'termDays': TypedValue(Type.integer, d.paymentNetDays),
        'skontoPercent': TypedValue(Type.double, d.skontoPercent),
        'skontoDays': TypedValue(Type.integer, d.skontoDays),
        'quoteValidityDays': TypedValue(Type.integer, d.quoteValidityDays),
        'cancellation': d.isCancellation,
        'quoteRejected': d.quoteRejected,
        'siteId': d.siteId,
        'siteDetail': d.siteDetail,
        'siteSnapshot': d.siteSnapshot,
        'addressChoice': d.addressChoice,
      },
    );
    await _insertItems(s, items);
  }

  /// Sperrt die Dokumentzeile bis Transaktionsende (`FOR UPDATE`) und
  /// prüft Entwurfsstatus + Version — gemeinsamer Schutz für Update und
  /// Finalisierung gegen parallele Änderungen.
  Future<ResultRow?> _lockDraft(TxSession s, String companyId, String id, int expectedVersion) async {
    final result = await s.execute(
      Sql.named('SELECT status, version, kind, customer_id FROM documents WHERE company_id = @companyId AND id = @id FOR UPDATE'),
      parameters: {'companyId': companyId, 'id': id},
    );
    if (result.isEmpty) return null;
    final row = result.first;
    if (row[0] != 'draft') throw const BusinessConflict('Dokument ist finalisiert und unveränderlich.');
    if (row[1] != expectedVersion) {
      throw BusinessConflict('Dokument wurde zwischenzeitlich geändert (Version ${row[1]}, erwartet $expectedVersion).');
    }
    return row;
  }

  /// Wie [_lockDraft], lässt aber zusätzlich ein finalisiertes
  /// Angebot/Auftrag/Proforma ohne Umwandlung zu (`isDocumentEditable`).
  /// Die Umwandlung sperrt dieselbe Zeile (siehe [createDocument]), daher
  /// kann zwischen Prüfung und Schreiben keine Umwandlung entstehen.
  Future<bool> _lockEditable(TxSession s, String companyId, String id, int expectedVersion) async {
    final result = await s.execute(
      Sql.named(
        'SELECT status, version, kind, EXISTS (SELECT 1 FROM documents c WHERE c.company_id = @companyId '
        'AND c.converted_from_id = @id) FROM documents WHERE company_id = @companyId AND id = @id FOR UPDATE',
      ),
      parameters: {'companyId': companyId, 'id': id},
    );
    if (result.isEmpty) return false;
    final row = result.first;
    if (!isDocumentEditable(kind: row[2] as String, isDraft: row[0] == 'draft', hasConversions: row[3] as bool)) {
      throw const BusinessConflict('Dokument ist finalisiert und unveränderlich.');
    }
    if (row[1] != expectedVersion) {
      throw BusinessConflict('Dokument wurde zwischenzeitlich geändert (Version ${row[1]}, erwartet $expectedVersion).');
    }
    return true;
  }

  @override
  Future<Document?> updateDraft({
    required String companyId,
    required String id,
    required int expectedVersion,
    required String customerId,
    required DateTime issueDate,
    required DateTime serviceDate,
    required DateTime? serviceDateEnd,
    required String? paymentTerms,
    required String? notes,
    required List<DocumentItem> items,
    required DateTime now,
    bool? isAdvancePayment,
    bool? isFixedPrice,
    DateTime? Function()? dueDate,
    String? userId,
    String? Function()? contactId,
    DocTerms? Function()? terms,
    QuoteValidity? Function()? quoteValidity,
    String? Function()? siteId,
    String? Function()? siteDetail,
    String? Function()? addressChoice,
  }) async {
    final updated = await _db.runTx((s) async {
      if (!await _lockEditable(s, companyId, id, expectedVersion)) return false;
      final booked = await s.execute(
        Sql.named('SELECT stock_booked, number, created_by_user_id FROM documents WHERE id = @id'),
        parameters: {'id': id},
      );
      if (booked.first[0] as bool) {
        final before = articleQuantities([
          for (final r in await s.execute(
            Sql.named('SELECT article_id, quantity FROM document_items WHERE document_id = @id'),
            parameters: {'id': id},
          ))
            (articleId: r[0] as String?, quantity: r[1] as String),
        ]);
        final after = articleQuantities(items.map((i) => (articleId: i.articleId, quantity: i.quantity)));
        // Wie offline (P4-Paritätsdurchgang): eine Rückbuchung geht an den
        // Platz, von dem dieses Dokument zuletzt entnommen hat.
        final deltas = <StockDelta>[];
        for (final articleId in {...before.keys, ...after.keys}) {
          final delta = (before[articleId] ?? Decimal.zero) - (after[articleId] ?? Decimal.zero);
          String? binKey;
          if (delta > Decimal.zero) {
            final last = await s.execute(
              Sql.named(
                "SELECT bin_key FROM stock_movements WHERE document_id = @id AND article_id = @articleId "
                "AND quantity_delta LIKE '-%' ORDER BY created_at DESC LIMIT 1",
              ),
              parameters: {'id': id, 'articleId': articleId},
            );
            binKey = last.isEmpty ? null : last.first[0] as String?;
          }
          deltas.add(StockDelta(articleId, delta, spread: true, binKey: binKey));
        }
        await _bookStockTx(
          s,
          companyId,
          deltas,
          StockBookingContext(
            type: 'documentBooking',
            userId: userId ?? booked.first[2] as String,
            now: now,
            referenceLabel: booked.first[1] as String?,
            note: 'Korrektur nach Bearbeitung',
            documentId: id,
          ),
        );
      }
      await s.execute(
        Sql.named(
          'UPDATE documents SET customer_id = @customerId, issue_date = @issueDate, service_date = @serviceDate, service_date_end = @serviceDateEnd, '
          'payment_terms = @paymentTerms, notes = @notes, updated_at = @now, version = version + 1, '
          'is_advance_payment = coalesce(@advance, is_advance_payment), '
          'is_fixed_price = coalesce(@fixed, is_fixed_price), '
          'due_date = CASE WHEN @setDue THEN @due ELSE due_date END, '
          'contact_id = CASE WHEN @setContact THEN @contactId ELSE contact_id END, '
          'payment_term_id = CASE WHEN @setTerms THEN @termId ELSE payment_term_id END, '
          'payment_term_label = CASE WHEN @setTerms THEN @termLabel ELSE payment_term_label END, '
          'payment_net_days = CASE WHEN @setTerms THEN @termDays ELSE payment_net_days END, '
          'skonto_percent = CASE WHEN @setTerms THEN @skontoPercent ELSE skonto_percent END, '
          'skonto_days = CASE WHEN @setTerms THEN @skontoDays ELSE skonto_days END, '
          'quote_validity_days = CASE WHEN @setValidity THEN @validityDays ELSE quote_validity_days END, '
          'quote_valid_from = CASE WHEN @setValidity THEN @validFrom ELSE quote_valid_from END, '
          'quote_valid_until = CASE WHEN @setValidity THEN @validUntil ELSE quote_valid_until END, '
          'site_id = CASE WHEN @setSite THEN @siteId ELSE site_id END, '
          'site_detail = CASE WHEN @setSiteDetail THEN @siteDetail ELSE site_detail END, '
          'address_choice = CASE WHEN @setAddressChoice THEN @addressChoice ELSE address_choice END '
          'WHERE company_id = @companyId AND id = @id',
        ),
        parameters: {
          'setValidity': TypedValue(Type.boolean, quoteValidity != null),
          'validityDays': TypedValue(Type.integer, quoteValidity?.call()?.days),
          'validFrom': TypedValue(Type.date, quoteValidity?.call()?.from),
          'validUntil': TypedValue(Type.date, quoteValidity?.call()?.until),
          'setTerms': TypedValue(Type.boolean, terms != null),
          'termId': TypedValue(Type.text, terms?.call()?.termId),
          'termLabel': TypedValue(Type.text, terms?.call()?.label),
          'termDays': TypedValue(Type.integer, terms?.call()?.netDays),
          'skontoPercent': TypedValue(Type.double, terms?.call()?.skontoPercent),
          'skontoDays': TypedValue(Type.integer, terms?.call()?.skontoDays),
          'setDue': TypedValue(Type.boolean, dueDate != null),
          'due': TypedValue(Type.date, dueDate?.call()),
          'setContact': TypedValue(Type.boolean, contactId != null),
          'contactId': TypedValue(Type.text, contactId?.call()),
          'setSite': TypedValue(Type.boolean, siteId != null),
          'siteId': TypedValue(Type.text, siteId?.call()),
          'setSiteDetail': TypedValue(Type.boolean, siteDetail != null),
          'siteDetail': TypedValue(Type.text, siteDetail?.call()),
          'setAddressChoice': TypedValue(Type.boolean, addressChoice != null),
          'addressChoice': TypedValue(Type.text, addressChoice?.call()),
          'customerId': customerId,
          'issueDate': TypedValue(Type.date, issueDate),
          'serviceDate': TypedValue(Type.date, serviceDate),
          'serviceDateEnd': TypedValue(Type.date, serviceDateEnd),
          'paymentTerms': paymentTerms,
          'notes': notes,
          'now': now,
          'companyId': companyId,
          'id': id,
          'advance': TypedValue(Type.boolean, isAdvancePayment),
          'fixed': TypedValue(Type.boolean, isFixedPrice),
        },
      );
      await s.execute(Sql.named('DELETE FROM document_items WHERE document_id = @id'), parameters: {'id': id});
      await _insertItems(s, items);
      return true;
    });
    return updated ? findDocument(companyId, id) : null;
  }

  @override
  Future<bool> deleteDraft(String companyId, String id) async {
    final existing = await findDocument(companyId, id);
    if (existing == null) return false;
    final booked = await _q('SELECT 1 FROM time_entries WHERE document_id = @id LIMIT 1', {'id': id});
    if (booked.isNotEmpty) {
      throw const BusinessConflict('Auf diesen Entwurf sind Zeiten gebucht — erst umbuchen oder löschen.');
    }
    // Status in der WHERE-Klausel: ein zwischenzeitlich finalisiertes
    // Dokument wird nie gelöscht, auch nicht bei einem Wettlauf.
    final result = await _q("DELETE FROM documents WHERE company_id = @companyId AND id = @id AND status = 'draft'", {
      'companyId': companyId,
      'id': id,
    });
    if (result.affectedRows == 0) throw const BusinessConflict('Finalisierte Dokumente können nicht gelöscht werden.');
    return true;
  }

  @override
  Future<Document?> setQuoteRejected({
    required String companyId,
    required String id,
    required int expectedVersion,
    required bool rejected,
    required DateTime now,
  }) async {
    final found = await _db.runTx((s) async {
      final params = {'company': companyId, 'id': id};
      final rows = await s.execute(
        Sql.named(
          'SELECT kind, status, version FROM documents '
          'WHERE company_id = @company AND id = @id FOR UPDATE',
        ),
        parameters: params,
      );
      if (rows.isEmpty) return false;
      final row = rows.first;
      if (row[0] != 'quote' || row[1] != 'finalized' || row[2] != expectedVersion) {
        throw const BusinessConflict('Angebot nicht änderbar oder zwischenzeitlich geändert — bitte neu laden.');
      }
      final converted = await s.execute(
        Sql.named(
          'SELECT id FROM documents '
          'WHERE company_id = @company AND converted_from_id = @id LIMIT 1',
        ),
        parameters: params,
      );
      if (converted.isNotEmpty) throw const BusinessConflict('Das Angebot wurde bereits umgewandelt.');
      await s.execute(
        Sql.named(
          'UPDATE documents SET quote_rejected = @rejected, '
          'updated_at = @now, version = version + 1 WHERE company_id = @company AND id = @id',
        ),
        parameters: {...params, 'rejected': rejected, 'now': now},
      );
      return true;
    });
    return found ? findDocument(companyId, id) : null;
  }

  @override
  Future<Document?> changeQuoteCustomer({
    required String companyId,
    required String id,
    required int expectedVersion,
    required String customerId,
    required DateTime now,
  }) async {
    final found = await _db.runTx((s) async {
      final params = {'company': companyId, 'id': id};
      final rows = await s.execute(
        Sql.named(
          'SELECT kind, status, version, customer_id FROM documents '
          'WHERE company_id = @company AND id = @id FOR UPDATE',
        ),
        parameters: params,
      );
      if (rows.isEmpty) return false;
      final row = rows.first;
      if (row[0] != 'quote' || row[1] != 'finalized' || row[2] != expectedVersion) {
        throw const BusinessConflict('Angebot nicht änderbar oder zwischenzeitlich geändert — bitte neu laden.');
      }
      // Erst nach Erwerb der Zeilensperre lesen: eine gleichzeitig laufende
      // Umwandlung kann während des Wartens bereits einen Folgebeleg anlegen.
      final converted = await s.execute(
        Sql.named('SELECT id FROM documents WHERE company_id = @company AND converted_from_id = @id LIMIT 1'),
        parameters: params,
      );
      if (converted.isNotEmpty) throw const BusinessConflict('Das Angebot wurde bereits umgewandelt.');
      final customers = await s.execute(
        Sql.named(
          'SELECT name, address, vat_id FROM customers WHERE company_id = @company AND id = @customer FOR SHARE',
        ),
        parameters: {'company': companyId, 'customer': customerId},
      );
      if (customers.isEmpty) throw const BusinessConflict('Kunde nicht gefunden.');
      if (row[3] == customerId) return true;
      final customer = customers.first;
      await s.execute(
        Sql.named(
          'UPDATE documents SET customer_id = @customer, customer_snapshot_name = @name, '
          'customer_snapshot_address = @address, customer_snapshot_vat_id = @vatId, '
          'contact_id = NULL, site_id = NULL, site_snapshot = NULL, updated_at = @now, version = version + 1 '
          'WHERE company_id = @company AND id = @id',
        ),
        parameters: {
          ...params,
          'customer': customerId,
          'name': customer[0],
          'address': customer[1],
          'vatId': customer[2],
          'now': now,
        },
      );
      return true;
    });
    return found ? findDocument(companyId, id) : null;
  }

  @override
  Future<Document> cancelInvoice({
    required String companyId,
    required String id,
    required int expectedVersion,
    required String userId,
    required DateTime now,
  }) async {
    final newId = const Uuid().v4();
    await _db.runTx((s) async {
      final rows = await s.execute(
        Sql.named(
          'SELECT $_documentColumns FROM documents d '
          'WHERE d.company_id = @company AND d.id = @id FOR UPDATE',
        ),
        parameters: {'company': companyId, 'id': id},
      );
      if (rows.isEmpty) throw const BusinessConflict('Rechnung nicht gefunden.');
      final source = _toDocument(rows.first);
      final credits = await s.execute(
        Sql.named(
          "SELECT id FROM documents WHERE company_id = @company "
          "AND converted_from_id = @id AND kind = 'creditNote'",
        ),
        parameters: {'company': companyId, 'id': id},
      );
      validateCancellation(source, expectedVersion, credits.isNotEmpty);
      final itemRows = await s.execute(
        Sql.named(
          'SELECT $_itemColumns FROM document_items i '
          'WHERE i.document_id = @id ORDER BY i.sort_order',
        ),
        parameters: {'id': id},
      );
      if (itemRows.isEmpty) throw const BusinessConflict('Rechnung ohne Positionen kann nicht storniert werden.');
      final project = await s.execute(
        Sql.named(
          'SELECT founding_year, project_number FROM projects '
          'WHERE company_id = @company AND id = @id',
        ),
        parameters: {'company': companyId, 'id': source.projectId},
      );
      final year = project.isEmpty ? now.year : project.first[0] as int;
      final sequence = await s.execute(
        Sql.named(
          "INSERT INTO number_sequences (company_id, document_type, year, last_number) "
          "VALUES (@company, 'creditNote', @year, 1) ON CONFLICT (company_id, document_type, year) "
          'DO UPDATE SET last_number = number_sequences.last_number + 1 RETURNING last_number',
        ),
        parameters: {'company': companyId, 'year': year},
      );
      final number = formatNumberWithPrefix(
        prefix: 'G',
        year: year,
        number: sequence.first.first as int,
        projectNumber: project.isEmpty ? null : project.first[1] as int,
      );
      final note = cancellationDocument(source, id: newId, userId: userId, now: now, number: number, year: year);
      await _insertDocumentTx(s, note, copyDocumentItems(itemRows.map(_toItem).toList(), newId, const Uuid().v4));
      const snapshots = [
        'customer_snapshot_name',
        'customer_snapshot_address',
        'customer_snapshot_vat_id',
        'company_snapshot_name',
        'company_snapshot_address',
        'company_snapshot_tax_number',
        'company_snapshot_vat_id',
        'company_snapshot_iban',
        'company_snapshot_bic',
        'footer_text_snapshot',
        'footer_columns_snapshot',
        'small_business_exempt_snapshot',
        'e_invoice_snapshot',
        'pdf_layout_snapshot',
        'pdf_logo_snapshot',
        'site_snapshot',
      ];
      await s.execute(
        Sql.named(
          'UPDATE documents d SET number = @number, number_year = @year, finalized_at = @now, '
          'intro_text_snapshot = @intro, '
          '${snapshots.map((c) => '$c = src.$c').join(', ')} '
          'FROM documents src WHERE d.id = @newId AND src.id = @id AND src.company_id = @company',
        ),
        parameters: {
          'number': number,
          'year': year,
          'now': now,
          'intro': note.introTextSnapshot,
          'newId': newId,
          'id': id,
          'company': companyId,
        },
      );
    });
    return (await findDocument(companyId, newId))!;
  }

  @override
  Future<Document?> finalize({
    required String companyId,
    required String id,
    required int expectedVersion,
    required CompanySnapshot company,
    required DateTime now,
    ({StockBookingMode mode, String userId})? stockBooking,
    Map<String, String> withdrawalBins = const {},
  }) async {
    final finalized = await _db.runTx((s) async {
      final row = await _lockDraft(s, companyId, id, expectedVersion);
      if (row == null) return false;
      final kind = row[2] as String;
      // C15 E-Rechnung: Parteien (Kunde + Kontaktperson des Dokuments)
      // für den Schnappschuss — in derselben Transaktion gelesen. Dazu
      // Rechnungsanschrift und Standort (Kay, 07.12.2026).
      final docRow = await s.execute(
        Sql.named('SELECT contact_id, site_id, site_detail, address_choice FROM documents WHERE id = @id'),
        parameters: {'id': id},
      );
      final contactId = docRow.first[0] as String?;
      final customerRow = await s.execute(
        Sql.named('SELECT $_customerColumns FROM customers WHERE id = @id'),
        parameters: {'id': row[3] as String},
      );
      final contacts = [
        for (final r in await s.execute(
          Sql.named(
            'SELECT id, customer_id, name, role, email, phone, sort_order, site_id FROM customer_contacts '
            'WHERE customer_id = @customerId ORDER BY sort_order, lower(name)',
          ),
          parameters: {'customerId': row[3] as String},
        ))
          CustomerContact(
            id: r[0] as String,
            companyId: companyId,
            customerId: r[1] as String,
            name: r[2] as String,
            role: r[3] as String?,
            email: r[4] as String?,
            phone: r[5] as String?,
            sortOrder: r[6] as int,
            siteId: r[7] as String?,
          ),
      ];
      final siteRows = await s.execute(
        Sql.named('SELECT $_siteColumns FROM customer_sites WHERE company_id = @companyId AND id = @id'),
        parameters: {'companyId': companyId, 'id': docRow.first[1] as String? ?? ''},
      );
      final customer = customerRow.isEmpty
          ? null
          : _toCustomer(customerRow.first).withContacts(contacts, sites: [for (final r in siteRows) _toSite(r)]);
      final addressing = customer == null
          ? null
          : resolveDocumentAddressing(
              kind: kind,
              customer: customer,
              addressChoice: docRow.first[3] as String?,
              siteId: docRow.first[1] as String?,
              siteDetail: docRow.first[2] as String?,
              contactId: contactId,
            );
      final eInvoiceSnapshot = customer == null
          ? null
          : buildEInvoiceSnapshotJson(
              kind: kind,
              company: company,
              customer: customer,
              contact: customer.contact(contactId),
              addressing: addressing,
            );
      // C2: projektbezogen -> JJ = Gründungsjahr + PP (wie offline).
      final projectRow = await s.execute(
        Sql.named(
          'SELECT p.founding_year, p.project_number FROM documents d JOIN projects p ON p.id = d.project_id '
          'WHERE d.id = @id',
        ),
        parameters: {'id': id},
      );
      final year = projectRow.isEmpty ? now.year : projectRow.first[0] as int;
      final projectNumber = projectRow.isEmpty ? null : projectRow.first[1] as int;
      final sequence = await s.execute(
        Sql.named(
          'INSERT INTO number_sequences (company_id, document_type, year, last_number) VALUES (@companyId, @kind, @year, 1) '
          'ON CONFLICT (company_id, document_type, year) DO UPDATE SET last_number = number_sequences.last_number + 1 '
          'RETURNING last_number',
        ),
        parameters: {'companyId': companyId, 'kind': kind, 'year': year},
      );
      final number = formatNumberWithPrefix(
        prefix: documentNumberPrefixes[kind]!,
        year: year,
        number: sequence.first.first as int,
        projectNumber: projectNumber,
      );
      await s.execute(
        Sql.named(
          "UPDATE documents d SET status = 'finalized', number = @number, number_year = @year, finalized_at = @now, "
          'updated_at = @now, version = d.version + 1, company_snapshot_name = @companyName, '
          'company_snapshot_address = @companyAddress, company_snapshot_tax_number = @companyTaxNumber, '
          'company_snapshot_vat_id = @companyVatId, company_snapshot_iban = @companyIban, company_snapshot_bic = @companyBic, '
          'intro_text_snapshot = @intro, closing_text_snapshot = @closing, footer_text_snapshot = @footer, footer_columns_snapshot = @footerColumns, '
          'small_business_exempt_snapshot = @exempt, e_invoice_snapshot = @eInvoice, pdf_layout_snapshot = @pdfLayout, pdf_logo_snapshot = @pdfLogo, '
          "quote_valid_from = CASE WHEN d.kind = 'quote' AND d.quote_validity_days IS NOT NULL THEN @today ELSE d.quote_valid_from END, "
          "quote_valid_until = CASE WHEN d.kind = 'quote' AND d.quote_validity_days IS NOT NULL "
          'THEN @today + d.quote_validity_days ELSE d.quote_valid_until END, '
          "due_date = CASE WHEN d.kind = 'invoice' AND d.payment_net_days IS NOT NULL "
          'THEN d.issue_date + d.payment_net_days ELSE d.due_date END, '
          'customer_snapshot_name = c.name, customer_snapshot_address = @customerAddress, customer_snapshot_vat_id = c.vat_id, '
          'site_snapshot = @siteSnapshot '
          'FROM customers c WHERE c.id = d.customer_id AND d.company_id = @companyId AND d.id = @id',
        ),
        parameters: {
          'customerAddress': TypedValue(Type.text, addressing?.customerAddress),
          'siteSnapshot': TypedValue(Type.text, addressing?.site?.encode()),
          'eInvoice': eInvoiceSnapshot,
          'today': TypedValue(Type.date, DateTime.utc(now.year, now.month, now.day)),
          'number': number,
          'year': year,
          'now': now,
          'companyName': company.name,
          'companyAddress': company.address,
          'companyTaxNumber': company.taxNumber,
          'companyVatId': company.vatId,
          'companyIban': company.iban,
          'companyBic': company.bic,
          'intro': company.introText,
          'closing': company.closingText,
          'footer': company.footerText,
          'footerColumns': company.footerColumns == null ? null : jsonEncode(company.footerColumns),
          'exempt': company.smallBusinessExempt,
          'pdfLayout': company.pdfLayout,
          'pdfLogo': company.pdfLogoBase64,
          'companyId': companyId,
          'id': id,
        },
      );
      if (stockBooking != null) {
        final issue = stockBooking.mode == StockBookingMode.issue;
        final sign = issue ? Decimal.fromInt(-1) : Decimal.one;
        final quantities = articleQuantities([
          for (final r in await s.execute(
            Sql.named('SELECT article_id, quantity FROM document_items WHERE document_id = @id'),
            parameters: {'id': id},
          ))
            (articleId: r[0] as String?, quantity: r[1] as String),
        ]);
        await _bookStockTx(
          s,
          companyId,
          [
            for (final e in quantities.entries)
              StockDelta(e.key, e.value * sign, binKey: issue ? withdrawalBins[e.key] : null, spread: issue),
          ],
          StockBookingContext(
            type: issue ? 'documentBooking' : 'creditNoteReturn',
            userId: stockBooking.userId,
            now: now,
            referenceLabel: number,
            documentId: id,
          ),
        );
        if (issue) {
          await s.execute(Sql.named('UPDATE documents SET stock_booked = true WHERE id = @id'), parameters: {'id': id});
        }
      }
      return true;
    });
    return finalized ? findDocument(companyId, id) : null;
  }

  @override
  Future<List<Document>> listConvertedFrom(String companyId, String sourceId) async {
    final result = await _q(
      'SELECT $_documentColumns FROM documents d WHERE d.company_id = @companyId AND d.converted_from_id = @sourceId '
      'ORDER BY d.created_at',
      {'companyId': companyId, 'sourceId': sourceId},
    );
    return [for (final r in result) _toDocument(r)];
  }

  @override
  Future<Document?> setPaymentInfo({
    required String companyId,
    required String id,
    String? paymentStatus,
    DateTime? Function()? dueDate,
    required DateTime now,
  }) async {
    final existing = await findDocument(companyId, id);
    if (existing == null) return null;
    if (existing.isDraft) throw const BusinessConflict('Zahlungsangaben gibt es erst für finalisierte Dokumente.');
    final newDue = dueDate != null ? dueDate() : existing.dueDate;
    final newStatus = paymentStatus ?? existing.paymentStatus;
    final newPaidAt = paymentStatus == null ? existing.paidAt : (paymentStatus == 'paid' ? now : null);
    // Status in der WHERE-Klausel: nur finalisierte Dokumente.
    await _q(
      'UPDATE documents SET payment_status = @status, paid_at = @paidAt, due_date = @due, updated_at = @now, '
      "version = version + 1 WHERE company_id = @companyId AND id = @id AND status = 'finalized'",
      {
        'status': newStatus,
        'paidAt': newPaidAt,
        'due': TypedValue(Type.date, newDue),
        'now': now,
        'companyId': companyId,
        'id': id,
      },
    );
    return findDocument(companyId, id);
  }

  // ---- Zeiterfassung ------------------------------------------------------

  static const _timeColumns =
      'id, company_id, user_id, document_id, work_date, hours, note, hourly_cost_cents, created_at, updated_at, project_id, '
      'staff_role_id';

  TimeEntry _toTimeEntry(ResultRow r) => TimeEntry(
        id: r[0] as String,
        companyId: r[1] as String,
        userId: r[2] as String,
        documentId: r[3] as String?,
        workDate: r[4] as DateTime,
        hours: r[5] as String,
        note: r[6] as String?,
        hourlyCostCents: r[7] as int?,
        createdAt: r[8] as DateTime,
        updatedAt: r[9] as DateTime,
        projectId: r[10] as String?,
        staffRoleId: r[11] as String?,
      );

  @override
  Future<List<TimeEntry>> listTimeEntries(
    String companyId, {
    String? userId,
    String? documentId,
    String? projectId,
    DateTime? from,
    DateTime? to,
  }) async {
    final result = await _q(
      'SELECT $_timeColumns FROM time_entries WHERE company_id = @companyId '
      "AND (@userId = '' OR user_id = @userId) AND (@documentId = '' OR document_id = @documentId) "
      "AND (@projectId = '' OR project_id = @projectId) "
      'AND (@from::date IS NULL OR work_date >= @from::date) AND (@to::date IS NULL OR work_date <= @to::date) '
      'ORDER BY work_date DESC, created_at DESC',
      {
        'companyId': companyId,
        'userId': userId ?? '',
        'documentId': documentId ?? '',
        'projectId': projectId ?? '',
        'from': TypedValue(Type.date, from),
        'to': TypedValue(Type.date, to),
      },
    );
    return [for (final r in result) _toTimeEntry(r)];
  }

  @override
  Future<TimeEntry?> findTimeEntry(String companyId, String id) async {
    final result = await _q(
      'SELECT $_timeColumns FROM time_entries WHERE company_id = @companyId AND id = @id',
      {'companyId': companyId, 'id': id},
    );
    return result.isEmpty ? null : _toTimeEntry(result.first);
  }

  Map<String, Object?> _timeParams(TimeEntry t) => {
        'id': t.id,
        'companyId': t.companyId,
        'userId': t.userId,
        'documentId': t.documentId,
        'projectId': t.projectId,
        'workDate': TypedValue(Type.date, t.workDate),
        'hours': t.hours,
        'note': t.note,
        'rate': t.hourlyCostCents,
        'role': t.staffRoleId,
        'createdAt': t.createdAt,
        'updatedAt': t.updatedAt,
      };

  @override
  Future<void> createTimeEntry(TimeEntry entry) async {
    await _q(
      'INSERT INTO time_entries ($_timeColumns) VALUES (@id, @companyId, @userId, @documentId, @workDate, @hours, '
      '@note, @rate, @createdAt, @updatedAt, @projectId, @role)',
      _timeParams(entry),
    );
  }

  @override
  Future<bool> updateTimeEntry(TimeEntry entry) async {
    final result = await _q(
      'UPDATE time_entries SET document_id = @documentId, project_id = @projectId, work_date = @workDate, '
      'hours = @hours, note = @note, hourly_cost_cents = @rate, staff_role_id = @role, updated_at = @updatedAt '
      'WHERE company_id = @companyId AND id = @id',
      _timeParams(entry)
        ..remove('userId')
        ..remove('createdAt'),
    );
    return result.affectedRows > 0;
  }

  @override
  Future<bool> deleteTimeEntry(String companyId, String id) async {
    final result = await _q('DELETE FROM time_entries WHERE company_id = @companyId AND id = @id', {
      'companyId': companyId,
      'id': id,
    });
    return result.affectedRows > 0;
  }

  // ---- Projekte -------------------------------------------------------------

  static const _projectColumns =
      'id, company_id, name, customer_id, status, founding_year, project_number, created_at, notes, site_id';

  Project _toProject(ResultRow r) => Project(
        id: r[0] as String,
        companyId: r[1] as String,
        name: r[2] as String,
        customerId: r[3] as String?,
        status: r[4] as String,
        foundingYear: r[5] as int,
        projectNumber: r[6] as int,
        createdAt: r[7] as DateTime,
        notes: r[8] as String?,
        siteId: r[9] as String?,
      );

  @override
  Future<List<Project>> listProjects(String companyId, {bool includeArchived = false}) async {
    final result = await _q(
      "SELECT $_projectColumns FROM projects WHERE company_id = @companyId AND (@all OR status = 'active') "
      'ORDER BY founding_year DESC, project_number DESC',
      {'companyId': companyId, 'all': includeArchived},
    );
    return [for (final r in result) _toProject(r)];
  }

  @override
  Future<Project?> findProject(String companyId, String id) async {
    final result = await _q(
      'SELECT $_projectColumns FROM projects WHERE company_id = @companyId AND id = @id',
      {'companyId': companyId, 'id': id},
    );
    return result.isEmpty ? null : _toProject(result.first);
  }

  @override
  Future<Project> createProject({
    required String id,
    required String companyId,
    required String name,
    String? customerId,
    String? notes,
    required DateTime now,
    String? siteId,
  }) =>
      _db.runTx((s) async {
        final sequence = await s.execute(
          Sql.named(
            "INSERT INTO number_sequences (company_id, document_type, year, last_number) VALUES (@companyId, 'project', "
            '@year, 1) ON CONFLICT (company_id, document_type, year) DO UPDATE SET last_number = '
            'number_sequences.last_number + 1 RETURNING last_number',
          ),
          parameters: {'companyId': companyId, 'year': now.year},
        );
        final project = Project(
          id: id,
          companyId: companyId,
          name: name,
          customerId: customerId,
          notes: notes,
          status: 'active',
          foundingYear: now.year,
          projectNumber: sequence.first.first as int,
          createdAt: now,
          siteId: siteId,
        );
        await s.execute(
          Sql.named(
            'INSERT INTO projects ($_projectColumns) VALUES (@id, @companyId, @name, @customerId, @status, @year, '
            '@number, @createdAt, @notes, @siteId)',
          ),
          parameters: {
            'id': id,
            'companyId': companyId,
            'name': name,
            'customerId': customerId,
            'status': 'active',
            'year': project.foundingYear,
            'number': project.projectNumber,
            'createdAt': now,
            'notes': notes,
            'siteId': siteId,
          },
        );
        return project;
      });

  @override
  Future<bool> updateProject(Project p) async {
    final result = await _q(
      'UPDATE projects SET name = @name, customer_id = @customerId, status = @status, notes = @notes, site_id = @siteId '
      'WHERE company_id = @companyId AND id = @id',
      {
        'name': p.name,
        'customerId': p.customerId,
        'status': p.status,
        'notes': p.notes,
        'siteId': p.siteId,
        'companyId': p.companyId,
        'id': p.id,
      },
    );
    return result.affectedRows > 0;
  }

  @override
  Future<bool> deleteProject(String companyId, String id) async {
    if (await findProject(companyId, id) == null) return false;
    final used = await _q(
      'SELECT 1 FROM documents WHERE project_id = @id UNION ALL SELECT 1 FROM time_entries WHERE project_id = @id LIMIT 1',
      {'id': id},
    );
    if (used.isNotEmpty) {
      throw const BusinessConflict('Dem Projekt sind noch Dokumente oder Zeiten zugeordnet — archivieren statt löschen.');
    }
    final result = await _q('DELETE FROM projects WHERE company_id = @companyId AND id = @id', {'companyId': companyId, 'id': id});
    return result.affectedRows > 0;
  }

  @override
  Future<List<Document>> listDocumentsForProject(String companyId, String projectId) async {
    final result = await _q(
      'SELECT $_documentColumns FROM documents d WHERE d.company_id = @companyId AND d.project_id = @projectId '
      'ORDER BY d.created_at DESC',
      {'companyId': companyId, 'projectId': projectId},
    );
    return [for (final r in result) _toDocument(r)];
  }

  @override
  Future<Document?> setDocumentProject({
    required String companyId,
    required String id,
    required int expectedVersion,
    required String? projectId,
    required DateTime now,
  }) async {
    final updated = await _db.runTx((s) async {
      if (await _lockDraft(s, companyId, id, expectedVersion) == null) return false;
      await s.execute(
        Sql.named(
          'UPDATE documents SET project_id = @projectId, updated_at = @now, version = version + 1 '
          'WHERE company_id = @companyId AND id = @id',
        ),
        parameters: {'projectId': projectId, 'now': now, 'companyId': companyId, 'id': id},
      );
      return true;
    });
    return updated ? findDocument(companyId, id) : null;
  }
}

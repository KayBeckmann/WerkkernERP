import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';
import 'package:werkkern_core/werkkern_core.dart';

import '../auth.dart';
import '../repository.dart';
import '../util/responses.dart';
import 'models.dart';
import 'default_payment_terms.dart';
import 'invoice_correction.dart';
import 'payment_terms.dart';
import 'payment_terms_routes.dart';
import 'repository.dart';
import 'request_util.dart';
import 'staff_roles.dart';
import 'stock.dart';
import 'stock_routes.dart';
import 'accounting_routes.dart';
import 'dashboard_routes.dart';
import 'dunning_routes.dart';
import 'export_routes.dart';
import 'company_import_routes.dart';
import 'fleet_routes.dart';
import 'purchasing_routes.dart';
import 'recurring_routes.dart';
import 'timesheets_routes.dart';
import 'pdf_archive_routes.dart';
import 'staff_roles_routes.dart';
import 'suppliers_routes.dart';
import 'customer_sites_routes.dart';

/// Fach-Endpunkte (B1 Punkt 3). Jeder Endpunkt prüft serverseitig
/// Sitzung → Recht → Modul, bevor er die (ausnahmslos firmengebundene)
/// Repository-Methode aufruft. Eine fremde ID ergibt dieselbe 404 wie
/// eine nicht existierende.
class BusinessRoutes {
  BusinessRoutes({required this.repository, required this.business, required this.auth});

  final PhaseBRepository repository;
  final BusinessRepository business;
  final SessionAuthenticator auth;
  static const _uuid = Uuid();
  late final SupplierRoutes _suppliers = SupplierRoutes(business: business, auth: auth, smallBusinessOf: _smallBusinessOf);

  /// § 19 UStG der Firma — Kostenbasis der Einkaufspreise (A1/C5-Nachtrag).
  Future<bool> _smallBusinessOf(String companyId) async =>
      (await repository.getCompanyProfile(companyId)).smallBusinessExempt;

  void mount(Router router) {
    _suppliers.mount(router);
    FleetRoutes(business: business, auth: auth).mount(router);
    StockRoutes(repository: repository, business: business, auth: auth).mount(router);
    AccountingRoutes(repository: repository, business: business, auth: auth).mount(router);
    PurchasingRoutes(business: business, auth: auth, smallBusinessOf: _smallBusinessOf).mount(router);
    final dunning = DunningRoutes(business: business, auth: auth)..mount(router);
    DashboardRoutes(repository: repository, business: business, auth: auth, dunning: dunning).mount(router);
    RecurringRoutes(repository: repository, business: business, auth: auth, parseItems: (raw, companyId, ownerId) => _parseItems(raw, companyId, ownerId, kind: 'invoice')).mount(router);
    TimeSheetRoutes(business: business, auth: auth).mount(router);
    PdfArchiveRoutes(business: business, auth: auth).mount(router);
    StaffRoleRoutes(repository: repository, business: business, auth: auth).mount(router);
    PaymentTermRoutes(business: business, auth: auth, ensureDefaults: _paymentTermsOf).mount(router);
    ExportRoutes(repository: repository, business: business, auth: auth).mount(router);
    CompanyImportRoutes(repository: repository, business: business, auth: auth).mount(router);
    CustomerSiteRoutes(business: business, auth: auth).mount(router);

    router.get('/customers', _listCustomers);
    router.post('/customers', _createCustomer);
    router.get('/customers/<id>', _getCustomer);
    router.put('/customers/<id>', _updateCustomer);
    router.delete('/customers/<id>', _deleteCustomer);

    router.get('/articles', _listArticles);
    router.post('/articles', _createArticle);
    router.get('/articles/<id>', _getArticle);
    router.put('/articles/<id>', _updateArticle);

    router.get('/documents', _listDocuments);
    router.post('/documents', _createDocument);
    router.get('/documents/<id>', _getDocument);
    // C15: E-Rechnung (XRechnung/ZUGFeRD-XML) eines finalisierten Dokuments.
    router.get('/documents/<id>/einvoice.xml', _getDocumentEInvoiceXml);
    router.get('/documents/<id>/einvoice', _getDocumentEInvoiceStatus);
    router.put('/documents/<id>', _updateDocument);
    router.delete('/documents/<id>', _deleteDocument);
    router.post('/documents/<id>/finalize', _finalizeDocument);
    router.post('/documents/<id>/convert', _convertDocument);
    router.get('/documents/<id>/convert-preview', _convertPreview);
    router.post('/documents/<id>/credit-note', _createCreditNote);
    router.post('/documents/<id>/cancel', _cancelInvoice);
    router.post('/documents/<id>/copy', _copyDocument);
    router.get('/documents/<id>/allocation', _documentAllocation);
    router.post('/documents/<id>/split', _splitDocument);
    router.put('/documents/<id>/quote-customer', _changeQuoteCustomer);
    router.put('/documents/<id>/quote-rejected', _setQuoteRejected);
    router.post('/documents/<id>/material-advance', _createMaterialAdvance);
    router.post('/documents/<id>/payment', _setPayment);
    router.put('/documents/<id>/due-date', _setDueDate);

    router.put('/documents/<id>/project', _setDocumentProject);

    router.get('/projects', _listProjects);
    router.post('/projects', _createProject);
    router.get('/projects/<id>', _getProject);
    router.put('/projects/<id>', _updateProject);
    router.delete('/projects/<id>', _deleteProject);

    router.get('/time-entries', _listTimeEntries);
    router.post('/time-entries', _createTimeEntry);
    router.put('/time-entries/<id>', _updateTimeEntry);
    router.delete('/time-entries/<id>', _deleteTimeEntry);
  }

  Future<Map<String, Object?>> _body(Request request) async {
    final raw = await request.readAsString();
    if (raw.isEmpty) return const {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) throw const FormatException('JSON-Objekt erwartet');
    return decoded;
  }

  String? _trimmed(Object? value) {
    final s = (value as String?)?.trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  // ---- Kunden -------------------------------------------------------------

  Future<Response> _listCustomers(Request request) async {
    final check = await auth.requirePermission(request, 'customers.read');
    if (check.error != null) return check.error!;
    final customers = await business.listCustomers(
      check.auth!.session.companyId,
      query: request.url.queryParameters['q'],
    );
    return jsonOk({'customers': [for (final c in customers) c.toJson()]});
  }

  Future<Response> _getCustomer(Request request, String id) async {
    final check = await auth.requirePermission(request, 'customers.read');
    if (check.error != null) return check.error!;
    final customer = await business.findCustomer(check.auth!.session.companyId, id);
    if (customer == null) return jsonError('Kunde nicht gefunden.', status: 404);
    return jsonOk(customer.toJson());
  }

  /// Kunde aus dem Request. Bei einer Änderung bleiben Felder, die der
  /// Body nicht nennt, wie bisher ([existing]) — ältere App-Fassungen
  /// kennen Rechnungs-E-Mail und Kontaktpersonen noch nicht und dürfen sie
  /// nicht versehentlich löschen. Fehlertext statt Kunde bei ungültigen
  /// Angaben.
  ({Customer? customer, String? error}) _customerFromBody(
    Map<String, Object?> body, {
    required String id,
    required String companyId,
    required DateTime createdAt,
    Customer? existing,
  }) {
    final name = _trimmed(body['name']);
    if (name == null) return (customer: null, error: 'name ist Pflicht.');
    String? kept(String key, String? old) => body.containsKey(key) ? _trimmed(body[key]) : old;
    final invoiceEmail = kept('invoiceEmail', existing?.invoiceEmail);
    if (invoiceEmail != null && !invoiceEmail.contains('@')) {
      return (customer: null, error: 'Rechnungs-E-Mail ist keine E-Mail-Adresse.');
    }
    var contacts = existing?.contacts ?? const <CustomerContact>[];
    if (body.containsKey('contacts')) {
      final raw = body['contacts'];
      if (raw is! List) return (customer: null, error: 'contacts (Liste) erwartet.');
      final known = {for (final c in existing?.contacts ?? const <CustomerContact>[]) c.id};
      contacts = [];
      for (final (index, entry) in raw.indexed) {
        if (entry is! Map) return (customer: null, error: 'contacts[$index] (Objekt) erwartet.');
        final contactName = _trimmed(entry['name']);
        if (contactName == null) return (customer: null, error: 'Kontaktperson ${index + 1}: Name ist Pflicht.');
        final email = _trimmed(entry['email']);
        if (email != null && !email.contains('@')) {
          return (customer: null, error: 'Kontaktperson $contactName: E-Mail ist keine E-Mail-Adresse.');
        }
        // Unbekannte IDs (fremde oder erfundene) werden neu vergeben.
        final contactId = entry['id'] as String?;
        // Ansprechpartner vor Ort: nur Standorte dieses Kunden.
        final siteId = entry['siteId'] as String?;
        contacts.add(CustomerContact(
          id: contactId != null && known.contains(contactId) ? contactId : _uuid.v4(),
          companyId: companyId,
          customerId: id,
          name: contactName,
          role: _trimmed(entry['role']),
          email: email,
          phone: _trimmed(entry['phone']),
          sortOrder: index,
          siteId: existing?.site(siteId)?.id,
        ));
      }
    }
    // Abweichende Rechnungsanschrift (Kay, 07.12.2026): ganz oder gar nicht.
    final billingRecipient = kept('billingRecipient', existing?.billingRecipient);
    final billingStreet = kept('billingStreet', existing?.billingStreet);
    final billingPostalCode = kept('billingPostalCode', existing?.billingPostalCode);
    final billingCity = kept('billingCity', existing?.billingCity);
    final anyBilling = [billingRecipient, billingStreet, billingPostalCode, billingCity].any((v) => v != null);
    if (anyBilling &&
        billingAddressFromFields(street: billingStreet, postalCode: billingPostalCode, city: billingCity) == null) {
      return (customer: null, error: 'Die Rechnungsanschrift braucht Straße, PLZ und Ort.');
    }
    // Wie der Kundendialog (P4-Paritätsdurchgang): eigenes Skonto braucht
    // Prozentsatz über 0 und unter 100 und eine Frist ab 0 Tagen.
    if (kept('skontoMode', existing?.skontoMode) == 'custom') {
      final percent = body.containsKey('skontoPercent') ? body['skontoPercent'] : existing?.skontoPercent;
      final days = body.containsKey('skontoDays') ? body['skontoDays'] : existing?.skontoDays;
      if (percent is! num || percent <= 0 || percent >= 100 || days is! int || days < 0) {
        return (customer: null, error: 'Eigenes Skonto braucht Prozentsatz (0–100) und Frist in Tagen.');
      }
    }
    return (
      customer: Customer(
        id: id,
        companyId: companyId,
        name: name,
        address: _trimmed(body['address']),
        email: _trimmed(body['email']),
        phone: _trimmed(body['phone']),
        vatId: _trimmed(body['vatId']),
        contactPerson: kept('contactPerson', existing?.contactPerson),
        notes: _trimmed(body['notes']),
        createdAt: createdAt,
        invoiceEmail: invoiceEmail,
        contacts: contacts,
        // C15: ältere Clients kennen die Felder nicht — dann bleiben sie.
        street: kept('street', existing?.street),
        postalCode: kept('postalCode', existing?.postalCode),
        city: kept('city', existing?.city),
        countryCode: (kept('countryCode', existing?.countryCode) ?? 'DE').toUpperCase(),
        leitwegId: kept('leitwegId', existing?.leitwegId),
        eInvoiceFormat: kept('eInvoiceFormat', existing?.eInvoiceFormat) == 'xrechnung' ? 'xrechnung' : 'zugferd',
        paymentTermId: kept('paymentTermId', existing?.paymentTermId),
        skontoMode: switch (kept('skontoMode', existing?.skontoMode)) {
          'none' => 'none',
          'custom' => 'custom',
          _ => 'company',
        },
        skontoPercent: body.containsKey('skontoPercent') ? (body['skontoPercent'] as num?)?.toDouble() : existing?.skontoPercent,
        skontoDays: body.containsKey('skontoDays') ? body['skontoDays'] as int? : existing?.skontoDays,
        billingRecipient: anyBilling ? billingRecipient : null,
        billingStreet: anyBilling ? billingStreet : null,
        billingPostalCode: anyBilling ? billingPostalCode : null,
        billingCity: anyBilling ? billingCity : null,
        billingCountryCode:
            anyBilling ? (kept('billingCountryCode', existing?.billingCountryCode) ?? 'DE').toUpperCase() : null,
        sites: existing?.sites ?? const [],
      ),
      error: null,
    );
  }

  Future<Response> _createCustomer(Request request) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    final parsed = _customerFromBody(
      await _body(request),
      id: _uuid.v4(),
      companyId: check.auth!.session.companyId,
      createdAt: DateTime.now().toUtc(),
    );
    final customer = parsed.customer;
    if (customer == null) return jsonError(parsed.error!);
    await business.createCustomer(customer);
    await business.replaceContacts(customer.companyId, customer.id, customer.contacts);
    await auth.audit(check.auth!, 'customer.create', 'customer', customer.id);
    return jsonOk((await business.findCustomer(customer.companyId, customer.id))!.toJson(), status: 201);
  }

  Future<Response> _updateCustomer(Request request, String id) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await business.findCustomer(companyId, id);
    if (existing == null) return jsonError('Kunde nicht gefunden.', status: 404);
    final parsed = _customerFromBody(
      await _body(request),
      id: id,
      companyId: companyId,
      createdAt: existing.createdAt,
      existing: existing,
    );
    final customer = parsed.customer;
    if (customer == null) return jsonError(parsed.error!);
    await business.updateCustomer(customer);
    await business.replaceContacts(companyId, id, customer.contacts);
    await auth.audit(check.auth!, 'customer.update', 'customer', id);
    return jsonOk((await business.findCustomer(companyId, id))!.toJson());
  }

  Future<Response> _deleteCustomer(Request request, String id) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    try {
      final deleted = await business.deleteCustomer(check.auth!.session.companyId, id);
      if (!deleted) return jsonError('Kunde nicht gefunden.', status: 404);
      await auth.audit(check.auth!, 'customer.delete', 'customer', id);
      return Response(204);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  // ---- Artikel --------------------------------------------------------------

  Future<Response> _listArticles(Request request) async {
    final check = await auth.requirePermission(request, 'articles.read');
    if (check.error != null) return check.error!;
    final barcode = _barcode(request.url.queryParameters['barcode']);
    var articles = await business.listArticles(
      check.auth!.session.companyId,
      query: barcode == null ? request.url.queryParameters['q'] : null,
      includeInactive: barcode != null || request.url.queryParameters['includeInactive'] == 'true',
    );
    // A1-Nachtrag: exakte Suche per Scanwert, nur in der eigenen Firma.
    if (barcode != null) articles = [for (final a in articles) if (a.barcode == barcode) a];
    return jsonOk({'articles': await _suppliers.articlesJson(check.auth!.session.companyId, articles)});
  }

  Future<Response> _getArticle(Request request, String id) async {
    final check = await auth.requirePermission(request, 'articles.read');
    if (check.error != null) return check.error!;
    final article = await business.findArticle(check.auth!.session.companyId, id);
    if (article == null) return jsonError('Artikel nicht gefunden.', status: 404);
    return jsonOk((await _suppliers.articlesJson(check.auth!.session.companyId, [article])).single);
  }

  /// A1-Nachtrag: Barcode säubern (Leerraum raus, leer = null); führende
  /// Nullen bleiben.
  static String? _barcode(Object? value) {
    final code = value is String ? value.replaceAll(RegExp(r'\s'), '') : null;
    return code == null || code.isEmpty ? null : code;
  }

  /// 409, wenn der Barcode in der Firma schon an einem anderen Artikel hängt.
  Future<Response?> _barcodeConflict(String companyId, String? barcode, {String? exceptId}) async {
    if (barcode == null) return null;
    final other = (await business.listArticles(companyId, includeInactive: true))
        .where((a) => a.barcode == barcode && a.id != exceptId)
        .firstOrNull;
    return other == null ? null : jsonError('Barcode $barcode ist bereits dem Artikel „${other.name}“ zugeordnet.', status: 409);
  }

  Article? _articleFromBody(Map<String, Object?> body, {required String id, required String companyId, required DateTime createdAt, required bool defaultActive, Article? existing}) {
    final name = _trimmed(body['name']);
    if (name == null) return null;
    final price = body['salePriceCents'] as int?;
    if (price != null && price < 0) return null;
    return Article(
      id: id,
      companyId: companyId,
      name: name,
      unit: _trimmed(body['unit']),
      salePriceCents: price,
      active: body['active'] as bool? ?? defaultActive,
      createdAt: createdAt,
      articleGroupId: _trimmed(body['articleGroupId']),
      defaultSupplierId: _trimmed(body['defaultSupplierId']),
      minimumStock: decimalOrNull(body['minimumStock']),
      // Ältere Clients kennen das Feld nicht — dann bleibt es unverändert.
      barcode: body.containsKey('barcode') ? _barcode(body['barcode']) : existing?.barcode,
    );
  }

  Future<Response> _createArticle(Request request) async {
    final check = await auth.requirePermission(request, 'articles.write');
    if (check.error != null) return check.error!;
    final article = _articleFromBody(
      await _body(request),
      id: _uuid.v4(),
      companyId: check.auth!.session.companyId,
      createdAt: DateTime.now().toUtc(),
      defaultActive: true,
    );
    if (article == null) return jsonError('name ist Pflicht, salePriceCents (falls gesetzt) >= 0.');
    final conflict = await _barcodeConflict(article.companyId, article.barcode);
    if (conflict != null) return conflict;
    final invalid = await _suppliers.validateArticleReferences(
      article.companyId,
      articleGroupId: article.articleGroupId,
      defaultSupplierId: article.defaultSupplierId,
    );
    if (invalid != null) return invalid;
    await business.createArticle(article);
    await auth.audit(check.auth!, 'article.create', 'article', article.id);
    return jsonOk((await _suppliers.articlesJson(article.companyId, [article])).single, status: 201);
  }

  Future<Response> _updateArticle(Request request, String id) async {
    final check = await auth.requirePermission(request, 'articles.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await business.findArticle(companyId, id);
    if (existing == null) return jsonError('Artikel nicht gefunden.', status: 404);
    final article = _articleFromBody(
      await _body(request),
      id: id,
      companyId: companyId,
      createdAt: existing.createdAt,
      defaultActive: existing.active,
      existing: existing,
    );
    if (article == null) return jsonError('name ist Pflicht, salePriceCents (falls gesetzt) >= 0.');
    final conflict = await _barcodeConflict(companyId, article.barcode, exceptId: id);
    if (conflict != null) return conflict;
    final invalid = await _suppliers.validateArticleReferences(
      companyId,
      articleGroupId: article.articleGroupId,
      defaultSupplierId: article.defaultSupplierId,
    );
    if (invalid != null) return invalid;
    await business.updateArticle(article);
    await auth.audit(check.auth!, 'article.update', 'article', id);
    return jsonOk((await _suppliers.articlesJson(companyId, [article])).single);
  }

  // ---- Dokumente --------------------------------------------------------------

  /// Prüft Recht UND das Modul der Dokumentart (z. B. "quotes" für ein
  /// Angebot) — eine deaktivierte Firmenfunktion bleibt vorrangig.
  Future<({AuthContext? auth, Response? error})> _requireDocumentPermission(
    Request request,
    String permission,
    String kind,
  ) =>
      auth.requirePermission(request, permission, requiredModule: documentKindModules[kind]);

  Future<Set<String>> _enabledModules(AuthContext ctx) async =>
      (await repository.findCompanyById(ctx.session.companyId))?.enabledModules ?? const {};

  Future<Response> _listDocuments(Request request) async {
    final check = await auth.requirePermission(request, 'invoices.read');
    if (check.error != null) return check.error!;
    final params = request.url.queryParameters;
    final kind = params['kind'];
    if (kind != null && !documentKindModules.containsKey(kind)) return jsonError('Unbekannte Dokumentart: $kind');
    final status = params['status'];
    if (status != null && !documentStatuses.contains(status)) return jsonError('Unbekannter Status: $status');

    final modules = await _enabledModules(check.auth!);
    bool kindVisible(String k) => documentKindModules[k] == null || modules.contains(documentKindModules[k]);
    if (kind != null && !kindVisible(kind)) {
      return jsonError('Modul "${documentKindModules[kind]}" ist für diese Firma nicht aktiviert.', status: 403);
    }

    final projectFilter = params['projectId'];
    final documents = [
      for (final d in await business.listDocuments(
        check.auth!.session.companyId,
        kind: kind,
        status: status,
        query: params['q'],
        siteId: params['siteId'],
      ))
        if (projectFilter == null || d.projectId == projectFilter) d,
    ];
    final result = <Map<String, Object?>>[];
    final customerNames = {
      for (final c in await business.listCustomers(check.auth!.session.companyId)) c.id: c.name,
    };
    for (final d in documents.where((d) => kindVisible(d.kind))) {
      final items = await business.itemsFor(check.auth!.session.companyId, d.id);
      result.add({
        ...d.toJson(),
        'customerName': customerNames[d.customerId],
        if (d.kind == 'quote') 'hasConversions': (await business.listConvertedFrom(d.companyId, d.id)).isNotEmpty,
        'totalGrossCents': _totals(items).totalGross.cents,
        'closed': d.kind == 'invoice' && !d.isDraft && await isInvoiceClosed(business, d.companyId, d.id),
      });
    }
    return jsonOk({'documents': result});
  }

  InvoiceTotals _totals(List<DocumentItem> items) => calculateInvoiceTotals([
        for (final i in items)
          InvoiceLineInput(
            quantity: Decimal.parse(i.quantity),
            unitPriceCents: i.unitPriceCents,
            vatRatePercent: i.vatRatePercent,
            discountPercent: i.discountPercent,
          ),
      ]);

  Map<String, Object?> _totalsJson(InvoiceTotals totals) => {
        'netCents': totals.totalNet.cents,
        'taxCents': totals.totalTax.cents,
        'grossCents': totals.totalGross.cents,
        'byRate': [
          for (final rate in totals.sortedRates)
            {'vatRatePercent': rate, 'netCents': totals.netByRate[rate]!.cents, 'taxCents': totals.taxByRate[rate]!.cents},
        ],
      };

  Future<Response> _documentResponse(String companyId, Document document, {int status = 200}) async {
    final items = await business.itemsFor(companyId, document.id);
    // Aktueller Kundenname zur Anzeige (Entwürfe haben noch keinen
    // Schnappschuss); maßgeblich für finalisierte Dokumente bleibt
    // customerSnapshot.
    final customer = await business.findCustomer(companyId, document.customerId);
    final convertedTo = await business.listConvertedFrom(companyId, document.id);
    final booked = await business.listTimeEntries(companyId, documentId: document.id);
    final totals = _totals(items);
    final source = document.convertedFromId == null ? null : await business.findDocument(companyId, document.convertedFromId!);

    Future<List<Map<String, Object?>>> finalizedSummaries(Iterable<Document> docs) async => [
          for (final d in docs.where((d) => !d.isDraft))
            if (d.kind != 'invoice' || !await isInvoiceClosed(business, companyId, d.id))
            {'id': d.id, 'number': d.number, 'grossCents': _totals(await business.itemsFor(companyId, d.id)).totalGross.cents},
        ];
    // C13: Schlussrechnung (aus demselben Auftrag, selbst kein Abschlag)
    // listet jede finalisierte Abschlagsrechnung einzeln mit Nummer.
    final advancePayments = (document.kind == 'invoice' && !document.isAdvancePayment && source != null)
        ? await finalizedSummaries(
            (await business.listConvertedFrom(companyId, source.id))
                .where((d) => d.kind == 'invoice' && d.isAdvancePayment && d.id != document.id),
          )
        : const <Map<String, Object?>>[];
    final creditNotes = document.kind == 'invoice'
        ? await finalizedSummaries((await business.listConvertedFrom(companyId, document.id)).where((d) => d.kind == 'creditNote'))
        : const <Map<String, Object?>>[];
    final advanceSum = advancePayments.fold<int>(0, (sum, a) => sum + (a['grossCents'] as int));
    // Rechnungsanschrift und Standort (Kay, 07.12.2026): Entwürfe zeigen
    // den Stand, den die Finalisierung einfrieren würde.
    final addressing = customer == null
        ? null
        : resolveDocumentAddressing(
            kind: document.kind,
            customer: customer,
            addressChoice: document.addressChoice,
            siteId: document.siteId,
            siteDetail: document.siteDetail,
            contactId: document.contactId,
          );
    // C3.4: Gebucht je Rolle — bei einer aus einem Auftrag umgewandelten
    // Rechnung zusätzlich die Zeiten des Auftrags (dort wird gebucht).
    final bookedForRoles = [
      ...booked,
      if (document.kind == 'invoice' && source != null && source.kind == 'order')
        ...await business.listTimeEntries(companyId, documentId: source.id),
    ];
    final bookedByRole = <String?, Decimal>{};
    for (final t in bookedForRoles) {
      bookedByRole[t.staffRoleId] = (bookedByRole[t.staffRoleId] ?? Decimal.zero) + Decimal.parse(t.hours);
    }
    return jsonOk({
      ...document.toJson(),
      'editable': isDocumentEditable(kind: document.kind, isDraft: document.isDraft, hasConversions: convertedTo.isNotEmpty),
      'customerName': customer?.name,
      if (document.isDraft) 'addressPreview': addressing?.customerAddress,
      if (document.isDraft) 'sitePreview': addressing?.site?.toJson(),
      'usesBillingAddress': document.isDraft
          ? addressing?.billingAddress != null
          : null,
      // C3: "Geplant laut Angebot vs. gebucht" — Summe aller auf dieses
      // Dokument gebuchten Stunden (Firmensicht, ohne Personenbezug).
      'bookedHours': booked.fold<Decimal>(Decimal.zero, (sum, t) => sum + Decimal.parse(t.hours)).toString(),
      'bookedHoursByRole': [
        for (final e in bookedByRole.entries) {'staffRoleId': e.key, 'hours': e.value.toString()},
      ],
      'hasConversions': convertedTo.isNotEmpty,
      'convertedTo': [
        for (final d in convertedTo) {'id': d.id, 'kind': d.kind, 'number': d.number, 'status': d.status},
      ],
      'items': [for (final i in items) i.toJson()],
      'totals': _totalsJson(totals),
      'convertedFromNumber': source?.number,
      'advancePayments': advancePayments,
      if (advancePayments.isNotEmpty) 'remainingCents': totals.totalGross.cents - advanceSum,
      'creditNotes': creditNotes,
      'cancellationId': convertedTo.where((d) => d.isCancellation).firstOrNull?.id,
      // Storniert oder voll gutgeschrieben: keine offene Forderung mehr.
      'closed': document.kind == 'invoice' && !document.isDraft && await isInvoiceClosed(business, companyId, document.id),
    }, status: status);
  }

  /// C15: [EInvoiceData] eines Dokuments aus dem Schnappschuss (finalisiert)
  /// bzw. aus den Live-Stammdaten (Entwurf, nur zur Prüfung).
  Future<({EInvoiceData data, Document document})?> _eInvoiceFor(String companyId, String id) async {
    final document = await business.findDocument(companyId, id);
    if (document == null || !isEInvoiceDocumentKind(document.kind)) return null;
    final items = await business.itemsFor(companyId, id);
    final customer = await business.findCustomer(companyId, document.customerId);
    final company = await repository.findCompanyById(companyId);
    final profile = await repository.getCompanyProfile(companyId);
    final snapshotJson = document.eInvoiceSnapshot;
    final snapshot = snapshotJson == null ? null : EInvoiceSnapshot.fromJson((jsonDecode(snapshotJson) as Map).cast());
    final live = snapshot ??
        (customer == null
            ? null
            : EInvoiceSnapshot.fromJson((jsonDecode(buildEInvoiceSnapshotJson(
                kind: document.kind,
                company: CompanySnapshot(
                  name: company?.name ?? '',
                  address: profile.displayAddress,
                  taxNumber: profile.taxNumber,
                  vatId: profile.vatId,
                  iban: profile.iban,
                  street: profile.street,
                  postalCode: profile.postalCode,
                  city: profile.city,
                  countryCode: profile.countryCode,
                  bic: profile.bic,
                  email: profile.email,
                  phone: profile.phone,
                ),
                customer: customer,
                contact: customer.contact(document.contactId),
                addressing: resolveDocumentAddressing(
                  kind: document.kind,
                  customer: customer,
                  addressChoice: document.addressChoice,
                  siteId: document.siteId,
                  siteDetail: document.siteDetail,
                  contactId: document.contactId,
                ),
              )!) as Map)
                .cast()));
    if (live == null) return null;
    final exempt = document.isDraft ? profile.smallBusinessExempt : document.smallBusinessExemptSnapshot;
    // C13/C15: Abschläge wie in `_documentResponse` — finalisierte
    // Abschlagsrechnungen aus demselben Auftrag.
    final advances = document.kind == 'invoice' && !document.isAdvancePayment && document.convertedFromId != null
        ? (await business.listConvertedFrom(companyId, document.convertedFromId!))
            .where((d) => d.kind == 'invoice' && d.isAdvancePayment && d.id != document.id && !d.isDraft)
            .toList()
        : const <Document>[];
    final activeAdvances = <Document>[];
    for (final advance in advances) {
      if (!await isInvoiceClosed(business, companyId, advance.id)) activeAdvances.add(advance);
    }
    final referenced = document.kind == 'creditNote' && document.convertedFromId != null
        ? await business.findDocument(companyId, document.convertedFromId!)
        : null;
    final data = EInvoiceData(
      profile: EInvoiceProfile.forFormat(live.format),
      kind: document.kind,
      number: document.number,
      issueDate: document.issueDate,
      serviceDate: document.serviceDate,
      serviceDateEnd: document.serviceDateEnd,
      dueDate: document.dueDate,
      paymentTerms: document.paymentTerms,
      notes: document.notes,
      seller: live.seller,
      buyer: live.buyer,
      smallBusinessExempt: exempt && items.every((i) => i.vatRatePercent == 0),
      isAdvancePayment: document.isAdvancePayment,
      priorPayments: [
        for (final a in activeAdvances)
          EInvoicePriorPayment(
            invoiceNumber: a.number ?? '',
            grossCents: _totals(await business.itemsFor(companyId, a.id)).totalGross.cents,
            issueDate: a.issueDate,
          ),
      ],
      referencedInvoiceNumber: referenced?.number,
      referencedInvoiceDate: referenced?.issueDate,
      terms: document.terms,
      shipTo: live.shipTo,
      lines: [
        for (final i in items)
          EInvoiceLine(
            description: i.description,
            quantity: Decimal.parse(i.quantity),
            unit: i.unit,
            unitPriceCents: i.unitPriceCents,
            vatRatePercent: i.vatRatePercent,
            discountPercent: i.discountPercent,
            groupLabel: i.groupLabel,
          ),
      ],
    );
    return (data: data, document: document);
  }

  /// `GET /documents/<id>/einvoice`: Format, Profil und fehlende Pflichtangaben.
  Future<Response> _getDocumentEInvoiceStatus(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final companyId = session.session.companyId;
    final document = await business.findDocument(companyId, id);
    if (document == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.read', document.kind);
    if (check.error != null) return check.error!;
    if (!(await _enabledModules(check.auth!)).contains('eInvoice')) {
      return jsonError('Modul E-Rechnung ist nicht aktiviert.', status: 409);
    }
    final e = await _eInvoiceFor(companyId, id);
    if (e == null) return jsonError('Nur Rechnungen und Gutschriften sind E-Rechnungen.', status: 409);
    return jsonOk({
      'profile': e.data.profile.name,
      'format': e.data.profile == EInvoiceProfile.xrechnung ? 'xrechnung' : 'zugferd',
      'problems': eInvoiceProblems(e.data),
      'fileName': eInvoiceXmlFileName(document.number),
    });
  }

  /// `GET /documents/<id>/einvoice.xml`: die XML (XRechnung bzw. ZUGFeRD-
  /// Inhalt) eines finalisierten Dokuments — Rechte wie PDF/Lesen.
  Future<Response> _getDocumentEInvoiceXml(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final companyId = session.session.companyId;
    final document = await business.findDocument(companyId, id);
    if (document == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.read', document.kind);
    if (check.error != null) return check.error!;
    if (!(await _enabledModules(check.auth!)).contains('eInvoice')) {
      return jsonError('Modul E-Rechnung ist nicht aktiviert.', status: 409);
    }
    if (document.isDraft) return jsonError('Nur finalisierte Dokumente haben eine E-Rechnung.', status: 409);
    final e = await _eInvoiceFor(companyId, id);
    if (e == null) return jsonError('Nur Rechnungen und Gutschriften sind E-Rechnungen.', status: 409);
    final problems = eInvoiceProblems(e.data);
    if (problems.isNotEmpty) {
      return jsonError('E-Rechnung unvollständig: ${problems.join(' ')}', status: 422);
    }
    return Response.ok(
      buildEInvoiceXml(e.data),
      headers: {
        'content-type': 'application/xml; charset=utf-8',
        'content-disposition': 'attachment; filename="${eInvoiceXmlFileName(document.number)}"',
      },
    );
  }

  Future<Response> _getDocument(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    // Erst laden (firmengebunden), dann Recht + Modul der konkreten Art
    // prüfen. Fremd/nicht vorhanden -> 404 VOR der Rechteprüfung wäre
    // ein Oracle für Nutzer ohne Leserecht nicht nötig: beide Fälle
    // bleiben 404, egal ob mit oder ohne Recht.
    final document = await business.findDocument(session.session.companyId, id);
    if (document == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.read', document.kind);
    if (check.error != null) return check.error!;
    return _documentResponse(session.session.companyId, document);
  }

  DateTime? _parseDate(Object? value) {
    if (value is! String) return null;
    final parsed = DateTime.tryParse(value);
    return parsed == null ? null : DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  /// Leistungsdatum/-zeitraum (Kay, 02.12.2026) aus `serviceDate` und
  /// `serviceDateEnd`; fehlende Schlüssel behalten [start]/[end]. Ist nur
  /// ein Datum bekannt, ist es das Leistungsdatum (sonst [fallback]).
  ({DateTime? start, DateTime? end, String? error}) _servicePeriod(
    Map<String, Object?> body, {
    required DateTime? start,
    required DateTime? end,
    required DateTime fallback,
  }) {
    DateTime? from = start, to = end;
    if (body['serviceDate'] != null) {
      from = _parseDate(body['serviceDate']);
      if (from == null) return (start: null, end: null, error: 'serviceDate im Format JJJJ-MM-TT.');
    }
    if (body.containsKey('serviceDateEnd')) {
      to = body['serviceDateEnd'] == null ? null : _parseDate(body['serviceDateEnd']);
      if (body['serviceDateEnd'] != null && to == null) {
        return (start: null, end: null, error: 'serviceDateEnd im Format JJJJ-MM-TT.');
      }
    }
    if (from == null && to == null) from = fallback;
    final period = normalizeServicePeriod(from, to);
    if (period == null) return (start: null, end: null, error: 'Das Ende des Leistungszeitraums liegt vor dem Beginn.');
    return (start: period.start, end: period.end, error: null);
  }

  /// Validiert die Positionen inkl. Firmenbindung referenzierter
  /// Artikel. Liefert entweder die Positionen oder eine Fehlermeldung.
  Future<({List<DocumentItem>? items, String? error})> _parseItems(
    Object? raw,
    String companyId,
    String documentId, {
    required String kind,
  }) async {
    if (raw == null) return (items: <DocumentItem>[], error: null);
    if (raw is! List) return (items: null, error: 'items muss eine Liste sein.');
    // § 19 UStG: Kleinunternehmer weisen keine USt aus — serverseitig
    // erzwungen statt nur in der Oberfläche (Arbeitsvorgabe, keine
    // Rechtsprüfung).
    final smallBusiness = (await repository.getCompanyProfile(companyId)).smallBusinessExempt;
    final items = <DocumentItem>[];
    for (var index = 0; index < raw.length; index++) {
      final entry = raw[index];
      if (entry is! Map<String, Object?>) return (items: null, error: 'Position ${index + 1}: Objekt erwartet.');
      final kind = entry['kind'] as String?;
      if (!itemKinds.contains(kind)) return (items: null, error: 'Position ${index + 1}: kind article|hours|text.');
      final description = _trimmed(entry['description']);
      if (description == null) return (items: null, error: 'Position ${index + 1}: description ist Pflicht.');
      final rawQuantity = entry['quantity'];
      final quantity = rawQuantity is num
          ? Decimal.tryParse(rawQuantity.toString())
          : rawQuantity is String
              ? Decimal.tryParse(rawQuantity.replaceAll(',', '.'))
              : null;
      if (quantity == null) return (items: null, error: 'Position ${index + 1}: quantity ist keine Zahl.');
      final price = entry['unitPriceCents'];
      if (price is! int) return (items: null, error: 'Position ${index + 1}: unitPriceCents (Cent, Ganzzahl) ist Pflicht.');
      final vat = entry['vatRatePercent'];
      if (vat is! num || vat < 0 || vat > 100) {
        return (items: null, error: 'Position ${index + 1}: vatRatePercent 0–100 ist Pflicht.');
      }
      if (smallBusiness && vat != 0) {
        return (items: null, error: 'Position ${index + 1}: Kleinunternehmerregelung (§ 19 UStG) — USt muss 0 % sein.');
      }
      final discount = entry['discountPercent'] ?? 0;
      if (discount is! num || discount < 0 || discount > 100) {
        return (items: null, error: 'Position ${index + 1}: discountPercent 0–100.');
      }
      final articleId = entry['articleId'] as String?;
      if (articleId != null && await business.findArticle(companyId, articleId) == null) {
        // Fremder Artikel wird exakt wie ein nicht existierender behandelt.
        return (items: null, error: 'Position ${index + 1}: Artikel nicht gefunden.');
      }
      // C3.4: Rolle nur an Stunden-Positionen, muss zur Firma gehören.
      final staffRoleId = kind == 'hours' ? entry['staffRoleId'] as String? : null;
      if (staffRoleId != null && await business.findStaffRole(companyId, staffRoleId) == null) {
        return (items: null, error: 'Position ${index + 1}: Rolle nicht gefunden.');
      }
      items.add(DocumentItem(
        id: _uuid.v4(),
        documentId: documentId,
        kind: kind!,
        articleId: articleId,
        description: description,
        quantity: quantity.toString(),
        unitPriceCents: price,
        vatRatePercent: vat.toDouble(),
        unit: _trimmed(entry['unit']),
        discountPercent: discount.toDouble(),
        groupLabel: _trimmed(entry['groupLabel']),
        staffRoleId: staffRoleId,
        sortOrder: index,
        // Herkunft beim Umwandeln/Aufteilen (Kay 12.12.2026) bleibt beim
        // Bearbeiten erhalten; der Client schickt sie unverändert zurück.
        sourceItemId: entry['sourceItemId'] is String ? entry['sourceItemId'] as String : null,
        sourceReused: entry['sourceReused'] == true,
      ));
    }
    // Wie offline (P4-Paritätsdurchgang): Lieferscheine ohne Stunden.
    if (kind == 'deliveryNote' && items.any((i) => i.kind == 'hours')) {
      return (items: null, error: 'Ein Lieferschein darf keine Stunden-Positionen enthalten.');
    }
    return (items: items, error: null);
  }

  /// Standort, Bereich und Anschriftwahl eines Belegs (Kay, 07.12.2026)
  /// aus dem Body. Nicht genannte Felder bleiben (`null`-Funktion); bei
  /// einem Kundenwechsel fällt ein Standort des alten Kunden weg. Ein
  /// archivierter Standort ist nur erlaubt, wenn er schon gesetzt war.
  ({String? Function()? siteId, String? Function()? siteDetail, String? Function()? addressChoice, String? error})
      _siteFields(Map<String, Object?> body, Customer customer, {Document? existing}) {
    String? Function()? siteId;
    if (body.containsKey('siteId')) {
      final requested = _trimmed(body['siteId']);
      final site = customer.site(requested);
      if (requested != null && site == null) {
        return (siteId: null, siteDetail: null, addressChoice: null, error: 'Standort gehört nicht zu diesem Kunden.');
      }
      if (site != null && site.archived && site.id != existing?.siteId) {
        return (siteId: null, siteDetail: null, addressChoice: null, error: 'Der Standort ist archiviert.');
      }
      siteId = () => requested;
    } else if (existing?.siteId != null && customer.site(existing!.siteId) == null) {
      siteId = () => null;
    }
    final siteDetail = body.containsKey('siteDetail') ? () => _trimmed(body['siteDetail']) : null;
    String? Function()? addressChoice;
    if (body.containsKey('addressChoice')) {
      final raw = _trimmed(body['addressChoice']);
      if (raw != null && raw != 'main' && raw != 'billing' && raw != 'auto') {
        return (siteId: null, siteDetail: null, addressChoice: null, error: 'addressChoice: auto, main oder billing.');
      }
      addressChoice = () => DocumentAddressChoice.parse(raw).stored;
    }
    return (siteId: siteId, siteDetail: siteDetail, addressChoice: addressChoice, error: null);
  }

  /// Fehlerantwort, wenn [contactId] keine Kontaktperson von [customerId]
  /// ist; `null` = in Ordnung (auch ohne Kontaktperson).
  Future<Response?> _checkContact(String companyId, String customerId, String? contactId) async {
    if (contactId == null) return null;
    final customer = await business.findCustomer(companyId, customerId);
    if (customer?.contact(contactId) == null) {
      return jsonError('Kontaktperson gehört nicht zu diesem Kunden.', status: 400);
    }
    return null;
  }

  /// A2-Nachtrag: `paymentTerm` aus dem Body — `null` = keine Bedingung,
  /// sonst `{termId?, label, netDays, skontoPercent?, skontoDays?}`.
  ({DocTerms? value, String? error}) _parseTerms(Object? raw) {
    if (raw == null) return (value: null, error: null);
    if (raw is! Map) return (value: null, error: 'paymentTerm (Objekt oder null) erwartet.');
    final label = _trimmed(raw['label']);
    final days = raw['netDays'];
    if (label == null || days is! int || days < 0) {
      return (value: null, error: 'paymentTerm braucht label und netDays (≥ 0).');
    }
    final percent = (raw['skontoPercent'] as num?)?.toDouble();
    final skontoDays = raw['skontoDays'] as int?;
    final skonto = percent != null && skontoDays != null;
    if (skonto && (percent <= 0 || percent >= 100 || skontoDays < 0)) {
      return (value: null, error: 'Skonto: skontoPercent 0–100 und skontoDays ≥ 0.');
    }
    return (
      value: (
        termId: raw['termId'] as String?,
        label: label,
        netDays: days,
        skontoPercent: skonto ? percent : null,
        skontoDays: skonto ? skontoDays : null,
      ),
      error: null,
    );
  }

  Future<List<PaymentTerm>> _paymentTermsOf(String companyId) => ensurePaymentTerms(business, companyId);

  Future<Response> _createDocument(Request request) async {
    final body = await _body(request);
    final kind = body['kind'] as String? ?? 'invoice';
    if (!documentKindModules.containsKey(kind)) return jsonError('Unbekannte Dokumentart: $kind');
    final check = await _requireDocumentPermission(request, 'invoices.write', kind);
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;

    final customerId = body['customerId'] as String?;
    final customer = customerId == null ? null : await business.findCustomer(companyId, customerId);
    if (customerId == null || customer == null) {
      return jsonError('Kunde nicht gefunden.', status: 404);
    }
    // A2-Nachtrag: ausdrücklich oder Vorbelegung (Rechnung/Auftrag).
    DocTerms? terms;
    if (body.containsKey('paymentTerm')) {
      final parsedTerms = _parseTerms(body['paymentTerm']);
      if (parsedTerms.error != null) return jsonError(parsedTerms.error!);
      terms = parsedTerms.value;
    } else if (documentKindUsesPaymentTerms(kind)) {
      terms = await defaultDocumentTerms(business, repository, companyId, customer);
    }
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    final issueDate = body['issueDate'] == null ? today : _parseDate(body['issueDate']);
    if (issueDate == null) return jsonError('issueDate im Format JJJJ-MM-TT.');
    final period = _servicePeriod(body, start: null, end: null, fallback: issueDate);
    if (period.error != null) return jsonError(period.error!);
    final serviceDate = period.start!;

    final id = _uuid.v4();
    final parsed = await _parseItems(body['items'], companyId, id, kind: kind);
    if (parsed.error != null) return jsonError(parsed.error!);
    final projectId = body['projectId'] as String?;
    if (projectId != null) {
      final projectError = await _checkProjectReference(check.auth!, projectId);
      if (projectError != null) return projectError;
    }
    final contactId = body['contactId'] as String?;
    final contactError = await _checkContact(companyId, customerId, contactId);
    if (contactError != null) return contactError;
    final siteFields = _siteFields(body, customer);
    if (siteFields.error != null) return jsonError(siteFields.error!);
    // Ohne Angabe übernimmt der Beleg den Standort des Projekts.
    var siteId = siteFields.siteId?.call();
    if (!body.containsKey('siteId') && projectId != null) {
      final projectSite = customer.site((await business.findProject(companyId, projectId))?.siteId);
      if (projectSite != null && !projectSite.archived) siteId = projectSite.id;
    }

    // A5-Nachtrag: Bindefrist eines Angebots — genannt oder Firmenstandard.
    int? quoteValidityDays;
    if (kind == 'quote') {
      if (body.containsKey('quoteValidityDays')) {
        final raw = body['quoteValidityDays'];
        if (raw != null && raw is! int) return jsonError('quoteValidityDays muss eine Ganzzahl sein.');
        quoteValidityDays = raw as int?;
      } else {
        quoteValidityDays = (await repository.getCompanyProfile(companyId)).quoteValidityDays;
      }
      if (!isValidQuoteValidityDays(quoteValidityDays)) return jsonError('quoteValidityDays muss 0 bis 3650 Tage sein.');
    }
    final document = Document(
      id: id,
      companyId: companyId,
      customerId: customerId,
      kind: kind,
      status: 'draft',
      quoteValidityDays: quoteValidityDays,
      issueDate: issueDate,
      serviceDate: serviceDate,
      serviceDateEnd: period.end,
      paymentTerms: _trimmed(body['paymentTerms']),
      notes: _trimmed(body['notes']),
      createdByUserId: check.auth!.session.userId,
      createdAt: now,
      updatedAt: now,
      version: 1,
      projectId: projectId,
      contactId: contactId,
      siteId: siteId,
      siteDetail: siteFields.siteDetail?.call(),
      addressChoice: siteFields.addressChoice?.call(),
      paymentTermId: terms?.termId,
      paymentTermLabel: terms?.label,
      paymentNetDays: terms?.netDays,
      skontoPercent: terms?.skontoPercent,
      skontoDays: terms?.skontoDays,
      dueDate: kind == 'invoice' && terms != null
          ? DateTime.utc(issueDate.year, issueDate.month, issueDate.day + terms.netDays)
          : null,
    );
    await business.createDocument(document, parsed.items!);
    await auth.audit(check.auth!, 'document.create', document.kind, id);
    return _documentResponse(companyId, document, status: 201);
  }

  Future<Response> _setQuoteRejected(Request request, String id) async {
    final check = await _requireDocumentPermission(request, 'invoices.write', 'quote');
    if (check.error != null) return check.error!;
    final body = await _body(request);
    final version = body['version'];
    final rejected = body['rejected'];
    if (version is! int || rejected is! bool) return jsonError('version und rejected (Boolean) sind Pflicht.');
    final companyId = check.auth!.session.companyId;
    try {
      final updated = await business.setQuoteRejected(
        companyId: companyId,
        id: id,
        expectedVersion: version,
        rejected: rejected,
        now: DateTime.now().toUtc(),
      );
      if (updated == null) return jsonError('Angebot nicht gefunden.', status: 404);
      await auth.audit(check.auth!, rejected ? 'quote.reject' : 'quote.reopen', 'quote', id);
      return await _documentResponse(companyId, updated);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  Future<Response> _changeQuoteCustomer(Request request, String id) async {
    final check = await _requireDocumentPermission(request, 'invoices.write', 'quote');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final body = await _body(request);
    final version = body['version'];
    final customerId = body['customerId'];
    if (version is! int || customerId is! String || customerId.isEmpty) {
      return jsonError('version (Ganzzahl) und customerId sind Pflicht.');
    }
    if (await business.findDocument(companyId, id) == null ||
        await business.findCustomer(companyId, customerId) == null) {
      return jsonError('Angebot oder Kunde nicht gefunden.', status: 404);
    }
    try {
      final updated = await business.changeQuoteCustomer(
        companyId: companyId,
        id: id,
        expectedVersion: version,
        customerId: customerId,
        now: DateTime.now().toUtc(),
      );
      if (updated == null) return jsonError('Angebot nicht gefunden.', status: 404);
      await auth.audit(check.auth!, 'document.customer.change', 'quote', id);
      return await _documentResponse(companyId, updated);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  Future<Response> _updateDocument(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final companyId = session.session.companyId;
    final existing = await business.findDocument(companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.write', existing.kind);
    if (check.error != null) return check.error!;

    final body = await _body(request);
    final version = body['version'];
    if (version is! int) return jsonError('version (Ganzzahl) ist Pflicht — Schutz vor stillem Überschreiben.');
    final customerId = body['customerId'] as String? ?? existing.customerId;
    // Finalisiert ist der Kunde als Schnappschuss eingefroren.
    if (!existing.isDraft && customerId != existing.customerId) {
      return jsonError('Der Kunde eines finalisierten Dokuments kann nicht gewechselt werden.', status: 409);
    }
    final customer = await business.findCustomer(companyId, customerId);
    if (customer == null) return jsonError('Kunde nicht gefunden.', status: 404);
    // A2-Nachtrag: Zahlungsbedingung nur ändern, wenn genannt.
    DocTerms? Function()? termsUpdate;
    if (body.containsKey('paymentTerm')) {
      final parsedTerms = _parseTerms(body['paymentTerm']);
      if (parsedTerms.error != null) return jsonError(parsedTerms.error!);
      final value = parsedTerms.value;
      termsUpdate = () => value;
    }
    // Kontaktperson: nur ändern, wenn genannt; bei Kundenwechsel fällt eine
    // Kontaktperson des alten Kunden weg.
    String? Function()? contactId;
    if (body.containsKey('contactId')) {
      final requested = body['contactId'] as String?;
      final contactError = await _checkContact(companyId, customerId, requested);
      if (contactError != null) return contactError;
      contactId = () => requested;
    } else if (existing.contactId != null && customer.contact(existing.contactId) == null) {
      contactId = () => null;
    }
    final siteFields = _siteFields(body, customer, existing: existing);
    if (siteFields.error != null) return jsonError(siteFields.error!);
    final issueDate = body['issueDate'] == null ? existing.issueDate : _parseDate(body['issueDate']);
    if (issueDate == null) return jsonError('issueDate im Format JJJJ-MM-TT.');
    final period = _servicePeriod(body, start: existing.serviceDate, end: existing.serviceDateEnd, fallback: issueDate);
    if (period.error != null) return jsonError(period.error!);
    final parsed = await _parseItems(body['items'], companyId, id, kind: existing.kind);
    if (parsed.error != null) return jsonError(parsed.error!);
    final isAdvancePayment = body['isAdvancePayment'] as bool?;
    if (isAdvancePayment == true) {
      if (existing.kind != 'invoice') return jsonError('Abschlagsrechnung gibt es nur bei Rechnungen.');
      if (!(await _enabledModules(check.auth!)).contains('advancePaymentInvoices')) {
        return jsonError('Modul "advancePaymentInvoices" ist für diese Firma nicht aktiviert.', status: 403);
      }
    }
    final isFixedPrice = body['isFixedPrice'] as bool?;
    if (isFixedPrice != null && !{'quote', 'order'}.contains(existing.kind)) {
      return jsonError('Festpreis-Kennzeichen gibt es nur bei Angebot/Auftrag.');
    }
    // A5-Nachtrag: Bindefrist. Entwurf: `quoteValidityDays`. Finalisiertes,
    // noch editierbares Angebot: nur ein ausdrücklich bestätigtes
    // `quoteValidUntil` (Fristbeginn bleibt) — ohne Feld bleibt die Frist.
    QuoteValidity? Function()? quoteValidity;
    if (existing.kind == 'quote' && existing.isDraft && body.containsKey('quoteValidityDays')) {
      final raw = body['quoteValidityDays'];
      if ((raw != null && raw is! int) || !isValidQuoteValidityDays(raw as int?)) {
        return jsonError('quoteValidityDays muss 0 bis 3650 Tage sein (oder leer).');
      }
      quoteValidity = () => (days: raw, from: null, until: null);
    }
    if (body.containsKey('quoteValidUntil')) {
      if (existing.kind != 'quote' || existing.isDraft) {
        return jsonError('quoteValidUntil nur bei einem finalisierten Angebot; im Entwurf quoteValidityDays.');
      }
      final raw = body['quoteValidUntil'];
      if (raw == null) {
        quoteValidity = () => (days: null, from: null, until: null);
      } else {
        final until = _parseDate(raw);
        if (until == null) return jsonError('quoteValidUntil im Format JJJJ-MM-TT.');
        final start = existing.quoteValidFrom ?? existing.finalizedAt ?? existing.issueDate;
        final from = DateTime.utc(start.year, start.month, start.day);
        if (until.isBefore(from)) return jsonError('„Bindend bis“ darf nicht vor dem Fristbeginn liegen.');
        quoteValidity = () => (days: quoteValidityDaysBetween(from, until), from: from, until: until);
      }
    }
    // Fälligkeit schon im Entwurf (wie offline); finalisiert über
    // `/due-date` mit dem Zahlungsrecht.
    DateTime? Function()? dueDate;
    if (body.containsKey('dueDate')) {
      if (!existing.isDraft) return jsonError('Fälligkeit eines finalisierten Dokuments über /due-date ändern.', status: 409);
      final raw = body['dueDate'];
      final parsedDue = raw == null ? null : _parseDate(raw);
      if (raw != null && parsedDue == null) return jsonError('dueDate im Format JJJJ-MM-TT.');
      dueDate = () => parsedDue;
    }

    try {
      final updated = await business.updateDraft(
        companyId: companyId,
        id: id,
        expectedVersion: version,
        customerId: customerId,
        issueDate: issueDate,
        serviceDate: period.start!,
        serviceDateEnd: period.end,
        paymentTerms: body.containsKey('paymentTerms') ? _trimmed(body['paymentTerms']) : existing.paymentTerms,
        notes: body.containsKey('notes') ? _trimmed(body['notes']) : existing.notes,
        items: parsed.items!,
        now: DateTime.now().toUtc(),
        isAdvancePayment: isAdvancePayment,
        isFixedPrice: isFixedPrice,
        dueDate: dueDate,
        userId: session.session.userId,
        contactId: contactId,
        terms: termsUpdate,
        quoteValidity: quoteValidity,
        siteId: siteFields.siteId,
        siteDetail: siteFields.siteDetail,
        addressChoice: siteFields.addressChoice,
      );
      if (updated == null) return jsonError('Dokument nicht gefunden.', status: 404);
      await auth.audit(check.auth!, 'document.update', existing.kind, id);
      return await _documentResponse(companyId, updated);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  Future<Response> _deleteDocument(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final existing = await business.findDocument(session.session.companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.write', existing.kind);
    if (check.error != null) return check.error!;
    if ((await business.listPdfVersions(session.session.companyId, 'document', id)).isNotEmpty) {
      return jsonError('Dokument mit archivierten PDF-Fassungen kann nicht gelöscht werden.', status: 409);
    }
    if (check.auth!.session.isAgent) {
      return auth.requestApproval(
        check.auth!,
        method: 'DELETE',
        path: '/documents/$id',
        body: const {},
        summary: '${await _documentSummary(session.session.companyId, existing)} (Entwurf) löschen',
      );
    }
    try {
      await business.deleteDraft(session.session.companyId, id);
      await auth.audit(check.auth!, 'document.delete', existing.kind, id);
      return Response(204);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  static const _kindLabels = {
    'invoice': 'Rechnung',
    'quote': 'Angebot',
    'order': 'Auftrag',
    'deliveryNote': 'Lieferschein',
    'proforma': 'Proforma-Rechnung',
    'creditNote': 'Gutschrift',
  };

  Future<String> _documentSummary(String companyId, Document d) async {
    final customer = await business.findCustomer(companyId, d.customerId);
    final gross = _totals(await business.itemsFor(companyId, d.id)).totalGross;
    return '${_kindLabels[d.kind] ?? d.kind} für ${customer?.name ?? 'unbekannten Kunden'} über $gross';
  }

  Future<Response> _finalizeDocument(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final companyId = session.session.companyId;
    final existing = await business.findDocument(companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.finalize', existing.kind);
    if (check.error != null) return check.error!;

    final body = await _body(request);
    final version = body['version'];
    if (version is! int) return jsonError('version (Ganzzahl) ist Pflicht — bestätigt den geprüften Stand.');
    if ((await business.itemsFor(companyId, id)).isEmpty) {
      return jsonError('Ein Dokument ohne Positionen kann nicht finalisiert werden.');
    }
    if (!existing.isDraft) return jsonError('Dokument ist finalisiert und unveränderlich.', status: 409);
    if (check.auth!.session.isAgent) {
      return auth.requestApproval(
        check.auth!,
        method: 'POST',
        path: '/documents/$id/finalize',
        body: body,
        summary: '${await _documentSummary(companyId, existing)} finalisieren (Version $version)',
      );
    }
    final company = await repository.findCompanyById(companyId);
    final profile = await repository.getCompanyProfile(companyId);
    if (profile.smallBusinessExempt && (await business.itemsFor(companyId, id)).any((i) => i.vatRatePercent != 0)) {
      return jsonError(
        'Kleinunternehmerregelung (§ 19 UStG) aktiv, aber Positionen enthalten USt — Entwurf vorher auf 0 % ändern.',
        status: 409,
      );
    }
    // C5.1: genau eine Buchung pro Dokumentenkette, Gutschrift bucht zurück
    // — nur bei aktivem Lagermodul (wie offline).
    StockBookingMode? stockMode;
    if ((await _enabledModules(check.auth!)).contains('lagerbestand')) {
      final predecessor =
          existing.convertedFromId == null ? null : await business.findDocument(companyId, existing.convertedFromId!);
      if (shouldBookStockReturnKind(existing.kind)) {
        stockMode = StockBookingMode.creditNoteReturn;
      } else if (shouldBookStockOnFinalizeKind(kind: existing.kind, predecessorKind: predecessor?.kind)) {
        stockMode = StockBookingMode.issue;
      }
    }
    // C5.4 (Kay, 16.11.2026): gewählte Entnahmeplätze je Artikel.
    final withdrawalBins = <String, String>{
      if (body['withdrawalBins'] is Map)
        for (final e in (body['withdrawalBins'] as Map).entries)
          if (e.value is String) e.key as String: e.value as String,
    };
    if (withdrawalBins.isNotEmpty) {
      final knownBins = {for (final b in await business.listStorageBins(companyId)) b.id, ''};
      if (withdrawalBins.values.any((b) => !knownBins.contains(b))) return jsonError('Unbekannter Lagerplatz.', status: 404);
    }
    try {
      final finalized = await business.finalize(
        stockBooking: stockMode == null ? null : (mode: stockMode, userId: check.auth!.session.userId),
        withdrawalBins: withdrawalBins,
        companyId: companyId,
        id: id,
        expectedVersion: version,
        company: CompanySnapshot(
          name: company?.name ?? '',
          address: profile.displayAddress,
          taxNumber: profile.taxNumber,
          vatId: profile.vatId,
          iban: profile.iban,
          introText: profile.documentTexts[existing.kind]?.intro,
          closingText: profile.documentTexts[existing.kind]?.closing,
          footerText: profile.footerText,
          footerColumns: profile.footerColumns,
          smallBusinessExempt: profile.smallBusinessExempt,
          street: profile.street,
          postalCode: profile.postalCode,
          city: profile.city,
          countryCode: profile.countryCode,
          bic: profile.bic,
          email: profile.email,
          phone: profile.phone,
          pdfLayout: profile.pdfLayout,
          pdfLogoBase64: profile.pdfLogoBase64,
        ),
        now: DateTime.now().toUtc(),
      );
      if (finalized == null) return jsonError('Dokument nicht gefunden.', status: 404);
      await auth.audit(check.auth!, 'document.finalize', existing.kind, id);
      return await _documentResponse(companyId, finalized);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  /// Umwandlung (Angebot -> Auftrag -> Lieferschein/Rechnung, Proforma ->
  /// Rechnung) nach derselben Tabelle wie offline (`werkkern_core`).
  /// Erzeugt einen neuen **Entwurf** mit kopierten Positionen — nie
  /// automatisch finalisiert. Lieferscheine übernehmen keine Stunden.
  /// Ab der ersten Umwandlung ist die Quelle nicht mehr bearbeitbar
  /// (`isDocumentEditable`, wie offline).
  Future<Response> _convertDocument(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final companyId = session.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Dokument nicht gefunden.', status: 404);
    if (source.quoteRejected) return jsonError('Bitte zuerst die Ablehnung aufheben.', status: 409);
    final body = await _body(request);
    final targetKind = body['kind'] as String?;
    if (targetKind == null || !documentKindModules.containsKey(targetKind)) {
      return jsonError('kind (Zieldokumentart) ist Pflicht.');
    }
    // Recht + Modul für Quelle UND Ziel.
    for (final kind in {source.kind, targetKind}) {
      final check = await _requireDocumentPermission(request, 'invoices.write', kind);
      if (check.error != null) return check.error!;
    }
    if (source.isDraft) return jsonError('Nur finalisierte Dokumente können umgewandelt werden.', status: 409);
    if (!(documentConversionTargets[source.kind]?.contains(targetKind) ?? false)) {
      return jsonError('Umwandlung von ${source.kind} nach $targetKind ist nicht erlaubt.', status: 409);
    }

    // Standardmäßig wird alles übernommen (Kay 17.12.2026); `itemIds`
    // schränkt auf gewählte Quellpositionen ein. Ist-Stunden je Rolle
    // kommen nur dazu, wenn ihre Rolle in `bookedHours` steht (Schlüssel
    // `BookedHoursLine.selectionKey`, Vorschau: GET …/convert-preview) —
    // die geplanten Stunden bleiben wie offline in ihren Gruppen.
    final itemIds = (body['itemIds'] as List?)?.cast<String>().toSet();
    final bookedHourRoles = ((body['bookedHours'] as List?) ?? const []).cast<String>().toSet();

    final now = DateTime.now().toUtc();
    final newId = _uuid.v4();
    final sourceItems = await business.itemsFor(companyId, id);
    final bookedLines = bookedHourRoles.isEmpty
        ? const <BookedHoursLine>[]
        : [
            for (final line in await _bookedHoursLines(session, source, targetKind, sourceItems))
              if (bookedHourRoles.contains(line.selectionKey)) line,
          ];
    var sortOrder = 0;
    final items = [
      for (final item in sourceItems)
        if (!(targetKind == 'deliveryNote' && item.kind == 'hours') && (itemIds == null || itemIds.contains(item.id)))
          DocumentItem(
            id: _uuid.v4(),
            documentId: newId,
            kind: item.kind,
            articleId: item.articleId,
            description: item.description,
            quantity: item.quantity,
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            unit: item.unit,
            discountPercent: item.discountPercent,
            groupLabel: item.groupLabel,
            staffRoleId: item.staffRoleId,
            sortOrder: sortOrder++,
            sourceItemId: item.id,
          ),
      for (final line in bookedLines)
        DocumentItem(
          id: _uuid.v4(),
          documentId: newId,
          kind: 'hours',
          description: line.description,
          quantity: line.hours.toString(),
          unitPriceCents: line.unitPriceCents,
          vatRatePercent: line.vatRatePercent,
          unit: line.unit,
          groupLabel: line.groupLabel,
          staffRoleId: line.staffRoleId,
          sortOrder: sortOrder++,
        ),
    ];
    if (items.isEmpty) return jsonError('Keine Positionen zum Übernehmen gewählt.', status: 409);
    final draft = Document(
      id: newId,
      companyId: companyId,
      customerId: source.customerId,
      kind: targetKind,
      status: 'draft',
      issueDate: DateTime.utc(now.year, now.month, now.day),
      serviceDate: source.serviceDate,
      serviceDateEnd: source.serviceDateEnd,
      paymentTerms: source.paymentTerms,
      notes: source.notes,
      createdByUserId: session.session.userId,
      createdAt: now,
      updatedAt: now,
      version: 1,
      convertedFromId: source.id,
      // Projektzuordnung, Festpreis und Kontaktperson wandern mit (wie
      // offline convertTo()).
      projectId: source.projectId,
      isFixedPrice: source.isFixedPrice,
      contactId: source.contactId,
      // Standort wandert mit; die Anschriftwahl nicht, weil die
      // Dokumentart wechselt (Angebot → Rechnung bekommt automatisch die
      // Rechnungsanschrift).
      siteId: source.siteId,
      siteDetail: source.siteDetail,
      // A2-Nachtrag: Bedingung wandert sichtbar mit (Auftrag → Rechnung).
      paymentTermId: source.paymentTermId,
      paymentTermLabel: source.paymentTermLabel,
      paymentNetDays: source.paymentNetDays,
      skontoPercent: source.skontoPercent,
      skontoDays: source.skontoDays,
    );
    try {
      await business.createDocument(draft, items, expectedSourceVersion: source.version);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
    await auth.audit(session, 'document.convert', targetKind, newId);
    return _documentResponse(companyId, draft, status: 201);
  }

  /// Gebuchte Ist-Stunden je Rolle, die das Umwandeln zusätzlich anbietet
  /// (C3.2/C3.4): nur Auftrag ohne Festpreis → Rechnung mit geplanten
  /// Stunden und aktiver Zeiterfassung, nur Rollen mit gebuchter Zeit.
  Future<List<BookedHoursLine>> _bookedHoursLines(
    AuthContext session,
    Document source,
    String targetKind,
    List<DocumentItem> sourceItems,
  ) async {
    final companyId = source.companyId;
    final hoursItems = sourceItems.where((i) => i.kind == 'hours').toList();
    if (source.kind != 'order' ||
        targetKind != 'invoice' ||
        source.isFixedPrice ||
        hoursItems.isEmpty ||
        !(await _enabledModules(session)).contains('timeTracking')) {
      return const [];
    }
    final bookedByRole = <String?, Decimal>{};
    for (final t in await business.listTimeEntries(companyId, documentId: source.id)) {
      bookedByRole[t.staffRoleId] = (bookedByRole[t.staffRoleId] ?? Decimal.zero) + Decimal.parse(t.hours);
    }
    final lines = billBookedHoursByRole(
      bookedHoursByRole: bookedByRole,
      plannedItems: [
        for (final i in hoursItems)
          PlannedHoursItem(
            staffRoleId: i.staffRoleId,
            unitPriceCents: i.unitPriceCents,
            vatRatePercent: i.vatRatePercent,
            unit: i.unit,
            groupLabel: i.groupLabel,
          ),
      ],
      roles: [
        for (final r in await business.listStaffRoles(companyId))
          BillingRole(id: r.id, name: r.name, billingRateCents: r.hourlyBillingCents),
      ],
      customerRates: await business.customerHourlyRates(companyId, source.customerId),
    );
    // Die 0-h-Zeile „nichts gebucht“ bietet nichts an.
    return [for (final line in lines) if (line.hours > Decimal.zero) line];
  }

  /// Vorschau fürs Umwandeln (`?kind=invoice`): die zusätzlich wählbaren
  /// Ist-Stunden je Rolle.
  Future<Response> _convertPreview(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.read');
    if (check.error != null) return check.error!;
    final source = await business.findDocument(check.auth!.session.companyId, id);
    if (source == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final kindCheck = await _requireDocumentPermission(request, 'invoices.read', source.kind);
    if (kindCheck.error != null) return kindCheck.error!;
    final targetKind = request.url.queryParameters['kind'] ?? '';
    final lines = await _bookedHoursLines(check.auth!, source, targetKind, await business.itemsFor(source.companyId, id));
    return jsonOk({
      'bookedHours': [
        for (final l in lines)
          {
            'key': l.selectionKey,
            'staffRoleId': l.staffRoleId,
            'description': l.description,
            'hours': l.hours.toString(),
            'unitPriceCents': l.unitPriceCents,
            'vatRatePercent': l.vatRatePercent,
            'unit': l.unit,
            'groupLabel': l.groupLabel,
          },
      ],
    });
  }

  /// Zahlungseingang erfassen/zurücknehmen (`{"paid": true|false}`) —
  /// eigenes Recht `invoices.payment`, nur für finalisierte Rechnungen.
  /// Nie automatisch (kein Bankabgleich online).
  Future<Response> _setPayment(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.payment');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await business.findDocument(companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    if (existing.kind != 'invoice') return jsonError('Zahlungsstatus gibt es nur für Rechnungen.', status: 409);
    final paid = (await _body(request))['paid'];
    if (paid is! bool) return jsonError('paid (bool) ist Pflicht.');
    try {
      final updated = await business.setPaymentInfo(
        companyId: companyId,
        id: id,
        paymentStatus: paid ? 'paid' : 'open',
        now: DateTime.now().toUtc(),
      );
      await auth.audit(check.auth!, paid ? 'document.paid' : 'document.unpaid', existing.kind, id);
      return await _documentResponse(companyId, updated!);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  Future<Response> _setDueDate(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.payment');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await business.findDocument(companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final body = await _body(request);
    if (!body.containsKey('dueDate')) return jsonError('dueDate (JJJJ-MM-TT oder null) ist Pflicht.');
    final raw = body['dueDate'];
    final dueDate = raw == null ? null : _parseDate(raw);
    if (raw != null && dueDate == null) return jsonError('dueDate im Format JJJJ-MM-TT.');
    try {
      final updated = await business.setPaymentInfo(
        companyId: companyId,
        id: id,
        dueDate: () => dueDate,
        now: DateTime.now().toUtc(),
      );
      await auth.audit(check.auth!, 'document.dueDate', existing.kind, id);
      return await _documentResponse(companyId, updated!);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  // ---- Zeiterfassung (C3 online) -------------------------------------------------

  /// Sichtbarkeit: mit `timeTracking.read` alle Buchungen der Firma, mit
  /// nur `timeTracking.write` ausschließlich die eigenen.
  Future<({AuthContext? auth, bool seesAll, Response? error})> _timeAccess(Request request) async {
    final session = await auth.requireSession(request);
    if (session == null) return (auth: null, seesAll: false, error: jsonError('Nicht angemeldet.', status: 401));
    final seesAll = await auth.isGranted(session, 'timeTracking.read');
    final canBook = await auth.isGranted(session, 'timeTracking.write');
    if (!seesAll && !canBook) {
      return (auth: null, seesAll: false, error: jsonError('Keine Berechtigung für die Zeiterfassung (oder Modul aus).', status: 403));
    }
    return (auth: session, seesAll: seesAll, error: null);
  }

  Future<Map<String, Object?>> _timeEntryJson(TimeEntry t) async => {
        ...t.toJson(),
        'userEmail': (await repository.findUserById(t.userId))?.email,
      };

  Future<Response> _listTimeEntries(Request request) async {
    final access = await _timeAccess(request);
    if (access.error != null) return access.error!;
    final ctx = access.auth!;
    final params = request.url.queryParameters;
    final mineOnly = !access.seesAll || params['mine'] == 'true';
    final entries = await business.listTimeEntries(
      ctx.session.companyId,
      userId: mineOnly ? ctx.session.userId : params['userId'],
      documentId: params['documentId'],
      projectId: params['projectId'],
      from: _parseDate(params['from']),
      to: _parseDate(params['to']),
    );
    final total = entries.fold<Decimal>(Decimal.zero, (sum, t) => sum + Decimal.parse(t.hours));
    return jsonOk({
      'entries': [for (final t in entries) await _timeEntryJson(t)],
      'totalHours': total.toString(),
      'scope': mineOnly ? 'mine' : 'company',
    });
  }

  /// Validiert Datum/Stunden/Bezug. Bezug: Auftrag/Rechnung und/oder
  /// Projekt — mindestens eines (wie offline). Gehört das Dokument zu
  /// einem Projekt und ist keins angegeben, wird es übernommen.
  /// Finalisierte Vorgänge bleiben buchbar (Zeit und Material, C3.2) —
  /// die Apps blenden sie nur per Filter aus (Kay 08.12.2026).
  Future<({DateTime? date, Decimal? hours, String? documentId, String? projectId, String? error})> _parseTimeBody(
    Map<String, Object?> body,
    AuthContext ctx,
  ) async {
    final companyId = ctx.session.companyId;
    ({DateTime? date, Decimal? hours, String? documentId, String? projectId, String? error}) fail(String e) =>
        (date: null, hours: null, documentId: null, projectId: null, error: e);
    final date = _parseDate(body['date']);
    if (date == null) return fail('date (JJJJ-MM-TT) ist Pflicht.');
    final rawHours = body['hours'];
    final hours = rawHours is num
        ? Decimal.tryParse(rawHours.toString())
        : rawHours is String
            ? Decimal.tryParse(rawHours.replaceAll(',', '.'))
            : null;
    if (hours == null || hours <= Decimal.zero || hours > Decimal.fromInt(24)) {
      return fail('hours muss größer 0 und höchstens 24 sein.');
    }
    final documentId = body['documentId'] as String?;
    var projectId = body['projectId'] as String?;
    if (documentId == null && projectId == null) return fail('documentId (Auftrag/Rechnung) oder projectId ist Pflicht.');
    if (documentId != null) {
      final document = await business.findDocument(companyId, documentId);
      if (document == null || !{'order', 'invoice'}.contains(document.kind)) {
        return fail('Auftrag/Rechnung nicht gefunden.');
      }
      if (!body.containsKey('projectId')) projectId = document.projectId;
    }
    if (projectId != null) {
      final company = await repository.findCompanyById(companyId);
      final project = await business.findProject(companyId, projectId);
      if (project == null || !(company?.enabledModules.contains('projects') ?? false)) {
        return fail('Projekt nicht gefunden.');
      }
    }
    return (date: date, hours: hours, documentId: documentId, projectId: projectId, error: null);
  }

  /// Rolle einer Zeitbuchung (wie offline): muss zur Firma gehören.
  /// Liefert die Rolle oder `null`; [error] bei unbekannter ID.
  /// C3.4 (Kay 2026-11-03): Pflicht, sobald die Firma Rollen hat — 422,
  /// damit sich gebuchte Stunden je Rolle abrechnen lassen.
  Future<({StaffRole? role, String? error})> _staffRole(Map<String, Object?> body, String companyId) async {
    final id = body['staffRoleId'] as String?;
    if (id == null) {
      final required = (await business.listStaffRoles(companyId)).isNotEmpty;
      return (role: null, error: required ? _roleRequired : null);
    }
    final role = await business.findStaffRole(companyId, id);
    return role == null ? (role: null, error: 'Rolle nicht gefunden.') : (role: role, error: null);
  }

  Response _timeBodyError(String error) => jsonError(error, status: error.contains('nicht gefunden') ? 404 : 400);

  static const _roleRequired = 'Bitte eine Rolle wählen — sie bestimmt den Stundensatz beim Abrechnen.';

  Response _roleError(String error) => jsonError(error, status: error == _roleRequired ? 422 : 404);

  Future<Response> _createTimeEntry(Request request) async {
    final check = await auth.requirePermission(request, 'timeTracking.write');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final body = await _body(request);
    final parsed = await _parseTimeBody(body, ctx);
    if (parsed.error != null) return _timeBodyError(parsed.error!);
    final role = await _staffRole(body, ctx.session.companyId);
    if (role.error != null) return _roleError(role.error!);
    final now = DateTime.now().toUtc();
    final entry = TimeEntry(
      id: _uuid.v4(),
      companyId: ctx.session.companyId,
      userId: ctx.session.userId,
      documentId: parsed.documentId,
      projectId: parsed.projectId,
      workDate: parsed.date!,
      hours: parsed.hours!.toString(),
      note: _trimmed(body['note']),
      // Satz der Rolle, sonst der des Mitglieds — beim Buchen eingefroren.
      hourlyCostCents: role.role?.hourlyCostCents ?? ctx.membership.hourlyCostCents,
      staffRoleId: role.role?.id,
      createdAt: now,
      updatedAt: now,
    );
    await business.createTimeEntry(entry);
    await auth.audit(ctx, 'timeEntry.create', 'timeEntry', entry.id);
    return jsonOk(await _timeEntryJson(entry), status: 201);
  }

  /// Nur eigene Buchungen ändern/löschen. Fremde, aber sichtbare -> 403;
  /// nicht sichtbare (ohne Leserecht) -> 404 wie nicht existierend.
  Future<({AuthContext? auth, TimeEntry? entry, Response? error})> _ownEntry(Request request, String id) async {
    final check = await auth.requirePermission(request, 'timeTracking.write');
    if (check.error != null) return (auth: null, entry: null, error: check.error);
    final ctx = check.auth!;
    final entry = await business.findTimeEntry(ctx.session.companyId, id);
    if (entry == null) return (auth: null, entry: null, error: jsonError('Buchung nicht gefunden.', status: 404));
    if (entry.userId != ctx.session.userId) {
      final seesAll = await auth.isGranted(ctx, 'timeTracking.read');
      return (
        auth: null,
        entry: null,
        error: seesAll
            ? jsonError('Nur eigene Buchungen können geändert werden.', status: 403)
            : jsonError('Buchung nicht gefunden.', status: 404),
      );
    }
    // Unterschriebener Stundenzettel sperrt seine Buchungen (wie offline).
    if ((await business.timeSheetForEntry(ctx.session.companyId, id))?.isSigned ?? false) {
      return (
        auth: null,
        entry: null,
        error: jsonError('Buchung liegt auf einem unterschriebenen Stundenzettel — Korrektur nur per Nachtrag.', status: 409),
      );
    }
    return (auth: ctx, entry: entry, error: null);
  }

  Future<Response> _updateTimeEntry(Request request, String id) async {
    final own = await _ownEntry(request, id);
    if (own.error != null) return own.error!;
    final body = await _body(request);
    final parsed = await _parseTimeBody(body, own.auth!);
    if (parsed.error != null) return _timeBodyError(parsed.error!);
    final e = own.entry!;
    // Rolle nur bei Änderung neu bewerten — sonst bleibt der beim Buchen
    // eingefrorene Satz.
    final roleId = body.containsKey('staffRoleId') ? body['staffRoleId'] as String? : e.staffRoleId;
    var rate = e.hourlyCostCents;
    // Auch eine Altbuchung ohne Rolle braucht beim Ändern eine (C3.4).
    final role = await _staffRole({'staffRoleId': roleId}, e.companyId);
    if (role.error != null) return _roleError(role.error!);
    if (roleId != e.staffRoleId) {
      rate = role.role?.hourlyCostCents ?? own.auth!.membership.hourlyCostCents;
    }
    final updated = TimeEntry(
      id: e.id,
      companyId: e.companyId,
      userId: e.userId,
      documentId: parsed.documentId,
      projectId: parsed.projectId,
      workDate: parsed.date!,
      hours: parsed.hours!.toString(),
      note: _trimmed(body['note']),
      hourlyCostCents: rate,
      staffRoleId: roleId,
      createdAt: e.createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
    await business.updateTimeEntry(updated);
    await auth.audit(own.auth!, 'timeEntry.update', 'timeEntry', id);
    return jsonOk(await _timeEntryJson(updated));
  }

  Future<Response> _deleteTimeEntry(Request request, String id) async {
    final own = await _ownEntry(request, id);
    if (own.error != null) return own.error!;
    await business.deleteTimeEntry(own.auth!.session.companyId, id);
    await auth.audit(own.auth!, 'timeEntry.delete', 'timeEntry', id);
    return Response(204);
  }

  // ---- Projekte (C1 online) --------------------------------------------------------

  /// Ein Dokument/eine Zeit darf nur auf ein existierendes Projekt der
  /// eigenen Firma verweisen; das Projekt muss für den Nutzer sichtbar sein.
  Future<Response?> _checkProjectReference(AuthContext ctx, String projectId) async {
    if (!await auth.isGranted(ctx, 'projects.read')) {
      return jsonError('Keine Berechtigung: projects.read', status: 403);
    }
    if (await business.findProject(ctx.session.companyId, projectId) == null) {
      return jsonError('Projekt nicht gefunden.', status: 404);
    }
    return null;
  }

  Future<Response> _setDocumentProject(Request request, String id) async {
    final session = await auth.requireSession(request);
    if (session == null) return jsonError('Nicht angemeldet.', status: 401);
    final existing = await business.findDocument(session.session.companyId, id);
    if (existing == null) return jsonError('Dokument nicht gefunden.', status: 404);
    final check = await _requireDocumentPermission(request, 'invoices.write', existing.kind);
    if (check.error != null) return check.error!;
    final body = await _body(request);
    final version = body['version'];
    if (version is! int) return jsonError('version (Ganzzahl) ist Pflicht.');
    final projectId = body['projectId'] as String?;
    if (projectId != null) {
      final error = await _checkProjectReference(check.auth!, projectId);
      if (error != null) return error;
    }
    try {
      final updated = await business.setDocumentProject(
        companyId: session.session.companyId,
        id: id,
        expectedVersion: version,
        projectId: projectId,
        now: DateTime.now().toUtc(),
      );
      if (updated == null) return jsonError('Dokument nicht gefunden.', status: 404);
      await auth.audit(check.auth!, 'document.project', existing.kind, id);
      return await _documentResponse(session.session.companyId, updated);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  Future<Response> _listProjects(Request request) async {
    final check = await auth.requirePermission(request, 'projects.read');
    if (check.error != null) return check.error!;
    final projects = await business.listProjects(
      check.auth!.session.companyId,
      includeArchived: request.url.queryParameters['includeArchived'] == 'true',
    );
    return jsonOk({'projects': [for (final p in projects) p.toJson()]});
  }

  Future<Response> _createProject(Request request) async {
    final check = await auth.requirePermission(request, 'projects.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final body = await _body(request);
    final name = _trimmed(body['name']);
    if (name == null) return jsonError('name ist Pflicht.');
    final customerId = body['customerId'] as String?;
    final customer = customerId == null ? null : await business.findCustomer(companyId, customerId);
    if (customerId != null && customer == null) {
      return jsonError('Kunde nicht gefunden.', status: 404);
    }
    // Standort (Kay, 07.12.2026): nur einer des Projektkunden.
    final siteId = _trimmed(body['siteId']);
    if (siteId != null && customer?.site(siteId) == null) {
      return jsonError('Standort gehört nicht zum Kunden des Projekts.');
    }
    final project = await business.createProject(
      id: _uuid.v4(),
      companyId: companyId,
      name: name,
      customerId: customerId,
      notes: _trimmed(body['notes']),
      now: DateTime.now().toUtc(),
      siteId: siteId,
    );
    await auth.audit(check.auth!, 'project.create', 'project', project.id);
    return jsonOk(project.toJson(), status: 201);
  }

  /// Projekt mit zugeordneten Dokumenten und einfacher Ergebnisrechnung
  /// wie offline (C1/C3.3): Erlöse = Brutto finalisierter Rechnungen,
  /// geplant = Stunden-Positionen aus Angeboten/Aufträgen, Ist/Kosten aus
  /// Zeitbuchungen. Jede Teilsumme nur mit dem passenden Leserecht.
  Future<Response> _getProject(Request request, String id) async {
    final check = await auth.requirePermission(request, 'projects.read');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final project = await business.findProject(companyId, id);
    if (project == null) return jsonError('Projekt nicht gefunden.', status: 404);

    final canReadDocuments = await auth.isGranted(ctx, 'invoices.read');
    final modules = await _enabledModules(ctx);
    final documents = <Map<String, Object?>>[];
    int? invoiceGross;
    Decimal? plannedHours;
    if (canReadDocuments) {
      invoiceGross = 0;
      plannedHours = Decimal.zero;
      for (final d in await business.listDocumentsForProject(companyId, id)) {
        final module = documentKindModules[d.kind];
        if (module != null && !modules.contains(module)) continue;
        final items = await business.itemsFor(companyId, d.id);
        final gross = _totals(items).totalGross.cents;
        documents.add({...d.toJson(), 'totalGrossCents': gross});
        // Rechnungen erhöhen, Gutschriften mindern die Erlöse (wie offline).
        if (!d.isDraft) invoiceGross = invoiceGross! + gross * revenueSignForKind(d.kind);
        if (d.kind == 'quote' || d.kind == 'order') {
          for (final i in items.where((i) => i.kind == 'hours')) {
            plannedHours = plannedHours! + Decimal.parse(i.quantity);
          }
        }
      }
    }

    // Ohne Zeiterfassungsmodul gibt es keine Stundenkosten (0); mit Modul,
    // aber ohne Leserecht sind sie unbekannt (null) — wie bei Belegen.
    final withTimeTracking = modules.contains('timeTracking');
    Decimal? bookedHours;
    int? hoursCost = withTimeTracking ? null : 0;
    if (withTimeTracking && await auth.isGranted(ctx, 'timeTracking.read')) {
      bookedHours = Decimal.zero;
      hoursCost = 0;
      for (final t in await business.listTimeEntries(companyId, projectId: id)) {
        final h = Decimal.parse(t.hours);
        bookedHours = bookedHours! + h;
        if (t.hourlyCostCents != null) {
          hoursCost = hoursCost! + Money.fromCents(t.hourlyCostCents!).multiplyByQuantity(h).cents;
        }
      }
    }
    // Zugeordnete Belege (Buchhaltung) sind Projektkosten — Fuhrpark
    // bewusst nicht (Gemeinkosten). Ohne aktives Modul zählen sie nicht,
    // ohne Leserecht ist das Ergebnis unbekannt statt geschönt.
    final withExpenses = modules.contains('buchhaltung');
    int? expenseCost;
    if (withExpenses && await auth.isGranted(ctx, 'accounting.read')) {
      expenseCost = (await business.listExpenses(companyId, projectId: id)).fold<int>(0, (sum, e) => sum + e.amountGrossCents);
    }
    final costsKnown = hoursCost != null && (!withExpenses || expenseCost != null);
    return jsonOk({
      ...project.toJson(),
      'documents': documents,
      'result': {
        'invoiceGrossCents': invoiceGross,
        'plannedHours': plannedHours?.toString(),
        'bookedHours': bookedHours?.toString(),
        'hoursCostCents': hoursCost,
        'expenseCostCents': expenseCost,
        'resultCents': (invoiceGross != null && costsKnown) ? invoiceGross - hoursCost - (expenseCost ?? 0) : null,
      },
    });
  }

  Future<Response> _updateProject(Request request, String id) async {
    final check = await auth.requirePermission(request, 'projects.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await business.findProject(companyId, id);
    if (existing == null) return jsonError('Projekt nicht gefunden.', status: 404);
    final body = await _body(request);
    final name = _trimmed(body['name']) ?? existing.name;
    final status = body['status'] as String? ?? existing.status;
    if (!{'active', 'archived'}.contains(status)) return jsonError('status active|archived.');
    final customerId = body.containsKey('customerId') ? body['customerId'] as String? : existing.customerId;
    final customer = customerId == null ? null : await business.findCustomer(companyId, customerId);
    if (customerId != null && customer == null) {
      return jsonError('Kunde nicht gefunden.', status: 404);
    }
    final siteId = body.containsKey('siteId')
        ? _trimmed(body['siteId'])
        : (customer?.site(existing.siteId) == null ? null : existing.siteId);
    if (siteId != null && customer?.site(siteId) == null) {
      return jsonError('Standort gehört nicht zum Kunden des Projekts.');
    }
    final updated = Project(
      id: existing.id,
      companyId: companyId,
      name: name,
      customerId: customerId,
      notes: body.containsKey('notes') ? _trimmed(body['notes']) : existing.notes,
      status: status,
      foundingYear: existing.foundingYear,
      projectNumber: existing.projectNumber,
      createdAt: existing.createdAt,
      siteId: siteId,
    );
    await business.updateProject(updated);
    await auth.audit(check.auth!, 'project.update', 'project', id);
    return jsonOk(updated.toJson());
  }

  Future<Response> _deleteProject(Request request, String id) async {
    final check = await auth.requirePermission(request, 'projects.write');
    if (check.error != null) return check.error!;
    try {
      if (!await business.deleteProject(check.auth!.session.companyId, id)) {
        return jsonError('Projekt nicht gefunden.', status: 404);
      }
      await auth.audit(check.auth!, 'project.delete', 'project', id);
      return Response(204);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  /// Vollstorno mit ausdrücklicher Bestätigung des geprüften Rechnungsstands.
  Future<Response> _cancelInvoice(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.finalize', requiredModule: 'creditNotes');
    if (check.error != null) return check.error!;
    final write = await auth.requirePermission(request, 'invoices.write');
    if (write.error != null) return write.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Rechnung nicht gefunden.', status: 404);
    final body = await _body(request);
    final version = body['version'];
    if (version is! int) return jsonError('version (Ganzzahl) ist Pflicht.');
    if (source.kind != 'invoice' || source.isDraft) {
      return jsonError('Nur finalisierte Rechnungen können storniert werden.', status: 409);
    }
    if (ctx.session.isAgent) {
      return auth.requestApproval(
        ctx,
        method: 'POST',
        path: '/documents/$id/cancel',
        body: body,
        summary: 'Rechnung ${source.number} vollständig stornieren (Version $version)',
      );
    }
    try {
      final note = await business.cancelInvoice(
        companyId: companyId,
        id: id,
        expectedVersion: version,
        userId: ctx.session.userId,
        now: DateTime.now().toUtc(),
      );
      await auth.audit(ctx, 'document.cancel', 'invoice', id);
      return await _documentResponse(companyId, note, status: 201);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
  }

  /// „Kopie als neuen Entwurf“ (Dokumentfluss-Nachtrag, Kay 12.12.2026)
  /// wie offline `copyAsDraft`: jede Art außer Gutschrift, aus Entwurf
  /// oder finalisiertem Beleg; `itemIds` wählt Positionen (ohne = alle).
  /// Frisch ab heute, kein Bezug (außer der Korrektur einer stornierten
  /// Rechnung), keine Nummer, kein Status, keine Schnappschüsse.
  Future<Response> _copyDocument(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.write');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Beleg nicht gefunden.', status: 404);
    final kindCheck = await _requireDocumentPermission(request, 'invoices.write', source.kind);
    if (kindCheck.error != null) return kindCheck.error!;
    if (!copyableDocumentKinds.contains(source.kind)) {
      return jsonError('Eine Gutschrift lässt sich nicht kopieren.', status: 409);
    }
    final body = await _body(request);
    final rawIds = body['itemIds'];
    if (rawIds != null && rawIds is! List) return jsonError('itemIds muss eine Liste sein.');
    final itemIds = rawIds == null ? null : {for (final i in rawIds as List) '$i'};
    final items = [
      for (final i in await business.itemsFor(companyId, id))
        if (itemIds == null || itemIds.contains(i.id)) i,
    ];
    if (items.isEmpty) return jsonError('Bitte mindestens eine Position übernehmen.');
    final corrected = source.kind == 'invoice' &&
        (await business.listConvertedFrom(companyId, id)).any((d) => d.kind == 'creditNote' && !d.isDraft && d.isCancellation);
    final now = DateTime.now().toUtc();
    final date = DateTime.utc(now.year, now.month, now.day);
    final newId = _uuid.v4();
    final draft = Document(
      id: newId,
      companyId: companyId,
      customerId: source.customerId,
      kind: source.kind,
      status: 'draft',
      issueDate: date,
      serviceDate: date,
      paymentTerms: source.paymentTerms,
      notes: source.notes,
      projectId: source.projectId,
      contactId: source.contactId,
      siteId: source.siteId,
      siteDetail: source.siteDetail,
      addressChoice: source.addressChoice,
      isAdvancePayment: source.isAdvancePayment,
      isFixedPrice: source.isFixedPrice,
      quoteValidityDays: source.kind == 'quote' ? source.quoteValidityDays : null,
      convertedFromId: corrected ? (source.convertedFromId ?? source.id) : null,
      paymentTermId: source.paymentTermId,
      paymentTermLabel: source.paymentTermLabel,
      paymentNetDays: source.paymentNetDays,
      skontoPercent: source.skontoPercent,
      skontoDays: source.skontoDays,
      dueDate: source.kind == 'invoice' && source.paymentNetDays != null ? date.add(Duration(days: source.paymentNetDays!)) : null,
      createdByUserId: ctx.session.userId,
      createdAt: now,
      updatedAt: now,
      version: 1,
    );
    await business.createDocument(draft, copyDocumentItems(items, newId, _uuid.v4));
    await auth.audit(ctx, 'document.copy', source.kind, newId);
    return _documentResponse(companyId, draft, status: 201);
  }

  /// Positionen eines Belegs als Aufteil-Quelle.
  static List<SplitSourceItem> _splitSource(List<DocumentItem> items) => [
        for (final i in items)
          SplitSourceItem(
            id: i.id,
            description: i.description,
            quantity: Decimal.parse(i.quantity),
            articleId: i.articleId,
            groupLabel: i.groupLabel,
            unitPriceCents: i.unitPriceCents,
          ),
      ];

  /// Schon in Aufträgen/Rechnungen verteilte Menge je Position (wie
  /// offline `allocationFor`).
  Future<Map<String, Decimal>> _allocation(String companyId, String sourceId, List<DocumentItem> sourceItems) async {
    final successorItems = <SuccessorItem>[];
    for (final successor in await business.listConvertedFrom(companyId, sourceId)) {
      if (successor.kind != 'order' && successor.kind != 'invoice') continue;
      for (final i in await business.itemsFor(companyId, successor.id)) {
        successorItems.add(SuccessorItem(
          sourceItemId: i.sourceItemId,
          description: i.description,
          quantity: Decimal.parse(i.quantity),
          articleId: i.articleId,
          groupLabel: i.groupLabel,
          unitPriceCents: i.unitPriceCents,
        ));
      }
    }
    return allocatedQuantities(_splitSource(sourceItems), successorItems);
  }

  Future<Response> _documentAllocation(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.read');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Beleg nicht gefunden.', status: 404);
    final kindCheck = await _requireDocumentPermission(request, 'invoices.read', source.kind);
    if (kindCheck.error != null) return kindCheck.error!;
    final allocated = await _allocation(companyId, id, await business.itemsFor(companyId, id));
    return jsonOk({
      'allocated': {for (final e in allocated.entries) e.key: e.value.toString()},
    });
  }

  /// Angebot auf mehrere Auftrags-/Rechnungsentwürfe aufteilen (Kay
  /// 12.12.2026), wie offline `splitDocument`: alle Nachfolger in einer
  /// Transaktion, mehr als der Rest nur mit `reuse`, nichts wird
  /// finalisiert, gebucht oder versendet.
  /// Body: `{targets: [{kind, quantities: {itemId: "2.5"}}], reuse}`.
  Future<Response> _splitDocument(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.write');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Beleg nicht gefunden.', status: 404);
    if (source.isDraft || source.quoteRejected) {
      return jsonError('Nur ein finalisiertes, nicht abgelehntes Angebot lässt sich aufteilen.', status: 409);
    }
    final body = await _body(request);
    final rawTargets = body['targets'];
    if (rawTargets is! List) return jsonError('targets muss eine Liste sein.');
    final targets = <SplitTarget>[];
    for (final (index, raw) in rawTargets.indexed) {
      if (raw is! Map<String, Object?> || raw['kind'] is! String || raw['quantities'] is! Map) {
        return jsonError('Nachfolger ${index + 1}: kind und quantities sind Pflicht.');
      }
      final quantities = <String, Decimal>{};
      for (final e in (raw['quantities'] as Map).entries) {
        final q = Decimal.tryParse('${e.value}'.replaceAll(',', '.'));
        if (q == null) return jsonError('Nachfolger ${index + 1}: Menge ist keine Zahl.');
        quantities['${e.key}'] = q;
      }
      targets.add(SplitTarget(kind: raw['kind'] as String, quantities: quantities));
    }
    final allowedTargets = splitTargetKinds[source.kind] ?? const <String>{};
    if (allowedTargets.isEmpty) return jsonError('Dieser Beleg lässt sich nicht aufteilen.', status: 409);
    if (targets.any((t) => !allowedTargets.contains(t.kind))) return jsonError('Zielart nicht erlaubt.', status: 409);
    for (final kind in {source.kind, for (final t in targets) t.kind}) {
      if (!documentKindModules.containsKey(kind)) return jsonError('Unbekannte Dokumentart: $kind', status: 409);
      final kindCheck = await _requireDocumentPermission(request, 'invoices.write', kind);
      if (kindCheck.error != null) return kindCheck.error!;
    }
    final reuse = body['reuse'] == true;
    final sourceItems = await business.itemsFor(companyId, id);
    final split = _splitSource(sourceItems);
    final allocated = await _allocation(companyId, id, sourceItems);
    final error = validateSplit(sourceKind: source.kind, source: split, allocated: allocated, targets: targets, reuse: reuse);
    if (error != null) return jsonError(error, status: 409);
    final reused = reusedItemIds(source: split, allocated: allocated, targets: targets);
    final now = DateTime.now().toUtc();
    final created = <(Document, List<DocumentItem>)>[];
    for (final target in targets) {
      final newId = _uuid.v4();
      var sortOrder = 0;
      created.add((
        Document(
          id: newId,
          companyId: companyId,
          customerId: source.customerId,
          kind: target.kind,
          status: 'draft',
          issueDate: DateTime.utc(now.year, now.month, now.day),
          serviceDate: source.serviceDate,
          serviceDateEnd: source.serviceDateEnd,
          paymentTerms: source.paymentTerms,
          notes: source.notes,
          createdByUserId: ctx.session.userId,
          createdAt: now,
          updatedAt: now,
          version: 1,
          convertedFromId: source.id,
          projectId: source.projectId,
          isFixedPrice: source.isFixedPrice,
          contactId: source.contactId,
          siteId: source.siteId,
          siteDetail: source.siteDetail,
          paymentTermId: source.paymentTermId,
          paymentTermLabel: source.paymentTermLabel,
          paymentNetDays: source.paymentNetDays,
          skontoPercent: source.skontoPercent,
          skontoDays: source.skontoDays,
        ),
        [
          for (final item in sourceItems)
            if ((target.quantities[item.id] ?? Decimal.zero) > Decimal.zero)
              DocumentItem(
                id: _uuid.v4(),
                documentId: newId,
                kind: item.kind,
                articleId: item.articleId,
                description: item.description,
                quantity: target.quantities[item.id]!.toString(),
                unitPriceCents: item.unitPriceCents,
                vatRatePercent: item.vatRatePercent,
                unit: item.unit,
                discountPercent: item.discountPercent,
                groupLabel: item.groupLabel,
                staffRoleId: item.staffRoleId,
                sortOrder: sortOrder++,
                sourceItemId: item.id,
                sourceReused: reused.contains(item.id),
              ),
        ],
      ));
    }
    try {
      await business.createDocuments(created, companyId: companyId, sourceId: id, expectedSourceVersion: source.version);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
    for (final (d, _) in created) {
      await auth.audit(ctx, 'document.split', d.kind, d.id);
    }
    return jsonOk({
      'documents': [
        for (final (d, _) in created) {'id': d.id, 'kind': d.kind},
      ],
    }, status: 201);
  }

  /// Gutschrift zu einer finalisierten Rechnung (eigener Kreis "G",
  /// Modul creditNotes): kopiert alle Positionen als Entwurf, der vor dem
  /// Finalisieren auf eine Teil-Gutschrift gekürzt werden kann — wie
  /// offline, bewusst nicht über die allgemeine Umwandlung.
  Future<Response> _createCreditNote(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.write', requiredModule: 'creditNotes');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Dokument nicht gefunden.', status: 404);
    if (source.kind != 'invoice') return jsonError('Eine Gutschrift gibt es nur zu einer Rechnung.', status: 409);
    if (source.isDraft) return jsonError('Nur eine finalisierte Rechnung kann eine Gutschrift erhalten.', status: 409);
    final now = DateTime.now().toUtc();
    final newId = _uuid.v4();
    final items = [
      for (final item in await business.itemsFor(companyId, id))
        DocumentItem(
          id: _uuid.v4(),
          documentId: newId,
          kind: item.kind,
          articleId: item.articleId,
          description: item.description,
          quantity: item.quantity,
          unitPriceCents: item.unitPriceCents,
          vatRatePercent: item.vatRatePercent,
          unit: item.unit,
          discountPercent: item.discountPercent,
          groupLabel: item.groupLabel,
          staffRoleId: item.staffRoleId,
          sortOrder: item.sortOrder,
        ),
    ];
    final draft = Document(
      id: newId,
      companyId: companyId,
      customerId: source.customerId,
      kind: 'creditNote',
      status: 'draft',
      issueDate: DateTime.utc(now.year, now.month, now.day),
      serviceDate: source.serviceDate,
      serviceDateEnd: source.serviceDateEnd,
      createdByUserId: ctx.session.userId,
      createdAt: now,
      updatedAt: now,
      version: 1,
      convertedFromId: source.id,
      projectId: source.projectId,
      contactId: source.contactId,
      siteId: source.siteId,
      siteDetail: source.siteDetail,
      addressChoice: source.addressChoice,
    );
    try {
      await business.createDocument(draft, items);
    } on BusinessConflict catch (e) {
      return jsonError(e.message, status: 409);
    }
    await auth.audit(ctx, 'document.creditNote', 'creditNote', newId);
    return _documentResponse(companyId, draft, status: 201);
  }

  /// Materialabschlagsrechnung wie offline (C3.2): Abschlagsrechnung zu
  /// einem finalisierten Auftrag, vorbelegt mit allen Artikel-Positionen
  /// ([includeAllArticles]) und/oder ausgewählten Freitext-Positionen
  /// ([textItemIndexes] = Position in der Positionsliste). Stunden nie —
  /// ein Materialabschlag ist Material. Danach ein normaler Entwurf.
  Future<Response> _createMaterialAdvance(Request request, String id) async {
    final check = await auth.requirePermission(request, 'invoices.write', requiredModule: 'advancePaymentInvoices');
    if (check.error != null) return check.error!;
    final ctx = check.auth!;
    final companyId = ctx.session.companyId;
    final source = await business.findDocument(companyId, id);
    if (source == null) return jsonError('Dokument nicht gefunden.', status: 404);
    if (source.kind != 'order') {
      return jsonError('Eine Materialabschlagsrechnung kann nur zu einem Auftrag erstellt werden.', status: 409);
    }
    if (source.isDraft) {
      return jsonError('Nur ein finalisierter Auftrag kann eine Materialabschlagsrechnung erhalten.', status: 409);
    }
    final body = await _body(request);
    final includeAllArticles = body['includeAllArticles'] == true;
    final rawIndexes = body['textItemIndexes'] ?? const [];
    if (rawIndexes is! List || rawIndexes.any((i) => i is! int)) return jsonError('textItemIndexes: Liste von Positionsnummern.');
    final indexes = rawIndexes.cast<int>().toSet();
    final now = DateTime.now().toUtc();
    final newId = _uuid.v4();
    final sourceItems = await business.itemsFor(companyId, id);
    final items = [
      for (final (index, item) in sourceItems.indexed)
        if ((includeAllArticles && item.kind == 'article') || (item.kind == 'text' && indexes.contains(index)))
          DocumentItem(
            id: _uuid.v4(),
            documentId: newId,
            kind: item.kind,
            articleId: item.articleId,
            description: item.description,
            quantity: item.quantity,
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            unit: item.unit,
            discountPercent: item.discountPercent,
            groupLabel: item.groupLabel,
            sortOrder: item.sortOrder,
          ),
    ];
    if (items.isEmpty) {
      return jsonError(
        'Materialabschlagsrechnung ohne jede gewählte Position — „Alle Artikel“ oder mindestens einen Freitext auswählen.',
      );
    }
    final draft = Document(
      id: newId,
      companyId: companyId,
      customerId: source.customerId,
      kind: 'invoice',
      status: 'draft',
      issueDate: DateTime.utc(now.year, now.month, now.day),
      serviceDate: source.serviceDate,
      serviceDateEnd: source.serviceDateEnd,
      createdByUserId: ctx.session.userId,
      createdAt: now,
      updatedAt: now,
      version: 1,
      convertedFromId: source.id,
      projectId: source.projectId,
      contactId: source.contactId,
      siteId: source.siteId,
      siteDetail: source.siteDetail,
      // Anschriftwahl nicht übernehmen: die Dokumentart wechselt.
      isAdvancePayment: true,
    );
    await business.createDocument(draft, items);
    await auth.audit(ctx, 'document.materialAdvance', 'invoice', newId);
    return _documentResponse(companyId, draft, status: 201);
  }
}

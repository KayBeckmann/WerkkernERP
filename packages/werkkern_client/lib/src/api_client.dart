import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'payment_terms.dart';
import 'platform.dart';

/// Fehlerantwort des Servers. [statusCode] 409 = Konflikt (z. B.
/// veraltete Version — der Client muss neu laden statt zu überschreiben),
/// 401 = Sitzung abgelaufen/beendet, 403 = Recht fehlt/Modul aus.
class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  bool get isConflict => statusCode == 409;
  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;

  @override
  String toString() => message;
}

/// Netzwerk nicht erreichbar — bewusst getrennt von [ApiException],
/// damit die UI "Server nicht erreichbar" ehrlich anzeigen kann statt
/// eines vermeintlichen Fachfehlers (Abnahme B: Offline-Grenzen ehrlich
/// anzeigen).
class ApiUnreachable implements Exception {
  const ApiUnreachable(this.cause);
  final Object cause;
  @override
  String toString() => 'Server nicht erreichbar ($cause)';
}

class WerkkernApiClient {
  WerkkernApiClient({required Uri baseUrl, http.Client? httpClient})
      : _baseUrl = baseUrl,
        _http = httpClient ?? http.Client();

  final Uri _baseUrl;
  final http.Client _http;

  /// Firmengebundenes Sitzungs-Token nach [selectCompany].
  String? token;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = _baseUrl.path.endsWith('/') ? _baseUrl.path.substring(0, _baseUrl.path.length - 1) : _baseUrl.path;
    return _baseUrl.replace(path: '$base$path', queryParameters: (query == null || query.isEmpty) ? null : query);
  }

  Future<Object?> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    String? idempotencyKey,
  }) async {
    final request = http.Request(method, _uri(path, query));
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (idempotencyKey != null) request.headers['idempotency-key'] = idempotencyKey;
    if (body != null) {
      request.headers['content-type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request));
    } on http.ClientException catch (e) {
      throw ApiUnreachable(e);
    }
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    Object? decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      // Kein JSON — z. B. eine HTML-Fehlerseite eines Proxys (502) oder
      // "Route not found" eines älteren Servers. Als Fehler melden statt
      // mit einer FormatException abzustürzen.
      if (response.statusCode < 400) throw ApiException(response.statusCode, 'Unerwartete Antwort des Servers.');
      decoded = null;
    }
    if (response.statusCode >= 400) {
      final message = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'Fehler ${response.statusCode}${text.isNotEmpty && text.length < 120 ? ': $text' : ''}';
      throw ApiException(response.statusCode, message);
    }
    return decoded;
  }

  Map<String, Object?> _map(Object? o) => o as Map<String, Object?>;

  /// Rohe Antwort (z. B. XML-Datei) statt JSON — Fehler wie bei [_send].
  Future<Uint8List> downloadBytes(String path) async {
    final request = http.Request('GET', _uri(path));
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request));
    } on http.ClientException catch (e) {
      throw ApiUnreachable(e);
    }
    if (response.statusCode >= 400) {
      final text = utf8.decode(response.bodyBytes, allowMalformed: true);
      Object? decoded;
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        decoded = null;
      }
      throw ApiException(
        response.statusCode,
        decoded is Map && decoded['error'] is String ? decoded['error'] as String : 'Fehler ${response.statusCode}',
      );
    }
    return response.bodyBytes;
  }

  /// C15 E-Rechnung: Format und fehlende Pflichtangaben eines Dokuments.
  Future<({String format, List<String> problems, String fileName})> eInvoiceStatus(String documentId) async {
    final j = _map(await _send('GET', '/documents/$documentId/einvoice'));
    return (
      format: j['format'] as String,
      problems: [for (final p in j['problems'] as List) p as String],
      fileName: j['fileName'] as String,
    );
  }

  /// C15 E-Rechnung: XML (XRechnung bzw. ZUGFeRD-Inhalt) eines finalisierten Dokuments.
  Future<Uint8List> eInvoiceXml(String documentId) => downloadBytes('/documents/$documentId/einvoice.xml');

  // ---- Anmeldung ----------------------------------------------------------

  Future<bool> health() async => _map(await _send('GET', '/health'))['status'] == 'ok';

  Future<OnlineLogin> login(String email, String password) async {
    final j = _map(await _send('POST', '/auth/login', body: {'email': email, 'password': password}));
    return OnlineLogin(
      identityToken: j['identityToken'] as String,
      memberships: [for (final m in j['memberships'] as List) OnlineMembership.fromJson(m as Map<String, Object?>)],
    );
  }

  /// Setzt [token] für alle folgenden Aufrufe; liefert das Ablaufdatum
  /// der Sitzung (`null` bei älteren Servern).
  Future<DateTime?> selectCompany(String identityToken, String companyId) async {
    final j = _map(await _send('POST', '/auth/select-company', body: {'identityToken': identityToken, 'companyId': companyId}));
    token = j['token'] as String;
    return _expiresAt(j);
  }

  /// Wechselt aus der bestehenden Sitzung in eine andere eigene Firma,
  /// ohne Passwort. Ersetzt [token]; das Ablaufdatum bleibt das alte.
  Future<DateTime?> switchCompany(String companyId) async {
    final j = _map(await _send('POST', '/auth/switch-company', body: {'companyId': companyId}));
    token = j['token'] as String;
    return _expiresAt(j);
  }

  /// Aktuelles Ablaufdatum der Sitzung, ohne sie zu verlängern. Jede
  /// andere Nutzung verschiebt es auf „jetzt + 7 Tage“; `null` bei
  /// älteren Servern ohne diese Abfrage.
  Future<DateTime?> sessionExpiresAt() async {
    try {
      return _expiresAt(_map(await _send('GET', '/auth/session')));
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  DateTime? _expiresAt(Map<String, Object?> j) {
    final raw = j['expiresAt'] as String?;
    return raw == null ? null : DateTime.parse(raw);
  }

  /// Eigenes Passwort ändern; beendet alle anderen Sitzungen des Kontos.
  Future<void> changePassword(String currentPassword, String newPassword) =>
      _send('POST', '/auth/change-password', body: {'currentPassword': currentPassword, 'newPassword': newPassword});

  Future<void> logout() async {
    try {
      await _send('POST', '/auth/logout');
    } finally {
      token = null;
    }
  }

  /// Wirksame Rechte der Sitzung — nur zur Anzeige (Aktionen
  /// ausblenden); der Server prüft jede Aktion selbst.
  Future<({bool isAdmin, Set<String> permissions})> myPermissions() async {
    final j = _map(await _send('GET', '/permissions/mine'));
    return (isAdmin: j['isAdmin'] as bool, permissions: {for (final p in j['permissions'] as List) p as String});
  }

  Future<Set<String>> modules() async {
    final j = _map(await _send('GET', '/company/modules'));
    return {for (final m in j['modules'] as List) m as String};
  }

  // ---- Kunden ---------------------------------------------------------------

  Future<List<OnlineCustomer>> customers({String? query}) async {
    final j = _map(await _send('GET', '/customers', query: {if (query != null && query.isNotEmpty) 'q': query}));
    return [for (final c in j['customers'] as List) OnlineCustomer.fromJson(c as Map<String, Object?>)];
  }

  Future<OnlineCustomer> customer(String id) async =>
      OnlineCustomer.fromJson(_map(await _send('GET', '/customers/$id')));

  Future<OnlineCustomer> createCustomer(OnlineCustomer draft) async =>
      OnlineCustomer.fromJson(_map(await _send('POST', '/customers', body: draft.toWriteJson())));

  Future<OnlineCustomer> updateCustomer(OnlineCustomer customer) async =>
      OnlineCustomer.fromJson(_map(await _send('PUT', '/customers/${customer.id}', body: customer.toWriteJson())));

  // ---- Standorte (Kay, 07.12.2026) -----------------------------------------------

  Future<List<OnlineSite>> sites({String? customerId}) async {
    final j = _map(await _send('GET', customerId == null ? '/sites' : '/customers/$customerId/sites'));
    return [for (final s in j['sites'] as List) OnlineSite.fromJson(s as Map<String, Object?>)];
  }

  /// Legt an ([site] ohne ID) oder speichert.
  Future<OnlineSite> saveSite(String customerId, OnlineSite site) async => OnlineSite.fromJson(_map(site.id == null
      ? await _send('POST', '/customers/$customerId/sites', body: site.toWriteJson())
      : await _send('PUT', '/customers/$customerId/sites/${site.id}', body: site.toWriteJson())));

  /// `true` = gelöscht, `false` = archiviert (Belege, Projekte oder
  /// wiederkehrende Rechnungen hängen daran).
  Future<bool> deleteSite(String customerId, String siteId) async =>
      _map(await _send('DELETE', '/customers/$customerId/sites/$siteId'))['deleted'] as bool;

  // ---- Artikel ----------------------------------------------------------------

  /// Aktive Artikel; mit [includeInactive] auch deaktivierte (z. B. damit
  /// eine bestehende Position ihren Artikel beim Bearbeiten behält).
  Future<List<OnlineArticle>> articles({String? query, bool includeInactive = false}) async {
    final j = _map(await _send('GET', '/articles', query: {
      if (query != null && query.isNotEmpty) 'q': query,
      if (includeInactive) 'includeInactive': 'true',
    }));
    return [for (final a in j['articles'] as List) OnlineArticle.fromJson(a as Map<String, Object?>)];
  }

  /// A1-Nachtrag: Artikel der aktiven Firma mit exakt diesem Barcode.
  Future<OnlineArticle?> articleByBarcode(String barcode) async {
    final j = _map(await _send('GET', '/articles', query: {'barcode': barcode}));
    final list = j['articles'] as List;
    return list.isEmpty ? null : OnlineArticle.fromJson(list.first as Map<String, Object?>);
  }

  // ---- Dokumente ------------------------------------------------------------------

  /// [query] findet auch Standortname, -nummer und -anschrift; [siteId]
  /// filtert auf einen Standort.
  Future<List<OnlineDocument>> documents({String? kind, String? status, String? query, String? siteId}) async {
    final j = _map(await _send('GET', '/documents', query: {
      'kind': ?kind,
      'status': ?status,
      if (query != null && query.isNotEmpty) 'q': query,
      'siteId': ?siteId,
    }));
    return [for (final d in j['documents'] as List) OnlineDocument.fromJson(d as Map<String, Object?>)];
  }

  Future<OnlineDocument> document(String id) async => OnlineDocument.fromJson(await documentJson(id));

  /// Rohe Serverantwort eines Dokuments (für den Offline-Bestand).
  Future<Map<String, Object?>> documentJson(String id) async => _map(await _send('GET', '/documents/$id'));

  Future<OnlineDocument> createDocument({
    required String customerId,
    String kind = 'invoice',
    List<OnlineDocumentItem> items = const [],
    String? notes,
    String? projectId,
    String? contactId,
    // A2-Nachtrag: ohne Angabe belegt der Server Kunden-/Firmenstandard vor.
    OnlineDocumentTerms? Function()? paymentTerm,
    // A5-Nachtrag: ohne Angabe Firmenstandard (nur Angebote).
    int? Function()? quoteValidityDays,
    // Standort (Kay, 07.12.2026); ohne Angabe übernimmt der Server den
    // Standort des Projekts.
    String? Function()? siteId,
    String? siteDetail,
    String? addressChoice,
  }) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents', body: {
        if (siteId != null) 'siteId': siteId(),
        'siteDetail': ?siteDetail,
        'addressChoice': ?addressChoice,
        if (quoteValidityDays != null) 'quoteValidityDays': quoteValidityDays(),
        'kind': kind,
        'customerId': customerId,
        'items': [for (final i in items) i.toJson()],
        'notes': ?notes,
        'projectId': ?projectId,
        'contactId': ?contactId,
        if (paymentTerm != null) 'paymentTerm': paymentTerm()?.toJson(),
      })));

  /// Wirft [ApiException] mit 409, wenn [version] veraltet ist — dann
  /// neu laden und erneut entscheiden, nie blind wiederholen.
  ///
  /// [idempotencyKey]: Operations-ID aus der Offline-Outbox — eine
  /// Wiederholung nach verlorener Antwort wirkt nicht doppelt.
  Future<OnlineDocument> updateDocument({
    required String id,
    required int version,
    required List<OnlineDocumentItem> items,
    String? customerId,
    String? notes,
    String? idempotencyKey,
    bool? isAdvancePayment,
    bool? isFixedPrice,
    // Ohne Angabe lässt der Server den bisherigen Wert stehen.
    String? Function()? paymentTerms,
    // Nur im Entwurf (finalisiert: [setDueDate]).
    DateTime? Function()? dueDate,
    // Kontaktperson; ohne Angabe unverändert, `() => null` entfernt sie.
    String? Function()? contactId,
    // A2-Nachtrag: ohne Angabe unverändert, `() => null` entfernt sie.
    OnlineDocumentTerms? Function()? paymentTerm,
    // A5-Nachtrag: Entwurf = Dauer; finalisiertes Angebot nur ein
    // ausdrücklich bestätigtes neues „bindend bis“. Ohne Angabe unverändert.
    int? Function()? quoteValidityDays,
    DateTime? Function()? quoteValidUntil,
    // Belegdatum und Leistungsdatum/-zeitraum; ohne Angabe unverändert,
    // `serviceDateEnd: () => null` macht aus dem Zeitraum ein Datum.
    DateTime? issueDate,
    DateTime? serviceDate,
    DateTime? Function()? serviceDateEnd,
    // Standort, Bereich, Anschriftwahl (`auto`/`main`/`billing`); ohne
    // Angabe unverändert.
    String? Function()? siteId,
    String? Function()? siteDetail,
    String? addressChoice,
  }) async {
    final due = dueDate?.call();
    final serviceEnd = serviceDateEnd?.call();
    final validUntil = quoteValidUntil?.call();
    return OnlineDocument.fromJson(_map(await _send('PUT', '/documents/$id', idempotencyKey: idempotencyKey, body: {
      'version': version,
      'items': [for (final i in items) i.toJson()],
      'customerId': ?customerId,
      'notes': notes,
      'isAdvancePayment': ?isAdvancePayment,
      'isFixedPrice': ?isFixedPrice,
      if (paymentTerms != null) 'paymentTerms': paymentTerms(),
      if (dueDate != null) 'dueDate': due == null ? null : _isoDate(due),
      if (contactId != null) 'contactId': contactId(),
      if (paymentTerm != null) 'paymentTerm': paymentTerm()?.toJson(),
      if (quoteValidityDays != null) 'quoteValidityDays': quoteValidityDays(),
      if (quoteValidUntil != null) 'quoteValidUntil': validUntil == null ? null : _isoDate(validUntil),
      if (issueDate != null) 'issueDate': _isoDate(issueDate),
      if (serviceDate != null) 'serviceDate': _isoDate(serviceDate),
      if (serviceDateEnd != null) 'serviceDateEnd': serviceEnd == null ? null : _isoDate(serviceEnd),
      if (siteId != null) 'siteId': siteId(),
      if (siteDetail != null) 'siteDetail': siteDetail(),
      'addressChoice': ?addressChoice,
    })));
  }

  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<OnlineDocument> copyInvoice(String invoiceId) => copyDocument(invoiceId);

  /// „Kopie als neuen Entwurf“ (Kay 12.12.2026); [itemIds] wählt die
  /// Positionen, ohne = alle.
  Future<OnlineDocument> copyDocument(String id, {Set<String>? itemIds}) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$id/copy',
          body: itemIds == null ? null : {'itemIds': [...itemIds]})));

  /// Schon in Aufträgen/Rechnungen verteilte Menge je Position (Dezimal
  /// als String).
  Future<Map<String, String>> documentAllocation(String id) async {
    final allocated = _map(await _send('GET', '/documents/$id/allocation'))['allocated'] as Map<String, Object?>;
    return {for (final e in allocated.entries) e.key: e.value as String};
  }

  /// Angebot aufteilen (Kay 12.12.2026). [targets]: je Nachfolger Zielart
  /// und Menge je Positions-ID. Liefert die IDs der neuen Entwürfe.
  /// [idempotencyKey] schützt einen wiederholten Versuch vor Dubletten.
  Future<List<String>> splitDocument(
    String id, {
    required List<({String kind, Map<String, String> quantities})> targets,
    bool reuse = false,
    String? idempotencyKey,
  }) async {
    final result = _map(await _send('POST', '/documents/$id/split', idempotencyKey: idempotencyKey, body: {
      'targets': [
        for (final t in targets) {'kind': t.kind, 'quantities': t.quantities},
      ],
      'reuse': reuse,
    }));
    return [for (final d in result['documents'] as List) (d as Map<String, Object?>)['id'] as String];
  }

  Future<OnlineDocument> setQuoteRejected(String id, {required int version, required bool rejected}) async =>
      OnlineDocument.fromJson(_map(await _send('PUT', '/documents/$id/quote-rejected',
        body: {'version': version, 'rejected': rejected})));

  Future<OnlineDocument> changeQuoteCustomer(String id, {required int version, required String customerId}) async =>
      OnlineDocument.fromJson(_map(await _send('PUT', '/documents/$id/quote-customer',
        body: {'version': version, 'customerId': customerId})));

  Future<OnlineDocument> cancelInvoice(String invoiceId, {required int version}) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$invoiceId/cancel', body: {'version': version})));

  /// Gutschrift-Entwurf zu einer finalisierten Rechnung (Modul creditNotes).
  Future<OnlineDocument> createCreditNote(String invoiceId) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$invoiceId/credit-note')));

  /// Firmen-Datenexport (nur Admin): alle Fachdaten als JSON-Objekt,
  /// ohne Passwörter und Zugangsdaten.
  Future<Map<String, Object?>> exportCompanyData() async => _map(await _send('GET', '/company/export'));

  /// Materialabschlagsrechnung zu einem finalisierten Auftrag (Modul
  /// advancePaymentInvoices): alle Artikel-Positionen und/oder die
  /// Freitext-Positionen an [textItemIndexes] (Position in der Liste).
  Future<OnlineDocument> createMaterialAdvance(
    String orderId, {
    bool includeAllArticles = false,
    List<int> textItemIndexes = const [],
  }) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$orderId/material-advance', body: {
        'includeAllArticles': includeAllArticles,
        'textItemIndexes': textItemIndexes,
      })));

  Future<void> deleteDocument(String id) => _send('DELETE', '/documents/$id');

  /// [withdrawalBins]: C5.4 gewählter Entnahmeplatz je Artikel-ID.
  Future<OnlineDocument> finalizeDocument(String id, {required int version, Map<String, String>? withdrawalBins}) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$id/finalize', body: {
        'version': version,
        if (withdrawalBins != null && withdrawalBins.isNotEmpty) 'withdrawalBins': withdrawalBins,
      })));

  /// Neuer Entwurf der Zielart aus einem finalisierten Dokument.
  /// Umwandeln; ohne [itemIds] werden alle Positionen übernommen.
  /// [bookedHours] wählt zusätzliche Ist-Stunden je Rolle (Schlüssel aus
  /// [convertPreview]).
  Future<OnlineDocument> convertDocument(
    String id,
    String targetKind, {
    Set<String>? itemIds,
    Set<String> bookedHours = const {},
  }) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$id/convert', body: {
        'kind': targetKind,
        if (itemIds != null) 'itemIds': itemIds.toList(),
        if (bookedHours.isNotEmpty) 'bookedHours': bookedHours.toList(),
      })));

  /// Zusätzlich wählbare Ist-Stunden je Rolle fürs Umwandeln nach [targetKind].
  Future<List<OnlineBookedHoursLine>> convertPreview(String id, String targetKind) async {
    final body = _map(await _send('GET', '/documents/$id/convert-preview', query: {'kind': targetKind}));
    return [
      for (final l in (body['bookedHours'] as List? ?? const [])) OnlineBookedHoursLine.fromJson(l as Map<String, dynamic>),
    ];
  }

  Future<OnlineDocument> setPaid(String id, {required bool paid}) async =>
      OnlineDocument.fromJson(_map(await _send('POST', '/documents/$id/payment', body: {'paid': paid})));

  Future<OnlineDocument> setDueDate(String id, DateTime? dueDate) async {
    String? iso(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return OnlineDocument.fromJson(
      _map(await _send('PUT', '/documents/$id/due-date', body: {'dueDate': dueDate == null ? null : iso(dueDate)})),
    );
  }

  // ---- Konto/Firma (ohne Firmensitzung) -----------------------------------------

  Future<void> register(String email, String password) =>
      _send('POST', '/auth/register', body: {'email': email, 'password': password});

  /// Legt eine neue Firma an, der Aufrufer wird deren Admin. Verbraucht
  /// das [identityToken] — für die Firmenwahl danach erneut [login].
  Future<String> createCompany(String identityToken, String name) async =>
      _map(await _send('POST', '/companies', body: {'identityToken': identityToken, 'name': name}))['companyId'] as String;

  /// Löst eine Einladung ein (neues Konto oder Nachweis des bestehenden
  /// per Passwort). Liefert die companyId.
  Future<String> acceptInvitation(String invitationToken, String password) async =>
      _map(await _send('POST', '/auth/accept-invitation', body: {'invitationToken': invitationToken, 'password': password}))['companyId']
          as String;

  // ---- Verwaltung (Firmen-Admin) ------------------------------------------------------

  Future<List<OnlineGroup>> groups() async {
    final j = _map(await _send('GET', '/groups'));
    return [
      for (final g in j['groups'] as List)
        OnlineGroup(id: (g as Map<String, Object?>)['id'] as String, name: g['name'] as String),
    ];
  }

  Future<OnlineGroup> createGroup(String name) async {
    final j = _map(await _send('POST', '/groups', body: {'name': name}));
    return OnlineGroup(id: j['id'] as String, name: j['name'] as String);
  }

  Future<Set<String>> groupPermissions(String groupId) async {
    final j = _map(await _send('GET', '/groups/$groupId/permissions'));
    return {for (final p in j['permissions'] as List) p as String};
  }

  Future<void> setGroupPermission(String groupId, String permission, {required bool granted}) =>
      _send('PUT', '/groups/$groupId/permissions/$permission', body: {'granted': granted});

  Future<List<OnlinePermissionInfo>> permissionCatalog() async {
    final j = _map(await _send('GET', '/permissions/catalog'));
    return [
      for (final p in j['permissions'] as List)
        OnlinePermissionInfo(key: (p as Map<String, Object?>)['key'] as String, module: p['module'] as String?),
    ];
  }

  Future<List<OnlineMember>> members() async {
    final j = _map(await _send('GET', '/memberships'));
    return [for (final m in j['memberships'] as List) OnlineMember.fromJson(m as Map<String, Object?>)];
  }

  /// 409 = letzter aktiver Admin würde ausgesperrt. [hourlyCostCents]:
  /// `null` = unverändert, `() => null` = Satz löschen.
  Future<void> updateMember(
    String id, {
    String? groupId,
    bool? active,
    bool? isAdmin,
    int? Function()? hourlyCostCents,
  }) =>
      _send('PATCH', '/memberships/$id', body: {
        'groupId': ?groupId,
        'active': ?active,
        'isAdmin': ?isAdmin,
        if (hourlyCostCents != null) 'hourlyCostCents': hourlyCostCents(),
      });

  /// Individuelle Ausnahmen: Schlüssel -> erlaubt (true) / gesperrt (false).
  Future<Map<String, bool>> memberOverrides(String id) async {
    final j = _map(await _send('GET', '/memberships/$id/overrides'));
    return {
      for (final o in j['overrides'] as List)
        (o as Map<String, Object?>)['permission'] as String: o['allowed'] as bool,
    };
  }

  /// [allowed] `null` entfernt die Ausnahme (zurück auf Gruppenvorgabe).
  Future<void> setMemberOverride(String id, String permission, bool? allowed) => allowed == null
      ? _send('DELETE', '/memberships/$id/overrides/$permission')
      : _send('PUT', '/memberships/$id/overrides/$permission', body: {'allowed': allowed});

  Future<List<OnlineInvitation>> invitations() async {
    final j = _map(await _send('GET', '/invitations'));
    return [
      for (final i in j['invitations'] as List)
        OnlineInvitation(
          id: (i as Map<String, Object?>)['id'] as String,
          email: i['email'] as String,
          groupId: i['groupId'] as String,
          expiresAt: DateTime.parse(i['expiresAt'] as String),
          expired: i['expired'] as bool,
        ),
    ];
  }

  /// Liefert das einmalig im Klartext ausgegebene Einladungs-Token.
  Future<String> createInvitation(String email, String groupId) async =>
      _map(await _send('POST', '/invitations', body: {'email': email, 'groupId': groupId}))['invitationToken'] as String;

  Future<void> revokeInvitation(String id) => _send('DELETE', '/invitations/$id');

  Future<void> setModules(Set<String> modules) => _send('PUT', '/company/modules', body: {'modules': modules.toList()});

  Future<OnlineCompanyProfile> companyProfile() async =>
      OnlineCompanyProfile.fromJson(_map(await _send('GET', '/company/profile')));

  Future<void> saveCompanyProfile(OnlineCompanyProfile profile) => _send('PUT', '/company/profile', body: profile.toJson());

  Future<List<OnlineAuditEntry>> audit({int limit = 200}) async {
    final j = _map(await _send('GET', '/audit', query: {'limit': '$limit'}));
    return [
      for (final e in j['entries'] as List)
        OnlineAuditEntry(
          at: DateTime.parse((e as Map<String, Object?>)['at'] as String),
          userEmail: e['userEmail'] as String?,
          action: e['action'] as String,
          entityType: e['entityType'] as String,
        ),
    ];
  }

  // ---- Zeiterfassung (C3 online) ------------------------------------------------

  /// Eigene Buchungen bzw. (mit `timeTracking.read`) die der ganzen Firma.
  Future<({List<OnlineTimeEntry> entries, String totalHours, bool companyScope})> timeEntries({
    bool mineOnly = false,
    String? documentId,
    String? projectId,
  }) async {
    final j = _map(await _send('GET', '/time-entries', query: {
      if (mineOnly) 'mine': 'true',
      'documentId': ?documentId,
      'projectId': ?projectId,
    }));
    return (
      entries: [for (final e in j['entries'] as List) OnlineTimeEntry.fromJson(e as Map<String, Object?>)],
      totalHours: j['totalHours'] as String,
      companyScope: j['scope'] == 'company',
    );
  }

  /// Bezug: [documentId] und/oder [projectId] (mindestens eines).
  Future<OnlineTimeEntry> saveTimeEntry({
    String? id,
    required DateTime date,
    required String hours,
    String? documentId,
    String? projectId,
    String? note,
    // Rolle mit eigenem Stundensatz (wie offline); Funktion liefert `null`
    // = Satz des Mitglieds, ohne Angabe bleibt die bisherige Rolle.
    String? Function()? staffRoleId,
  }) async {
    final body = {
      'date': '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      'hours': hours,
      'documentId': ?documentId,
      'projectId': ?projectId,
      'note': note,
      if (staffRoleId != null) 'staffRoleId': staffRoleId(),
    };
    return OnlineTimeEntry.fromJson(
      _map(await (id == null ? _send('POST', '/time-entries', body: body) : _send('PUT', '/time-entries/$id', body: body))),
    );
  }

  Future<void> deleteTimeEntry(String id) => _send('DELETE', '/time-entries/$id');

  // ---- Projekte (C1 online) -----------------------------------------------------

  Future<List<OnlineProject>> projects({bool includeArchived = false}) async {
    final j = _map(await _send('GET', '/projects', query: {if (includeArchived) 'includeArchived': 'true'}));
    return [for (final p in j['projects'] as List) OnlineProject.fromJson(p as Map<String, Object?>)];
  }

  Future<OnlineProject> createProject(String name, {String? customerId, String? notes, String? siteId}) async =>
      OnlineProject.fromJson(_map(await _send('POST', '/projects', body: {
        'name': name,
        'customerId': ?customerId,
        'notes': ?notes,
        'siteId': ?siteId,
      })));

  /// Nur übergebene Felder ändern; [customerId]/[notes] als Funktion, damit
  /// auch „entfernen“ (`null`) möglich ist.
  Future<OnlineProject> updateProject(
    String id, {
    String? name,
    String? status,
    String? Function()? customerId,
    String? Function()? notes,
    String? Function()? siteId,
  }) async =>
      OnlineProject.fromJson(_map(await _send('PUT', '/projects/$id', body: {
        'name': ?name,
        'status': ?status,
        if (customerId != null) 'customerId': customerId(),
        if (notes != null) 'notes': notes(),
        if (siteId != null) 'siteId': siteId(),
      })));

  Future<OnlineProjectDetail> projectDetail(String id) async =>
      OnlineProjectDetail.fromJson(_map(await _send('GET', '/projects/$id')));

  /// Projekt eines Entwurfs setzen/entfernen ([projectId] `null`).
  Future<OnlineDocument> setDocumentProject(String id, {required int version, String? projectId}) async =>
      OnlineDocument.fromJson(_map(await _send('PUT', '/documents/$id/project', body: {'version': version, 'projectId': projectId})));

  // ---- KI-Agenten (C8) ------------------------------------------------------------

  /// Neues Agent-Token (nur aus einer App-Sitzung; Firmenmodul
  /// `aiAgents` muss aktiv sein). Das Token wird genau einmal geliefert.
  Future<({String id, String token})> createAgentToken(String label) async {
    final j = _map(await _send('POST', '/agent-tokens', body: {'label': label}));
    return (id: j['id'] as String, token: j['token'] as String);
  }

  Future<List<({String id, String label, DateTime createdAt, DateTime? lastUsedAt})>> agentTokens() async {
    final j = _map(await _send('GET', '/agent-tokens'));
    return [
      for (final t in j['tokens'] as List)
        (
          id: (t as Map<String, Object?>)['id'] as String,
          label: t['label'] as String,
          createdAt: DateTime.parse(t['createdAt'] as String),
          lastUsedAt: t['lastUsedAt'] == null ? null : DateTime.parse(t['lastUsedAt'] as String),
        ),
    ];
  }

  Future<void> revokeAgentToken(String id) => _send('DELETE', '/agent-tokens/$id');

  /// Freigabe-Anfragen irreversibler Agent-Aktionen.
  Future<List<({String id, String summary, String status, DateTime createdAt, int? resultStatus})>> approvals({
    String? status,
  }) async {
    final j = _map(await _send('GET', '/approvals', query: {'status': ?status}));
    return [
      for (final a in j['approvals'] as List)
        (
          id: (a as Map<String, Object?>)['id'] as String,
          summary: a['summary'] as String,
          status: a['status'] as String,
          createdAt: DateTime.parse(a['createdAt'] as String),
          resultStatus: a['resultStatus'] as int?,
        ),
    ];
  }

  /// Führt die angefragte Aktion mit der eigenen Sitzung aus (Server
  /// prüft dabei alles neu) und liefert dessen Antwort.
  Future<Object?> confirmApproval(String id) => _send('POST', '/approvals/$id/confirm');

  Future<void> rejectApproval(String id) => _send('POST', '/approvals/$id/reject');

  /// Roh-Aufruf für dünne Adapter (MCP): Server-JSON unverändert, Fehler
  /// wie gewohnt als [ApiException]/[ApiUnreachable].
  Future<Object?> request(String method, String path, {Object? body, Map<String, String>? query}) =>
      _send(method, path, body: body, query: query);

  // ---- Plattform-Verwaltung (Superadmin, SaaS-Betrieb) -------------------

  /// Eigene Anmeldung fürs Superadmin-Panel; setzt [token].
  Future<({String email, DateTime expiresAt})> platformLogin(String email, String password) async {
    final j = _map(await _send('POST', '/platform/login', body: {'email': email, 'password': password}));
    token = j['token'] as String;
    return (email: j['email'] as String, expiresAt: DateTime.parse(j['expiresAt'] as String));
  }

  Future<void> platformLogout() async {
    await _send('POST', '/platform/logout');
    token = null;
  }

  Future<List<PlatformCompanyInfo>> platformCompanies() async {
    final j = _map(await _send('GET', '/platform/companies'));
    return [for (final c in j['companies'] as List) PlatformCompanyInfo.fromJson(c as Map<String, Object?>)];
  }

  /// Ersetzt Tarif, „bezahlt bis“ und Notiz (jeweils `null` = leeren).
  Future<PlatformCompanyInfo> setPlatformBilling(String companyId, {String? plan, DateTime? paidUntil, String? note}) async =>
      PlatformCompanyInfo.fromJson(_map(await _send('PUT', '/platform/companies/$companyId/billing', body: {
        'plan': plan,
        'paidUntil': paidUntil == null
            ? null
            : '${paidUntil.year.toString().padLeft(4, '0')}-${paidUntil.month.toString().padLeft(2, '0')}-'
                '${paidUntil.day.toString().padLeft(2, '0')}',
        'note': note,
      })));

  Future<PlatformCompanyInfo> suspendCompany(String companyId, {String? reason}) async => PlatformCompanyInfo.fromJson(
      _map(await _send('POST', '/platform/companies/$companyId/suspend', body: {'reason': reason})));

  Future<PlatformCompanyInfo> resumeCompany(String companyId) async =>
      PlatformCompanyInfo.fromJson(_map(await _send('POST', '/platform/companies/$companyId/resume')));

  void close() => _http.close();
}

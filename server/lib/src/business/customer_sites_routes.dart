import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../util/responses.dart';
import 'models.dart';
import 'repository.dart';
import 'request_util.dart';

/// Standorte eines Kunden (Kay, 07.12.2026): Niederlassung, Filiale,
/// Mietobjekt, Baustelle oder Werk. Lesen mit `customers.read`, pflegen
/// mit `customers.write` — wie die Kundenstammdaten selbst. Ein benutzter
/// Standort wird beim Löschen archiviert (Antwort `archived: true`).
class CustomerSiteRoutes {
  CustomerSiteRoutes({required this.business, required this.auth});

  final BusinessRepository business;
  final SessionAuthenticator auth;
  static const _uuid = Uuid();

  void mount(Router router) {
    router.get('/customers/<customerId>/sites', _list);
    router.post('/customers/<customerId>/sites', _create);
    router.put('/customers/<customerId>/sites/<id>', _update);
    router.delete('/customers/<customerId>/sites/<id>', _delete);
    // Alle Standorte der Firma (Suche, Belegfilter).
    router.get('/sites', _listAll);
  }

  Future<Response> _list(Request request, String customerId) async {
    final check = await auth.requirePermission(request, 'customers.read');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    if (await business.findCustomer(companyId, customerId) == null) {
      return jsonError('Kunde nicht gefunden.', status: 404);
    }
    final sites = await business.listSites(companyId, customerId: customerId);
    return jsonOk({'sites': [for (final s in sites) s.toJson()]});
  }

  Future<Response> _listAll(Request request) async {
    final check = await auth.requirePermission(request, 'customers.read');
    if (check.error != null) return check.error!;
    final sites = await business.listSites(check.auth!.session.companyId);
    return jsonOk({'sites': [for (final s in sites) s.toJson()]});
  }

  ({CustomerSite? site, String? error}) _parse(
    Map<String, Object?> body, {
    required String id,
    required String companyId,
    required String customerId,
    required DateTime createdAt,
    CustomerSite? existing,
  }) {
    final name = trimmedOrNull(body['name']);
    if (name == null) return (site: null, error: 'name ist Pflicht.');
    String? kept(String key, String? old) => body.containsKey(key) ? trimmedOrNull(body[key]) : old;
    return (
      site: CustomerSite(
        id: id,
        companyId: companyId,
        customerId: customerId,
        name: name,
        reference: kept('reference', existing?.reference),
        street: kept('street', existing?.street),
        postalCode: kept('postalCode', existing?.postalCode),
        city: kept('city', existing?.city),
        countryCode: (kept('countryCode', existing?.countryCode) ?? 'DE').toUpperCase(),
        notes: kept('notes', existing?.notes),
        archived: body['archived'] as bool? ?? existing?.archived ?? false,
        createdAt: createdAt,
      ),
      error: null,
    );
  }

  Future<Response> _create(Request request, String customerId) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    if (await business.findCustomer(companyId, customerId) == null) {
      return jsonError('Kunde nicht gefunden.', status: 404);
    }
    final parsed = _parse(
      await readJsonBody(request),
      id: _uuid.v4(),
      companyId: companyId,
      customerId: customerId,
      createdAt: DateTime.now().toUtc(),
    );
    if (parsed.site == null) return jsonError(parsed.error!);
    await business.createSite(parsed.site!);
    await auth.audit(check.auth!, 'customerSite.create', 'customerSite', parsed.site!.id);
    return jsonOk(parsed.site!.toJson(), status: 201);
  }

  /// Fremde oder zu einem anderen Kunden gehörende IDs ergeben 404.
  Future<CustomerSite?> _own(String companyId, String customerId, String id) async {
    final site = await business.findSite(companyId, id);
    return site?.customerId == customerId ? site : null;
  }

  Future<Response> _update(Request request, String customerId, String id) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    final existing = await _own(companyId, customerId, id);
    if (existing == null) return jsonError('Standort nicht gefunden.', status: 404);
    final parsed = _parse(
      await readJsonBody(request),
      id: id,
      companyId: companyId,
      customerId: customerId,
      createdAt: existing.createdAt,
      existing: existing,
    );
    if (parsed.site == null) return jsonError(parsed.error!);
    await business.updateSite(parsed.site!);
    await auth.audit(check.auth!, 'customerSite.update', 'customerSite', id);
    return jsonOk((await business.findSite(companyId, id))!.toJson());
  }

  Future<Response> _delete(Request request, String customerId, String id) async {
    final check = await auth.requirePermission(request, 'customers.write');
    if (check.error != null) return check.error!;
    final companyId = check.auth!.session.companyId;
    if (await _own(companyId, customerId, id) == null) return jsonError('Standort nicht gefunden.', status: 404);
    final deleted = await business.deleteOrArchiveSite(companyId, id);
    if (deleted == null) return jsonError('Standort nicht gefunden.', status: 404);
    await auth.audit(check.auth!, deleted ? 'customerSite.delete' : 'customerSite.archive', 'customerSite', id);
    return jsonOk({'deleted': deleted, 'archived': !deleted});
  }
}

import 'package:flutter/material.dart';
import 'package:werkkern_client/werkkern_client.dart';

import '../../../domain/services/online_session.dart';
import '../../widgets/customer_contacts.dart';
import '../../widgets/customer_hourly_rates.dart';
import '../../widgets/customer_sites.dart';
import '../../widgets/site_overview.dart';
import 'online_document_screen.dart';

/// Kunden der Online-Firma — Liste mit Suche und Detailansicht
/// (Kontaktpersonen, Anrufen); Anlegen/Bearbeiten nur mit `customers.write`.
class OnlineCustomersScreen extends StatefulWidget {
  const OnlineCustomersScreen({super.key, required this.session});
  final OnlineSession session;

  @override
  State<OnlineCustomersScreen> createState() => _OnlineCustomersScreenState();
}

class _OnlineCustomersScreenState extends State<OnlineCustomersScreen> {
  late Future<List<OnlineCustomer>> _future;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<OnlineCustomer>> _load() => widget.session.client.customers(query: _query);

  void _reload() => setState(() {
        _future = _load();
      });

  static CustomerFormResult _form(OnlineCustomer c) => CustomerFormResult(
        name: c.name,
        address: c.address,
        email: c.email,
        invoiceEmail: c.invoiceEmail,
        phone: c.phone,
        vatId: c.vatId,
        notes: c.notes,
        contacts: [
          for (final x in c.contacts)
            ContactData(id: x.id, name: x.name, role: x.role, email: x.email, phone: x.phone, siteId: x.siteId),
        ],
        street: c.street,
        postalCode: c.postalCode,
        city: c.city,
        countryCode: c.countryCode,
        leitwegId: c.leitwegId,
        eInvoiceFormat: c.eInvoiceFormat,
        paymentTermId: c.paymentTermId,
        skontoMode: c.skontoMode,
        skontoPercent: c.skontoPercent,
        skontoDays: c.skontoDays,
        billingRecipient: c.billingRecipient,
        billingStreet: c.billingStreet,
        billingPostalCode: c.billingPostalCode,
        billingCity: c.billingCity,
        billingCountryCode: c.billingCountryCode,
      );

  static SiteData _site(OnlineSite s) => SiteData(
        id: s.id,
        name: s.name,
        reference: s.reference,
        street: s.street,
        postalCode: s.postalCode,
        city: s.city,
        countryCode: s.countryCode,
        notes: s.notes,
        archived: s.archived,
      );

  static OnlineSite _onlineSite(SiteData s) => OnlineSite(
        id: s.id,
        name: s.name,
        reference: s.reference,
        street: s.street,
        postalCode: s.postalCode,
        city: s.city,
        countryCode: s.countryCode,
        notes: s.notes,
        archived: s.archived,
      );

  static OnlineCustomer _customer(String id, CustomerFormResult r) => OnlineCustomer(
        id: id,
        name: r.name,
        address: r.address,
        email: r.email,
        phone: r.phone,
        vatId: r.vatId,
        notes: r.notes,
        invoiceEmail: r.invoiceEmail,
        contacts: [
          for (final x in r.contacts)
            OnlineContact(id: x.id, name: x.name, role: x.role, email: x.email, phone: x.phone, siteId: x.siteId),
        ],
        street: r.street,
        postalCode: r.postalCode,
        city: r.city,
        countryCode: r.countryCode,
        leitwegId: r.leitwegId,
        eInvoiceFormat: r.eInvoiceFormat,
        paymentTermId: r.paymentTermId,
        skontoMode: r.skontoMode,
        skontoPercent: r.skontoPercent,
        skontoDays: r.skontoDays,
        billingRecipient: r.billingRecipient,
        billingStreet: r.billingStreet,
        billingPostalCode: r.billingPostalCode,
        billingCity: r.billingCity,
        billingCountryCode: r.billingCountryCode,
      );

  /// Formular öffnen und speichern; liefert den gespeicherten Stand.
  Future<OnlineCustomer?> _save([OnlineCustomer? existing]) async {
    // A2-Nachtrag: Zahlungsbedingungen der Firma fürs Formular.
    var terms = const <({String id, String label})>[];
    try {
      terms = [for (final t in await widget.session.client.paymentTerms()) (id: t.id, label: t.label)];
    } on Exception {
      // Ohne Liste bleibt der Abschnitt verborgen.
    }
    if (!mounted) return null;
    final result = await showDialog<CustomerFormResult>(
      context: context,
      builder: (_) => CustomerFormDialog(
        existing: existing == null ? null : _form(existing),
        nameKey: const Key('online-customer-name'),
        paymentTerms: terms,
        sites: [for (final s in existing?.sites ?? const <OnlineSite>[]) _site(s)],
      ),
    );
    if (result == null || !mounted) return null;
    try {
      final saved = existing == null
          ? await widget.session.client.createCustomer(_customer('', result))
          : await widget.session.client.updateCustomer(_customer(existing.id, result));
      _reload();
      return saved;
    } on Exception catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeOnlineError(e))));
      return null;
    }
  }

  Future<SiteData?> _saveSite(OnlineCustomer customer, SiteData site) async {
    try {
      return _site(await widget.session.client.saveSite(customer.id, _onlineSite(site)));
    } on Exception catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeOnlineError(e))));
      return null;
    }
  }

  Future<bool?> _deleteSite(OnlineCustomer customer, SiteData site) async {
    try {
      return await widget.session.client.deleteSite(customer.id, site.id!);
    } on Exception catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeOnlineError(e))));
      return null;
    }
  }

  /// Standortübersicht (Kay, 07.12.2026): Belege über den Standortfilter
  /// des Servers, Projekte mit diesem Standort, Ansprechpartner vor Ort.
  Future<SiteData?> _openSite(OnlineCustomer customer, SiteData site) async {
    var latest = site;
    final session = widget.session;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SiteOverviewPage(
          site: site,
          onEdit: session.can('customers.write')
              ? (data) async {
                  final saved = await _saveSite(customer, data);
                  if (saved != null) latest = saved;
                  return saved;
                }
              : null,
          load: () async {
            final documents = session.can('invoices.read')
                ? await session.client.documents(siteId: site.id)
                : const <OnlineDocument>[];
            var projects = const <OnlineProject>[];
            if (session.can('projects.read') && session.modules.contains('projects')) {
              try {
                projects = await session.client.projects(includeArchived: true);
              } on Exception {
                // Ohne Projekte bleibt der Abschnitt leer.
              }
            }
            return SiteOverviewData(
              documents: [
                for (final d in documents)
                  SiteDocumentRow(
                    id: d.id,
                    kind: d.kind,
                    kindLabel: d.isCancellation ? 'Storno' : onlineDocumentKindLabels[d.kind] ?? d.kind,
                    number: d.number,
                    date: d.issueDate,
                    grossCents: d.grossCents ?? 0,
                    isDraft: d.isDraft,
                  ),
              ],
              projects: [for (final p in projects) if (p.siteId == site.id) '${p.displayNumber} · ${p.name}'],
              contacts: [
                for (final c in customer.contacts)
                  if (c.siteId == site.id) [c.name, ?c.phone].join(', '),
              ],
            );
          },
          onOpenDocument: (row) => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => OnlineDocumentScreen(session: session, documentId: row.id)),
          ),
        ),
      ),
    );
    return latest;
  }

  /// A5/C15-Nachtrag: eigene Stundensätze je Rolle — nur mit Modul
  /// Zeiterfassung und Leserecht auf die Rollen (wie der Server prüft).
  Future<List<HourlyRateRow>> _hourlyRates(String customerId) async {
    final session = widget.session;
    if (!session.modules.contains('timeTracking') ||
        !(session.isAdmin || session.can('timeTracking.read') || session.can('timeTracking.write'))) {
      return const [];
    }
    try {
      final roles = await session.client.staffRoles();
      if (roles.isEmpty) return const [];
      final rates = await session.client.customerHourlyRates(customerId);
      return hourlyRateRows([for (final r in roles) (id: r.id, name: r.name, billingCents: r.hourlyBillingCents)], rates);
    } on Exception {
      return const [];
    }
  }

  Future<List<HourlyRateRow>?> _saveHourlyRates(String customerId, Map<String, int?> rates) async {
    try {
      for (final e in rates.entries) {
        await widget.session.client.setCustomerHourlyRate(customerId, e.key, e.value);
      }
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Stundensätze nicht gespeichert: $e')));
      }
      return null;
    }
    return _hourlyRates(customerId);
  }

  Future<void> _open(OnlineCustomer customer) async {
    var current = customer;
    final canWrite = widget.session.can('customers.write');
    final hourlyRates = await _hourlyRates(customer.id);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CustomerDetailPage(
          customer: _form(customer),
          sites: [for (final s in customer.sites) _site(s)],
          onEdit: canWrite
              ? (_) async {
                  // Standorte können sich seit dem Öffnen geändert haben.
                  try {
                    current = await widget.session.client.customer(current.id);
                  } on Exception {
                    // Mit dem bekannten Stand weiter.
                  }
                  final saved = await _save(current);
                  if (saved == null) return null;
                  current = saved;
                  return _form(saved);
                }
              : null,
          onSaveSite: canWrite ? (site) => _saveSite(current, site) : null,
          onDeleteSite: canWrite ? (site) => _deleteSite(current, site) : null,
          onOpenSite: (site) => _openSite(current, site),
          hourlyRates: hourlyRates,
          // Pflegen nur der Admin — wie die Rollensätze selbst.
          onSaveHourlyRates: widget.session.isAdmin ? (rates) => _saveHourlyRates(customer.id, rates) : null,
        ),
      ),
    );
    _reload();
  }

  /// Anschrift; bei einer Suche über einen Standort dessen Name.
  Widget? _subtitle(OnlineCustomer c) {
    final q = _query.toLowerCase();
    final hit = q.isEmpty
        ? null
        : c.sites
            .where((s) => [s.name, s.reference, s.street, s.postalCode, s.city]
                .any((v) => v != null && v.toLowerCase().contains(q)))
            .firstOrNull;
    final lines = [?c.address, if (hit != null) 'Standort: ${hit.name}'];
    return lines.isEmpty ? null : Text(lines.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = widget.session.can('customers.write');
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Kunden suchen (auch Standort/Anschrift)',
              ),
              onSubmitted: (value) {
                _query = value.trim();
                _reload();
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<OnlineCustomer>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) return Center(child: Text(describeOnlineError(snapshot.error!)));
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final customers = snapshot.data!;
                if (customers.isEmpty) {
                  return Center(child: Text(_query.isEmpty ? 'Noch keine Kunden angelegt.' : 'Keine Kunden gefunden.'));
                }
                return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                    itemCount: customers.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final c = customers[index];
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.person_outline),
                          title: Text(c.name),
                          subtitle: _subtitle(c),
                          trailing: c.phone == null
                              ? const Icon(Icons.chevron_right)
                              : IconButton(
                                  tooltip: '${c.name} anrufen',
                                  icon: const Icon(Icons.call),
                                  onPressed: () => callPhone(context, c.phone!),
                                ),
                          onTap: () => _open(c),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'online-customers-fab',
              onPressed: _save,
              icon: const Icon(Icons.add),
              label: const Text('Kunde anlegen'),
            )
          : null,
    );
  }
}

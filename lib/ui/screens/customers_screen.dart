import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:werkkern_core/werkkern_core.dart' show siteMatches;

import '../../data/database/database.dart';
import '../../data/database/tables.dart' show InvoiceStatus;
import '../../data/repositories/customer_repository.dart';
import '../../data/repositories/payment_term_repository.dart';
import '../../data/repositories/staff_role_repository.dart';
import '../../domain/services/active_company_service.dart';
import '../widgets/customer_contacts.dart';
import '../../data/repositories/invoice_repository.dart';
import '../../data/repositories/project_repository.dart';
import '../widgets/customer_hourly_rates.dart';
import '../widgets/customer_sites.dart';
import '../widgets/site_overview.dart';
import 'invoice_editor_screen.dart';
import 'invoices_screen.dart' show DocumentLabels;

/// Kundenliste der aktiven Firma (A1) — Liste → Detailansicht → Formular,
/// mobil-tauglich statt Desktop-Dreispaltenlayout. Seit Kay 2026-11-09:
/// mehrere Kontaktpersonen, Rechnungs-E-Mail und Anrufen per Tippen auf
/// die Telefonnummer.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  late Future<List<Customer>> _future;

  /// Standorte je Kunde für Suche und Anzeige (Kay, 07.12.2026).
  Map<String, List<CustomerSite>> _sitesByCustomer = const {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Customer>> _load() async {
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final siteRepository = context.read<CustomerSiteRepository>();
    final customers = await context.read<CustomerRepository>().listForCompany(companyId);
    final grouped = <String, List<CustomerSite>>{};
    for (final site in await siteRepository.listForCompany(companyId)) {
      (grouped[site.customerId] ??= []).add(site);
    }
    _sitesByCustomer = grouped;
    return customers;
  }

  /// Treffer über einen Standort (Name, Nummer, Anschrift), sonst `null`.
  CustomerSite? _siteHit(Customer customer) => _query.isEmpty
      ? null
      : (_sitesByCustomer[customer.id] ?? const <CustomerSite>[])
          .where((s) => siteMatches(_query,
              name: s.name, reference: s.reference, street: s.street, postalCode: s.postalCode, city: s.city))
          .firstOrNull;

  bool _matches(Customer customer) {
    final q = _query.toLowerCase();
    return q.isEmpty ||
        customer.name.toLowerCase().contains(q) ||
        (customer.address ?? '').toLowerCase().contains(q) ||
        _siteHit(customer) != null;
  }

  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _create() async {
    final terms = await _terms();
    if (!mounted) return;
    final result = await showDialog<CustomerFormResult>(
      context: context,
      builder: (context) => CustomerFormDialog(paymentTerms: terms),
    );
    if (result == null || !mounted) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final contactRepository = context.read<CustomerContactRepository>();
    final customerRepository = context.read<CustomerRepository>();
    final customer = await customerRepository.create(
          companyId: companyId,
          name: result.name,
          address: result.address,
          email: result.email,
          phone: result.phone,
          vatId: result.vatId,
          notes: result.notes,
          invoiceEmail: result.invoiceEmail,
          street: result.street,
          postalCode: result.postalCode,
          city: result.city,
          countryCode: result.countryCode,
          leitwegId: result.leitwegId,
          eInvoiceFormat: result.eInvoiceFormat,
          paymentTermId: result.paymentTermId,
          skontoMode: result.skontoMode,
          skontoPercent: result.skontoPercent,
          skontoDays: result.skontoDays,
        );
    await customerRepository.update(companyId: companyId, customer: _withBilling(customer, result));
    await contactRepository.replaceForCustomer(
      companyId: companyId,
      customerId: customer.id,
      contacts: [for (final c in result.contacts) _input(c)],
    );
    _reload();
  }

  static ContactInput _input(ContactData c) =>
      (id: c.id, name: c.name, role: c.role, email: c.email, phone: c.phone, siteId: c.siteId);

  static ContactData _data(CustomerContact c) =>
      ContactData(id: c.id, name: c.name, role: c.role, email: c.email, phone: c.phone, siteId: c.siteId);

  static SiteData _site(CustomerSite s) => SiteData(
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

  /// Rechnungsanschrift (Kay, 07.12.2026) aus dem Formular übernehmen.
  static Customer _withBilling(Customer customer, CustomerFormResult r) => customer.copyWith(
        billingRecipient: Value(r.billingRecipient),
        billingStreet: Value(r.billingStreet),
        billingPostalCode: Value(r.billingPostalCode),
        billingCity: Value(r.billingCity),
        billingCountryCode: Value(r.billingCountryCode),
      );

  Future<List<SiteData>> _sites(Customer customer) async => [
        for (final s in await context
            .read<CustomerSiteRepository>()
            .listForCustomer(companyId: customer.companyId, customerId: customer.id))
          _site(s),
      ];

  Future<SiteData?> _saveSite(Customer customer, SiteData data) async {
    final repository = context.read<CustomerSiteRepository>();
    final companyId = customer.companyId;
    if (data.id == null) {
      return _site(await repository.create(
        companyId: companyId,
        customerId: customer.id,
        name: data.name,
        reference: data.reference,
        street: data.street,
        postalCode: data.postalCode,
        city: data.city,
        countryCode: data.countryCode,
        notes: data.notes,
      ));
    }
    final existing = await repository.findById(companyId: companyId, id: data.id!);
    if (existing == null) return null;
    await repository.update(
      companyId: companyId,
      site: existing.copyWith(
        name: data.name,
        reference: Value(data.reference),
        street: Value(data.street),
        postalCode: Value(data.postalCode),
        city: Value(data.city),
        countryCode: data.countryCode,
        notes: Value(data.notes),
        archived: data.archived,
      ),
    );
    final saved = await repository.findById(companyId: companyId, id: data.id!);
    return saved == null ? null : _site(saved);
  }

  Future<CustomerFormResult> _formData(Customer customer) async {
    final contacts = await context
        .read<CustomerContactRepository>()
        .listForCustomer(companyId: customer.companyId, customerId: customer.id);
    return CustomerFormResult(
      name: customer.name,
      address: customer.address,
      email: customer.email,
      invoiceEmail: customer.invoiceEmail,
      phone: customer.phone,
      vatId: customer.vatId,
      notes: customer.notes,
      contacts: [for (final c in contacts) _data(c)],
      street: customer.street,
      postalCode: customer.postalCode,
      city: customer.city,
      countryCode: customer.countryCode,
      leitwegId: customer.leitwegId,
      eInvoiceFormat: customer.eInvoiceFormat,
      paymentTermId: customer.paymentTermId,
      skontoMode: customer.skontoMode,
      skontoPercent: customer.skontoPercent,
      skontoDays: customer.skontoDays,
      billingRecipient: customer.billingRecipient,
      billingStreet: customer.billingStreet,
      billingPostalCode: customer.billingPostalCode,
      billingCity: customer.billingCity,
      billingCountryCode: customer.billingCountryCode,
    );
  }

  /// Speichert das Formular; liefert den neuen Stand für die Detailansicht.
  Future<CustomerFormResult?> _edit(Customer customer, CustomerFormResult current) async {
    final terms = await _terms();
    final sites = await _sites(customer);
    if (!mounted) return null;
    final result = await showDialog<CustomerFormResult>(
      context: context,
      builder: (context) => CustomerFormDialog(existing: current, paymentTerms: terms, sites: sites),
    );
    if (result == null || !mounted) return null;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final contactRepository = context.read<CustomerContactRepository>();
    final customerRepository = context.read<CustomerRepository>();
    final latest = await customerRepository.findById(companyId: companyId, id: customer.id) ?? customer;
    await customerRepository.update(
      companyId: companyId,
      customer: _withBilling(latest, result).copyWith(
        name: result.name,
        address: Value(result.address),
        email: Value(result.email),
        phone: Value(result.phone),
        vatId: Value(result.vatId),
        notes: Value(result.notes),
        invoiceEmail: Value(result.invoiceEmail),
        street: Value(result.street),
        postalCode: Value(result.postalCode),
        city: Value(result.city),
        countryCode: result.countryCode,
        leitwegId: Value(result.leitwegId),
        eInvoiceFormat: result.eInvoiceFormat,
        paymentTermId: Value(result.paymentTermId),
        skontoMode: result.skontoMode,
        skontoPercent: Value(result.skontoPercent),
        skontoDays: Value(result.skontoDays),
      ),
    );
    final contacts = await contactRepository.replaceForCustomer(
      companyId: companyId,
      customerId: customer.id,
      contacts: [for (final c in result.contacts) _input(c)],
    );
    _reload();
    return CustomerFormResult(
      name: result.name,
      address: result.address,
      email: result.email,
      invoiceEmail: result.invoiceEmail,
      phone: result.phone,
      vatId: result.vatId,
      notes: result.notes,
      contacts: [for (final c in contacts) _data(c)],
      street: result.street,
      postalCode: result.postalCode,
      city: result.city,
      countryCode: result.countryCode,
      leitwegId: result.leitwegId,
      eInvoiceFormat: result.eInvoiceFormat,
      paymentTermId: result.paymentTermId,
      skontoMode: result.skontoMode,
      skontoPercent: result.skontoPercent,
      skontoDays: result.skontoDays,
      billingRecipient: result.billingRecipient,
      billingStreet: result.billingStreet,
      billingPostalCode: result.billingPostalCode,
      billingCity: result.billingCity,
      billingCountryCode: result.billingCountryCode,
    );
  }

  /// Standortübersicht mit Belegen, Projekten und Umsatz (Kay, 07.12.2026).
  Future<SiteData?> _openSite(Customer customer, SiteData site) async {
    var latest = site;
    final invoiceRepo = context.read<InvoiceRepository>();
    final projectRepo = context.read<ProjectRepository>();
    final contactRepo = context.read<CustomerContactRepository>();
    final companyId = customer.companyId;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SiteOverviewPage(
          site: site,
          onEdit: (data) async {
            final saved = await _saveSite(customer, data);
            if (saved != null) latest = saved;
            return saved;
          },
          load: () async {
            final documents = await invoiceRepo.listForSite(companyId: companyId, siteId: site.id!);
            final rows = [
              for (final d in documents)
                SiteDocumentRow(
                  id: d.id,
                  kind: d.kind.name,
                  kindLabel: d.isCancellation ? 'Storno' : DocumentLabels.title(d.kind),
                  number: d.invoiceNumber,
                  date: d.issueDate,
                  grossCents: (await invoiceRepo.totalsFor(d.id)).totalGross.cents,
                  isDraft: d.status == InvoiceStatus.draft,
                ),
            ];
            final projects = [
              for (final p in await projectRepo.listForCompany(companyId))
                if (p.siteId == site.id) p.name,
            ];
            final contacts = [
              for (final c in await contactRepo.listForCustomer(companyId: companyId, customerId: customer.id))
                if (c.siteId == site.id) [c.name, ?c.phone].join(', '),
            ];
            return SiteOverviewData(documents: rows, projects: projects, contacts: contacts);
          },
          onOpenDocument: (row) async {
            final invoice = await invoiceRepo.findById(companyId: companyId, id: row.id);
            if (invoice == null || !mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => InvoiceEditorScreen(customer: customer, invoice: invoice, kind: invoice.kind),
              ),
            );
          },
        ),
      ),
    );
    return latest;
  }

  /// A2-Nachtrag: Zahlungsbedingungen der Firma für das Formular.
  Future<List<({String id, String label})>> _terms() async {
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final terms = await context.read<PaymentTermRepository>().listForCompany(companyId);
    return [for (final t in terms) (id: t.id, label: t.label)];
  }

  /// A5/C15-Nachtrag: eigene Stundensätze je Rolle (leer ohne Rollen).
  Future<List<HourlyRateRow>> _hourlyRates(Customer customer) async {
    final roles = await context.read<StaffRoleRepository>().listForCompany(customer.companyId);
    if (roles.isEmpty || !mounted) return const [];
    final rates = await context
        .read<CustomerHourlyRateRepository>()
        .ratesFor(companyId: customer.companyId, customerId: customer.id);
    return hourlyRateRows([for (final r in roles) (id: r.id, name: r.name, billingCents: r.hourlyBillingRateCents)], rates);
  }

  Future<List<HourlyRateRow>?> _saveHourlyRates(Customer customer, Map<String, int?> rates) async {
    final repository = context.read<CustomerHourlyRateRepository>();
    for (final e in rates.entries) {
      await repository.setRate(
        companyId: customer.companyId,
        customerId: customer.id,
        staffRoleId: e.key,
        billingRateCents: e.value,
      );
    }
    return mounted ? _hourlyRates(customer) : null;
  }

  Future<void> _open(Customer customer) async {
    final data = await _formData(customer);
    final sites = await _sites(customer);
    final hourlyRates = await _hourlyRates(customer);
    if (!mounted) return;
    final siteRepository = context.read<CustomerSiteRepository>();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CustomerDetailPage(
          customer: data,
          onEdit: (current) => _edit(customer, current),
          sites: sites,
          onSaveSite: (site) => _saveSite(customer, site),
          onDeleteSite: (site) => siteRepository.deleteOrArchive(companyId: customer.companyId, id: site.id!),
          onOpenSite: (site) => _openSite(customer, site),
          hourlyRates: hourlyRates,
          onSaveHourlyRates: (rates) => _saveHourlyRates(customer, rates),
        ),
      ),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FutureBuilder<List<Customer>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final all = snapshot.data!;
          if (all.isEmpty) {
            return const Center(child: Text('Noch keine Kunden angelegt.'));
          }
          final customers = [for (final c in all) if (_matches(c)) c];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: TextField(
                  key: const Key('customer-search'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Kunden suchen (auch Standort/Anschrift)',
                  ),
                  onChanged: (value) => setState(() => _query = value.trim()),
                ),
              ),
              Expanded(
                child: customers.isEmpty
                    ? const Center(child: Text('Keine Kunden gefunden.'))
                    : _list(customers),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'customers-fab',
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Kunde anlegen'),
      ),
    );
  }

  Widget _list(List<Customer> customers) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: customers.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final customer = customers[index];
              final hit = _siteHit(customer);
              final subtitle = [?customer.address, if (hit != null) 'Standort: ${hit.name}'];
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(customer.name),
                  subtitle: subtitle.isEmpty ? null : Text(subtitle.join('\n')),
                  trailing: customer.phone == null
                      ? const Icon(Icons.chevron_right)
                      : IconButton(
                          tooltip: '${customer.name} anrufen',
                          icon: const Icon(Icons.call),
                          onPressed: () => callPhone(context, customer.phone!),
                        ),
                  onTap: () => _open(customer),
                ),
              );
            },
          );
}

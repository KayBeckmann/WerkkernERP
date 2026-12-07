import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show EInvoiceFormat, billingAddressFromFields, parsePostalAddress;
import 'package:url_launcher/url_launcher.dart';

import 'customer_hourly_rates.dart';
import 'customer_sites.dart';
import 'section_label.dart';

/// Kontaktperson als reine Anzeige-/Eingabedaten — gemeinsam für den
/// Offline-Modus (Drift) und den Online-Modus (Server). Kay 2026-11-09:
/// mehrere Kontaktpersonen je Kunde, z. B. Max → Betriebstechniker,
/// Erika → Buchhaltung.
class ContactData {
  const ContactData({this.id, required this.name, this.role, this.email, this.phone, this.siteId});

  /// `null` = neu, noch nicht gespeichert.
  final String? id;
  final String name;

  /// Funktion beim Kunden, z. B. „Buchhaltung“.
  final String? role;
  final String? email;
  final String? phone;

  /// Ansprechpartner vor Ort an diesem Standort; `null` = ganzer Kunde.
  final String? siteId;

  /// „Max (Betriebstechniker)“
  String get label => role == null ? name : '$name ($role)';
}

/// Kundenstammdaten aus dem Formular bzw. für die Detailansicht.
class CustomerFormResult {
  const CustomerFormResult({
    required this.name,
    this.address,
    this.email,
    this.invoiceEmail,
    this.phone,
    this.vatId,
    this.notes,
    this.contacts = const [],
    this.street,
    this.postalCode,
    this.city,
    this.countryCode = 'DE',
    this.leitwegId,
    this.eInvoiceFormat = 'zugferd',
    this.paymentTermId,
    this.skontoMode = 'company',
    this.skontoPercent,
    this.skontoDays,
    this.billingRecipient,
    this.billingStreet,
    this.billingPostalCode,
    this.billingCity,
    this.billingCountryCode,
  });
  final String name;

  /// Abweichende Rechnungsanschrift (Kay, 07.12.2026); gilt erst mit
  /// Straße, PLZ und Ort.
  final String? billingRecipient;
  final String? billingStreet;
  final String? billingPostalCode;
  final String? billingCity;
  final String? billingCountryCode;

  /// Mehrzeilig, `null` ohne (vollständige) Rechnungsanschrift.
  String? get billingAddressDisplay => billingAddressFromFields(
        recipient: billingRecipient,
        street: billingStreet,
        postalCode: billingPostalCode,
        city: billingCity,
        countryCode: billingCountryCode,
      )?.display;

  /// A2-Nachtrag: abweichende Zahlungsbedingung (`null` = Firmenstandard)
  /// und Skonto (`company`/`none`/`custom`).
  final String? paymentTermId;
  final String skontoMode;
  final double? skontoPercent;
  final int? skontoDays;
  final String? address;

  /// C15 E-Rechnung: strukturierte Anschrift (BG-8), Leitweg-ID (BT-10)
  /// und das Format (`zugferd`/`xrechnung`), das dieser Kunde erhält.
  final String? street;
  final String? postalCode;
  final String? city;
  final String countryCode;
  final String? leitwegId;
  final String eInvoiceFormat;

  /// Allgemeine E-Mail des Kunden — letzter Fallback beim Versand.
  final String? email;

  /// Vorrangige Adresse für Rechnungen, Gutschriften, Proforma und Mahnungen.
  final String? invoiceEmail;
  final String? phone;
  final String? vatId;
  final String? notes;
  final List<ContactData> contacts;
}

/// Startet den Telefon-Wähler; in Tests ersetzbar.
Future<bool> Function(Uri uri) phoneLauncher = launchUrl;

/// Ruft [number] an (Android: Wähler mit vorausgefüllter Nummer).
Future<void> callPhone(BuildContext context, String number) async {
  final digits = number.replaceAll(RegExp(r'[^0-9+]'), '');
  var started = false;
  if (digits.isNotEmpty) {
    try {
      started = await phoneLauncher(Uri(scheme: 'tel', path: digits));
    } on Exception {
      started = false;
    }
  }
  if (!started && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Anruf an $number konnte nicht gestartet werden.')));
  }
}

String? _trimmedOrNull(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

/// Formular für Kunde inkl. Rechnungs-E-Mail und Kontaktpersonen —
/// offline und online gleich.
class CustomerFormDialog extends StatefulWidget {
  const CustomerFormDialog({
    super.key,
    this.existing,
    this.nameKey,
    this.paymentTerms = const [],
    this.sites = const [],
  });

  /// Standorte des Kunden für die Zuordnung der Kontaktpersonen.
  final List<SiteData> sites;

  /// A2-Nachtrag: Zahlungsbedingungen der Firma (leer = Abschnitt verborgen).
  final List<({String id, String label})> paymentTerms;

  /// `null` = neuer Kunde.
  final CustomerFormResult? existing;

  /// Optionaler Key des Namensfelds (bestehende Tests).
  final Key? nameKey;

  @override
  State<CustomerFormDialog> createState() => _CustomerFormDialogState();
}

class _CustomerFormDialogState extends State<CustomerFormDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _address = TextEditingController(text: widget.existing?.address);
  late final _email = TextEditingController(text: widget.existing?.email);
  late final _invoiceEmail = TextEditingController(text: widget.existing?.invoiceEmail);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _vatId = TextEditingController(text: widget.existing?.vatId);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late final _street = TextEditingController(text: widget.existing?.street);
  late final _postalCode = TextEditingController(text: widget.existing?.postalCode);
  late final _city = TextEditingController(text: widget.existing?.city);
  late final _countryCode = TextEditingController(text: widget.existing?.countryCode ?? 'DE');
  late final _leitwegId = TextEditingController(text: widget.existing?.leitwegId);
  late String _eInvoiceFormat = widget.existing?.eInvoiceFormat ?? 'zugferd';
  late String? _paymentTermId =
      widget.paymentTerms.any((t) => t.id == widget.existing?.paymentTermId) ? widget.existing?.paymentTermId : null;
  late String _skontoMode = widget.existing?.skontoMode ?? 'company';
  late final _skontoPercent = TextEditingController(
    text: widget.existing?.skontoPercent == null ? '' : widget.existing!.skontoPercent.toString().replaceAll('.', ','),
  );
  late final _skontoDays = TextEditingController(text: widget.existing?.skontoDays?.toString() ?? '');
  late final List<ContactData> _contacts = [...?widget.existing?.contacts];
  late bool _hasBilling = widget.existing?.billingStreet != null ||
      widget.existing?.billingPostalCode != null ||
      widget.existing?.billingCity != null ||
      widget.existing?.billingRecipient != null;
  late final _billingRecipient = TextEditingController(text: widget.existing?.billingRecipient);
  late final _billingStreet = TextEditingController(text: widget.existing?.billingStreet);
  late final _billingPostalCode = TextEditingController(text: widget.existing?.billingPostalCode);
  late final _billingCity = TextEditingController(text: widget.existing?.billingCity);
  late final _billingCountryCode = TextEditingController(text: widget.existing?.billingCountryCode ?? 'DE');
  String? _billingError;
  String? _error;
  String? _skontoError;

  bool get _isEdit => widget.existing != null;

  @override
  void dispose() {
    for (final c in [
      _name, _address, _email, _invoiceEmail, _phone, _vatId, _notes, _street, _postalCode, _city, _countryCode, //
      _leitwegId, _skontoPercent, _skontoDays, _billingRecipient, _billingStreet, _billingPostalCode, _billingCity,
      _billingCountryCode,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _editContact([int? index]) async {
    final result = await showDialog<ContactData>(
      context: context,
      builder: (_) => ContactFormDialog(existing: index == null ? null : _contacts[index], sites: widget.sites),
    );
    if (result == null || !mounted) return;
    setState(() => index == null ? _contacts.add(result) : _contacts[index] = result);
  }

  void _submit() {
    if (_name.text.trim().isEmpty) return;
    final invoiceEmail = _trimmedOrNull(_invoiceEmail);
    if (invoiceEmail != null && !invoiceEmail.contains('@')) {
      setState(() => _error = 'Die Rechnungs-E-Mail ist keine E-Mail-Adresse.');
      return;
    }
    final skontoPercent = double.tryParse(_skontoPercent.text.trim().replaceAll(',', '.'));
    final skontoDays = int.tryParse(_skontoDays.text.trim());
    if (_skontoMode == 'custom' &&
        (skontoPercent == null || skontoPercent <= 0 || skontoPercent >= 100 || skontoDays == null || skontoDays < 0)) {
      setState(() => _skontoError = 'Eigenes Skonto braucht Prozentsatz (0–100) und Frist in Tagen.');
      return;
    }
    if (_hasBilling &&
        billingAddressFromFields(
              street: _billingStreet.text,
              postalCode: _billingPostalCode.text,
              city: _billingCity.text,
            ) ==
            null) {
      setState(() => _billingError = 'Die Rechnungsanschrift braucht Straße, PLZ und Ort.');
      return;
    }
    Navigator.pop(
      context,
      CustomerFormResult(
        name: _name.text.trim(),
        address: _trimmedOrNull(_address),
        email: _trimmedOrNull(_email),
        invoiceEmail: invoiceEmail,
        phone: _trimmedOrNull(_phone),
        vatId: _trimmedOrNull(_vatId),
        notes: _trimmedOrNull(_notes),
        contacts: _contacts,
        street: _trimmedOrNull(_street),
        postalCode: _trimmedOrNull(_postalCode),
        city: _trimmedOrNull(_city),
        countryCode: (_trimmedOrNull(_countryCode) ?? 'DE').toUpperCase(),
        leitwegId: _trimmedOrNull(_leitwegId),
        eInvoiceFormat: _eInvoiceFormat,
        paymentTermId: _paymentTermId,
        skontoMode: _skontoMode,
        skontoPercent: _skontoMode == 'custom' ? skontoPercent : null,
        skontoDays: _skontoMode == 'custom' ? skontoDays : null,
        billingRecipient: _hasBilling ? _trimmedOrNull(_billingRecipient) : null,
        billingStreet: _hasBilling ? _trimmedOrNull(_billingStreet) : null,
        billingPostalCode: _hasBilling ? _trimmedOrNull(_billingPostalCode) : null,
        billingCity: _hasBilling ? _trimmedOrNull(_billingCity) : null,
        billingCountryCode: _hasBilling ? (_trimmedOrNull(_billingCountryCode) ?? 'DE').toUpperCase() : null,
      ),
    );
  }

  /// Freitext-Anschrift in die strukturierten Felder übernehmen (nur
  /// leere Felder) — spart das Abtippen bei Bestandskunden.
  void _splitAddress() {
    final parsed = parsePostalAddress(_address.text);
    setState(() {
      if (_street.text.trim().isEmpty && parsed.street != null) _street.text = parsed.street!;
      if (_postalCode.text.trim().isEmpty && parsed.postalCode != null) _postalCode.text = parsed.postalCode!;
      if (_city.text.trim().isEmpty && parsed.city != null) _city.text = parsed.city!;
      if (_countryCode.text.trim().isEmpty || _countryCode.text.trim() == 'DE') _countryCode.text = parsed.countryCode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEdit ? 'Kunde bearbeiten' : 'Neuer Kunde'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: widget.nameKey,
                controller: _name,
                autofocus: !_isEdit,
                decoration: const InputDecoration(labelText: 'Name *'),
              ),
              TextField(controller: _address, maxLines: 2, decoration: const InputDecoration(labelText: 'Anschrift')),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'E-Mail'),
              ),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Telefon'),
              ),
              TextField(
                controller: _invoiceEmail,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'Rechnungs-E-Mail',
                  helperText: 'Für Rechnungen und Mahnungen. Leer = Kontaktperson, sonst E-Mail des Kunden.',
                  helperMaxLines: 2,
                  errorText: _error,
                ),
              ),
              TextField(controller: _vatId, decoration: const InputDecoration(labelText: 'USt-IdNr.')),
              TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notizen')),
              const SizedBox(height: 8),
              const SectionLabel('Rechnungsanschrift'),
              SwitchListTile(
                key: const Key('customer-billing-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Abweichende Rechnungsanschrift'),
                subtitle: const Text(
                  'Rechnungen, Gutschriften und Mahnungen gehen dorthin, Angebote und Aufträge an die Anschrift oben.',
                ),
                value: _hasBilling,
                onChanged: (value) => setState(() {
                  _hasBilling = value;
                  _billingError = null;
                }),
              ),
              if (_hasBilling) ...[
                TextField(
                  key: const Key('customer-billing-recipient'),
                  controller: _billingRecipient,
                  maxLines: 2,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: 'Empfängerzeile',
                    hintText: 'z. B. Buchhaltung oder c/o Hausverwaltung …',
                    helperText: 'Steht unter dem Kundennamen. Leer = nur der Kundenname.',
                  ),
                ),
                TextField(
                  key: const Key('customer-billing-street'),
                  controller: _billingStreet,
                  decoration: InputDecoration(labelText: 'Straße und Hausnummer / Postfach', errorText: _billingError),
                ),
                Row(
                  children: [
                    SizedBox(
                      width: 110,
                      child: TextField(
                        key: const Key('customer-billing-postal-code'),
                        controller: _billingPostalCode,
                        decoration: const InputDecoration(labelText: 'PLZ'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('customer-billing-city'),
                        controller: _billingCity,
                        decoration: const InputDecoration(labelText: 'Ort'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 70,
                      child: TextField(
                        controller: _billingCountryCode,
                        maxLength: 2,
                        decoration: const InputDecoration(labelText: 'Land', counterText: ''),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              // C15 E-Rechnung: EN 16931 braucht Straße/PLZ/Ort/Land getrennt
              // (BG-8); der Freitext oben bleibt fürs PDF.
              const SectionLabel('E-Rechnung'),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _street,
                      decoration: const InputDecoration(labelText: 'Straße und Hausnummer'),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Aus der Anschrift übernehmen',
                    icon: const Icon(Icons.call_split),
                    onPressed: _splitAddress,
                  ),
                ],
              ),
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: TextField(controller: _postalCode, decoration: const InputDecoration(labelText: 'PLZ')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: _city, decoration: const InputDecoration(labelText: 'Ort'))),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 70,
                    child: TextField(
                      controller: _countryCode,
                      maxLength: 2,
                      decoration: const InputDecoration(labelText: 'Land', counterText: ''),
                    ),
                  ),
                ],
              ),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _eInvoiceFormat,
                decoration: const InputDecoration(labelText: 'E-Rechnungsformat'),
                items: [
                  for (final f in EInvoiceFormat.values) DropdownMenuItem(value: f.name, child: Text(f.label)),
                ],
                onChanged: (value) => setState(() => _eInvoiceFormat = value ?? 'zugferd'),
              ),
              TextField(
                controller: _leitwegId,
                decoration: const InputDecoration(
                  labelText: 'Leitweg-ID / Käuferreferenz',
                  helperText: 'Pflicht bei XRechnung (öffentliche Auftraggeber).',
                ),
              ),
              if (widget.paymentTerms.isNotEmpty) ...[
                const SizedBox(height: 8),
                const SectionLabel('Zahlung'),
                DropdownButtonFormField<String?>(
                  key: const Key('customer-payment-term'),
                  isExpanded: true,
                  initialValue: _paymentTermId,
                  decoration: const InputDecoration(labelText: 'Zahlungsbedingung'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Firmenstandard')),
                    for (final t in widget.paymentTerms) DropdownMenuItem(value: t.id, child: Text(t.label)),
                  ],
                  onChanged: (value) => setState(() => _paymentTermId = value),
                ),
                DropdownButtonFormField<String>(
                  key: const Key('customer-skonto-mode'),
                  isExpanded: true,
                  initialValue: _skontoMode,
                  decoration: InputDecoration(labelText: 'Skonto', errorText: _skontoError),
                  items: const [
                    DropdownMenuItem(value: 'company', child: Text('Vorgabe der Firma')),
                    DropdownMenuItem(value: 'none', child: Text('Kein Skonto')),
                    DropdownMenuItem(value: 'custom', child: Text('Eigenes Skonto')),
                  ],
                  onChanged: (value) => setState(() => _skontoMode = value ?? 'company'),
                ),
                if (_skontoMode == 'custom')
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('customer-skonto-percent'),
                          controller: _skontoPercent,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Skonto %'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          key: const Key('customer-skonto-days'),
                          controller: _skontoDays,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Frist (Tage)'),
                        ),
                      ),
                    ],
                  ),
              ],
              const SizedBox(height: 8),
              const SectionLabel('Kontaktpersonen'),
              for (final (index, contact) in _contacts.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.badge_outlined),
                  title: Text(contact.label),
                  subtitle: _contactDetails(contact, widget.sites),
                  onTap: () => _editContact(index),
                  trailing: IconButton(
                    tooltip: 'Kontaktperson entfernen',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _contacts.removeAt(index)),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _editContact,
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Kontaktperson hinzufügen'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: _submit, child: Text(_isEdit ? 'Speichern' : 'Anlegen')),
      ],
    );
  }
}

Widget? _contactDetails(ContactData contact, List<SiteData> sites) {
  final site = sites.where((s) => s.id == contact.siteId).firstOrNull;
  final details = [?contact.email, ?contact.phone, if (site != null) 'vor Ort: ${site.title}'];
  return details.isEmpty ? null : Text(details.join(' · '));
}

/// Eine Kontaktperson anlegen/bearbeiten.
class ContactFormDialog extends StatefulWidget {
  const ContactFormDialog({super.key, this.existing, this.sites = const []});
  final ContactData? existing;

  /// Standorte des Kunden; leer = keine Auswahl.
  final List<SiteData> sites;

  @override
  State<ContactFormDialog> createState() => _ContactFormDialogState();
}

class _ContactFormDialogState extends State<ContactFormDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _role = TextEditingController(text: widget.existing?.role);
  late final _email = TextEditingController(text: widget.existing?.email);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late String? _siteId =
      widget.sites.any((s) => s.id == widget.existing?.siteId) ? widget.existing?.siteId : null;
  String? _emailError;

  @override
  void dispose() {
    for (final c in [_name, _role, _email, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().isEmpty) return;
    final email = _trimmedOrNull(_email);
    if (email != null && !email.contains('@')) {
      setState(() => _emailError = 'Keine E-Mail-Adresse.');
      return;
    }
    Navigator.pop(
      context,
      ContactData(
        id: widget.existing?.id,
        name: _name.text.trim(),
        role: _trimmedOrNull(_role),
        email: email,
        phone: _trimmedOrNull(_phone),
        siteId: _siteId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Neue Kontaktperson' : 'Kontaktperson bearbeiten'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: widget.existing == null,
              decoration: const InputDecoration(labelText: 'Name der Kontaktperson *'),
            ),
            TextField(
              controller: _role,
              decoration: const InputDecoration(labelText: 'Funktion', hintText: 'z. B. Buchhaltung'),
            ),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: 'E-Mail der Kontaktperson', errorText: _emailError),
            ),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Telefon der Kontaktperson'),
            ),
            if (widget.sites.isNotEmpty)
              DropdownButtonFormField<String?>(
                key: const Key('contact-site'),
                isExpanded: true,
                initialValue: _siteId,
                decoration: const InputDecoration(labelText: 'Ansprechpartner vor Ort für'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Ganzer Kunde')),
                  for (final s in widget.sites)
                    if (!s.archived || s.id == _siteId)
                      DropdownMenuItem(value: s.id, child: Text(s.title, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (value) => setState(() => _siteId = value),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: _submit, child: const Text('Übernehmen')),
      ],
    );
  }
}

/// Detailansicht eines Kunden: Stammdaten, Rechnungsanschrift, Standorte,
/// Kontaktpersonen, Anrufen per Tippen auf eine Telefonnummer. [onEdit]
/// öffnet das Formular und liefert den gespeicherten Stand (`null` =
/// abgebrochen/kein Recht). Standorte (Kay, 07.12.2026) werden direkt
/// hier gepflegt: [onSaveSite] speichert (ID `null` = neu) und liefert den
/// gespeicherten Stand, [onDeleteSite] löscht (`true`) oder archiviert
/// einen benutzten Standort (`false`). Ohne Callbacks nur lesend.
class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({
    super.key,
    required this.customer,
    this.onEdit,
    this.sites = const [],
    this.onSaveSite,
    this.onDeleteSite,
    this.onOpenSite,
    this.hourlyRates = const [],
    this.onSaveHourlyRates,
  });
  final CustomerFormResult customer;

  /// A5/C15-Nachtrag: eigene Stundensätze je Rolle (leer = keine Rollen,
  /// Abschnitt verborgen). [onSaveHourlyRates] `null` = nur lesen; liefert
  /// den gespeicherten Stand.
  final List<HourlyRateRow> hourlyRates;
  final Future<List<HourlyRateRow>?> Function(Map<String, int?> rates)? onSaveHourlyRates;
  final Future<CustomerFormResult?> Function(CustomerFormResult current)? onEdit;
  final List<SiteData> sites;
  final Future<SiteData?> Function(SiteData site)? onSaveSite;
  final Future<bool?> Function(SiteData site)? onDeleteSite;

  /// Standortübersicht öffnen; liefert den danach aktuellen Stand.
  final Future<SiteData?> Function(SiteData site)? onOpenSite;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  late CustomerFormResult _customer = widget.customer;
  late List<SiteData> _sites = [...widget.sites];
  late List<HourlyRateRow> _hourlyRates = widget.hourlyRates;

  Future<void> _editHourlyRates() async {
    final rates = await showDialog<Map<String, int?>>(
      context: context,
      builder: (_) => CustomerHourlyRatesDialog(rows: _hourlyRates),
    );
    if (rates == null) return;
    final saved = await widget.onSaveHourlyRates!(rates);
    if (saved != null && mounted) setState(() => _hourlyRates = saved);
  }

  Future<void> _edit() async {
    final updated = await widget.onEdit!(_customer);
    if (updated != null && mounted) setState(() => _customer = updated);
  }

  Future<void> _editSite([SiteData? existing]) async {
    final result = await showDialog<SiteData>(context: context, builder: (_) => SiteFormDialog(existing: existing));
    if (result == null || !mounted) return;
    final saved = await widget.onSaveSite!(result);
    if (saved == null || !mounted) return;
    setState(() {
      final index = _sites.indexWhere((s) => s.id == saved.id);
      index == -1 ? _sites.add(saved) : _sites[index] = saved;
      _sites = _sortedSites(_sites);
    });
  }

  Future<void> _deleteSite(SiteData site) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Standort entfernen?'),
        content: Text(
          '„${site.title}“ wird gelöscht. Hängen schon Belege, Projekte oder wiederkehrende Rechnungen daran, '
          'wird er stattdessen archiviert und bleibt dort erhalten.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Entfernen')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final deleted = await widget.onDeleteSite!(site);
    if (deleted == null || !mounted) return;
    setState(() {
      _sites = deleted
          ? [for (final s in _sites) if (s.id != site.id) s]
          : _sortedSites([for (final s in _sites) s.id == site.id ? s.copyWith(archived: true) : s]);
      // Kontaktpersonen verlieren beim Löschen nur die Zuordnung.
      if (deleted) {
        _customer = _withContacts(_customer, [
          for (final c in _customer.contacts)
            c.siteId == site.id ? ContactData(id: c.id, name: c.name, role: c.role, email: c.email, phone: c.phone) : c,
        ]);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(deleted ? 'Standort gelöscht.' : 'Standort wird schon verwendet und wurde archiviert.')),
    );
  }

  Widget _phoneTile(String label, String number) => ListTile(
        leading: const Icon(Icons.phone_outlined),
        title: Text(number),
        subtitle: Text(label),
        onTap: () => callPhone(context, number),
        trailing: IconButton(
          tooltip: '$number anrufen',
          icon: const Icon(Icons.call),
          onPressed: () => callPhone(context, number),
        ),
      );

  Widget _siteTile(SiteData site) {
    final canWrite = widget.onSaveSite != null;
    final contacts = [for (final c in _customer.contacts) if (c.siteId == site.id) c.label];
    return ListTile(
      key: ValueKey('site-${site.id}'),
      leading: Icon(site.archived ? Icons.inventory_2_outlined : Icons.location_city_outlined),
      title: Text(site.archived ? '${site.title} (archiviert)' : site.title),
      subtitle: Text([?site.addressLine, if (contacts.isNotEmpty) 'vor Ort: ${contacts.join(', ')}', ?site.notes].join('\n')),
      isThreeLine: contacts.isNotEmpty && site.addressLine != null,
      onTap: widget.onOpenSite != null
          ? () async {
              final latest = await widget.onOpenSite!(site);
              if (latest == null || !mounted) return;
              setState(() => _sites = _sortedSites([for (final s in _sites) s.id == latest.id ? latest : s]));
            }
          : canWrite
              ? () => _editSite(site)
              : null,
      trailing: !canWrite
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: 'Standort bearbeiten', icon: const Icon(Icons.edit_outlined), onPressed: () => _editSite(site)),
                if (widget.onDeleteSite != null && !site.archived)
                  IconButton(
                    tooltip: 'Standort entfernen',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _deleteSite(site),
                  ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _customer;
    final billing = c.billingAddressDisplay;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name),
        actions: [
          if (widget.onEdit != null) IconButton(tooltip: 'Bearbeiten', icon: const Icon(Icons.edit_outlined), onPressed: _edit),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (c.address != null)
            ListTile(leading: const Icon(Icons.place_outlined), title: Text(c.address!), subtitle: const Text('Anschrift')),
          if (billing != null)
            ListTile(
              key: const Key('customer-billing-address'),
              leading: const Icon(Icons.markunread_mailbox_outlined),
              title: Text(billing),
              subtitle: const Text('Rechnungsanschrift'),
            ),
          if (c.phone != null) _phoneTile('Telefon', c.phone!),
          if (c.email != null)
            ListTile(leading: const Icon(Icons.mail_outline), title: Text(c.email!), subtitle: const Text('E-Mail')),
          if (c.invoiceEmail != null)
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: Text(c.invoiceEmail!),
              subtitle: const Text('Rechnungs-E-Mail'),
            ),
          if (c.vatId != null) ListTile(leading: const Icon(Icons.badge_outlined), title: Text(c.vatId!), subtitle: const Text('USt-IdNr.')),
          if (c.notes != null) ListTile(leading: const Icon(Icons.notes), title: Text(c.notes!), subtitle: const Text('Notizen')),
          const SectionLabel('Standorte'),
          if (_sites.isEmpty)
            const ListTile(
              title: Text('Keine Standorte hinterlegt.'),
              subtitle: Text('Niederlassungen, Objekte oder Baustellen mit eigener Anschrift.'),
            ),
          for (final site in _sites) _siteTile(site),
          if (widget.onSaveSite != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  key: const Key('site-add'),
                  onPressed: _editSite,
                  icon: const Icon(Icons.add_location_alt_outlined),
                  label: const Text('Standort hinzufügen'),
                ),
              ),
            ),
          if (_hourlyRates.isNotEmpty) ...[
            const SectionLabel('Eigene Stundensätze'),
            CustomerHourlyRatesSection(
              rows: _hourlyRates,
              onEdit: widget.onSaveHourlyRates == null ? null : _editHourlyRates,
            ),
          ],
          const SectionLabel('Kontaktpersonen'),
          if (c.contacts.isEmpty)
            const ListTile(title: Text('Keine Kontaktpersonen hinterlegt.')),
          for (final contact in c.contacts)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(contact.label),
              subtitle: _contactDetails(contact, _sites),
              onTap: contact.phone == null ? null : () => callPhone(context, contact.phone!),
              trailing: contact.phone == null
                  ? null
                  : IconButton(
                      tooltip: '${contact.name} anrufen',
                      icon: const Icon(Icons.call),
                      onPressed: () => callPhone(context, contact.phone!),
                    ),
            ),
        ],
      ),
    );
  }
}

/// Aktive zuerst, dann nach Bezeichnung (wie die Repositories liefern).
List<SiteData> _sortedSites(List<SiteData> sites) => [...sites]
  ..sort((a, b) => a.archived != b.archived ? (a.archived ? 1 : -1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

CustomerFormResult _withContacts(CustomerFormResult c, List<ContactData> contacts) => CustomerFormResult(
      name: c.name,
      address: c.address,
      email: c.email,
      invoiceEmail: c.invoiceEmail,
      phone: c.phone,
      vatId: c.vatId,
      notes: c.notes,
      contacts: contacts,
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

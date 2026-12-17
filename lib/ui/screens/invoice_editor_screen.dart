import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:werkkern_core/werkkern_core.dart'
    show
        BookedHoursLine,
        DocumentPaymentTerms,
        EInvoiceData,
        EInvoiceProfile,
        billingDocumentKinds,
        documentKindUsesPaymentTerms,
        paymentTermsText,
        summarizePaymentTerms,
        buildEInvoiceXml,
        compareHoursByRole,
        documentRecipient,
        eInvoiceProblems,
        eInvoiceXmlFileName,
        formatHours,
        normalizeServicePeriod,
        missingCompanyAddressFields,
        copyableDocumentKinds,
        splitTargetKinds,
        moveGroup,
        moveItemInGroup,
        orderedItemGroups,
        SiteSnapshot;

import '../widgets/invoice_cancellation_dialog.dart';
import '../widgets/document_copy_split_dialogs.dart';
import '../widgets/item_group_controls.dart';
import '../widgets/quote_customer_dialog.dart';
import '../widgets/quote_status.dart';
import '../../data/database/database.dart';
import '../../data/database/tables.dart';
import '../../data/repositories/article_group_repository.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/customer_repository.dart';
import '../../data/repositories/invoice_repository.dart';
import '../../data/repositories/payment_term_repository.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/repositories/purchase_order_repository.dart';
import '../../data/repositories/staff_role_repository.dart';
import '../../data/repositories/supplier_repository.dart';
import '../../data/repositories/time_entry_repository.dart';
import '../../domain/models/money.dart';
import '../../domain/services/document_addressing.dart' show customerBillingAddress;
import '../../domain/services/draft_preview.dart';
import '../../domain/services/active_company_service.dart';
import '../../domain/services/dunning_service.dart';
import '../../domain/services/invoice_totals_service.dart';
import '../../domain/services/smtp_config.dart';
import '../../domain/services/smtp_credential_store.dart';
import '../../domain/services/stock_change_notifier.dart';
import '../../pdf/dunning_letter_pdf_builder.dart';
import '../../pdf/invoice_pdf_builder.dart';
import '../../data/repositories/pdf_archive_repository.dart';
import 'archived_pdf_list.dart';
import '../../domain/services/einvoice_builder.dart';
import '../../domain/services/einvoice_parties.dart' show isEInvoiceKind;
import '../../domain/services/email_sender.dart' show EmailExtraAttachment;
import '../../data/repositories/stock_ledger.dart';
import '../widgets/quote_validity_dialog.dart';
import '../widgets/document_dates.dart';
import '../widgets/customer_sites.dart';
import '../widgets/document_site_section.dart';
import '../widgets/storage_bin_picker.dart';
import '../widgets/barcode_scanner.dart';
import '../widgets/einvoice_actions.dart';
import '../widgets/email_send_dialog.dart';
import '../widgets/invoice_item_dialog.dart';
import '../widgets/scan_position_dialog.dart';
import 'invoices_screen.dart' show DocumentLabels;
import 'purchase_order_detail_screen.dart';

/// Editiert einen Dokument-Entwurf (Rechnung/Angebot/Auftrag, A2/A5)
/// und finalisiert ihn (A3) — ab Finalisierung sind Felder/Positionen
/// nicht mehr änderbar (F3). Layout/Logik sind für alle drei
/// [DocumentKind]s identisch, nur Beschriftungen unterscheiden sich
/// (siehe [DocumentLabels]).
class InvoiceEditorScreen extends StatefulWidget {
  const InvoiceEditorScreen({
    super.key,
    required this.customer,
    this.invoice,
    this.kind = DocumentKind.invoice,
    this.onChanged,
  });

  final Customer customer;

  /// `null` = neues Dokument.
  final Invoice? invoice;

  /// Dokumentart für ein **neues** Dokument. Existiert bereits
  /// [invoice], gilt stattdessen dessen eigene `kind` (eine Dokumentart
  /// ist nach dem Anlegen nicht mehr wechselbar, siehe [_kind]).
  final DocumentKind kind;

  /// Audit-Befund 2026-10-17 (Abweichungen.md Abschnitt 3, Breit-Layout):
  /// wird mit dem gespeicherten/finalisierten Dokument aufgerufen. Im
  /// schmalen Layout (Push-Navigation) ist das nicht nötig — dort löst
  /// `Navigator.pop` mit Rückgabewert das Neuladen der Liste aus. Im
  /// breiten Layout ist dieser Editor dagegen direkt **eingebettet**
  /// (kein Push/Pop); die Liste übernimmt das übergebene Dokument auch
  /// gleich als neue Auswahl, damit ein frisch angelegter Entwurf nach
  /// dem ersten Speichern sofort als ausgewählt markiert erscheint.
  final ValueChanged<Invoice>? onChanged;

  @override
  State<InvoiceEditorScreen> createState() => _InvoiceEditorScreenState();
}

class _EditableItem {
  _EditableItem({
    required this.kind,
    this.articleId,
    required this.description,
    required this.quantity,
    required this.unitPriceCents,
    required this.vatRatePercent,
    this.unit,
    this.discountPercent = 0,
    this.groupLabel,
    this.staffRoleId,
    this.existingId,
    this.sourceReused = false,
  });

  final InvoiceItemKind kind;
  final String? articleId;
  final String description;
  final Decimal quantity;
  final int unitPriceCents;
  final double vatRatePercent;

  /// Einheit (z. B. "Stk", "h", "m") — Kay-Nachtrag 2026-10-16.
  final String? unit;

  /// Rabatt in Prozent auf diese Position — Kay-Nachtrag 2026-10-16.
  final double discountPercent;
  final String? groupLabel;

  /// Rolle einer Stunden-Position (C3.4).
  final String? staffRoleId;
  final String? existingId;

  /// Beim Aufteilen bewusst erneut verwendet (Kay 12.12.2026) — nur
  /// Anzeige; das Repository behält die Herkunft über die ID.
  final bool sourceReused;

  Money get grossBeforeDiscount => Money.fromCents(unitPriceCents).multiplyByQuantity(quantity);

  /// Nettobetrag dieser Position **nach** Rabatt (vor Steuer) — derselbe
  /// Rechenkern wie [InvoiceLineInput.lineNet], hier nur direkt am
  /// Editier-Modell für die Listenanzeige verfügbar.
  Money get netAfterDiscount => discountPercent == 0
      ? grossBeforeDiscount
      : grossBeforeDiscount - grossBeforeDiscount.applyPercent(discountPercent);

  /// Positionsbetrag **inkl. Steuer, nach Rabatt** — für die
  /// "Gesamt"-Spalte in der Listendarstellung (Kay-Nachtrag 2026-10-16:
  /// "Es fehlen Details").
  Money get lineGrossWithTax => netAfterDiscount + netAfterDiscount.applyPercent(vatRatePercent);

  /// Wie viel der Rabatt in Euro (inkl. Steuer) tatsächlich ausmacht —
  /// für die Detailzeile "− X % Rabatt: −Y €" unter der Position.
  Money get discountAmountGross {
    if (discountPercent == 0) return Money.zero();
    final grossBeforeTax = grossBeforeDiscount + grossBeforeDiscount.applyPercent(vatRatePercent);
    return grossBeforeTax - lineGrossWithTax;
  }

  /// Für den Bearbeiten-Dialog (Kay-Nachtrag 2026-10-16) — exakt die
  /// Felder, die [InvoiceItemInputResult] ohnehin schon trägt.
  InvoiceItemInputResult toResult() => InvoiceItemInputResult(
        kind: kind,
        articleId: articleId,
        description: description,
        quantity: quantity,
        unitPriceCents: unitPriceCents,
        vatRatePercent: vatRatePercent,
        unit: unit,
        discountPercent: discountPercent,
        groupLabel: groupLabel,
        staffRoleId: staffRoleId,
      );

  InvoiceItemInput toInput() => InvoiceItemInput(
        id: existingId,
        kind: kind,
        articleId: articleId,
        description: description,
        quantity: quantity,
        unitPriceCents: unitPriceCents,
        vatRatePercent: vatRatePercent,
        unit: unit,
        discountPercent: discountPercent,
        groupLabel: groupLabel,
        staffRoleId: staffRoleId,
      );
}

class _InvoiceEditorScreenState extends State<InvoiceEditorScreen> {
  final List<_EditableItem> _items = [];
  late DateTime _issueDate;

  /// Leistung von/bis (Kay, 02.12.2026) — siehe [DocumentDatesSection].
  DateTime? _serviceFrom;
  DateTime? _serviceTo;

  /// Leistungsdatum bzw. -zeitraum; ohne Angabe das Belegdatum, `null`
  /// bei Ende vor Beginn.
  ({DateTime start, DateTime? end})? get _servicePeriod =>
      normalizeServicePeriod(_serviceFrom ?? (_serviceTo == null ? _issueDate : null), _serviceTo);
  final _notesCtrl = TextEditingController();
  final _paymentTermsCtrl = TextEditingController();

  /// A5-Nachtrag: Bindefrist eines Angebotsentwurfs in Tagen.
  final _quoteValidityCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _finalizing = false;
  List<Article> _articles = [];
  List<ArticleGroup> _articleGroups = [];

  /// C3.4: Rollen für Stunden-Positionen (Auswahl im Positionsdialog,
  /// Anzeige an der Position).
  List<StaffRole> _staffRoles = [];
  Invoice? _currentInvoice;

  // C1 Projekte (Kay-Priorisierungsentscheidung 2026-10-17): optionale
  // Zuordnung, nur sichtbar wenn die Firma das Modul aktiviert hat.
  List<Project> _projects = [];
  String? _projectId;

  /// Kontaktpersonen des Kunden und die gewählte (Kay 2026-11-09).
  List<CustomerContact> _contacts = [];
  String? _contactId;

  /// Standorte des Kunden, gewählter Standort, Bereich und Anschriftwahl
  /// (Kay, 07.12.2026).
  List<CustomerSite> _sites = [];
  String? _siteId;
  final _siteDetailCtrl = TextEditingController();
  String? _addressChoice;

  /// Aktueller Stand des Kunden (Rechnungs-E-Mail kann sich seit dem
  /// Öffnen der Liste geändert haben).
  Customer? _liveCustomer;
  Customer get _customer => _liveCustomer ?? widget.customer;
  bool _projectsEnabled = false;

  // Kay-Entscheidung 2026-10-17 (Abweichungen.md Abschnitt 1): ein
  // finalisiertes Angebot/Auftrag/Proforma bleibt bearbeitbar, bis
  // daraus eine Umwandlung entstanden ist — erst DANACH gesperrt.
  // Rechnung/Lieferschein sind keine Umwandlungs-Quellen und bleiben
  // wie bisher ab Finalisierung sofort gesperrt (siehe `_isLocked`).
  bool _hasBeenConverted = false;

  /// Daraus entstandene Belege (Umwandeln, Aufteilen) — sichtbare
  /// Übersicht (Dokumentfluss-Nachtrag, Kay 12.12.2026). Gutschriften
  /// stehen in ihrer eigenen Liste.
  List<Invoice> _successors = const [];

  // C13 Abschlagsrechnungen (Kay-Priorisierungsentscheidung 2026-10-17):
  // nur bei kind == invoice relevant und nur sichtbar, wenn die Firma das
  // Modul aktiviert hat.
  bool _advancePaymentInvoicesEnabled = false;
  bool _isAdvancePayment = false;

  // Aufgeschlüsselt seit Nachtrag 2026-10-21 ("Diese müssen
  // aufgeschlüsselt werden und die Rechnungsnummern der Teilzahlungen
  // müssen aufgelistet werden") — vorher nur eine Summe ohne Herkunft
  // (`Money _priorAdvancePaymentsGross`).
  List<AdvancePaymentEntry> _priorAdvancePayments = const [];
  Money get _priorAdvancePaymentsGrossSum =>
      _priorAdvancePayments.fold<Money>(Money.zero(), (sum, e) => sum + e.amountGross);

  // C3.2 Festpreis-Kennzeichen (Nachtrag 2026-10-20) — nur bei
  // kind == quote/order sinnvoll, siehe Doc-Kommentar bei
  // `Invoices.isFixedPrice`.
  bool _isFixedPrice = false;
  bool _timeTrackingEnabled = false;

  // C12 Mahnwesen (Kay-Priorisierungsentscheidung 2026-10-17): nur bei
  // kind == invoice relevant und nur sichtbar, wenn die Firma das Modul
  // aktiviert hat. Fälligkeitsdatum ist nur im Entwurf änderbar; Status
  // "bezahlt" nur für finalisierte Dokumente (siehe
  // `InvoiceRepository.markPaid`).
  bool _dunningEnabled = false;
  DateTime? _dueDate;
  bool _markingPaid = false;
  DunningConfig _dunningConfig = const DunningConfig(
    reminder2AfterDays: 14,
    reminder3AfterDays: 28,
    feeLevel1: Money.fromCents(0),
    feeLevel2: Money.fromCents(0),
    feeLevel3: Money.fromCents(0),
    interestRatePercent: 0,
  );
  bool _generatingDunningLetter = false;

  // Gutschriften (Kay-Entscheidung 2026-10-19): nur bei kind == invoice
  // relevant und nur sichtbar, wenn die Firma das Modul aktiviert hat.
  bool _creditNotesEnabled = false;

  /// C15 Modul E-Rechnung der Firma.
  bool _eInvoiceEnabled = false;

  /// A2-Nachtrag (Kay, 15./16.11.2026): Zahlungsbedingung und Skonto je
  /// Beleg (Rechnung/Auftrag); vorbelegt Kunde vor Firma, bewusst änderbar.
  List<PaymentTerm> _paymentTermList = [];
  String? _termId;
  String? _termLabel;
  int? _termDays;
  bool _skontoOn = false;
  final _skontoPercentCtrl = TextEditingController();
  final _skontoDaysCtrl = TextEditingController();
  bool get _usesPaymentTerms => documentKindUsesPaymentTerms(_kind.name);

  void _applyTerms(DocumentTermsInput? t) {
    _termId = t?.termId;
    _termLabel = t?.label;
    _termDays = t?.netDays;
    _skontoOn = t?.skontoPercent != null && t?.skontoDays != null;
    _skontoPercentCtrl.text = t?.skontoPercent == null ? '' : _fmtPercent(t!.skontoPercent!);
    _skontoDaysCtrl.text = t?.skontoDays?.toString() ?? '';
  }

  static String _fmtPercent(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString().replaceAll('.', ',');

  /// Aktuelle Auswahl als Schnappschuss; ungültiges Skonto zählt als keins.
  DocumentTermsInput? get _termSelection {
    if (_termLabel == null || _termDays == null) return null;
    final percent = double.tryParse(_skontoPercentCtrl.text.trim().replaceAll(',', '.'));
    final days = int.tryParse(_skontoDaysCtrl.text.trim());
    final skonto = _skontoOn && percent != null && percent > 0 && percent < 100 && days != null && days >= 0;
    return (
      termId: _termId,
      label: _termLabel!,
      netDays: _termDays!,
      skontoPercent: skonto ? percent : null,
      skontoDays: skonto ? days : null,
    );
  }

  void _selectTerm(String? id) {
    final term = _paymentTermList.where((t) => t.id == id).firstOrNull;
    setState(() {
      if (term == null) {
        _termId = null;
        _termLabel = null;
        _termDays = null;
      } else {
        _termId = term.id;
        _termLabel = term.label;
        _termDays = term.netDays;
        // Fälligkeit der Rechnung folgt dem Zahlungsziel.
        if (_kind == DocumentKind.invoice) {
          _dueDate = DateTime(_issueDate.year, _issueDate.month, _issueDate.day + term.netDays);
        }
      }
    });
  }
  List<Invoice> _creditNotes = [];

  /// Storniert oder voll gutgeschrieben (`InvoiceRepository.isClosed`):
  /// keine offene Forderung, kein Zahlstatus und keine Mahnstufe mehr.
  bool _closed = false;

  // C5.2 Bestellwesen (Nachtrag 2026-10-19): nur bei kind == order
  // relevant und nur sichtbar, wenn die Firma das Modul aktiviert hat
  // (gleiches Prinzip wie die Gutschriften oben).
  bool _bestellwesenEnabled = false;

  // Kleinunternehmerregelung §19 UStG (Nachtrag 2026-10-18) — erzwingt
  // 0 % USt im Positions-Dialog, siehe `invoice_item_dialog.dart`.
  bool _isSmallBusinessExempt = false;


  // C7a SMTP-Versand (Kay-Nachfrage 2026-10-17): nur sichtbar, wenn die
  // Firma das Modul aktiviert hat — genau wie bei den übrigen
  // optionalen Bereichen.
  bool _smtpEnabled = false;
  SmtpConfig _smtpConfig = const SmtpConfig(
    host: null,
    port: 587,
    username: null,
    fromAddress: null,
    fromName: null,
    useTls: true,
  );

  bool get _isFinalized => _currentInvoice?.status == InvoiceStatus.finalized;
  DocumentKind get _kind => _currentInvoice?.kind ?? widget.kind;

  /// Echte Bearbeitungssperre — anders als [_isFinalized] (zeigt nur,
  /// ob eine Nummer existiert) entscheidet dies, ob Felder/Positionen
  /// noch geändert werden dürfen. Siehe `InvoiceRepository.isEditable`
  /// für dieselbe Regel auf Repository-Ebene.
  bool get _isLocked =>
      _isFinalized && (!allowedConversionTargets.containsKey(_kind) || _hasBeenConverted);

  @override
  void initState() {
    super.initState();
    _issueDate = DateTime.now();
    _serviceFrom = DateTime.now();
    _init();
  }

  Future<void> _init() async {
    final company = context.read<ActiveCompanyService>().active!;
    final companyId = company.id;
    final articleRepo = context.read<ArticleRepository>();
    final articleGroupRepo = context.read<ArticleGroupRepository>();
    final invoiceRepo = context.read<InvoiceRepository>();
    final projectRepo = context.read<ProjectRepository>();
    final staffRoleRepo = context.read<StaffRoleRepository>();
    final contactRepo = context.read<CustomerContactRepository>();
    final customerRepo = context.read<CustomerRepository>();
    final siteRepo = context.read<CustomerSiteRepository>();
    final paymentTermRepo = context.read<PaymentTermRepository>();
    _articles = await articleRepo.listForCompany(companyId);
    _articleGroups = await articleGroupRepo.listForCompany(companyId);
    _staffRoles = await staffRoleRepo.listForCompany(companyId);
    final customerId = widget.invoice?.customerId ?? widget.customer.id;
    _contacts = await contactRepo.listForCustomer(companyId: companyId, customerId: customerId);
    _liveCustomer = await customerRepo.findById(companyId: companyId, id: customerId);
    _sites = await siteRepo.listForCustomer(companyId: companyId, customerId: customerId);
    _projectsEnabled = company.projectsEnabled;
    if (_projectsEnabled) {
      _projects = await projectRepo.listForCompany(companyId);
    }
    _advancePaymentInvoicesEnabled = company.advancePaymentInvoicesEnabled;
    _dunningEnabled = company.dunningEnabled;
    _dunningConfig = dunningConfigFromCompany(company);
    _smtpEnabled = company.smtpEnabled;
    _smtpConfig = SmtpConfig.fromCompany(company);
    _creditNotesEnabled = company.creditNotesEnabled;
    _eInvoiceEnabled = company.eInvoiceEnabled;
    _bestellwesenEnabled = company.bestellwesenEnabled;
    _isSmallBusinessExempt = company.isSmallBusinessExempt;
    _timeTrackingEnabled = company.timeTrackingEnabled;

    final invoice = widget.invoice;
    // A5-Nachtrag: neues Angebot mit Firmenstandard vorbelegen.
    _quoteValidityCtrl.text = (invoice == null ? company.quoteValidityDays : invoice.quoteValidityDays)?.toString() ?? '';
    if (documentKindUsesPaymentTerms((invoice?.kind ?? widget.kind).name)) {
      _paymentTermList = await paymentTermRepo.listForCompany(companyId);
      if (invoice == null) {
        _applyTerms(await invoiceRepo.defaultTermsFor(companyId: companyId, customerId: _customer.id));
        if (widget.kind == DocumentKind.invoice && _termDays != null) {
          final now = DateTime.now();
          _dueDate = DateTime(now.year, now.month, now.day + _termDays!);
        }
      } else if (invoice.paymentTermLabel != null && invoice.paymentNetDays != null) {
        _applyTerms((
          termId: invoice.paymentTermId,
          label: invoice.paymentTermLabel!,
          netDays: invoice.paymentNetDays!,
          skontoPercent: invoice.skontoPercent,
          skontoDays: invoice.skontoDays,
        ));
      }
    }
    _currentInvoice = invoice;
    if (invoice != null) {
      _issueDate = invoice.issueDate;
      _serviceFrom = invoice.serviceDate;
      _serviceTo = invoice.serviceDateEnd;
      _notesCtrl.text = invoice.notes ?? '';
      _paymentTermsCtrl.text = invoice.paymentTerms ?? '';
      _projectId = invoice.projectId;
      _contactId = invoice.contactId;
      _siteId = invoice.siteId;
      _siteDetailCtrl.text = invoice.siteDetail ?? '';
      _addressChoice = invoice.addressChoice;
      _isFixedPrice = invoice.isFixedPrice;
      _isAdvancePayment = invoice.isAdvancePayment;
      _dueDate = invoice.dueDate;
      if (invoice.status == InvoiceStatus.finalized) {
        final successors = await invoiceRepo.listConvertedFrom(invoice.id);
        _hasBeenConverted = successors.isNotEmpty;
        _successors = [for (final d in successors) if (d.kind != DocumentKind.creditNote) d];
        if (invoice.kind == DocumentKind.invoice) {
          _creditNotes = await invoiceRepo.listCreditNotesForInvoice(invoice.id);
          _closed = await invoiceRepo.isClosed(invoice.id);
        }
      }
      // C13: eine Rechnung, die aus einem Angebot/Auftrag umgewandelt
      // wurde, könnte eine Schlussrechnung sein — bereits gestellte
      // Abschläge zum selben Quelldokument abziehen (siehe Doc-Kommentar
      // bei `InvoiceRepository.sumAdvancePaymentsForOrder`).
      if (_advancePaymentInvoicesEnabled &&
          invoice.kind == DocumentKind.invoice &&
          !invoice.isAdvancePayment &&
          invoice.convertedFromId != null) {
        _priorAdvancePayments =
            await invoiceRepo.listAdvancePaymentsForOrder(invoice.convertedFromId!);
      }
      final items = await invoiceRepo.itemsFor(invoice.id);
      _items.addAll([
        for (final item in items)
          _EditableItem(
            existingId: item.id,
            kind: item.kind,
            articleId: item.articleId,
            description: item.description,
            quantity: Decimal.parse(item.quantity),
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            unit: item.unit,
            discountPercent: item.discountPercent,
            groupLabel: item.groupLabel,
            staffRoleId: item.staffRoleId,
            sourceReused: item.sourceReused,
          ),
      ]);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _paymentTermsCtrl.dispose();
    _siteDetailCtrl.dispose();
    _quoteValidityCtrl.dispose();
    _skontoPercentCtrl.dispose();
    _skontoDaysCtrl.dispose();
    super.dispose();
  }

  InvoiceTotals get _totals => calculateInvoiceTotals([
        for (final item in _items)
          InvoiceLineInput(
            quantity: item.quantity,
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            discountPercent: item.discountPercent,
          ),
      ]);

  /// Summe nur der übergebenen (einer Gruppe zugehörigen) Positionen —
  /// derselbe Rechenkern wie [_totals], nur auf eine Teilmenge
  /// angewendet (Kay-Nachtrag 2026-10-16: "Summen pro Gruppe").
  InvoiceTotals _groupTotals(List<_EditableItem> items) => calculateInvoiceTotals([
        for (final item in items)
          InvoiceLineInput(
            quantity: item.quantity,
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            discountPercent: item.discountPercent,
          ),
      ]);

  /// Bereits im Dokument verwendete Gruppen, für den Autocomplete-
  /// Vorschlag im Positions-Dialog (Kay-Nachtrag 2026-10-16).
  List<String> get _existingGroupLabels =>
      {for (final item in _items) if (item.groupLabel != null) item.groupLabel!}.toList()..sort();

  /// Eigene Stundensätze des aktuellen Kunden (A5/C15-Nachtrag) — beim
  /// Öffnen des Dialogs gelesen, weil der Kunde im Beleg wechseln kann.
  Future<Map<String, int>> _customerRates() => context
      .read<CustomerHourlyRateRepository>()
      .ratesFor(companyId: _customer.companyId, customerId: _customer.id);

  Future<void> _addItem() async {
    final customerRates = await _customerRates();
    if (!mounted) return;
    final result = await showInvoiceItemDialog(
      context: context,
      articles: _articles,
      articleGroups: _articleGroups,
      existingGroupLabels: _existingGroupLabels,
      allowHours: _kind != DocumentKind.deliveryNote,
      forceZeroVat: _isSmallBusinessExempt,
      staffRoles: _staffRoles,
      customerRates: customerRates,
    );
    if (result == null) return;
    setState(() {
      _items.add(
        _EditableItem(
          kind: result.kind,
          articleId: result.articleId,
          description: result.description,
          quantity: result.quantity,
          unitPriceCents: result.unitPriceCents,
          vatRatePercent: result.vatRatePercent,
          unit: result.unit,
          discountPercent: result.discountPercent,
          groupLabel: result.groupLabel,
          staffRoleId: result.staffRoleId,
        ),
      );
    });
  }

  /// C5.5-Nachtrag (Kay, 16.11.2026): Barcode scannen → Artikel der
  /// aktiven Firma → Menge und Positionsgruppe eingeben → Position. Keine
  /// Lagerbuchung hier (die bleibt bei der Einmalbuchung beim Finalisieren).
  Future<void> _scanArticle() async {
    final code = await barcodeScanner(context);
    if (code == null || !mounted) return;
    final normalized = normalizeBarcode(code);
    final article = _articles.where((a) => a.barcode != null && a.barcode == normalized).firstOrNull;
    if (article == null || !article.active) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(article == null
            ? 'Kein Artikel mit Barcode $code in dieser Firma — bitte manuell auswählen.'
            : 'Artikel „${article.name}“ ist deaktiviert — bitte manuell auswählen.'),
      ));
      await _addItem();
      return;
    }
    Decimal? existingIn(String? group) {
      final matches = _items.where((i) => i.articleId == article.id && i.groupLabel == group);
      return matches.isEmpty ? null : matches.first.quantity;
    }

    final result = await showScannedArticleDialog(
      context,
      articleName: article.name,
      unit: article.unit,
      groupLabels: _existingGroupLabels,
      existingQuantityInGroup: existingIn,
    );
    if (result == null || !mounted) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final price = await context.read<ArticleRepository>().effectiveSalePrice(companyId: companyId, articleId: article.id);
    if (!mounted) return;
    setState(() {
      final index = result.addToExisting
          ? _items.indexWhere((i) => i.articleId == article.id && i.groupLabel == result.groupLabel)
          : -1;
      if (index >= 0) {
        final old = _items[index];
        _items[index] = _EditableItem(
          kind: old.kind,
          articleId: old.articleId,
          description: old.description,
          quantity: old.quantity + result.quantity,
          unitPriceCents: old.unitPriceCents,
          vatRatePercent: old.vatRatePercent,
          unit: old.unit,
          discountPercent: old.discountPercent,
          groupLabel: old.groupLabel,
          staffRoleId: old.staffRoleId,
          existingId: old.existingId,
          sourceReused: old.sourceReused,
        );
      } else {
        _items.add(_EditableItem(
          kind: InvoiceItemKind.article,
          articleId: article.id,
          description: article.name,
          quantity: result.quantity,
          unitPriceCents: price?.cents ?? 0,
          vatRatePercent: _isSmallBusinessExempt ? 0 : 19,
          unit: article.unit,
          groupLabel: result.groupLabel,
        ));
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${article.name}: ${result.quantity}${article.unit == null ? '' : ' ${article.unit}'} übernommen — bitte speichern.')),
    );
  }

  /// Bestehende Position bearbeiten statt nur löschen+neu-anlegen zu
  /// können (Kay-Nachtrag 2026-10-16). `existingId` bleibt erhalten,
  /// damit `update()` dieselbe Zeile ersetzt statt eine neue anzulegen.
  Future<void> _editItem(_EditableItem item) async {
    final customerRates = await _customerRates();
    if (!mounted) return;
    final result = await showInvoiceItemDialog(
      context: context,
      articles: _articles,
      articleGroups: _articleGroups,
      existingGroupLabels: _existingGroupLabels,
      existing: item.toResult(),
      allowHours: _kind != DocumentKind.deliveryNote,
      forceZeroVat: _isSmallBusinessExempt,
      staffRoles: _staffRoles,
      customerRates: customerRates,
    );
    if (result == null) return;
    setState(() {
      final index = _items.indexOf(item);
      _items[index] = _EditableItem(
        existingId: item.existingId,
        sourceReused: item.sourceReused,
        kind: result.kind,
        articleId: result.articleId,
        description: result.description,
        quantity: result.quantity,
        unitPriceCents: result.unitPriceCents,
        vatRatePercent: result.vatRatePercent,
        unit: result.unit,
        discountPercent: result.discountPercent,
        groupLabel: result.groupLabel,
        staffRoleId: result.staffRoleId,
      );
    });
  }

  String? get _siteDetail => _siteDetailCtrl.text.trim().isEmpty ? null : _siteDetailCtrl.text.trim();

  /// Neuen Standort direkt aus dem Beleg anlegen; liefert seine ID.
  Future<String?> _createSite() async {
    final data = await showDialog<SiteData>(context: context, builder: (_) => const SiteFormDialog());
    if (data == null || !mounted) return null;
    final repo = context.read<CustomerSiteRepository>();
    final site = await repo.create(
      companyId: _customer.companyId,
      customerId: _customer.id,
      name: data.name,
      reference: data.reference,
      street: data.street,
      postalCode: data.postalCode,
      city: data.city,
      countryCode: data.countryCode,
      notes: data.notes,
    );
    final sites = await repo.listForCustomer(companyId: _customer.companyId, customerId: _customer.id);
    if (mounted) setState(() => _sites = sites);
    return site.id;
  }

  /// Projekt wählen; ein noch leerer Standort übernimmt den des Projekts.
  void _selectProject(String? id) {
    final project = _projects.where((p) => p.id == id).firstOrNull;
    setState(() {
      _projectId = id;
      if (_siteId == null && project?.siteId != null && _sites.any((s) => s.id == project!.siteId && !s.archived)) {
        _siteId = project!.siteId;
      }
    });
  }

  static SiteData _siteData(CustomerSite s) => SiteData(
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

  String _contactLabel(String? id) {
    final contact = _contacts.where((c) => c.id == id).firstOrNull;
    if (contact == null) return 'Keine';
    return contact.role == null ? contact.name : '${contact.name} (${contact.role})';
  }

  /// Vorgabe-Empfänger: Rechnungs-E-Mail (nur [billing]) → Kontaktperson
  /// → E-Mail des Kunden; bleibt im Versanddialog frei änderbar.
  String _defaultRecipient({required bool billing}) {
    final customer = _customer;
    return documentRecipient(
          billing: billing,
          invoiceEmail: customer.invoiceEmail,
          contactEmail: _contacts.where((c) => c.id == _contactId).firstOrNull?.email,
          customerEmail: customer.email,
        ) ??
        '';
  }

  void _changeDates(DateTime issue, DateTime? from, DateTime? to) {
    setState(() {
      // Fälligkeit der Rechnung folgt dem Belegdatum + Zahlungsziel.
      if (issue != _issueDate && _kind == DocumentKind.invoice && _termDays != null) {
        _dueDate = DateTime(issue.year, issue.month, issue.day + _termDays!);
      }
      _issueDate = issue;
      _serviceFrom = from;
      _serviceTo = to;
    });
  }

  Future<void> _save() async {
    final period = _servicePeriod;
    if (period == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Leistungszeitraum: Das Ende liegt vor dem Beginn.')),
      );
      return;
    }
    // A5-Nachtrag: Bindefrist prüfen bzw. beim finalisierten Angebot
    // ausdrücklich nachfragen — vor jeder Speicherung.
    final validity = parseQuoteValidityDays(_quoteValidityCtrl.text);
    if (_kind == DocumentKind.quote && !_isFinalized && !validity.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bindefrist: ganze Tage von 0 bis 3650 oder leer lassen.')),
      );
      return;
    }
    var validUntilChange = const Value<DateTime?>.absent();
    final current = _currentInvoice;
    if (_kind == DocumentKind.quote && _isFinalized && current != null) {
      final decision = await askQuoteValidityChange(
        context,
        validFrom: current.quoteValidFrom ?? current.finalizedAt ?? current.issueDate,
        validUntil: current.quoteValidUntil,
      );
      if (decision == null || !mounted) return;
      if (!decision.keep) validUntilChange = Value(decision.newUntil);
    }
    setState(() => _saving = true);
    try {
      final companyId = context.read<ActiveCompanyService>().active!.id;
      final repo = context.read<InvoiceRepository>();
      final items = [for (final item in _items) item.toInput()];
      final existing = _currentInvoice;
      final Invoice? saved;
      if (existing == null) {
        saved = await repo.createDraft(
          companyId: companyId,
          customerId: _customer.id,
          kind: widget.kind,
          issueDate: _issueDate,
          serviceDate: period.start,
          serviceDateEnd: period.end,
          paymentTerms: _paymentTermsCtrl.text.trim().isEmpty ? null : _paymentTermsCtrl.text.trim(),
          notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
          projectId: _projectId,
          isAdvancePayment: _isAdvancePayment,
          dueDate: _dueDate,
          isFixedPrice: _isFixedPrice,
          contactId: _contactId,
          items: items,
          terms: _usesPaymentTerms ? _termSelection : null,
          quoteValidityDays: widget.kind == DocumentKind.quote ? Value(validity.days) : const Value.absent(),
          siteId: Value(_siteId),
          siteDetail: _siteDetail,
          addressChoice: _addressChoice,
        );
      } else {
        saved = await repo.update(
          companyId: companyId,
          id: existing.id,
          issueDate: _issueDate,
          serviceDate: period.start,
          serviceDateEnd: Value(period.end),
          paymentTerms: _paymentTermsCtrl.text.trim().isEmpty ? null : _paymentTermsCtrl.text.trim(),
          notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
          projectId: Value(_projectId),
          isAdvancePayment: _isAdvancePayment,
          dueDate: Value(_dueDate),
          isFixedPrice: _isFixedPrice,
          contactId: Value(_contactId),
          items: items,
          terms: _usesPaymentTerms ? Value(_termSelection) : const Value.absent(),
          quoteValidityDays: _kind == DocumentKind.quote && !_isFinalized ? Value(validity.days) : const Value.absent(),
          quoteValidUntil: validUntilChange,
          // Standort und Anschrift nur im Entwurf: finalisiert sind sie eingefroren.
          siteId: _isFinalized ? const Value.absent() : Value(_siteId),
          siteDetail: _isFinalized ? const Value.absent() : Value(_siteDetail),
          addressChoice: _isFinalized ? const Value.absent() : Value(_addressChoice),
        );
      }
      if (mounted) {
        if (saved == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Speichern nicht möglich (bereits umgewandelt?).')),
          );
          return;
        }
        setState(() => _currentInvoice = saved);
        widget.onChanged?.call(saved);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isFinalized ? 'Änderungen gespeichert.' : 'Entwurf gespeichert.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// C12 Mahnwesen — Nachbesserung (Kay-Feedback 2026-10-17): das
  /// Fälligkeitsdatum ist jetzt **jederzeit** änderbar, nicht nur im
  /// Entwurf (siehe Doc-Kommentar bei `InvoiceRepository.setDueDate`).
  /// Im Entwurf bleibt es wie bisher Teil von [_save] (kein zusätzlicher
  /// Persistierungsweg nötig); bei einer bereits finalisierten/
  /// gesperrten Rechnung wird sofort direkt gespeichert, analog zu
  /// "Als bezahlt markieren".
  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _dueDate = picked);
    if (_isLocked) {
      final companyId = context.read<ActiveCompanyService>().active!.id;
      final repo = context.read<InvoiceRepository>();
      final updated = await repo.setDueDate(companyId: companyId, id: _currentInvoice!.id, dueDate: picked);
      if (updated != null && mounted) setState(() => _currentInvoice = updated);
    }
  }

  /// C12 Mahnwesen — manuell "als bezahlt"/"als offen" markieren, sofort
  /// persistiert (kein separater Speichern-Schritt nötig, anders als die
  /// übrigen Entwurfsfelder — der Zahlungsstatus existiert nur bei
  /// finalisierten Dokumenten).
  Future<void> _togglePaid() async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    setState(() => _markingPaid = true);
    try {
      final companyId = context.read<ActiveCompanyService>().active!.id;
      final repo = context.read<InvoiceRepository>();
      final updated = invoice.paymentStatus == PaymentStatus.paid
          ? await repo.markOpen(companyId: companyId, id: invoice.id)
          : await repo.markPaid(companyId: companyId, id: invoice.id);
      if (updated != null && mounted) {
        setState(() => _currentInvoice = updated);
      }
    } finally {
      if (mounted) setState(() => _markingPaid = false);
    }
  }

  /// C12 Mahnwesen — Nachbesserung (Kay-Feedback 2026-10-17: "Mahngebühren
  /// und Mahnschreiben-PDF bitte umsetzen"). Erzeugt und teilt ein
  /// Mahnschreiben für die aktuelle Mahnstufe. Rein lesend — löst **kein**
  /// Fortschreiten der Mahnstufe o. Ä. aus, da die Stufe ausschließlich
  /// aus dem Fälligkeitsdatum berechnet wird (siehe `dunningLevelFor`);
  /// wiederholtes Erzeugen ist absichtlich jederzeit möglich.
  Future<void> _generateDunningLetter(DunningLevel level) async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    setState(() => _generatingDunningLetter = true);
    try {
      final repo = context.read<InvoiceRepository>();
      final company = context.read<ActiveCompanyService>().active!;
      final invoiceGross = (await repo.totalsFor(invoice.id)).totalGross;
      if (!mounted) return;
      final bytes = await buildDunningLetterPdf(
        invoice: invoice,
        company: company,
        level: level,
        config: _dunningConfig,
        invoiceGross: invoiceGross,
      );
      await Printing.sharePdf(
        bytes: bytes,
        filename: '${invoice.invoiceNumber}-${dunningLetterTitle(level)}.pdf',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Mahnschreiben konnte nicht erstellt/geteilt werden.')),
        );
      }
    } finally {
      if (mounted) setState(() => _generatingDunningLetter = false);
    }
  }

  /// C7a SMTP-Versand fürs Mahnschreiben — gleiches Muster wie
  /// [_sendInvoiceByEmail], eigenes Platzhalter-Textpaar
  /// (`smtpDunningSubjectTemplate`/`...BodyTemplate`), weil ein
  /// Mahnschreiben einen anderen Ton braucht als eine normale
  /// Rechnungs-Mail.
  Future<void> _sendDunningLetterByEmail(DunningLevel level) async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    final company = context.read<ActiveCompanyService>().active!;
    final repo = context.read<InvoiceRepository>();
    final credentialStore = context.read<SmtpCredentialStore>();
    final subjectTemplate =
        company.smtpDunningSubjectTemplate ?? '${dunningLetterTitle(level)}: {{nummer}}';
    final bodyTemplate = company.smtpDunningBodyTemplate ??
        'Guten Tag {{kunde}},\n\nanbei erhalten Sie unser Mahnschreiben zur Rechnung '
            '{{nummer}}.\n\nMit freundlichen Grüßen\n{{firma}}';
    await showEmailSendDialog(
      context: context,
      config: _smtpConfig,
      credentialStore: credentialStore,
      companyId: company.id,
      initialTo: _defaultRecipient(billing: true),
      initialSubject: applyEmailTemplatePlaceholders(
        template: subjectTemplate,
        customerName: _customer.name,
        documentNumber: invoice.invoiceNumber ?? '',
        companyName: company.name,
      ),
      initialBody: applyEmailTemplatePlaceholders(
        template: bodyTemplate,
        customerName: _customer.name,
        documentNumber: invoice.invoiceNumber ?? '',
        companyName: company.name,
      ),
      attachmentFilename: '${invoice.invoiceNumber}-${dunningLetterTitle(level)}.pdf',
      buildAttachment: () async {
        final invoiceGross = (await repo.totalsFor(invoice.id)).totalGross;
        return buildDunningLetterPdf(
          invoice: invoice,
          company: company,
          level: level,
          config: _dunningConfig,
          invoiceGross: invoiceGross,
        );
      },
    );
  }

  /// Wandelt das aktuelle (finalisierte) Dokument in einen neuen Entwurf
  /// einer anderen Dokumentart um (Kay-Nachtrag 2026-10-16) und öffnet
  /// diesen sofort zur Durchsicht — bewusst **kein** automatisches
  /// Finalisieren, der Nutzer prüft/ergänzt erst wie bei jedem anderen
  /// neuen Dokument (siehe Doc-Kommentar bei `InvoiceRepository.convertTo`).
  Future<void> _convertTo(DocumentKind targetKind) async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final repo = context.read<InvoiceRepository>();
    // C3.2 (Nachtrag 2026-10-20) — nur übergeben, wenn das Modul aktiv
    // ist; `convertTo()` nutzt es nur für Auftrag->Rechnung ohne
    // Festpreis, ignoriert es sonst folgenlos.
    final timeEntryRepo = _timeTrackingEnabled ? context.read<TimeEntryRepository>() : null;
    // Auswahl (Kay 17.12.2026): alles angehakt, Ist-Stunden zusätzlich
    // und nicht angehakt.
    final items = InvoiceRepository.convertibleItems(await repo.itemsFor(invoice.id), targetKind);
    final booked = timeEntryRepo == null
        ? const <BookedHoursLine>[]
        : await repo.bookedHoursPreview(
            companyId: companyId,
            sourceId: invoice.id,
            targetKind: targetKind,
            timeEntryRepository: timeEntryRepo,
          );
    if (!mounted) return;
    final selected = await showConvertItemsDialog(
      context,
      targetLabel: DocumentLabels.title(targetKind),
      items: _dialogItems(items),
      bookedHours: [
        for (final l in booked)
          DialogItem(
            id: l.selectionKey,
            description: l.description,
            quantity: l.hours,
            unit: l.unit,
            groupLabel: l.groupLabel,
          ),
      ],
    );
    if (selected == null || !mounted) return;
    try {
      final draft = await repo.convertTo(
        companyId: companyId,
        sourceId: invoice.id,
        targetKind: targetKind,
        timeEntryRepository: timeEntryRepo,
        itemIds: selected.itemIds,
        bookedHourRoles: selected.bookedHours,
      );
      // Kay-Entscheidung 2026-10-17: ab der ersten Umwandlung ist DIESES
      // Dokument gesperrt — sofort hier setzen, kein erneutes Nachladen
      // nötig.
      if (mounted) setState(() => _hasBeenConverted = true);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: draft),
        ),
      );
      await _reloadSuccessors();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Umwandeln nicht möglich: $e')),
        );
      }
    }
  }

  Future<void> _reloadSuccessors() async {
    final invoice = _currentInvoice;
    if (invoice == null || !mounted) return;
    final successors = await context.read<InvoiceRepository>().listConvertedFrom(invoice.id);
    if (!mounted) return;
    setState(() {
      _hasBeenConverted = successors.isNotEmpty;
      _successors = [for (final d in successors) if (d.kind != DocumentKind.creditNote) d];
    });
  }

  static List<DialogItem> _dialogItems(List<InvoiceItem> items) => [
        for (final i in items)
          DialogItem(
            id: i.id,
            description: i.description,
            quantity: Decimal.parse(i.quantity),
            unit: i.unit,
            groupLabel: i.groupLabel,
            unitPriceCents: i.unitPriceCents,
            vatRatePercent: i.vatRatePercent,
            discountPercent: i.discountPercent,
          ),
      ];

  /// „Kopie als neuen Entwurf“ (Kay 12.12.2026): Positionen wählen, dann
  /// den neuen Entwurf öffnen. Kopiert wird der gespeicherte Stand.
  Future<void> _copyAsDraft() async {
    final invoice = _currentInvoice;
    if (invoice == null || _saving) return;
    final repo = context.read<InvoiceRepository>();
    final items = await repo.itemsFor(invoice.id);
    if (!mounted) return;
    final selected = await showCopyItemsDialog(
      context,
      title: '${DocumentLabels.title(_kind)} kopieren',
      items: _dialogItems(items),
    );
    if (selected == null || !mounted) return;
    try {
      final draft = await repo.copyAsDraft(companyId: invoice.companyId, sourceId: invoice.id, itemIds: selected);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: draft)),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Kopieren nicht möglich: $e')));
    }
  }

  /// Angebot auf mehrere Auftrags-/Rechnungsentwürfe aufteilen (Kay
  /// 12.12.2026). Die Entwürfe erscheinen danach in der Nachfolgerliste.
  Future<void> _splitDocument() async {
    final invoice = _currentInvoice;
    if (invoice == null || _saving) return;
    final repo = context.read<InvoiceRepository>();
    final items = await repo.itemsFor(invoice.id);
    final allocated = await repo.allocationFor(companyId: invoice.companyId, sourceId: invoice.id);
    if (!mounted) return;
    final result = await showSplitDialog(
      context,
      items: _dialogItems(items),
      allocated: allocated,
      targetLabels: {
        for (final kind in splitTargetKinds[_kind.name] ?? const <String>{})
          if (allowedConversionTargets[_kind]?.contains(DocumentKind.values.byName(kind)) ?? false)
            kind: DocumentLabels.title(DocumentKind.values.byName(kind)),
      },
    );
    if (result == null || !mounted) return;
    try {
      final created = await repo.splitDocument(
        companyId: invoice.companyId,
        sourceId: invoice.id,
        targets: result.targets,
        reuse: result.reuse,
      );
      await _reloadSuccessors();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${created.length} Entwürfe angelegt — siehe „Folgedokumente“.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Aufteilen nicht möglich: $e')));
    }
  }

  /// Wie online (P4-Paritätsdurchgang): Entwürfe lassen sich löschen.
  Future<void> _deleteDraft() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Entwurf löschen?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    try {
      await context.read<InvoiceRepository>().deleteDraft(companyId: companyId, id: _currentInvoice!.id);
      if (mounted) Navigator.of(context).pop();
    } on StateError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _toggleQuoteRejected() async {
    final invoice = _currentInvoice;
    if (invoice == null || _saving || _hasBeenConverted) return;
    final rejected = !invoice.quoteRejected;
    if (!await confirmQuoteRejection(context, rejected: rejected) || !mounted) return;
    setState(() => _saving = true);
    try {
      final updated = await context.read<InvoiceRepository>().setQuoteRejected(
        companyId: invoice.companyId,
        id: invoice.id,
        rejected: rejected,
      );
      if (!mounted) return;
      setState(() => _currentInvoice = updated);
      widget.onChanged?.call(updated);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(rejected ? 'Angebot als abgelehnt markiert.' : 'Ablehnung aufgehoben.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Änderung nicht möglich: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changeQuoteCustomer() async {
    if (_saving || _isLocked || !_isFinalized || _kind != DocumentKind.quote) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final customersRepo = context.read<CustomerRepository>();
    final contactsRepo = context.read<CustomerContactRepository>();
    final invoicesRepo = context.read<InvoiceRepository>();
    setState(() => _saving = true);
    try {
      final customers = await customersRepo.listForCompany(companyId);
      if (!mounted) return;
      setState(() => _saving = false);
      final id = await showDialog<String>(
        context: context,
        builder: (_) => QuoteCustomerDialog(
          customers: [
            for (final c in customers)
              if (c.id != _currentInvoice!.customerId) (id: c.id, name: c.name, address: c.address),
          ],
        ),
      );
      if (id == null || !mounted) return;
      setState(() => _saving = true);
      final updated = await invoicesRepo.changeQuoteCustomer(
        companyId: companyId,
        id: _currentInvoice!.id,
        customerId: id,
      );
      final customer = await customersRepo.findById(companyId: companyId, id: id);
      final contacts = await contactsRepo.listForCustomer(companyId: companyId, customerId: id);
      if (!mounted) return;
      final sites = await context.read<CustomerSiteRepository>().listForCustomer(companyId: companyId, customerId: id);
      if (!mounted) return;
      setState(() {
        _currentInvoice = updated;
        _liveCustomer = customer;
        _contactId = null;
        _contacts = contacts;
        _sites = sites;
        _siteId = null;
      });
      widget.onChanged?.call(updated);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kunde des Angebots geändert.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Kundenwechsel nicht möglich: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _invoiceAction(String action) async {
    final invoice = _currentInvoice;
    if (invoice == null || _saving) return;
    if (action == 'cancel' && !await confirmInvoiceCancellation(context, invoice.invoiceNumber ?? '')) return;
    if (!mounted) return;
    final repo = context.read<InvoiceRepository>();
    setState(() => _saving = true);
    try {
      if (action == 'copy') {
        final draft = await repo.copyInvoiceDraft(companyId: invoice.companyId, invoiceId: invoice.id);
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: draft),
          ),
        );
      } else {
        final note = await repo.cancelInvoice(companyId: invoice.companyId, invoiceId: invoice.id);
        final credits = await repo.listCreditNotesForInvoice(invoice.id);
        final closed = await repo.isClosed(invoice.id);
        if (!mounted) return;
        setState(() {
          _creditNotes = credits;
          _closed = closed;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Rechnung storniert. Stornobeleg ${note.invoiceNumber} erstellt. Über „Rechnung kopieren“ kannst du sie neu ausstellen.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Aktion nicht möglich: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Gutschriften (Kay-Entscheidung 2026-10-19: "Gutschriften bekommen
  /// einen eigenen Nummernkreis"). Anders als [_convertTo] setzt dies
  /// **keine** `_hasBeenConverted`-Sperre auf DIESEM Dokument — eine
  /// finalisierte Rechnung ist ohnehin schon sofort unveränderlich
  /// (siehe Doc-Kommentar bei `createCreditNoteDraft`), eine Gutschrift
  /// ändert daran nichts.
  Future<void> _createCreditNote() async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final repo = context.read<InvoiceRepository>();
    try {
      final draft = await repo.createCreditNoteDraft(companyId: companyId, invoiceId: invoice.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: draft),
        ),
      );
      // Nach Rückkehr (ggf. inzwischen finalisiert) neu laden, damit sie
      // sofort in "Gutschriften zu diesem Dokument" auftaucht.
      if (mounted) {
        setState(() {});
        final reloaded = await repo.listCreditNotesForInvoice(invoice.id);
        final closed = await repo.isClosed(invoice.id);
        if (mounted) {
          setState(() {
            _creditNotes = reloaded;
            _closed = closed;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gutschrift konnte nicht erstellt werden: $e')),
        );
      }
    }
  }

  /// C5.2 Bestellwesen, Weg (a) der Roadmap: Bestellungen aus diesem
  /// finalisierten Auftrag erstellen. Fragt zuerst den Modus ab (alles
  /// über einen Lieferanten, oder je Artikel automatisch der
  /// günstigste), bei "einen Lieferanten" zusätzlich welcher — danach
  /// übernimmt `PurchaseOrderRepository.createDraftsFromOrder()` die
  /// eigentliche Gruppierung (siehe dort).
  Future<void> _createPurchaseOrdersFromOrder() async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    final suppliers = await context.read<SupplierRepository>().listForCompany(companyId);
    if (!mounted) return;
    if (suppliers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bitte zuerst einen Lieferanten anlegen.')),
      );
      return;
    }
    final choice = await showDialog<_PurchaseOrderFromOrderChoice>(
      context: context,
      builder: (context) => _PurchaseOrderFromOrderDialog(suppliers: suppliers),
    );
    if (choice == null || !mounted) return;
    try {
      final result = await context.read<PurchaseOrderRepository>().createDraftsFromOrder(
            companyId: companyId,
            sourceOrderId: invoice.id,
            mode: choice.mode,
            supplierId: choice.supplierId,
          );
      if (!mounted) return;
      if (result.drafts.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Keine Bestellung erzeugt (keine Artikel-Positionen zuordenbar).')),
        );
        return;
      }
      if (result.unassignable.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Nicht zuordenbare Artikel'),
            content: Text(
              'Für diese Artikel ist beim gewählten Lieferanten kein Einkaufspreis hinterlegt, sie '
              'wurden nicht in eine Bestellung übernommen:\n\n'
              '${result.unassignable.map((a) => '${a.articleName}: ${a.quantity}').join('\n')}',
            ),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PurchaseOrderDetailScreen(purchaseOrderId: result.drafts.first.id),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bestellung konnte nicht erstellt werden: $e')),
        );
      }
    }
  }

  /// C3.2 Materialabschlagsrechnung (Nachtrag 2026-10-20) — fragt die
  /// Auswahl ab (alle Artikel / ausgewählte Freitexte) und übergibt sie
  /// an `InvoiceRepository.createMaterialAdvanceDraft()`.
  Future<void> _createMaterialAdvance() async {
    final invoice = _currentInvoice;
    if (invoice == null) return;
    final freetextItems =
        _items.where((i) => i.kind == InvoiceItemKind.text && i.existingId != null).toList();

    final result = await showDialog<_MaterialAdvanceSelection>(
      context: context,
      builder: (context) => _MaterialAdvanceDialog(freetextItems: freetextItems),
    );
    if (result == null || !mounted) return;
    final companyId = context.read<ActiveCompanyService>().active!.id;
    try {
      final draft = await context.read<InvoiceRepository>().createMaterialAdvanceDraft(
            companyId: companyId,
            sourceOrderId: invoice.id,
            includeAllArticles: result.includeAllArticles,
            selectedFreetextItemIds: result.selectedFreetextItemIds,
          );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: draft),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Materialabschlag konnte nicht erstellt werden: $e')),
        );
      }
    }
  }

  Future<void> _finalize() async {
    final invoice = _currentInvoice;
    if (invoice == null) return;

    // Eindeutige Firmenanschrift (A5/C15-Nachtrag): fehlende Teile vor dem
    // Einfrieren konkret benennen.
    final company = context.read<ActiveCompanyService>().active!;
    final missing = missingCompanyAddressFields(street: company.street, postalCode: company.postalCode, city: company.city);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${DocumentLabels.title(_kind)} finalisieren?'),
        content: Text(
          '${DocumentLabels.finalizeConfirmSentence(_kind)} Diese Aktion ist nicht umkehrbar.'
          '${missing.isEmpty ? '' : '\n\nHinweis: In den Firmendaten fehlt ${missing.join(', ')} — '
              'die Anschrift auf dem Beleg ist damit unvollständig (Einstellungen → Firmendaten).'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Finalisieren'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final companyId = context.read<ActiveCompanyService>().active!.id;
    final repo = context.read<InvoiceRepository>();

    // C5.1 Lagerbestand (Nachtrag 2026-10-19, Kay-Entscheidung: "Nur
    // warnen, trotzdem erlauben") — Warnhinweis VOR dem eigentlichen
    // Finalisieren, blockiert aber nichts.
    final warnings = await repo.checkStockBeforeFinalize(companyId: companyId, id: invoice.id);
    if (!mounted) return;
    if (warnings.isNotEmpty) {
      final proceedDespiteWarning = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Lagerbestand reicht nicht aus'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final warning in warnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${warning.articleName}: ${warning.requestedQuantity} benötigt, '
                    'nur ${warning.availableQuantity} verfügbar',
                  ),
                ),
              const SizedBox(height: 8),
              const Text('Finalisieren ist trotzdem möglich — der Lagerbestand wird negativ.'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Trotzdem finalisieren'),
            ),
          ],
        ),
      );
      if (proceedDespiteWarning != true || !mounted) return;
    }

    // C5.4 (Kay, 16.11.2026): Entnahmeplatz vorschlagen, wenn Plätze
    // angelegt sind.
    var withdrawalBins = const <String, String>{};
    final suggestions = await repo.withdrawalSuggestions(companyId: companyId, id: invoice.id);
    if (!mounted) return;
    if (suggestions.isNotEmpty) {
      final bins = await context.read<StockLedger>().binsWithLocation(companyId);
      if (!mounted) return;
      final chosen = await showWithdrawalBinsDialog(context, suggestions: suggestions, bins: bins);
      if (chosen == null || !mounted) return;
      withdrawalBins = chosen;
    }

    // C15: fehlende E-Rechnungsangaben anzeigen, nicht blockieren.
    final eInvoice = await _eInvoiceData();
    if (!mounted) return;
    if (eInvoice != null &&
        !await confirmFinalizeDespiteEInvoiceProblems(context, problemsBeforeFinalize(eInvoiceProblems(eInvoice)))) {
      return;
    }
    if (!mounted) return;

    setState(() => _finalizing = true);
    try {
      final finalized = await repo.finalize(companyId: companyId, id: invoice.id, withdrawalBins: withdrawalBins);
      if (!mounted) return;
      if (finalized == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Finalisierung nicht möglich (bereits finalisiert?).')),
        );
        return;
      }
      setState(() => _currentInvoice = finalized);
      widget.onChanged?.call(finalized);
      // Bugfix 2026-10-19 (Kay: "Wenn ich den Bestand aus einer
      // Bestellung buche, wird dieser nicht angezeigt") — dasselbe
      // Staleness-Problem betrifft auch die Lagerbuchung beim
      // Finalisieren (C5.1). Ping ist harmlos, auch wenn das Modul aus
      // ist oder gar kein Artikel betroffen war (siehe Doc-Kommentar
      // bei `StockChangeNotifier`).
      context.read<StockChangeNotifier>().notifyStockChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Finalisiert als ${finalized.invoiceNumber}.')),
      );
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _finalizing = false);
    }
  }

  /// Gutschriften (Kay-Entscheidung 2026-10-19): Nummer der Rechnung,
  /// auf die sich [invoice] bezieht — `null` bei allen anderen
  /// Dokumentarten oder wenn die Quelle nicht (mehr) gefunden wird.
  Future<String?> _referencedInvoiceNumber(Invoice invoice, InvoiceRepository repo) async {
    if (invoice.kind != DocumentKind.creditNote || invoice.convertedFromId == null) return null;
    final company = context.read<ActiveCompanyService>().active!;
    final source = await repo.findById(companyId: company.id, id: invoice.convertedFromId!);
    return source?.invoiceNumber;
  }

  /// C15: E-Rechnungsdaten des gespeicherten Stands (finalisiert aus dem
  /// Schnappschuss, Entwurf aus den aktuellen Stammdaten).
  Future<EInvoiceData?> _eInvoiceData() async {
    final invoice = _currentInvoice;
    if (invoice == null || !_eInvoiceEnabled || !isEInvoiceKind(invoice.kind)) return null;
    final repo = context.read<InvoiceRepository>();
    final company = context.read<ActiveCompanyService>().active!;
    final items = await repo.itemsFor(invoice.id);
    Invoice? source;
    if (invoice.kind == DocumentKind.creditNote && invoice.convertedFromId != null) {
      source = await repo.findById(companyId: company.id, id: invoice.convertedFromId!);
    }
    return eInvoiceDataForInvoice(
      invoice: invoice,
      items: items,
      company: company,
      customer: _customer,
      priorAdvancePayments: _priorAdvancePayments,
      referencedInvoiceNumber: source?.invoiceNumber,
      referencedInvoiceDate: source?.issueDate,
    );
  }

  static String _formatLabel(EInvoiceData data) =>
      data.profile == EInvoiceProfile.xrechnung ? 'XRechnung (XML)' : 'ZUGFeRD (PDF mit eingebetteter XML)';

  Future<void> _checkEInvoice() async {
    final data = await _eInvoiceData();
    if (data == null || !mounted) return;
    await showEInvoiceCheckDialog(context, formatLabel: _formatLabel(data), problems: eInvoiceProblems(data));
  }

  Future<void> _saveEInvoiceXml() async {
    final data = await _eInvoiceData();
    if (data == null || !mounted) return;
    final problems = eInvoiceProblems(data);
    if (problems.isNotEmpty) {
      await showEInvoiceCheckDialog(context, formatLabel: _formatLabel(data), problems: problems);
      return;
    }
    await saveEInvoiceXml(context, Uint8List.fromList(utf8.encode(buildEInvoiceXml(data))), eInvoiceXmlFileName(data.number));
  }

  Future<void> _sharePdf() async {
    final invoice = _currentInvoice;
    if (invoice == null || invoice.status != InvoiceStatus.finalized) return;
    final repo = context.read<InvoiceRepository>();
    final archive = PdfArchiveRepository(context.read<AppDatabase>());
    try {
      final items = await repo.itemsFor(invoice.id);
      if (!mounted) return;
      final company = context.read<ActiveCompanyService>().active!;
      final bytes = await buildInvoicePdf(
        invoice: invoice,
        items: items,
        company: company,
        priorAdvancePayments: _priorAdvancePayments,
        referencedDocumentNumber: await _referencedInvoiceNumber(invoice, repo),
        customer: _customer,
      );
      await archive.storeGenerated(
        companyId: company.id,
        sourceType: PdfArchiveSource.customerDocument,
        sourceId: invoice.id,
        bytes: bytes,
      );
      if (mounted) setState(() {});
      await Printing.sharePdf(bytes: bytes, filename: '${invoice.invoiceNumber}.pdf');
    } catch (_) {
      // A3 Punkt 4: ein PDF-Fehler darf nie wie ein erfolgreich erstelltes
      // PDF aussehen — die Rechnung selbst bleibt dabei unverändert
      // finalisiert, nur die PDF-Erzeugung/der Teilen-Dialog ist
      // gescheitert. Erneuter Versuch (Button bleibt bedienbar) ist der
      // "verständliche Wiederanlauf".
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PDF konnte nicht erstellt/geteilt werden. Bitte erneut versuchen.'),
          ),
        );
      }
    }
  }

  /// C7a SMTP-Versand (Kay-Nachfrage 2026-10-17): öffnet den Versand-
  /// dialog mit vorausgefülltem, aber frei editierbarem Empfänger/
  /// Betreff/Text — das eigentliche PDF wird erst beim tatsächlichen
  /// Versand-Klick im Dialog gebaut (`buildAttachment`), nicht schon
  /// hier, damit ein Abbrechen keine unnötige PDF-Erzeugung auslöst.
  Future<void> _sendInvoiceByEmail() async {
    final invoice = _currentInvoice;
    if (invoice == null || invoice.status != InvoiceStatus.finalized) return;
    final company = context.read<ActiveCompanyService>().active!;
    final repo = context.read<InvoiceRepository>();
    final credentialStore = context.read<SmtpCredentialStore>();
    // C15: Kunden mit Format XRechnung bekommen die XML zusätzlich zum PDF.
    final xrechnungMail = _eInvoiceEnabled &&
        isEInvoiceKind(invoice.kind) &&
        (await _eInvoiceData())?.profile == EInvoiceProfile.xrechnung;
    if (!mounted) return;
    final subjectTemplate = company.smtpInvoiceSubjectTemplate ?? '{{firma}}: {{nummer}}';
    final bodyTemplate = company.smtpInvoiceBodyTemplate ??
        'Guten Tag {{kunde}},\n\nanbei erhalten Sie das Dokument {{nummer}}.\n\n'
            'Mit freundlichen Grüßen\n{{firma}}';
    await showEmailSendDialog(
      context: context,
      config: _smtpConfig,
      credentialStore: credentialStore,
      companyId: company.id,
      initialTo: _defaultRecipient(billing: billingDocumentKinds.contains(_kind.name)),
      initialSubject: applyEmailTemplatePlaceholders(
        template: subjectTemplate,
        customerName: _customer.name,
        documentNumber: invoice.invoiceNumber ?? '',
        companyName: company.name,
      ),
      initialBody: applyEmailTemplatePlaceholders(
        template: bodyTemplate,
        customerName: _customer.name,
        documentNumber: invoice.invoiceNumber ?? '',
        companyName: company.name,
      ),
      attachmentFilename: '${invoice.invoiceNumber}.pdf',
      extraAttachmentHint: xrechnungMail ? eInvoiceXmlFileName(invoice.invoiceNumber) : null,
      buildExtraAttachments: !xrechnungMail
          ? null
          : () async {
              final data = await _eInvoiceData();
              if (data == null || eInvoiceProblems(data).isNotEmpty) return const <EmailExtraAttachment>[];
              return [
                (
                  filename: eInvoiceXmlFileName(data.number),
                  contentType: 'application/xml',
                  bytes: Uint8List.fromList(utf8.encode(buildEInvoiceXml(data))),
                ),
              ];
            },
      buildAttachment: () async {
        final archive = PdfArchiveRepository(context.read<AppDatabase>());
        final saved = await archive.list(companyId: company.id,
          sourceType: PdfArchiveSource.customerDocument, sourceId: invoice.id);
        // Angebote bleiben bis zur Umwandlung änderbar. Neu rendern statt
        // einen alten Empfänger aus dem Archiv zu übernehmen (SQLite-Zeitstempel
        // haben nur Sekundengenauigkeit). Alte PDF-Fassungen bleiben erhalten.
        if (saved.isNotEmpty && invoice.kind != DocumentKind.quote) {
          return (await archive.readBytes(companyId: company.id, artifactId: saved.first.id))!;
        }
        final items = await repo.itemsFor(invoice.id);
        final bytes = await buildInvoicePdf(
          invoice: invoice,
          items: items,
          company: company,
          priorAdvancePayments: _priorAdvancePayments,
          referencedDocumentNumber: await _referencedInvoiceNumber(invoice, repo),
          customer: _customer,
        );
        await archive.storeGenerated(companyId: company.id,
          sourceType: PdfArchiveSource.customerDocument, sourceId: invoice.id,
          bytes: bytes);
        return bytes;
      },
    );
  }

  /// Unverbindliche In-App-Vorschau des aktuellen Entwurfs — direkt aus
  /// dem Bearbeitungsstand im Speicher, auch für noch nie gespeicherte
  /// Positionen (Kay-Nachtrag 2026-10-16: "PDF Vorschau, für Dokumente,
  /// die noch nicht finalisiert sind — Online/in App Vorschau"). Nutzt
  /// die Live-Stammdaten von Kunde/Firma statt eines Schnappschusses,
  /// da vor der Finalisierung noch keiner existiert — absichtlich kein
  /// Teilen/Drucken aus dieser Ansicht heraus (siehe Doc-Kommentar bei
  /// `buildDraftPreviewPdf`).
  Future<void> _previewDraft() async {
    final service = context.read<ActiveCompanyService>();
    final company = service.active!;
    final now = DateTime.now();
    final previewInvoiceId = _currentInvoice?.id ?? 'preview';
    final previewInvoice = draftPreviewInvoice(
      id: previewInvoiceId,
      company: company,
      customer: _customer,
      kind: _kind,
      issueDate: _issueDate,
      serviceDate: _servicePeriod?.start ?? _issueDate,
      serviceDateEnd: _servicePeriod?.end,
      paymentTerms: _paymentTermsCtrl.text.trim().isEmpty ? null : _paymentTermsCtrl.text.trim(),
      notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      isAdvancePayment: _isAdvancePayment,
      dueDate: _dueDate,
      isFixedPrice: _isFixedPrice,
      terms: _usesPaymentTerms ? _termSelection : null,
      quoteValidityDays: _kind == DocumentKind.quote ? parseQuoteValidityDays(_quoteValidityCtrl.text).days : null,
      quoteValidUntil: _kind == DocumentKind.quote ? _currentInvoice?.quoteValidUntil : null,
      now: now,
      siteId: _siteId,
      siteDetail: _siteDetail,
      addressChoice: _addressChoice,
    );
    // Rechnungsanschrift und Standort wie bei der Finalisierung.
    final addressing = await context.read<InvoiceRepository>().addressingFor(previewInvoice, customer: _customer);
    if (!mounted) return;
    final previewWithAddress = previewInvoice.copyWith(
      customerSnapshotAddress: Value(addressing.customerAddress),
      siteSnapshot: Value(addressing.site?.encode()),
    );
    final previewItems = [
      for (var i = 0; i < _items.length; i++)
        InvoiceItem(
          id: _items[i].existingId ?? 'preview-$i',
          invoiceId: previewInvoiceId,
          kind: _items[i].kind,
          articleId: _items[i].articleId,
          description: _items[i].description,
          quantity: _items[i].quantity.toString(),
          unitPriceCents: _items[i].unitPriceCents,
          vatRatePercent: _items[i].vatRatePercent,
          unit: _items[i].unit,
          discountPercent: _items[i].discountPercent,
          groupLabel: _items[i].groupLabel,
          sortOrder: i,
          sourceReused: false,
        ),
    ];

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Vorschau (Entwurf, nicht final)')),
          body: PdfPreview(
            build: (format) => buildDraftPreviewPdf(
              invoice: previewWithAddress,
              items: previewItems,
              company: company,
              priorAdvancePayments: _priorAdvancePayments,
            ),
            canChangeOrientation: false,
            canChangePageFormat: false,
            allowSharing: false,
            allowPrinting: false,
          ),
        ),
      ),
    );
  }

  /// Zeiten auf dieses Dokument; bei einer aus einem Auftrag umgewandelten
  /// Rechnung zusätzlich die des Auftrags (dort wird gebucht).
  Future<List<TimeEntry>> _bookedEntries() async {
    final repo = context.read<TimeEntryRepository>();
    final invoice = _currentInvoice!;
    final entries = await repo.listForInvoice(invoice.id);
    final sourceId = invoice.convertedFromId;
    if (invoice.kind == DocumentKind.invoice && sourceId != null) {
      entries.addAll(await repo.listForInvoice(sourceId));
    }
    return entries;
  }

  Widget _buildHoursByRole(List<TimeEntry>? entries) {
    final small = Theme.of(context).textTheme.bodySmall;
    if (entries == null) return const SizedBox.shrink();
    final rows = compareHoursByRole(
      plannedItems: [
        for (final i in _items)
          if (i.kind == InvoiceItemKind.hours) (i.staffRoleId, i.quantity),
      ],
      bookedEntries: [for (final e in entries) (e.staffRoleId, Decimal.parse(e.hours.toString()))],
      knownRoleIds: {for (final r in _staffRoles) r.id},
    );
    final isOrder = _kind == DocumentKind.order;
    // Rechnung ohne gebuchte Zeiten: nichts zu vergleichen.
    if (rows.isEmpty || (!isOrder && rows.every((r) => r.booked == Decimal.zero))) return const SizedBox.shrink();
    String name(String? id) => id == null ? 'ohne Rolle' : _staffRoles.firstWhere((r) => r.id == id).name;
    return Padding(
      key: const Key('hours-by-role'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(isOrder ? 'Stunden je Rolle (geplant · gebucht)' : 'Stunden je Rolle (berechnet · gebucht)',
              style: small?.copyWith(fontWeight: FontWeight.w600)),
          for (final row in rows)
            Text(
              '${name(row.staffRoleId)}: ${isOrder ? 'geplant' : 'berechnet'} ${formatHours(row.planned)} h · '
              'gebucht ${formatHours(row.booked)} h',
              style: small,
            ),
        ],
      ),
    );
  }

  /// Rollenname einer Stunden-Position (C3.4) — `null` ohne Rolle oder
  /// bei inzwischen gelöschter Rolle.
  String? _roleName(_EditableItem item) =>
      item.staffRoleId == null ? null : _staffRoles.where((r) => r.id == item.staffRoleId).firstOrNull?.name;

  static IconData _iconFor(InvoiceItemKind kind) => switch (kind) {
        InvoiceItemKind.article => Icons.inventory_2_outlined,
        InvoiceItemKind.hours => Icons.schedule_outlined,
        InvoiceItemKind.text => Icons.notes_outlined,
      };

  /// A2-Nachtrag: Zahlungsziel-Auswahl, Skonto je Beleg und Vorschau des
  /// Zahlungstexts (wie auf dem PDF).
  /// A5-Nachtrag (Kay, 16.11.2026): Bindefrist — im Entwurf als Dauer
  /// (ab Finalisierung), danach das festgehaltene „bindend bis“.
  Widget _buildQuoteValiditySection(bool isLocked) {
    final invoice = _currentInvoice;
    if (_isFinalized && invoice != null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          quoteValidityStatus(
            validFrom: invoice.quoteValidFrom,
            validUntil: invoice.quoteValidUntil,
            days: invoice.quoteValidityDays,
          ),
          key: const Key('quote-validity-status'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      );
    }
    return TextField(
      key: const Key('quote-validity-days'),
      controller: _quoteValidityCtrl,
      readOnly: isLocked,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(
        labelText: 'Bindefrist (Tage)',
        helperText: 'Beginnt mit der Finalisierung. Leer = keine Bindefrist.',
      ),
    );
  }

  Widget _buildPaymentTermsSection(bool isLocked) {
    final selection = _termSelection;
    final ids = {for (final t in _paymentTermList) t.id};
    final value = _termId != null && ids.contains(_termId) ? _termId : (_termLabel == null ? null : '__snapshot__');
    String? preview;
    if (selection != null) {
      final terms = DocumentPaymentTerms(
        label: selection.label,
        netDays: selection.netDays,
        skontoPercent: selection.skontoPercent,
        skontoDays: selection.skontoDays,
      );
      final totals = _totals;
      final advances = _priorAdvancePayments.fold<int>(0, (sum, e) => sum + e.amountGross.cents);
      preview = paymentTermsText(
        terms,
        summarizePaymentTerms(
          terms: terms,
          issueDate: _issueDate,
          net: totals.totalNet,
          gross: totals.totalGross,
          payable: Money.fromCents(totals.totalGross.cents - advances),
          smallBusinessExempt: _isSmallBusinessExempt,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String?>(
          key: const Key('document-payment-term'),
          isExpanded: true,
          initialValue: value,
          decoration: const InputDecoration(labelText: 'Zahlungsziel'),
          items: [
            const DropdownMenuItem(value: null, child: Text('Keine Zahlungsbedingung')),
            for (final t in _paymentTermList) DropdownMenuItem(value: t.id, child: Text(t.label)),
            if (value == '__snapshot__') DropdownMenuItem(value: '__snapshot__', child: Text('${_termLabel!} (gespeichert)')),
          ],
          onChanged: isLocked ? null : (id) => id == '__snapshot__' ? null : _selectTerm(id),
        ),
        if (_termLabel != null)
          Row(
            children: [
              Expanded(
                flex: 2,
                child: CheckboxListTile(
                  key: const Key('document-skonto'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(_isSmallBusinessExempt ? 'Skonto (auf Rechnungsbetrag)' : 'Skonto (auf Nettobetrag)'),
                  value: _skontoOn,
                  onChanged: isLocked ? null : (v) => setState(() => _skontoOn = v ?? false),
                ),
              ),
              if (_skontoOn) ...[
                Expanded(
                  child: TextField(
                    key: const Key('document-skonto-percent'),
                    controller: _skontoPercentCtrl,
                    readOnly: isLocked,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: '%'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('document-skonto-days'),
                    controller: _skontoDaysCtrl,
                    readOnly: isLocked,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Tage'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ],
          ),
        if (preview != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(preview, key: const Key('document-payment-preview'), style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }

  /// Positionszeile mit mehr Details statt einer einzigen Subtitle-Zeile
  /// (Kay-Nachtrag 2026-10-16: Vergleich mit RechnungsFee, "Es fehlen
  /// Details") — Einheit neben der Menge, Steuersatz und Gesamtbetrag
  /// klar als eigene Zeile, Rabatt als eigene Detailzeile wenn gesetzt.
  /// Neue Reihenfolge übernehmen; [_save] schreibt sie als `sortOrder`.
  void _reorderItems(List<_EditableItem> ordered) => setState(() => _items
    ..clear()
    ..addAll(ordered));

  Widget _buildItemCard(_EditableItem item, bool isLocked, {VoidCallback? onUp, VoidCallback? onDown}) {
    final quantityLabel = item.unit == null ? '${item.quantity}' : '${item.quantity} ${item.unit}';
    return Card(
      child: InkWell(
        onTap: isLocked ? null : () => _editItem(item),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_iconFor(item.kind), size: 18, color: Theme.of(context).colorScheme.outline),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.description, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (_roleName(item) case final role?)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Chip(label: Text(role), visualDensity: VisualDensity.compact),
                    ),
                  if (item.sourceReused)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Chip(label: Text('bewusst erneut verwendet'), visualDensity: VisualDensity.compact),
                    ),
                  if (!isLocked) ItemMoveButtons(onUp: onUp, onDown: onDown),
                  if (!isLocked)
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () => setState(() => _items.remove(item)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _isSmallBusinessExempt
                            ? '$quantityLabel × ${Money.fromCents(item.unitPriceCents)} brutto'
                            : '$quantityLabel × ${Money.fromCents(item.unitPriceCents)} · '
                                '${item.vatRatePercent.toStringAsFixed(0)} % MwSt.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      item.lineGrossWithTax.toString(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              if (item.discountPercent > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 26, top: 2),
                  child: Text(
                    '− ${item.discountPercent.toStringAsFixed(0)} % Rabatt: −${item.discountAmountGross}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // A3-Nachtrag (Kay 12.12.2026): gleiche Gruppenreihenfolge wie im
    // PDF — Gruppen nach ihrer ersten Position, ungruppierte zuletzt.
    final groups = orderedItemGroups(_items, (_EditableItem item) => item.groupLabel);
    final namedGroups = groups.where((g) => g.label != null).length;

    final totals = _totals;

    final isFinalized = _isFinalized;
    final isLocked = _isLocked;
    final quoteLabel = _kind != DocumentKind.quote ? null : quoteStatusLabel(finalized: isFinalized,
      rejected: _currentInvoice?.quoteRejected ?? false, hasConversions: _hasBeenConverted,
      validUntil: _currentInvoice?.quoteValidUntil);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isFinalized
              ? '${DocumentLabels.title(_kind)} ${_currentInvoice!.invoiceNumber} — ${_customer.name}'
              : '${DocumentLabels.editorDraftTitle(_kind)} — ${_customer.name}',
        ),
        actions: [
          if (isFinalized && _kind == DocumentKind.quote && !_hasBeenConverted)
            IconButton(icon: Icon(_currentInvoice!.quoteRejected ? Icons.undo : Icons.cancel_outlined),
              tooltip: _currentInvoice!.quoteRejected ? 'Ablehnung aufheben' : 'Als abgelehnt markieren',
              onPressed: _saving ? null : _toggleQuoteRejected),
          if (isFinalized && _kind == DocumentKind.quote && !isLocked)
            IconButton(icon: const Icon(Icons.person_outline), tooltip: 'Kunde ändern',
              onPressed: _saving ? null : _changeQuoteCustomer),
          if (isFinalized)
            IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'PDF teilen',
              onPressed: _sharePdf,
            ),
          if (_eInvoiceEnabled && isEInvoiceKind(_kind) && _currentInvoice != null)
            PopupMenuButton<String>(
              icon: const Icon(Icons.receipt_outlined),
              tooltip: 'E-Rechnung',
              onSelected: (value) => value == 'check' ? _checkEInvoice() : _saveEInvoiceXml(),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'check', child: Text('E-Rechnung prüfen')),
                if (isFinalized) const PopupMenuItem(value: 'xml', child: Text('E-Rechnung (XML) speichern')),
              ],
            ),
          if (isFinalized && _smtpEnabled)
            IconButton(
              icon: const Icon(Icons.mail_outline),
              tooltip: 'Per E-Mail senden',
              onPressed: _sendInvoiceByEmail,
            ),
          if (_currentInvoice != null && copyableDocumentKinds.contains(_kind.name))
            IconButton(
              icon: const Icon(Icons.copy_all_outlined),
              tooltip: 'Kopie als neuen Entwurf',
              onPressed: _saving ? null : _copyAsDraft,
            ),
          if (isFinalized && !(_currentInvoice?.quoteRejected ?? false) && splitTargetKinds.containsKey(_kind.name))
            IconButton(
              icon: const Icon(Icons.call_split),
              tooltip: 'Aufteilen',
              onPressed: _saving ? null : _splitDocument,
            ),
          if (isFinalized && !(_currentInvoice?.quoteRejected ?? false) && (allowedConversionTargets[_kind]?.isNotEmpty ?? false))
            PopupMenuButton<DocumentKind>(
              icon: const Icon(Icons.sync_alt_outlined),
              tooltip: 'Umwandeln',
              itemBuilder: (context) => [
                for (final target in allowedConversionTargets[_kind]!)
                  PopupMenuItem(
                    value: target,
                    child: Text('In ${DocumentLabels.title(target)} umwandeln'),
                  ),
              ],
              onSelected: _convertTo,
            ),
          if (isFinalized && _kind == DocumentKind.invoice)
            PopupMenuButton<String>(
              tooltip: 'Rechnungsaktionen', icon: const Icon(Icons.more_vert), enabled: !_saving,
              onSelected: _invoiceAction,
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'copy', child: Text('Rechnung kopieren')),
                if (_creditNotesEnabled)
                  PopupMenuItem(value: 'cancel', enabled: !_creditNotes.any((d) => d.isCancellation),
                    child: const Text('Rechnung stornieren')),
              ],
            ),
          if (isFinalized && _kind == DocumentKind.invoice && _creditNotesEnabled && !_creditNotes.any((d) => d.isCancellation))
            IconButton(
              icon: const Icon(Icons.receipt_long_outlined),
              tooltip: 'Gutschrift erstellen',
              onPressed: _createCreditNote,
            ),
          if (isFinalized && _kind == DocumentKind.order && _bestellwesenEnabled)
            IconButton(
              icon: const Icon(Icons.shopping_cart_outlined),
              tooltip: 'Bestellung erstellen',
              onPressed: _createPurchaseOrdersFromOrder,
            ),
          if (isFinalized && _kind == DocumentKind.order && _advancePaymentInvoicesEnabled)
            IconButton(
              icon: const Icon(Icons.request_quote_outlined),
              tooltip: 'Materialabschlag erstellen',
              onPressed: _createMaterialAdvance,
            ),
          if (!isLocked && _kind != DocumentKind.creditNote)
            IconButton(
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: 'Barcode scannen',
              onPressed: _scanArticle,
            ),
          // Vorschau (ENTWURF-Wasserzeichen) macht nur vor der ersten
          // Finalisierung Sinn — danach existiert bereits ein echtes PDF
          // über "PDF teilen".
          if (!isFinalized && _currentInvoice != null)
            IconButton(
              key: const Key('invoice-delete-draft'),
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Entwurf löschen',
              onPressed: _saving ? null : _deleteDraft,
            ),
          if (!isFinalized)
            IconButton(
              icon: const Icon(Icons.visibility_outlined),
              tooltip: 'Vorschau (unverbindlich)',
              onPressed: _items.isEmpty ? null : _previewDraft,
            ),
          // Speichern bleibt verfügbar, solange das Dokument laut
          // Kay-Entscheidung 2026-10-17 editierbar ist — das schließt ein
          // finalisiertes, noch nicht umgewandeltes Angebot/Auftrag/
          // Proforma ein, nicht nur echte Entwürfe.
          if (!isLocked)
            IconButton(
              icon: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              tooltip: isFinalized ? 'Änderungen speichern' : 'Entwurf speichern',
              onPressed: _saving ? null : _save,
            ),
          if (!isFinalized && _currentInvoice != null)
            IconButton(
              icon: _finalizing
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check_circle_outline),
              tooltip: 'Finalisieren',
              onPressed: _finalizing ? null : _finalize,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (quoteLabel != null) ListTile(leading: const Icon(Icons.info_outline), title: Text(quoteLabel)),
          if (_creditNotes.any((d) => d.isCancellation))
            const ListTile(leading: Icon(Icons.cancel_outlined), title: Text('Rechnung storniert'),
              subtitle: Text('Der Stornobeleg steht bei den Gutschriften. Mit „Rechnung kopieren“ einen neuen Entwurf erstellen.')),
          if (_closed && !_creditNotes.any((d) => d.isCancellation))
            const ListTile(leading: Icon(Icons.cancel_outlined), title: Text('Durch Gutschrift ausgeglichen'),
              subtitle: Text('Die Gutschriften decken den vollen Betrag — keine offene Forderung mehr.')),
          if (_currentInvoice?.isCancellation ?? false)
            const ListTile(leading: Icon(Icons.receipt_long_outlined), title: Text('Stornobeleg')),
          if (isFinalized)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                'Finalisiert am ${_currentInvoice!.finalizedAt!.toLocal().toString().split('.').first} — '
                '${isLocked ? 'nicht mehr änderbar.' : 'noch bearbeitbar, bis daraus ein Folgedokument erzeugt wird.'}',
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
            ),
          if (isFinalized)
            ArchivedPdfList(
              archive: PdfArchiveRepository(context.read<AppDatabase>()),
              companyId: _currentInvoice!.companyId,
              sourceType: PdfArchiveSource.customerDocument,
              sourceId: _currentInvoice!.id,
              fileName: _currentInvoice!.invoiceNumber ?? 'Dokument',
            ),
          DocumentDatesSection(
            issueLabel: documentDateLabel(_kind),
            issueDate: _issueDate,
            serviceFrom: _serviceFrom,
            serviceTo: _serviceTo,
            // Nur im Entwurf: ein ausgestellter Beleg behält seine Daten.
            locked: isLocked || _isFinalized,
            onChanged: _changeDates,
          ),
          if (_kind == DocumentKind.quote) _buildQuoteValiditySection(isLocked),
          if (_usesPaymentTerms) _buildPaymentTermsSection(isLocked),
          TextField(
            controller: _paymentTermsCtrl,
            readOnly: isLocked,
            decoration: const InputDecoration(labelText: 'Zahlungsbedingungen'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _notesCtrl,
            readOnly: isLocked,
            decoration: const InputDecoration(labelText: 'Notizen'),
            maxLines: 2,
          ),
          if (_contacts.isNotEmpty || _contactId != null) ...[
            const SizedBox(height: 8),
            if (isLocked)
              Text(
                'Kontaktperson: ${_contactLabel(_contactId)}',
                style: Theme.of(context).textTheme.bodyMedium,
              )
            else
              KeyedSubtree(
                key: ValueKey('contact-customer-${_customer.id}'),
                child: DropdownButtonFormField<String?>(
                  key: const Key('document-contact'),
                  isExpanded: true,
                  initialValue: _contacts.any((c) => c.id == _contactId) ? _contactId : null,
                  decoration: const InputDecoration(labelText: 'Kontaktperson (optional)'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Keine Kontaktperson')),
                    for (final contact in _contacts)
                      DropdownMenuItem(value: contact.id, child: Text(_contactLabel(contact.id))),
                  ],
                  onChanged: (value) => setState(() => _contactId = value),
                ),
              ),
          ],
          if (_projectsEnabled) ...[
            const SizedBox(height: 8),
            if (isLocked)
              Text(
                'Projekt: ${_projects.where((p) => p.id == _projectId).firstOrNull?.name ?? 'Ohne Projekt'}',
                style: Theme.of(context).textTheme.bodyMedium,
              )
            else
              DropdownButtonFormField<String?>(
                isExpanded: true,
                initialValue: _projectId,
                decoration: const InputDecoration(labelText: 'Projekt (optional)'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Ohne Projekt')),
                  for (final project in _projects)
                    DropdownMenuItem(value: project.id, child: Text(project.name)),
                ],
                onChanged: _selectProject,
              ),
          ],
          // Standort/Leistungsort und Anschrift (Kay, 07.12.2026).
          DocumentSiteSection(
            sites: [for (final site in _sites) _siteData(site)],
            siteId: _siteId,
            detailController: _siteDetailCtrl,
            addressChoice: _addressChoice,
            kind: _kind.name,
            billingAddress: customerBillingAddress(_customer)?.display,
            mainAddress: _customer.address,
            snapshot: _isFinalized ? SiteSnapshot.decode(_currentInvoice?.siteSnapshot) : null,
            locked: isLocked || _isFinalized,
            onSiteChanged: (value) => setState(() => _siteId = value),
            onAddressChoiceChanged: (value) => setState(() => _addressChoice = value),
            onCreateSite: _createSite,
          ),
          // C13 Abschlagsrechnungen (Kay-Priorisierungsentscheidung
          // 2026-10-17) — nur bei Rechnungen sinnvoll, nur im Entwurf
          // umschaltbar.
          if (_advancePaymentInvoicesEnabled && _kind == DocumentKind.invoice) ...[
            const SizedBox(height: 4),
            if (isLocked)
              if (_isAdvancePayment)
                Text('Abschlagsrechnung', style: Theme.of(context).textTheme.bodyMedium)
              else
                const SizedBox.shrink()
            else
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Ist eine Abschlagsrechnung'),
                value: _isAdvancePayment,
                onChanged: (value) => setState(() => _isAdvancePayment = value ?? false),
              ),
          ],
          // C3.2 Festpreis-Kennzeichen (Nachtrag 2026-10-20) — nur bei
          // Angebot/Auftrag sinnvoll (wandert beim Umwandeln mit, siehe
          // `InvoiceRepository.convertTo()`), nur im Entwurf umschaltbar.
          if (_timeTrackingEnabled &&
              (_kind == DocumentKind.quote || _kind == DocumentKind.order)) ...[
            const SizedBox(height: 4),
            if (isLocked)
              Text(
                _isFixedPrice ? 'Festpreis vereinbart' : 'Zeit und Material (keine Festpreis-Vereinbarung)',
                style: Theme.of(context).textTheme.bodyMedium,
              )
            else
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Festpreis vereinbart'),
                subtitle: const Text(
                  'Ohne Festpreis werden beim Umwandeln in eine Rechnung die tatsächlich '
                  'gebuchten Ist-Stunden statt der geplanten Mengen übernommen.',
                ),
                value: _isFixedPrice,
                onChanged: (value) => setState(() => _isFixedPrice = value ?? false),
              ),
          ],
          // "Geplant vs. Gebucht" (Nachtrag 2026-10-20: "Die Zeiten aus
          // dem Angebot brauchen wir im Auftrag als Referenz") — seit C3.4
          // je Rolle (Nachtrag 2026-11-03: "Aktuell sehe ich nur, dass 2h
          // gebucht wurden, aber nicht auf welche Rolle"). Geplant = die
          // Stunden-Positionen dieses Dokuments; gebucht = Zeiten auf
          // dieses Dokument, bei einer Rechnung zusätzlich auf ihren Auftrag.
          if (_timeTrackingEnabled &&
              (_kind == DocumentKind.order || _kind == DocumentKind.invoice) &&
              _currentInvoice != null)
            FutureBuilder<List<TimeEntry>>(
              future: _bookedEntries(),
              builder: (context, snapshot) => _buildHoursByRole(snapshot.data),
            ),
          // C12 Mahnwesen (Kay-Priorisierungsentscheidung 2026-10-17,
          // Nachbesserung nach Kay-Feedback 2026-10-17) — nur bei
          // Rechnungen sinnvoll. Fälligkeitsdatum ist **jederzeit**
          // änderbar (auch nach Finalisierung, siehe `_pickDueDate`);
          // Zahlungsstatus/Mahnstufe nur bei finalisierten Dokumenten
          // (ein Entwurf hat fachlich keinen Zahlungsstatus).
          if (_dunningEnabled && _kind == DocumentKind.invoice && !_creditNotes.any((d) => d.isCancellation)) ...[
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                _dueDate == null
                    ? 'Fälligkeitsdatum (optional)'
                    : 'Fälligkeitsdatum: ${_dueDate!.toLocal().toString().split(' ').first}',
              ),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickDueDate,
            ),
            if (isFinalized && !_closed) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _currentInvoice!.paymentStatus == PaymentStatus.paid
                          ? 'Bezahlt am ${_currentInvoice!.paidAt?.toLocal().toString().split(' ').first}'
                          : _dueDate == null
                              ? 'Offen (kein Fälligkeitsdatum gesetzt)'
                              : 'Offen — fällig am ${_dueDate!.toLocal().toString().split(' ').first}',
                    ),
                  ),
                  TextButton(
                    onPressed: _markingPaid ? null : _togglePaid,
                    child: Text(
                      _currentInvoice!.paymentStatus == PaymentStatus.paid
                          ? 'Als offen markieren'
                          : 'Als bezahlt markieren',
                    ),
                  ),
                ],
              ),
              // Mahnstufe weiterhin rein datumsbasiert (siehe
              // `dunningLevelFor`); Gebühr/Zins kommen jetzt aber aus den
              // Firmen-Einstellungen statt gar nicht berechnet zu werden.
              Builder(
                builder: (context) {
                  final level = dunningLevelFor(_currentInvoice!, DateTime.now(), _dunningConfig);
                  if (level == DunningLevel.none) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            dunningLevelLabel(level),
                            style: TextStyle(color: Theme.of(context).colorScheme.error),
                          ),
                        ),
                        TextButton(
                          onPressed: _generatingDunningLetter ? null : () => _generateDunningLetter(level),
                          child: Text('${dunningLetterTitle(level)} erzeugen'),
                        ),
                        if (_smtpEnabled)
                          IconButton(
                            icon: const Icon(Icons.mail_outline),
                            tooltip: '${dunningLetterTitle(level)} per E-Mail senden',
                            onPressed: () => _sendDunningLetterByEmail(level),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
          // Gutschriften (Kay-Entscheidung 2026-10-19): Übersicht bereits
          // erstellter, finalisierter Gutschriften zu dieser Rechnung —
          // es gibt bewusst keine eigene "Neue Gutschrift"-Liste (siehe
          // Doc-Kommentar bei `createCreditNoteDraft`), daher ist das
          // hier der einzige Weg, eine bereits erstellte Gutschrift
          // wiederzufinden.
          if (isFinalized && _kind == DocumentKind.invoice && _creditNotesEnabled && _creditNotes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Gutschriften zu diesem Dokument', style: Theme.of(context).textTheme.titleSmall),
                  for (final creditNote in _creditNotes)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text(creditNote.invoiceNumber ?? ''),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              InvoiceEditorScreen(customer: _customer, invoice: creditNote),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (_successors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Folgedokumente', style: Theme.of(context).textTheme.titleSmall),
                  for (final successor in _successors)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.subdirectory_arrow_right),
                      title: Text('${DocumentLabels.title(successor.kind)} '
                          '${successor.invoiceNumber ?? '(Entwurf)'}'),
                      subtitle: Text(successor.status == InvoiceStatus.draft ? 'Entwurf' : 'finalisiert'),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => InvoiceEditorScreen(customer: _customer, invoice: successor)),
                        );
                        await _reloadSuccessors();
                      },
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          for (final (groupIndex, group) in groups.indexed) ...[
            ItemGroupHeader(
              label: group.label,
              onUp: isLocked || group.label == null || groupIndex == 0
                  ? null
                  : () => _reorderItems(moveGroup(_items, group.label!, -1, (i) => i.groupLabel)),
              onDown: isLocked || group.label == null || groupIndex >= namedGroups - 1
                  ? null
                  : () => _reorderItems(moveGroup(_items, group.label!, 1, (i) => i.groupLabel)),
            ),
            for (final (index, item) in group.items.indexed)
              _buildItemCard(
                item,
                isLocked,
                onUp: isLocked || index == 0
                    ? null
                    : () => _reorderItems(moveItemInGroup(_items, item, -1, (i) => i.groupLabel)),
                onDown: isLocked || index == group.items.length - 1
                    ? null
                    : () => _reorderItems(moveItemInGroup(_items, item, 1, (i) => i.groupLabel)),
              ),
            // Summe pro Gruppe (Kay-Nachtrag 2026-10-16) — derselbe
            // Rechenkern wie die Gesamtsumme, nur auf die Positionen
            // dieser Gruppe beschränkt statt eine eigene Berechnung
            // parallel zu pflegen.
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4, right: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Gruppensumme: ${_groupTotals(group.items).totalGross}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_isSmallBusinessExempt) for (final rate in totals.sortedRates)
                    Text(
                      'Netto ${rate.toStringAsFixed(0)} %: ${totals.netByRate[rate]}   '
                      'Steuer: ${totals.taxByRate[rate]}',
                    ),
                  const Divider(),
                  Text(
                    '${_isSmallBusinessExempt ? 'Gesamt (brutto)' : 'Gesamt'}: ${totals.totalGross}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  // C13 Abschlagsrechnungen: Abzugszeilen nur, wenn diese
                  // Rechnung aus einem Angebot/Auftrag entstanden ist UND
                  // bereits finalisierte Abschlagsrechnungen dazu
                  // existieren (siehe `InvoiceRepository.
                  // listAdvancePaymentsForOrder`). Aufgeschlüsselt seit
                  // Nachtrag 2026-10-21 — eine Zeile je Abschlagsrechnung
                  // mit ihrer Rechnungsnummer, statt nur einer Summe ohne
                  // Herkunft.
                  if (_priorAdvancePayments.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    for (final entry in _priorAdvancePayments)
                      Text(
                        'Abschlagsrechnung ${entry.invoiceNumber}: −${entry.amountGross}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (_priorAdvancePayments.length > 1)
                      Text(
                        'Abschlagszahlungen gesamt: −$_priorAdvancePaymentsGrossSum',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    const Divider(),
                    Text(
                      'Restbetrag: ${totals.totalGross - _priorAdvancePaymentsGrossSum}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: isLocked
          ? null
          : FloatingActionButton.extended(
              heroTag: 'invoice-editor-fab',
              onPressed: _addItem,
              icon: const Icon(Icons.add),
              label: const Text('Position hinzufügen'),
            ),
    );
  }
}

/// Ergebnis von [_PurchaseOrderFromOrderDialog] — [supplierId] ist nur
/// bei [PurchaseOrderCreationMode.oneSupplierForAll] gesetzt.
class _PurchaseOrderFromOrderChoice {
  const _PurchaseOrderFromOrderChoice({required this.mode, this.supplierId});
  final PurchaseOrderCreationMode mode;
  final String? supplierId;
}

/// C5.2 Bestellwesen (Nachtrag 2026-10-19) — fragt den Erzeugungsmodus
/// ab (siehe Doc-Kommentar bei [PurchaseOrderCreationMode]), bei "einen
/// Lieferanten" direkt im selben Dialog zusätzlich welcher.
class _PurchaseOrderFromOrderDialog extends StatefulWidget {
  const _PurchaseOrderFromOrderDialog({required this.suppliers});
  final List<Supplier> suppliers;

  @override
  State<_PurchaseOrderFromOrderDialog> createState() => _PurchaseOrderFromOrderDialogState();
}

class _PurchaseOrderFromOrderDialogState extends State<_PurchaseOrderFromOrderDialog> {
  PurchaseOrderCreationMode _mode = PurchaseOrderCreationMode.cheapestPerSupplier;
  String? _supplierId;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bestellung erstellen'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<PurchaseOrderCreationMode>(
            segments: const [
              ButtonSegment(
                value: PurchaseOrderCreationMode.cheapestPerSupplier,
                label: Text('Billigster Lieferant pro Artikel'),
              ),
              ButtonSegment(
                value: PurchaseOrderCreationMode.oneSupplierForAll,
                label: Text('Alles über einen Lieferanten'),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (selection) => setState(() => _mode = selection.first),
          ),
          const SizedBox(height: 12),
          if (_mode == PurchaseOrderCreationMode.oneSupplierForAll)
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _supplierId,
              decoration: const InputDecoration(labelText: 'Lieferant'),
              items: [
                for (final supplier in widget.suppliers)
                  DropdownMenuItem(value: supplier.id, child: Text(supplier.name)),
              ],
              onChanged: (value) => setState(() => _supplierId = value),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: _mode == PurchaseOrderCreationMode.oneSupplierForAll && _supplierId == null
              ? null
              : () => Navigator.pop(
                    context,
                    _PurchaseOrderFromOrderChoice(mode: _mode, supplierId: _supplierId),
                  ),
          child: const Text('Erstellen'),
        ),
      ],
    );
  }
}

class _MaterialAdvanceSelection {
  const _MaterialAdvanceSelection({required this.includeAllArticles, required this.selectedFreetextItemIds});
  final bool includeAllArticles;
  final Set<String> selectedFreetextItemIds;
}

/// C3.2 Materialabschlagsrechnung (Nachtrag 2026-10-20: "Alle Artikel /
/// Ausgewählte Freitexte") — zwei unabhängige Auswahlen in einem
/// Dialog.
class _MaterialAdvanceDialog extends StatefulWidget {
  const _MaterialAdvanceDialog({required this.freetextItems});
  final List<_EditableItem> freetextItems;

  @override
  State<_MaterialAdvanceDialog> createState() => _MaterialAdvanceDialogState();
}

class _MaterialAdvanceDialogState extends State<_MaterialAdvanceDialog> {
  bool _includeAllArticles = true;
  final Set<String> _selectedFreetextIds = {};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Materialabschlag erstellen'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Alle Artikel-Positionen'),
              value: _includeAllArticles,
              onChanged: (value) => setState(() => _includeAllArticles = value ?? false),
            ),
            if (widget.freetextItems.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Freitext-Positionen auswählen:'),
              ),
              for (final item in widget.freetextItems)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(item.description),
                  value: _selectedFreetextIds.contains(item.existingId),
                  onChanged: (checked) => setState(() {
                    if (checked ?? false) {
                      _selectedFreetextIds.add(item.existingId!);
                    } else {
                      _selectedFreetextIds.remove(item.existingId);
                    }
                  }),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _MaterialAdvanceSelection(
              includeAllArticles: _includeAllArticles,
              selectedFreetextItemIds: _selectedFreetextIds,
            ),
          ),
          child: const Text('Erstellen'),
        ),
      ],
    );
  }
}

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import 'package:werkkern_core/werkkern_core.dart'
    show
        BillingRole,
        BookedHoursLine,
        PlannedHoursItem,
        SplitSourceItem,
        SplitTarget,
        SuccessorItem,
        allocatedQuantities,
        copyableDocumentKinds,
        reusedItemIds,
        validateSplit, isInvoiceClosedByCredit, billBookedHoursByRole, documentConversionTargets, documentKindUsesPaymentTerms, resolvePaymentDefaults, isValidQuoteValidityDays, quoteValidityDaysBetween, quoteValidUntil, DocumentAddressChoice;

import '../../domain/models/money.dart';
import '../../domain/services/document_addressing.dart';
import '../../domain/services/document_text_resolver.dart';
import '../../domain/services/einvoice_parties.dart';
import '../../domain/services/invoice_totals_service.dart';
import '../../domain/services/stock_booking_service.dart';
import '../database/database.dart';
import '../database/tables.dart';
import 'customer_repository.dart' show CustomerHourlyRateRepository;
import 'number_sequence_repository.dart';
import 'payment_term_repository.dart';
import 'stock_ledger.dart';
import 'time_entry_repository.dart';
import '../../domain/services/company_address.dart';

/// Eine einzugebende Rechnungsposition (noch ohne ID — die vergibt das
/// Repository beim Speichern).
class InvoiceItemInput {
  const InvoiceItemInput({
    this.id,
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
    this.sourceItemId,
    this.sourceReused = false,
  });

  final String? id;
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

  /// Rolle einer Stunden-Position (C3.4) — `null` = ohne Rolle.
  final String? staffRoleId;

  /// Herkunft beim Umwandeln/Aufteilen (Kay 12.12.2026), siehe
  /// `InvoiceItems.sourceItemId`. `null` mit [id] = bisherige Herkunft
  /// der Position behalten.
  final String? sourceItemId;
  final bool sourceReused;
}

/// C13 Abschlagsrechnungen — eine einzelne, bereits finalisierte
/// Abschlagsrechnung zum selben Quelldokument wie die Schlussrechnung
/// (Kay-Nachtrag 2026-10-21: "Diese müssen aufgeschlüsselt werden und
/// die Rechnungsnummern der Teilzahlungen müssen aufgelistet werden" —
/// vorher nur als eine Summe ohne Herkunft gezeigt, siehe Doc-Kommentar
/// bei `InvoiceRepository.listAdvancePaymentsForOrder`).
class AdvancePaymentEntry {
  const AdvancePaymentEntry({required this.invoiceNumber, required this.amountGross});
  final String invoiceNumber;
  final Money amountGross;
}

/// A2-Nachtrag (Kay, 15.11.2026): Zahlungsbedingung eines Belegs —
/// Bezeichnung, Ziel und optionales Skonto werden am Beleg gespeichert
/// (Schnappschuss); [termId] dient nur der Vorauswahl.
typedef DocumentTermsInput = ({String? termId, String label, int netDays, double? skontoPercent, int? skontoDays});

/// C5.1 Lagerbestand (Nachtrag 2026-10-19) — ein Artikel, der beim
/// Finalisieren unter 0 Lagerbestand fallen würde. Reine Anzeige-
/// Information für einen Warnhinweis, kein Blocker (siehe
/// `InvoiceRepository.checkStockBeforeFinalize`).
class StockWarning {
  const StockWarning({
    required this.articleId,
    required this.articleName,
    required this.availableQuantity,
    required this.requestedQuantity,
  });
  final String articleId;
  final String articleName;
  final double availableQuantity;
  final double requestedQuantity;
}

/// Erlaubte Umwandlungsziele je Quell-Dokumentart (Kay-Nachtrag
/// 2026-10-16: "Angebot in Auftrag, Lieferschein oder Rechnung" /
/// "Auftrag in Lieferschein oder Rechnung"). Rechnung und Lieferschein
/// sind selbst keine gültigen Quellen — sie sind das Ende der Kette.
/// Öffentlich (nicht `_`-privat), damit die UI dieselbe Zuordnung für
/// das "Umwandeln"-Menü nutzen kann statt sie zu duplizieren.
/// C10 (Kay-Priorisierungsentscheidung 2026-10-17): eine finalisierte
/// Proforma-Rechnung ist in eine echte Rechnung umwandelbar — anders als
/// Angebot/Auftrag ist sie aber selbst kein gültiges Umwandlungsziel
/// (eine Rechnung wird nicht "zu einer Proforma zurückgewandelt").
// Seit Phase B aus `werkkern_core` abgeleitet — Server und App teilen
// dieselbe Tabelle (`documentConversionTargets`).
final allowedConversionTargets = <DocumentKind, Set<DocumentKind>>{
  for (final entry in documentConversionTargets.entries)
    DocumentKind.values.byName(entry.key): {for (final target in entry.value) DocumentKind.values.byName(target)},
};

/// Rechnungen als Entwurf (A2) — Finalisierung/Nummernvergabe kommt erst
/// mit A3. Jede Methode verlangt companyId und prüft sie (gleiche
/// Isolation wie die übrigen A0/A1-Repositories).
/// Entnahme-Vorschlag eines Artikels beim Finalisieren (C5.4).
class WithdrawalSuggestion {
  const WithdrawalSuggestion({
    required this.article,
    required this.quantity,
    required this.suggestedBinKey,
    required this.stocks,
  });
  final Article article;
  final double quantity;

  /// `''` = „Platz noch nicht zugeordnet“.
  final String suggestedBinKey;
  final List<BinStock> stocks;
}

class InvoiceRepository {
  InvoiceRepository(this._db, this._numberSequences);

  final AppDatabase _db;
  final NumberSequenceRepository _numberSequences;
  static const _uuid = Uuid();

  /// Lieferscheine dürfen keine Stunden-Positionen enthalten (Kay:
  /// "Lieferscheine sollen KEINE Stunden enthalten!!!") — hier statt
  /// nur in der UI durchgesetzt, damit kein Aufrufer das versehentlich
  /// umgehen kann.
  void _validateItemsForKind(DocumentKind kind, List<InvoiceItemInput> items) {
    if (kind == DocumentKind.deliveryNote && items.any((i) => i.kind == InvoiceItemKind.hours)) {
      throw ArgumentError('Ein Lieferschein darf keine Stunden-Positionen enthalten.');
    }
  }

  Future<List<Invoice>> listDraftsForCompany(
    String companyId, {
    DocumentKind kind = DocumentKind.invoice,
  }) =>
      (_db.select(_db.invoices)
            ..where(
              (i) =>
                  i.companyId.equals(companyId) &
                  i.status.equalsValue(InvoiceStatus.draft) &
                  i.kind.equalsValue(kind),
            )
            ..orderBy([(i) => OrderingTerm.desc(i.updatedAt)]))
          .get();

  /// Alle Dokumente einer Art (Entwürfe **und** finalisierte) für die
  /// Liste — A2/A3-Abnahme verlangt ausdrücklich, Status/Kunde/Betrag in
  /// einer Liste wiederzufinden, nicht nur Entwürfe. `kind` filtert auf
  /// Rechnung/Angebot/Auftrag (A5) — die drei Listen vermischen sich nie.
  Future<List<Invoice>> listAllForCompany(
    String companyId, {
    DocumentKind kind = DocumentKind.invoice,
  }) =>
      (_db.select(_db.invoices)
            ..where((i) => i.companyId.equals(companyId) & i.kind.equalsValue(kind))
            ..orderBy([(i) => OrderingTerm.desc(i.updatedAt)]))
          .get();

  Future<Invoice?> findById({required String companyId, required String id}) =>
      (_db.select(_db.invoices)..where((i) => i.id.equals(id) & i.companyId.equals(companyId)))
          .getSingleOrNull();

  Future<List<InvoiceItem>> itemsFor(String invoiceId) =>
      (_db.select(_db.invoiceItems)
            ..where((i) => i.invoiceId.equals(invoiceId))
            ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
          .get();

  /// Legt einen neuen Entwurf an — **nummernlos**, Status `draft` (F3).
  /// `kind` legt die Dokumentart fest (A5: Rechnung/Angebot/Auftrag) und
  /// ist nach dem Anlegen nicht mehr änderbar (kein Umwandeln zwischen
  /// den Arten in A5 — siehe Doc-Kommentar bei [DocumentKind]).
  Future<Invoice> createDraft({
    required String companyId,
    required String customerId,
    required DateTime issueDate,
    required DateTime serviceDate,
    // Ende des Leistungszeitraums; `null` = Leistungsdatum.
    DateTime? serviceDateEnd,
    DocumentKind kind = DocumentKind.invoice,
    String? paymentTerms,
    String? notes,
    // C1 Projekte (Kay-Priorisierungsentscheidung 2026-10-17): optionale
    // Zuordnung — die erste Rechnung bleibt ausdrücklich projektfrei
    // möglich (Brainstorming).
    String? projectId,
    // C13 Abschlagsrechnungen (Kay-Priorisierungsentscheidung 2026-10-17):
    // nur bei kind == invoice sinnvoll, sonst ignoriert — siehe Doc-
    // Kommentar bei `Invoices.isAdvancePayment`.
    bool isAdvancePayment = false,
    // C12 Mahnwesen (Kay-Priorisierungsentscheidung 2026-10-17): nur bei
    // kind == invoice sinnvoll, sonst ignoriert.
    DateTime? dueDate,
    // C3.2 Festpreis-Kennzeichen (Nachtrag 2026-10-20): nur bei kind ==
    // quote/order sinnvoll, siehe Doc-Kommentar bei
    // `Invoices.isFixedPrice`.
    bool isFixedPrice = false,
    // Kontaktperson des Kunden (Kay 2026-11-09), optional.
    String? contactId,
    List<InvoiceItemInput> items = const [],
    // A2-Nachtrag: ausdrückliche Bedingung; ohne Angabe gelten bei
    // Rechnung/Auftrag Kunden- vor Firmenstandard.
    DocumentTermsInput? terms,
    // A5-Nachtrag: Bindefrist eines Angebots in Tagen; absent = Firmenstandard.
    Value<int?> quoteValidityDays = const Value.absent(),
    // Standort des Kunden (Kay, 07.12.2026); absent = Standort des Projekts.
    Value<String?> siteId = const Value.absent(),
    String? siteDetail,
    // `null` = Anschrift nach Dokumentart, sonst `main`/`billing`.
    String? addressChoice,
  }) async {
    _validateItemsForKind(kind, items);
    var resolvedSite = siteId.present ? siteId.value : null;
    if (!siteId.present && projectId != null) {
      final project = await (_db.select(_db.projects)..where((p) => p.id.equals(projectId) & p.companyId.equals(companyId)))
          .getSingleOrNull();
      resolvedSite = project?.siteId;
    }
    resolvedSite = await _validSite(companyId: companyId, customerId: customerId, siteId: resolvedSite, explicit: siteId.present);
    int? validityDays;
    if (kind == DocumentKind.quote) {
      validityDays = quoteValidityDays.present
          ? quoteValidityDays.value
          : (await (_db.select(_db.companies)..where((c) => c.id.equals(companyId))).getSingleOrNull())
              ?.quoteValidityDays;
      if (!isValidQuoteValidityDays(validityDays)) throw ArgumentError('Bindefrist muss 0 bis 3650 Tage sein.');
    }
    final resolvedTerms = terms ??
        (documentKindUsesPaymentTerms(kind.name) ? await defaultTermsFor(companyId: companyId, customerId: customerId) : null);
    final resolvedDue = dueDate ??
        (kind == DocumentKind.invoice && resolvedTerms != null
            ? DateTime(issueDate.year, issueDate.month, issueDate.day + resolvedTerms.netDays)
            : null);
    final id = _uuid.v4();
    final now = DateTime.now();
    return _db.transaction(() async {
      await _db.into(_db.invoices).insert(
            InvoicesCompanion.insert(
              id: id,
              companyId: companyId,
              customerId: customerId,
              kind: Value(kind),
              status: InvoiceStatus.draft,
              issueDate: issueDate,
              serviceDate: serviceDate,
              serviceDateEnd: Value(serviceDateEnd),
              paymentTerms: Value(paymentTerms),
              notes: Value(notes),
              projectId: Value(projectId),
              isAdvancePayment: Value(isAdvancePayment),
              dueDate: Value(resolvedDue),
              isFixedPrice: Value(isFixedPrice),
              contactId: Value(contactId),
              siteId: Value(resolvedSite),
              siteDetail: Value(siteDetail),
              addressChoice: Value(DocumentAddressChoice.parse(addressChoice).stored),
              paymentTermId: Value(resolvedTerms?.termId),
              paymentTermLabel: Value(resolvedTerms?.label),
              paymentNetDays: Value(resolvedTerms?.netDays),
              skontoPercent: Value(resolvedTerms?.skontoPercent),
              skontoDays: Value(resolvedTerms?.skontoDays),
              quoteValidityDays: Value(validityDays),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _replaceItems(id, items);
      return (await findById(companyId: companyId, id: id))!;
    });
  }

  /// Standort prüfen: nur einer des Belegkunden derselben Firma. Ein
  /// ausdrücklich gewählter fremder oder neu gewählter archivierter
  /// Standort ist ein Fehler, eine Vorbelegung (Projekt) fällt still weg.
  Future<String?> _validSite({
    required String companyId,
    required String customerId,
    required String? siteId,
    required bool explicit,
    String? previous,
  }) async {
    if (siteId == null) return null;
    final site = await (_db.select(_db.customerSites)
          ..where((s) => s.id.equals(siteId) & s.companyId.equals(companyId) & s.customerId.equals(customerId)))
        .getSingleOrNull();
    final usable = site != null && (!site.archived || site.id == previous);
    if (usable) return siteId;
    if (explicit) throw ArgumentError('Standort gehört nicht zu diesem Kunden oder ist archiviert.');
    return null;
  }

  /// Anschrift und Standort, wie die Finalisierung sie einfrieren würde
  /// (Kay, 07.12.2026) — auch für die Entwurfsvorschau.
  Future<DocumentAddressing> addressingFor(Invoice invoice, {Customer? customer}) async {
    final c = customer ??
        await (_db.select(_db.customers)..where((x) => x.id.equals(invoice.customerId))).getSingle();
    final site = invoice.siteId == null
        ? null
        : await (_db.select(_db.customerSites)..where((s) => s.id.equals(invoice.siteId!))).getSingleOrNull();
    final siteContacts = site == null
        ? const <CustomerContact>[]
        : await (_db.select(_db.customerContacts)
              ..where((x) => x.siteId.equals(site.id))
              ..orderBy([(x) => OrderingTerm.asc(x.sortOrder), (x) => OrderingTerm.asc(x.name)]))
            .get();
    return resolveDocumentAddressing(
      kind: invoice.kind.name,
      customer: c,
      addressChoice: invoice.addressChoice,
      site: site,
      siteDetail: invoice.siteDetail,
      siteContacts: siteContacts,
      contactId: invoice.contactId,
    );
  }

  /// A2-Nachtrag: Vorbelegung — Kundenstandard vor Firmenstandard, Skonto
  /// nach Kundenmodus (Firmenvorgabe/keins/eigen). `null`, wenn die Firma
  /// keine Bedingung hat.
  Future<DocumentTermsInput?> defaultTermsFor({required String companyId, required String customerId}) async {
    final company = await (_db.select(_db.companies)..where((c) => c.id.equals(companyId))).getSingleOrNull();
    final customer = await (_db.select(_db.customers)
          ..where((c) => c.id.equals(customerId) & c.companyId.equals(companyId)))
        .getSingleOrNull();
    if (company == null) return null;
    final termsRepo = PaymentTermRepository(_db);
    final all = await termsRepo.listForCompany(companyId);
    final resolved = resolvePaymentDefaults(
      customerTermId: all.any((t) => t.id == customer?.paymentTermId) ? customer?.paymentTermId : null,
      companyDefaultTermId: all.where((t) => t.isDefault).firstOrNull?.id,
      customerSkontoMode: customer?.skontoMode ?? 'company',
      customerSkontoPercent: customer?.skontoPercent,
      customerSkontoDays: customer?.skontoDays,
      companySkontoPercent: company.skontoPercent,
      companySkontoDays: company.skontoDays,
    );
    final term = all.where((t) => t.id == resolved.termId).firstOrNull;
    if (term == null) return null;
    final hasSkonto = resolved.skontoPercent != null && resolved.skontoDays != null;
    return (
      termId: term.id,
      label: term.label,
      netDays: term.netDays,
      skontoPercent: hasSkonto ? resolved.skontoPercent : null,
      skontoDays: hasSkonto ? resolved.skontoDays : null,
    );
  }

  /// Ob ein Dokument noch über [update] bearbeitet werden darf.
  ///
  /// Kay-Entscheidung 2026-10-17 (siehe `Abweichungen.md` Abschnitt 1,
  /// Vault): "Ein intern 'finalisiertes' Angebot ist nicht automatisch
  /// derselbe unveränderliche Zustand wie eine finalisierte Rechnung."
  /// Ein Entwurf ist immer editierbar. Ein **finalisiertes** Dokument
  /// einer Art, die laut [allowedConversionTargets] überhaupt als Quelle
  /// einer Umwandlung dienen kann (aktuell Angebot/Auftrag/Proforma),
  /// bleibt editierbar, **solange noch keine Umwandlung daraus
  /// entstanden ist**. Rechnung und Lieferschein sind keine Quellen und
  /// bleiben deshalb wie bisher ab Finalisierung sofort unveränderlich.
  /// Nummer, Jahr, Status und Schnappschuss-Felder ändert [update]
  /// ohnehin nie — nur Felder/Positionen.
  Future<bool> isEditable(Invoice invoice) async {
    if (invoice.status == InvoiceStatus.draft) return true;
    if (!allowedConversionTargets.containsKey(invoice.kind)) return false;
    final converted = await listConvertedFrom(invoice.id);
    return converted.isEmpty;
  }

  /// Aktualisiert ein Dokument — siehe [isEditable] für die genaue Regel,
  /// wann das noch erlaubt ist. Finalisierungsdaten (Nummer, Jahr,
  /// Status, Schnappschüsse) bleiben davon unberührt; nur Felder/
  /// Positionen ändern sich.
  Future<Invoice?> update({
    required String companyId,
    required String id,
    DateTime? issueDate,
    DateTime? serviceDate,
    // `Value.absent()` = unverändert, `Value(null)` = nur Leistungsdatum.
    Value<DateTime?> serviceDateEnd = const Value.absent(),
    String? paymentTerms,
    String? notes,
    // C1 Projekte: `Value.absent()` = unverändert lassen, `Value(null)` =
    // Zuordnung entfernen, `Value(id)` = (neu) zuordnen — anders als die
    // übrigen Felder hier braucht die Projektzuordnung ein echtes
    // "wieder entfernen", kein reines "überschreiben oder unverändert".
    Value<String?> projectId = const Value.absent(),
    bool? isAdvancePayment,
    // C12 Mahnwesen: wie bei projectId braucht ein Fälligkeitsdatum ein
    // echtes "wieder entfernen".
    Value<DateTime?> dueDate = const Value.absent(),
    bool? isFixedPrice,
    // Kontaktperson: wie projectId absent/null/id.
    Value<String?> contactId = const Value.absent(),
    List<InvoiceItemInput>? items,
    // A2-Nachtrag: absent = unverändert, Value(null) = keine Bedingung.
    Value<DocumentTermsInput?> terms = const Value.absent(),
    // A5-Nachtrag: Bindefrist. Entwurf: [quoteValidityDays] (Dauer).
    // Finalisiertes, noch editierbares Angebot: nur ein ausdrücklich
    // bestätigtes neues [quoteValidUntil] — Fristbeginn bleibt, die Dauer
    // folgt daraus. Absent = unverändert (Antwort „Nein“).
    Value<int?> quoteValidityDays = const Value.absent(),
    Value<DateTime?> quoteValidUntil = const Value.absent(),
    // Standort, Bereich und Anschriftwahl (Kay, 07.12.2026); absent = unverändert.
    Value<String?> siteId = const Value.absent(),
    Value<String?> siteDetail = const Value.absent(),
    Value<String?> addressChoice = const Value.absent(),
  }) async {
    return _db.transaction(() async {
      final existing = await findById(companyId: companyId, id: id);
      if (existing == null || !(await isEditable(existing))) return null;
      final checkedSite = siteId.present
          ? Value(await _validSite(
              companyId: companyId,
              customerId: existing.customerId,
              siteId: siteId.value,
              explicit: true,
              previous: existing.siteId,
            ))
          : const Value<String?>.absent();
      if (items != null) _validateItemsForKind(existing.kind, items);
      var validityCompanion = const InvoicesCompanion();
      if (existing.kind == DocumentKind.quote) {
        if (existing.status == InvoiceStatus.draft && quoteValidityDays.present) {
          if (!isValidQuoteValidityDays(quoteValidityDays.value)) {
            throw ArgumentError('Bindefrist muss 0 bis 3650 Tage sein.');
          }
          validityCompanion = InvoicesCompanion(quoteValidityDays: quoteValidityDays);
        } else if (existing.status != InvoiceStatus.draft && quoteValidUntil.present) {
          final until = quoteValidUntil.value;
          if (until == null) {
            validityCompanion = const InvoicesCompanion(
              quoteValidityDays: Value(null),
              quoteValidFrom: Value(null),
              quoteValidUntil: Value(null),
            );
          } else {
            final from = existing.quoteValidFrom ?? existing.finalizedAt ?? existing.issueDate;
            final day = DateTime(until.year, until.month, until.day);
            if (day.isBefore(DateTime(from.year, from.month, from.day))) {
              throw ArgumentError('„Bindend bis“ darf nicht vor dem Fristbeginn liegen.');
            }
            validityCompanion = InvoicesCompanion(
              quoteValidFrom: Value(DateTime(from.year, from.month, from.day)),
              quoteValidUntil: Value(day),
              quoteValidityDays: Value(quoteValidityDaysBetween(from, day)),
            );
          }
        }
      }
      if (validityCompanion != const InvoicesCompanion()) {
        await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(validityCompanion);
      }

      await (_db.update(_db.invoices)..where((i) => i.id.equals(id)))
          .write(
        InvoicesCompanion(
          issueDate: issueDate == null ? const Value.absent() : Value(issueDate),
          serviceDate: serviceDate == null ? const Value.absent() : Value(serviceDate),
          serviceDateEnd: serviceDateEnd,
          paymentTerms: Value(paymentTerms ?? existing.paymentTerms),
          notes: Value(notes ?? existing.notes),
          projectId: projectId,
          isAdvancePayment: Value(isAdvancePayment ?? existing.isAdvancePayment),
          dueDate: dueDate,
          isFixedPrice: Value(isFixedPrice ?? existing.isFixedPrice),
          contactId: contactId,
          paymentTermId: terms.present ? Value(terms.value?.termId) : const Value.absent(),
          paymentTermLabel: terms.present ? Value(terms.value?.label) : const Value.absent(),
          paymentNetDays: terms.present ? Value(terms.value?.netDays) : const Value.absent(),
          skontoPercent: terms.present ? Value(terms.value?.skontoPercent) : const Value.absent(),
          skontoDays: terms.present ? Value(terms.value?.skontoDays) : const Value.absent(),
          siteId: checkedSite,
          siteDetail: siteDetail,
          addressChoice: addressChoice.present
              ? Value(DocumentAddressChoice.parse(addressChoice.value).stored)
              : const Value.absent(),
          updatedAt: Value(DateTime.now()),
        ),
      );
      if (items != null) {
        if (existing.stockBooked) {
          await _rebookStockAfterEdit(companyId: companyId, invoice: existing, newItems: items);
        }
        await _replaceItems(id, items);
      }
      return findById(companyId: companyId, id: id);
    });
  }

  Future<Invoice> setQuoteRejected({required String companyId, required String id, required bool rejected}) =>
      _db.transaction(() async {
        final quote = await findById(companyId: companyId, id: id);
        if (quote == null ||
            quote.kind != DocumentKind.quote ||
            quote.status != InvoiceStatus.finalized ||
            (await listConvertedFrom(id)).isNotEmpty) {
          throw StateError('Nur finalisierte Angebote ohne Folgebeleg können als abgelehnt markiert werden.');
        }
        await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(
          InvoicesCompanion(quoteRejected: Value(rejected), updatedAt: Value(DateTime.now())),
        );
        return (await findById(companyId: companyId, id: id))!;
      });

  /// Empfänger eines finalisierten, noch nicht umgewandelten Angebots korrigieren.
  /// Nummer, Frist, Positionen und archivierte PDF-Fassungen bleiben erhalten.
  Future<Invoice> changeQuoteCustomer({required String companyId, required String id, required String customerId}) =>
      _db.transaction(() async {
        final quote = await findById(companyId: companyId, id: id);
        if (quote == null ||
            quote.kind != DocumentKind.quote ||
            quote.status != InvoiceStatus.finalized ||
            !await isEditable(quote)) {
          throw StateError('Der Kunde kann nur bei einem finalisierten Angebot ohne Umwandlung geändert werden.');
        }
        final customer = await (_db.select(
          _db.customers,
        )..where((c) => c.companyId.equals(companyId) & c.id.equals(customerId))).getSingleOrNull();
        if (customer == null) throw StateError('Kunde nicht gefunden.');
        if (customerId == quote.customerId) return quote;
        await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(
          InvoicesCompanion(
            customerId: Value(customer.id),
            customerSnapshotName: Value(customer.name),
            customerSnapshotAddress: Value(customer.address),
            customerSnapshotVatId: Value(customer.vatId),
            contactId: const Value(null),
            // Standorte gehören zum bisherigen Kunden.
            siteId: const Value(null),
            siteSnapshot: const Value(null),
            updatedAt: Value(DateTime.now()),
          ),
        );
        return (await findById(companyId: companyId, id: id))!;
      });

  /// Ein bereits gebuchtes Dokument wurde bearbeitet: die Differenz der
  /// Artikelmengen (alt − neu) nachbuchen, je Artikel eine Bewegung mit
  /// Hinweis — gleiche Regel wie der Server.
  Future<void> _rebookStockAfterEdit({
    required String companyId,
    required Invoice invoice,
    required List<InvoiceItemInput> newItems,
  }) async {
    final before = _aggregateArticleQuantities(await itemsFor(invoice.id));
    final after = <String, Decimal>{};
    for (final item in newItems) {
      if (item.kind == InvoiceItemKind.article && item.articleId != null) {
        after[item.articleId!] = (after[item.articleId!] ?? Decimal.zero) + item.quantity;
      }
    }
    for (final articleId in {...before.keys, ...after.keys}) {
      final delta = ((before[articleId] ?? Decimal.zero) - (after[articleId] ?? Decimal.zero)).toDouble();
      if (delta == 0) continue;
      final ledger = StockLedger(_db);
      if (delta < 0) {
        await ledger.withdraw(
          companyId: companyId,
          articleId: articleId,
          quantity: -delta,
          type: StockMovementType.documentBooking,
          referenceLabel: invoice.invoiceNumber,
          note: 'Korrektur nach Bearbeitung',
        );
      } else {
        // Zurück an den Platz, von dem dieses Dokument entnommen hat.
        final last = await (_db.select(_db.stockMovements)
              ..where((m) =>
                  m.articleId.equals(articleId) &
                  m.referenceLabel.equalsNullable(invoice.invoiceNumber) &
                  m.quantityDelta.isSmallerThanValue(0))
              ..orderBy([(m) => OrderingTerm.desc(m.createdAt)])
              ..limit(1))
            .getSingleOrNull();
        await ledger.book(
          companyId: companyId,
          articleId: articleId,
          delta: delta,
          type: StockMovementType.documentBooking,
          binKey: last?.binKey ?? await ledger.defaultReceiptBin(companyId: companyId, articleId: articleId),
          referenceLabel: invoice.invoiceNumber,
          note: 'Korrektur nach Bearbeitung',
        );
      }
    }
  }

  /// Finalisiert einen Entwurf: vergibt die nächste Nummer im Firmen-/
  /// Typ-/Jahreskreis, friert Kunden- und Firmendaten als Schnappschuss
  /// ein (spätere Stammdatenänderungen dürfen das PDF nicht verändern,
  /// A1/F3) und setzt den Status unveränderlich auf `finalized` — alles
  /// in **einer** Transaktion (F3: "atomar persistieren", keine doppelte
  /// Nummer auch bei Prozessabbruch/erneutem Antippen).
  ///
  /// Das Jahr des Nummernkreises ist das Jahr des **Finalisierungs-
  /// zeitpunkts** (serverseitig/client-seitig durch `DateTime.now()`
  /// bestimmt, nie ein vom Nutzer eingegebenes Datum) — das war die in
  /// F3 offen gelassene Frage "welches Datum/Jahr steuert JJ".
  ///
  /// `null`, wenn die Rechnung nicht existiert oder bereits finalisiert
  /// ist (kein Fehler — Aufrufer behandeln das wie "nichts zu tun").
  /// Wirft [StateError], wenn der Entwurf keine Positionen hat.
  Future<Invoice?> finalize({
    required String companyId,
    required String id,
    Map<String, String> withdrawalBins = const {},
  }) async {
    return _db.transaction(() async {
      final invoice = await findById(companyId: companyId, id: id);
      if (invoice == null || invoice.status != InvoiceStatus.draft) return null;

      final items = await itemsFor(id);
      if (items.isEmpty) {
        throw StateError('Eine Rechnung ohne Positionen kann nicht finalisiert werden.');
      }

      final company = await (_db.select(_db.companies)..where((c) => c.id.equals(companyId)))
          .getSingle();
      // Wie online (P4-Paritätsdurchgang): § 19 UStG erlaubt keine USt.
      if (company.isSmallBusinessExempt && items.any((i) => i.vatRatePercent != 0)) {
        throw StateError(
          'Kleinunternehmerregelung (§ 19 UStG) aktiv, aber Positionen enthalten USt — '
          'Entwurf vorher auf 0 % ändern.',
        );
      }
      final customer = await (_db.select(_db.customers)
            ..where((c) => c.id.equals(invoice.customerId)))
          .getSingle();
      // C15 E-Rechnung: Kontaktperson des Dokuments als Käufer-Ansprechpartner.
      final contact = invoice.contactId == null
          ? null
          : await (_db.select(_db.customerContacts)..where((c) => c.id.equals(invoice.contactId!))).getSingleOrNull();
      // Rechnungsanschrift und Standort (Kay, 07.12.2026) einfrieren.
      final addressing = await addressingFor(invoice, customer: customer);

      final now = DateTime.now();

      // C2-Nachtrag (2026-10-21, Kay-Entscheidung auf Rückfrage): bei
      // einer projektbezogenen Rechnung folgt das angezeigte JJ dem
      // Projekt-Gründungsjahr, nicht dem tatsächlichen
      // Finalisierungsjahr — das verhindert, dass zwei verschiedene
      // Projekte (eines von 2026, eines neu 2027) in ihren
      // Rechnungsnummern dieselbe JJPP-Kombination zeigen, nur weil
      // beide zufällig im selben Kalenderjahr eine Rechnung bekommen.
      // Der Zähler (xxx) bucht konsistent in genau demselben Jahr, aus
      // dem auch das angezeigte JJ stammt — sonst könnte eine
      // projektbezogene und eine projektfreie Rechnung mit demselben
      // sichtbaren JJ aus zwei verschiedenen Zähler-Buckets stammen.
      // Noch nicht rückwirkend nummerierte Projekte (`projectNumber ==
      // null`, siehe `ProjectRepository.backfillProjectNumbersIfMissing`)
      // fallen auf das bisherige Verhalten zurück (kein PP, tatsächliches
      // Jahr) statt die Finalisierung zu blockieren.
      Project? project;
      if (invoice.projectId != null) {
        project = await (_db.select(_db.projects)..where((p) => p.id.equals(invoice.projectId!)))
            .getSingleOrNull();
      }
      final projectNumber = project?.projectNumber;
      final year = (project != null && projectNumber != null) ? project.foundingYear! : now.year;

      final number = await _numberSequences.allocateNext(
        companyId: companyId,
        documentType: invoice.kind.name,
        year: year,
      );
      final invoiceNumber = formatDocumentNumber(
        kind: invoice.kind,
        year: year,
        number: number,
        projectNumber: projectNumber,
      );

      await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(
        InvoicesCompanion(
          status: const Value(InvoiceStatus.finalized),
          invoiceNumber: Value(invoiceNumber),
          numberYear: Value(year),
          finalizedAt: Value(now),
          updatedAt: Value(now),
          customerSnapshotName: Value(customer.name),
          customerSnapshotAddress: Value(addressing.customerAddress),
          customerSnapshotVatId: Value(customer.vatId),
          siteSnapshot: Value(addressing.site?.encode()),
          companySnapshotName: Value(company.name),
          companySnapshotAddress: Value(companyAddressOf(company)),
          companySnapshotTaxNumber: Value(company.taxNumber),
          companySnapshotVatId: Value(company.vatId),
          companySnapshotIban: Value(company.iban),
          companySnapshotBic: Value(company.bic),
          // A5-Nachtrag: Bindefrist ab Finalisierung festhalten.
          quoteValidFrom: invoice.kind == DocumentKind.quote && invoice.quoteValidityDays != null
              ? Value(DateTime(now.year, now.month, now.day))
              : const Value.absent(),
          quoteValidUntil: invoice.kind == DocumentKind.quote && invoice.quoteValidityDays != null
              ? Value(quoteValidUntil(now, invoice.quoteValidityDays!))
              : const Value.absent(),
          // A2-Nachtrag: Fälligkeit konsistent aus Belegdatum + Zahlungsziel.
          dueDate: invoice.kind == DocumentKind.invoice && invoice.paymentNetDays != null
              ? Value(DateTime(
                  invoice.issueDate.year, invoice.issueDate.month, invoice.issueDate.day + invoice.paymentNetDays!))
              : const Value.absent(),
          // C15 E-Rechnung: strukturierte Parteien einfrieren (nur bei
          // E-Rechnungs-Dokumentarten; Angebote & Co. brauchen sie nicht).
          eInvoiceSnapshot: Value(
            isEInvoiceKind(invoice.kind)
                ? encodeEInvoiceSnapshot(
                    company,
                    customer,
                    contact: contact,
                    buyerAddress: addressing.billingAddress,
                    shipTo: addressing.site?.shipTo,
                  )
                : null,
          ),
          // Audit-Befund 2026-10-17 (Abweichungen.md Abschnitt 2.1):
          // Texte zum Finalisierungszeitpunkt einfrieren, damit eine
          // spätere Änderung an den Firmeneinstellungen das PDF dieser
          // Rechnung nicht mehr verändert (siehe `invoice_pdf_builder.dart`).
          pdfIntroTextSnapshot: Value(introTextFor(company, invoice.kind)),
          pdfClosingTextSnapshot: Value(closingTextFor(company, invoice.kind)),
          pdfFooterTextSnapshot: Value(company.pdfFooterText),
          // Parität offline/online: Layout, Logo und Fußzeilenspalten
          // ebenso einfrieren — spätere Änderungen lassen den Beleg gleich.
          pdfLayoutSnapshot: Value(company.pdfLayout),
          pdfLogoSnapshot: Value(company.pdfLogoBase64),
          pdfFooterColumnsSnapshot: Value(company.pdfFooterColumns),
        ),
      );

      if (company.lagerbestandEnabled) {
        if (shouldBookStockReturnOnCreditNoteFinalize(kind: invoice.kind)) {
          await _bookStockReturnOnCreditNoteFinalize(
            companyId: companyId,
            items: items,
            referenceLabel: invoiceNumber,
          );
        } else {
          await _bookStockOnFinalize(
            companyId: companyId,
            invoice: invoice,
            items: items,
            referenceLabel: invoiceNumber,
            withdrawalBins: withdrawalBins,
          );
        }
      }

      return findById(companyId: companyId, id: id);
    });
  }

  Future<DocumentKind?> _predecessorKind(Invoice invoice) async {
    if (invoice.convertedFromId == null) return null;
    final predecessor = await (_db.select(_db.invoices)
          ..where((i) => i.id.equals(invoice.convertedFromId!)))
        .getSingleOrNull();
    return predecessor?.kind;
  }

  /// Nur Positionen vom Typ Artikel (`InvoiceItemKind.article`) mit
  /// gesetzter `articleId` haben einen Lagerbestand — Stunden/Freitext
  /// werden ignoriert. Mehrere Positionen desselben Artikels in einem
  /// Dokument werden aufsummiert (eine Lese-/Schreib-Runde pro Artikel
  /// statt pro Position).
  Map<String, Decimal> _aggregateArticleQuantities(List<InvoiceItem> items) {
    final quantityByArticle = <String, Decimal>{};
    for (final item in items) {
      if (item.kind == InvoiceItemKind.article && item.articleId != null) {
        quantityByArticle[item.articleId!] =
            (quantityByArticle[item.articleId!] ?? Decimal.zero) + Decimal.parse(item.quantity);
      }
    }
    return quantityByArticle;
  }

  /// C5.1 Lagerbestand (Nachtrag 2026-10-19) — siehe
  /// `stock_booking_service.dart` für die Entscheidungsregel, wann
  /// überhaupt gebucht wird. Schreibt seit C5.3 ("Das muss alles
  /// dokumentiert werden") zusätzlich eine unveränderliche
  /// [StockMovements]-Zeile je gebuchtem Artikel, in derselben
  /// Transaktion wie die eigentliche Bestandsänderung.
  Future<void> _bookStockOnFinalize({
    required String companyId,
    required Invoice invoice,
    required List<InvoiceItem> items,
    required String referenceLabel,
    Map<String, String> withdrawalBins = const {},
  }) async {
    final predecessorKind = await _predecessorKind(invoice);
    if (!shouldBookStockOnFinalize(kind: invoice.kind, predecessorKind: predecessorKind)) {
      return;
    }
    await (_db.update(_db.invoices)..where((i) => i.id.equals(invoice.id)))
        .write(const InvoicesCompanion(stockBooked: Value(true)));

    final ledger = StockLedger(_db);
    for (final entry in _aggregateArticleQuantities(items).entries) {
      await ledger.withdraw(
        companyId: companyId,
        articleId: entry.key,
        quantity: entry.value.toDouble(),
        type: StockMovementType.documentBooking,
        preferredBinKey: withdrawalBins[entry.key],
        referenceLabel: referenceLabel,
      );
    }
  }

  /// C5-Nachtrag (Kay-Entscheidung 2026-10-21) — Rückbuchung beim
  /// Finalisieren einer Gutschrift. Bewusst eine eigene, einfachere
  /// Methode statt [_bookStockOnFinalize] mit einem "Vorzeichen"-Flag:
  /// eine Gutschrift braucht keine Vorgänger-Ketten-Prüfung
  /// (`shouldBookStockReturnOnCreditNoteFinalize` bucht immer, siehe
  /// Doc-Kommentar dort) und keine Warnung bei zu wenig Bestand — ein
  /// Lagerzugang kann nie "zu wenig Bestand" verursachen.
  Future<void> _bookStockReturnOnCreditNoteFinalize({
    required String companyId,
    required List<InvoiceItem> items,
    required String referenceLabel,
  }) async {
    final ledger = StockLedger(_db);
    for (final entry in _aggregateArticleQuantities(items).entries) {
      // C5.4: Rückgabe an den Standardplatz, sonst „nicht zugeordnet“.
      await ledger.book(
        companyId: companyId,
        articleId: entry.key,
        delta: entry.value.toDouble(),
        type: StockMovementType.creditNoteReturn,
        binKey: await ledger.defaultReceiptBin(companyId: companyId, articleId: entry.key),
        referenceLabel: referenceLabel,
      );
    }
  }

  /// C5.4-Nachtrag (Kay, 16.11.2026: „Bei Entnahme auch einen Lagerplatz
  /// vorschlagen, wenn einer hinterlegt ist“): je zu entnehmendem Artikel
  /// der vorgeschlagene Platz und alle Plätze mit Bestand. Leer, wenn
  /// nicht gebucht wird oder die Firma noch keine Plätze angelegt hat.
  Future<List<WithdrawalSuggestion>> withdrawalSuggestions({
    required String companyId,
    required String id,
  }) async {
    final company = await (_db.select(_db.companies)..where((c) => c.id.equals(companyId))).getSingleOrNull();
    if (company == null || !company.lagerbestandEnabled) return const [];
    final hasBins = await (_db.select(_db.storageBins)..where((b) => b.companyId.equals(companyId))..limit(1))
        .getSingleOrNull();
    if (hasBins == null) return const [];
    final invoice = await findById(companyId: companyId, id: id);
    if (invoice == null || invoice.status != InvoiceStatus.draft) return const [];
    if (!shouldBookStockOnFinalize(kind: invoice.kind, predecessorKind: await _predecessorKind(invoice))) {
      return const [];
    }
    final ledger = StockLedger(_db);
    final result = <WithdrawalSuggestion>[];
    for (final entry in _aggregateArticleQuantities(await itemsFor(id)).entries) {
      final article = await (_db.select(_db.articles)..where((a) => a.id.equals(entry.key))).getSingleOrNull();
      if (article == null) continue;
      result.add(WithdrawalSuggestion(
        article: article,
        quantity: entry.value.toDouble(),
        suggestedBinKey: await ledger.suggestWithdrawalBin(companyId: companyId, articleId: article.id),
        stocks: await ledger.stocksFor(companyId: companyId, articleId: article.id),
      ));
    }
    return result;
  }

  /// Prüft **ohne zu buchen**, ob das Finalisieren von [id] einen oder
  /// mehrere Artikel unter 0 bringen würde — für einen Warnhinweis vor
  /// dem eigentlichen Finalisieren (Kay-Entscheidung: "Nur warnen,
  /// trotzdem erlauben", nicht blockieren). Liefert eine leere Liste,
  /// wenn das Modul aus ist, das Dokument laut
  /// `shouldBookStockOnFinalize()` ohnehin nicht buchen würde, oder
  /// überall genug Bestand vorhanden ist.
  Future<List<StockWarning>> checkStockBeforeFinalize({
    required String companyId,
    required String id,
  }) async {
    final company =
        await (_db.select(_db.companies)..where((c) => c.id.equals(companyId))).getSingleOrNull();
    if (company == null || !company.lagerbestandEnabled) return const [];

    final invoice = await findById(companyId: companyId, id: id);
    if (invoice == null) return const [];
    final predecessorKind = await _predecessorKind(invoice);
    if (!shouldBookStockOnFinalize(kind: invoice.kind, predecessorKind: predecessorKind)) {
      return const [];
    }

    final items = await itemsFor(id);
    final warnings = <StockWarning>[];
    for (final entry in _aggregateArticleQuantities(items).entries) {
      final article =
          await (_db.select(_db.articles)..where((a) => a.id.equals(entry.key))).getSingleOrNull();
      if (article == null) continue;
      final requested = entry.value.toDouble();
      if (article.stockQuantity - requested < 0) {
        warnings.add(
          StockWarning(
            articleId: article.id,
            articleName: article.name,
            availableQuantity: article.stockQuantity,
            requestedQuantity: requested,
          ),
        );
      }
    }
    return warnings;
  }

  /// Wandelt ein **finalisiertes** Angebot/Auftrag in einen neuen
  /// **Entwurf** einer anderen Dokumentart um (Kay-Nachtrag
  /// 2026-10-16). Erzeugt bewusst einen Entwurf statt direkt zu
  /// finalisieren — der Nutzer kann Positionen/Daten vor dem endgültigen
  /// Abschluss noch prüfen und anpassen, exakt wie bei jedem anderen
  /// neuen Dokument. Stunden-Positionen werden beim Umwandeln in einen
  /// Lieferschein automatisch **weggelassen** statt die Umwandlung ganz
  /// zu verweigern (Kay: "Lieferscheine ... KEINE Stunden" ist eine
  /// Regel für den Lieferschein selbst, keine Blockade der Umwandlung).
  ///
  /// Wirft [ArgumentError] bei einer nicht erlaubten Umwandlung (siehe
  /// [allowedConversionTargets]) und [StateError], wenn die Quelle
  /// nicht existiert oder noch nicht finalisiert ist. `null` wird nie
  /// zurückgegeben — anders als bei [finalize] ist ein ungültiger
  /// Aufruf hier immer ein Programmfehler des Aufrufers, kein normaler
  /// "nichts zu tun"-Fall.
  /// Übernommen wird standardmäßig **alles**; [itemIds] schränkt auf die
  /// gewählten Quellpositionen ein (`null` = alle, Kay 17.12.2026: „default
  /// alles übernommen, aktiv deaktivieren“).
  ///
  /// Auftrag ohne Festpreis → Rechnung (C3.2, Nachtrag 2026-10-20): die
  /// geplanten Stunden-Positionen bleiben wie alle anderen in ihren
  /// Gruppen. Die tatsächlich gebuchten Ist-Stunden — **eine Position je
  /// Rolle** (C3.4, Kay 2026-11-03), Preis aus der Auftrags-Position
  /// derselben Rolle, sonst Verrechnungssatz, siehe
  /// `billBookedHoursByRole` — kommen nur dazu, wenn ihre Rolle in
  /// [bookedHourRoles] steht (Schlüssel `BookedHoursLine.selectionKey`,
  /// Vorschau über [bookedHoursPreview]). Bis 0.22.1 ersetzten sie die
  /// geplanten Stunden still; dabei fielen Stunden-Gruppen weg (Kay
  /// 17.12.2026). [timeEntryRepository] ist `null` bei ausgeschaltetem
  /// Zeiterfassungs-Modul — dann gibt es keine Ist-Stunden.
  Future<Invoice> convertTo({
    required String companyId,
    required String sourceId,
    required DocumentKind targetKind,
    TimeEntryRepository? timeEntryRepository,
    Set<String>? itemIds,
    Set<String> bookedHourRoles = const {},
  }) async {
    return _db.transaction(() async {
      final source = await findById(companyId: companyId, id: sourceId);
      if (source == null) {
        throw StateError('Quelldokument $sourceId existiert nicht in Firma $companyId.');
      }
      if (source.status != InvoiceStatus.finalized || source.quoteRejected) {
        throw StateError('Nur finalisierte Dokumente können umgewandelt werden.');
      }
      final allowed = allowedConversionTargets[source.kind] ?? const {};
      if (!allowed.contains(targetKind)) {
        throw ArgumentError(
          'Umwandlung von ${source.kind.name} nach ${targetKind.name} ist nicht erlaubt.',
        );
      }

      final sourceItems = await itemsFor(sourceId);
      final newItems = <InvoiceItemInput>[
        for (final item in convertibleItems(sourceItems, targetKind))
          if (itemIds == null || itemIds.contains(item.id))
            InvoiceItemInput(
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
              sourceItemId: item.id,
            ),
      ];
      if (bookedHourRoles.isNotEmpty && timeEntryRepository != null) {
        for (final line in await _bookedHoursLines(source, sourceItems, targetKind, timeEntryRepository)) {
          if (!bookedHourRoles.contains(line.selectionKey)) continue;
          newItems.add(
            InvoiceItemInput(
              kind: InvoiceItemKind.hours,
              description: line.description,
              quantity: line.hours,
              unitPriceCents: line.unitPriceCents,
              vatRatePercent: line.vatRatePercent,
              unit: line.unit,
              groupLabel: line.groupLabel,
              staffRoleId: line.staffRoleId,
            ),
          );
        }
      }
      if (newItems.isEmpty) throw StateError('Keine Positionen zum Übernehmen gewählt.');

      return _insertSuccessor(source, targetKind, newItems);
    });
  }

  /// Positionen, die eine Umwandlung nach [targetKind] überhaupt
  /// übernehmen kann: ein Lieferschein enthält nie Stunden (bestehende
  /// Regel).
  static List<InvoiceItem> convertibleItems(List<InvoiceItem> items, DocumentKind targetKind) => [
        for (final item in items)
          if (!(targetKind == DocumentKind.deliveryNote && item.kind == InvoiceItemKind.hours)) item,
      ];

  /// Gebuchte Ist-Stunden je Rolle, die beim Umwandeln von [sourceId] nach
  /// [targetKind] zusätzlich angeboten werden — nur Auftrag ohne Festpreis
  /// → Rechnung mit geplanten Stunden, nur Rollen mit gebuchter Zeit.
  Future<List<BookedHoursLine>> bookedHoursPreview({
    required String companyId,
    required String sourceId,
    required DocumentKind targetKind,
    required TimeEntryRepository timeEntryRepository,
  }) async {
    final source = await findById(companyId: companyId, id: sourceId);
    if (source == null) return const [];
    return _bookedHoursLines(source, await itemsFor(sourceId), targetKind, timeEntryRepository);
  }

  Future<List<BookedHoursLine>> _bookedHoursLines(
    Invoice source,
    List<InvoiceItem> sourceItems,
    DocumentKind targetKind,
    TimeEntryRepository timeEntryRepository,
  ) async {
    final plannedHours = sourceItems.where((i) => i.kind == InvoiceItemKind.hours).toList();
    if (source.kind != DocumentKind.order ||
        targetKind != DocumentKind.invoice ||
        source.isFixedPrice ||
        plannedHours.isEmpty) {
      return const [];
    }
    final bookedByRole = <String?, Decimal>{};
    for (final entry in await timeEntryRepository.listForInvoice(source.id)) {
      bookedByRole[entry.staffRoleId] =
          (bookedByRole[entry.staffRoleId] ?? Decimal.zero) + Decimal.parse(entry.hours.toString());
    }
    final roles = await (_db.select(_db.staffRoles)..where((r) => r.companyId.equals(source.companyId))).get();
    final lines = billBookedHoursByRole(
      bookedHoursByRole: bookedByRole,
      plannedItems: [
        for (final item in plannedHours)
          PlannedHoursItem(
            staffRoleId: item.staffRoleId,
            unitPriceCents: item.unitPriceCents,
            vatRatePercent: item.vatRatePercent,
            unit: item.unit,
            groupLabel: item.groupLabel,
          ),
      ],
      roles: [
        for (final r in roles) BillingRole(id: r.id, name: r.name, billingRateCents: r.hourlyBillingRateCents),
      ],
      // Eigene Sätze des Kunden haben Vorrang (Kay, 07.12.2026).
      customerRates: await CustomerHourlyRateRepository(_db).ratesFor(companyId: source.companyId, customerId: source.customerId),
    );
    // Die 0-h-Zeile „nichts gebucht“ bietet nichts an.
    return [for (final line in lines) if (line.hours > Decimal.zero) line];
  }

  /// Nachfolger-Entwurf aus [source] (Umwandeln, Aufteilen): Kopfdaten
  /// wandern mit, Belegdatum heute, Herkunftsbezug auf [source].
  Future<Invoice> _insertSuccessor(Invoice source, DocumentKind targetKind, List<InvoiceItemInput> newItems) async {
      final companyId = source.companyId;
      final sourceId = source.id;
      final id = _uuid.v4();
      final now = DateTime.now();
      await _db.into(_db.invoices).insert(
            InvoicesCompanion.insert(
              id: id,
              companyId: companyId,
              customerId: source.customerId,
              kind: Value(targetKind),
              status: InvoiceStatus.draft,
              issueDate: now,
              serviceDate: source.serviceDate,
              serviceDateEnd: Value(source.serviceDateEnd),
              paymentTerms: Value(source.paymentTerms),
              // A2-Nachtrag: Auftrag → Rechnung übernimmt die Bedingung sichtbar.
              paymentTermId: Value(source.paymentTermId),
              paymentTermLabel: Value(source.paymentTermLabel),
              paymentNetDays: Value(source.paymentNetDays),
              skontoPercent: Value(source.skontoPercent),
              skontoDays: Value(source.skontoDays),
              notes: Value(source.notes),
              // C1 Projekte: Umwandlung bleibt im selben Projektkontext —
              // der Nutzer kann die Zuordnung danach wie jedes andere
              // Entwurfsfeld ändern.
              projectId: Value(source.projectId),
              contactId: Value(source.contactId),
              // Standort wandert mit; die Anschriftwahl nicht, weil die
              // Dokumentart wechselt (Kay, 07.12.2026).
              siteId: Value(source.siteId),
              siteDetail: Value(source.siteDetail),
              // C3.2: Festpreis-Kennzeichen wandert mit, gleiches Prinzip
              // wie projectId.
              isFixedPrice: Value(source.isFixedPrice),
              convertedFromId: Value(sourceId),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _replaceItems(id, newItems);
      return (await findById(companyId: companyId, id: id))!;
  }

  /// Alle Dokumente, die per [convertTo] aus [sourceId] entstanden sind
  /// — für die Anzeige "Daraus erstellt: ..." auf dem Quelldokument.
  Future<List<Invoice>> listConvertedFrom(String sourceId) =>
      (_db.select(_db.invoices)..where((i) => i.convertedFromId.equals(sourceId))).get();

  /// Alle Belege eines Standorts (Kay, 07.12.2026), neueste zuerst.
  Future<List<Invoice>> listForSite({required String companyId, required String siteId}) =>
      (_db.select(_db.invoices)
            ..where((i) => i.companyId.equals(companyId) & i.siteId.equals(siteId))
            ..orderBy([(i) => OrderingTerm.desc(i.issueDate)]))
          .get();

  /// Alle einem Projekt zugeordneten Dokumente, **über alle
  /// [DocumentKind]s hinweg** (C1) — die Projektansicht zeigt bewusst
  /// Angebot/Auftrag/Rechnung/Lieferschein/Proforma gemeinsam, nicht nur
  /// Rechnungen.
  Future<List<Invoice>> listForProject({required String companyId, required String projectId}) =>
      (_db.select(_db.invoices)
            ..where((i) => i.companyId.equals(companyId) & i.projectId.equals(projectId))
            ..orderBy([(i) => OrderingTerm.desc(i.updatedAt)]))
          .get();

  /// C13 Abschlagsrechnungen (Kay-Priorisierungsentscheidung 2026-10-17,
  /// aufgeschlüsselt seit Nachtrag 2026-10-21: "Diese müssen
  /// aufgeschlüsselt werden und die Rechnungsnummern der Teilzahlungen
  /// müssen aufgelistet werden") — alle **finalisierten**
  /// Abschlagsrechnungen, die per [convertTo] aus demselben
  /// Quelldokument (typischerweise ein Auftrag) wie [orderId] entstanden
  /// sind, einzeln mit ihrer Rechnungsnummer und ihrem Bruttobetrag —
  /// für die Abzugszeilen in einer Schlussrechnung (PDF + Editor zeigen
  /// jede Teilzahlung einzeln, statt nur eine Summe ohne Herkunft).
  /// Arbeitsvorgabe (siehe Doc-Kommentar bei `Invoices.isAdvancePayment`):
  /// jeder Betrag enthält die volle USt der jeweiligen Abschlagsrechnung,
  /// keine Nettobetrachtung. Sortiert nach Rechnungsnummer, damit die
  /// Reihenfolge nicht von der (für den Leser bedeutungslosen)
  /// internen Erstellungsreihenfolge abhängt.
  Future<List<AdvancePaymentEntry>> listAdvancePaymentsForOrder(String orderId) async {
    final converted = await listConvertedFrom(orderId);
    final entries = <AdvancePaymentEntry>[];
    for (final doc in converted) {
      if (doc.kind == DocumentKind.invoice &&
          doc.isAdvancePayment &&
          doc.status == InvoiceStatus.finalized && !await isClosed(doc.id)) {
        final total = (await totalsFor(doc.id)).totalGross;
        entries.add(AdvancePaymentEntry(invoiceNumber: doc.invoiceNumber!, amountGross: total));
      }
    }
    entries.sort((a, b) => a.invoiceNumber.compareTo(b.invoiceNumber));
    return entries;
  }

  /// Summe von [listAdvancePaymentsForOrder] — für Stellen, die nur den
  /// Gesamtbetrag brauchen, nicht die Aufschlüsselung.
  Future<Money> sumAdvancePaymentsForOrder(String orderId) async {
    final entries = await listAdvancePaymentsForOrder(orderId);
    return entries.fold<Money>(Money.zero(), (sum, e) => sum + e.amountGross);
  }

  /// Materialabschlagsrechnung (C3.2, Nachtrag 2026-10-20: "Für einen
  /// Auftrag möchte ich eine Materialabschlagsrechnung erstellen können:
  /// Alle Artikel / Ausgewählte Freitexte"). Nutzt bewusst die
  /// bestehende Abschlagsrechnung (`isAdvancePayment`, C13) wieder statt
  /// eines eigenen Dokumenttyps (Kay-Entscheidung auf Rückfrage) — der
  /// entstehende Entwurf ist technisch eine ganz normale
  /// Abschlagsrechnung, nur mit einer **Teilmenge** der Positionen
  /// vorausgefüllt (anders als [createCreditNoteDraft]/[convertTo], die
  /// immer ALLE Positionen kopieren), und bleibt vor dem Finalisieren
  /// frei editierbar. [includeAllArticles] übernimmt jede Artikel-
  /// Position vollständig; [selectedFreetextItemIds] übernimmt gezielt
  /// einzelne Freitext-Positionen (Stunden-Positionen werden nie
  /// übernommen — eine Materialabschlagsrechnung ist per Definition
  /// Material, siehe Nachtrag). Wirft [ArgumentError], wenn danach keine
  /// einzige Position übrig bleibt (sonst ein stiller Leer-Entwurf ohne
  /// erkennbaren Grund).
  Future<Invoice> createMaterialAdvanceDraft({
    required String companyId,
    required String sourceOrderId,
    bool includeAllArticles = false,
    Set<String> selectedFreetextItemIds = const {},
  }) async {
    return _db.transaction(() async {
      final source = await findById(companyId: companyId, id: sourceOrderId);
      if (source == null) {
        throw StateError('Auftrag $sourceOrderId existiert nicht in Firma $companyId.');
      }
      if (source.kind != DocumentKind.order) {
        throw ArgumentError('Eine Materialabschlagsrechnung kann nur zu einem Auftrag erstellt werden.');
      }
      if (source.status != InvoiceStatus.finalized || source.quoteRejected) {
        throw StateError('Nur ein finalisierter Auftrag kann eine Materialabschlagsrechnung erhalten.');
      }

      final sourceItems = await itemsFor(sourceOrderId);
      final newItems = [
        for (final item in sourceItems)
          if ((includeAllArticles && item.kind == InvoiceItemKind.article) ||
              (item.kind == InvoiceItemKind.text && selectedFreetextItemIds.contains(item.id)))
            InvoiceItemInput(
              kind: item.kind,
              articleId: item.articleId,
              description: item.description,
              quantity: Decimal.parse(item.quantity),
              unitPriceCents: item.unitPriceCents,
              vatRatePercent: item.vatRatePercent,
              unit: item.unit,
              discountPercent: item.discountPercent,
              groupLabel: item.groupLabel,
            ),
      ];
      if (newItems.isEmpty) {
        throw ArgumentError(
          'Materialabschlagsrechnung ohne jede gewählte Position — "Alle Artikel" oder '
          'mindestens einen Freitext auswählen.',
        );
      }

      final id = _uuid.v4();
      final now = DateTime.now();
      await _db.into(_db.invoices).insert(
            InvoicesCompanion.insert(
              id: id,
              companyId: companyId,
              customerId: source.customerId,
              kind: const Value(DocumentKind.invoice),
              status: InvoiceStatus.draft,
              issueDate: now,
              serviceDate: source.serviceDate,
              serviceDateEnd: Value(source.serviceDateEnd),
              projectId: Value(source.projectId),
              contactId: Value(source.contactId),
              siteId: Value(source.siteId),
              siteDetail: Value(source.siteDetail),
              isAdvancePayment: const Value(true),
              convertedFromId: Value(sourceOrderId),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _replaceItems(id, newItems);
      return (await findById(companyId: companyId, id: id))!;
    });
  }

  /// Rechnung als neuen, nummernlosen Entwurf kopieren. Die Originalrechnung
  /// bleibt unverändert. Bei einer Korrektur bleibt die Leistungskette erhalten.
  Future<Invoice> copyInvoiceDraft({required String companyId, required String invoiceId}) =>
      copyAsDraft(companyId: companyId, sourceId: invoiceId);

  /// „Kopie als neuen Entwurf“ (Dokumentfluss-Nachtrag, Kay 12.12.2026):
  /// jede Dokumentart außer der Gutschrift, aus Entwurf oder finalisiertem
  /// Beleg. Die Kopie ist ein eigener, nummernloser Entwurf derselben Art,
  /// **keine** Umwandlung: kein Herkunftsbezug, keine Nummer, kein
  /// Versand-/Zahlungs-/Ablehnungsstatus, keine PDF-Fassungen, keine
  /// Schnappschüsse. Kays Festlegung „frisch ab heute“: Beleg- und
  /// Leistungsdatum heute, Fristen als Tage neu ab heute.
  ///
  /// [itemIds] wählt die Positionen (Reihenfolge und Gruppen bleiben);
  /// `null` = alle. Kunde, Projekt, Mengen und Preise sind danach wie in
  /// jedem Entwurf änderbar.
  Future<Invoice> copyAsDraft({required String companyId, required String sourceId, Set<String>? itemIds}) =>
      _db.transaction(() async {
        final source = await findById(companyId: companyId, id: sourceId);
        if (source == null) throw StateError('Beleg nicht gefunden.');
        if (!copyableDocumentKinds.contains(source.kind.name)) {
          throw ArgumentError('Eine Gutschrift lässt sich nicht kopieren.');
        }
        final items = [
          for (final i in await itemsFor(sourceId))
            if (itemIds == null || itemIds.contains(i.id))
              InvoiceItemInput(
                kind: i.kind,
                articleId: i.articleId,
                description: i.description,
                quantity: Decimal.parse(i.quantity),
                unitPriceCents: i.unitPriceCents,
                vatRatePercent: i.vatRatePercent,
                unit: i.unit,
                discountPercent: i.discountPercent,
                groupLabel: i.groupLabel,
                staffRoleId: i.staffRoleId,
              ),
        ];
        if (items.isEmpty) throw ArgumentError('Bitte mindestens eine Position übernehmen.');
        // Eine Kopie einer stornierten Rechnung ist ihre Korrektur und bleibt
        // in der Leistungskette (wie bisher bei „Rechnung kopieren“).
        final corrected = source.kind == DocumentKind.invoice &&
            (await listCreditNotesForInvoice(sourceId)).any((d) => d.isCancellation);
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final draft = await createDraft(
          companyId: companyId,
          customerId: source.customerId,
          kind: source.kind,
          issueDate: today,
          serviceDate: today,
          paymentTerms: source.paymentTerms,
          notes: source.notes,
          projectId: source.projectId,
          contactId: source.contactId,
          // Ein inzwischen archivierter Standort wird nicht übernommen.
          siteId: Value(await _validSite(
            companyId: companyId,
            customerId: source.customerId,
            siteId: source.siteId,
            explicit: false,
          )),
          siteDetail: source.siteDetail,
          addressChoice: source.addressChoice,
          isAdvancePayment: source.isAdvancePayment,
          isFixedPrice: source.isFixedPrice,
          quoteValidityDays: source.kind == DocumentKind.quote ? Value(source.quoteValidityDays) : const Value.absent(),
          terms: source.paymentTermLabel == null || source.paymentNetDays == null
              ? null
              : (
                  termId: source.paymentTermId,
                  label: source.paymentTermLabel!,
                  netDays: source.paymentNetDays!,
                  skontoPercent: source.skontoPercent,
                  skontoDays: source.skontoDays,
                ),
          items: items,
        );
        if (corrected) {
          await (_db.update(_db.invoices)..where((i) => i.id.equals(draft.id))).write(
            InvoicesCompanion(convertedFromId: Value(source.convertedFromId ?? source.id)),
          );
        }
        return (await findById(companyId: companyId, id: draft.id))!;
      });

  /// Wie viel jeder Position von [sourceId] schon in Aufträgen und
  /// Rechnungen steckt, die daraus entstanden sind (Kay 12.12.2026).
  /// Gutschriften, Lieferscheine und Proforma zählen nicht.
  Future<Map<String, Decimal>> allocationFor({required String companyId, required String sourceId}) async {
    final source = await findById(companyId: companyId, id: sourceId);
    if (source == null) return const {};
    final successorItems = <SuccessorItem>[];
    for (final successor in await listConvertedFrom(sourceId)) {
      if (successor.companyId != companyId) continue;
      if (successor.kind != DocumentKind.order && successor.kind != DocumentKind.invoice) continue;
      for (final i in await itemsFor(successor.id)) {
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
    return allocatedQuantities(_splitSource(await itemsFor(sourceId)), successorItems);
  }

  static List<SplitSourceItem> _splitSource(List<InvoiceItem> items) => [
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

  /// Angebot auf mehrere Auftrags- und/oder Rechnungsentwürfe aufteilen
  /// (Dokumentfluss-Nachtrag, Kay 12.12.2026). Je Ziel die Menge jeder
  /// Angebotsposition; Positionen mit 0 fehlen dort. Alle Nachfolger
  /// entstehen in **einer** Transaktion — schlägt etwas fehl, entsteht
  /// keiner (kein halber Stand, keine Dublette beim erneuten Versuch).
  ///
  /// Mehr als die offene Menge (siehe [allocationFor]) nur mit [reuse];
  /// solche Positionen tragen `sourceReused`. Nichts wird finalisiert,
  /// gebucht oder versendet. Das Angebot selbst bleibt unverändert und ist
  /// ab dem ersten Nachfolger nicht mehr bearbeitbar ([isEditable]) —
  /// sonst stimmten Herkunft und Restmengen nicht mehr.
  Future<List<Invoice>> splitDocument({
    required String companyId,
    required String sourceId,
    required List<SplitTarget> targets,
    bool reuse = false,
  }) =>
      _db.transaction(() async {
        final source = await findById(companyId: companyId, id: sourceId);
        if (source == null) throw StateError('Beleg nicht gefunden.');
        if (source.status != InvoiceStatus.finalized || source.quoteRejected) {
          throw StateError('Nur ein finalisiertes, nicht abgelehntes Angebot lässt sich aufteilen.');
        }
        final sourceItems = await itemsFor(sourceId);
        final split = _splitSource(sourceItems);
        final allocated = await allocationFor(companyId: companyId, sourceId: sourceId);
        final error = validateSplit(
          sourceKind: source.kind.name,
          source: split,
          allocated: allocated,
          targets: targets,
          reuse: reuse,
        );
        if (error != null) throw ArgumentError(error);
        final reused = reusedItemIds(source: split, allocated: allocated, targets: targets);
        final created = <Invoice>[];
        for (final target in targets) {
          created.add(await _insertSuccessor(
            source,
            DocumentKind.values.byName(target.kind),
            [
              for (final item in sourceItems)
                if ((target.quantities[item.id] ?? Decimal.zero) > Decimal.zero)
                  InvoiceItemInput(
                    kind: item.kind,
                    articleId: item.articleId,
                    description: item.description,
                    quantity: target.quantities[item.id]!,
                    unitPriceCents: item.unitPriceCents,
                    vatRatePercent: item.vatRatePercent,
                    unit: item.unit,
                    discountPercent: item.discountPercent,
                    groupLabel: item.groupLabel,
                    staffRoleId: item.staffRoleId,
                    sourceItemId: item.id,
                    sourceReused: reused.contains(item.id),
                  ),
            ],
          ));
        }
        return created;
      });

  /// Vollstorno als sofort finalisierter Gegenbeleg im Gutschriftenkreis.
  /// Atomar mit Nummer und Original-Schnappschüssen; keine Warenrückgabe.
  Future<Invoice> cancelInvoice({required String companyId, required String invoiceId}) => _db.transaction(() async {
    final source = await findById(companyId: companyId, id: invoiceId);
    if (source == null || source.kind != DocumentKind.invoice || source.status != InvoiceStatus.finalized) {
      throw StateError('Nur eine finalisierte Rechnung kann storniert werden.');
    }
    if ((await listConvertedFrom(invoiceId)).any((d) => d.kind == DocumentKind.creditNote)) {
      throw StateError('Es existiert bereits eine Gutschrift oder ein Gutschriftentwurf. Bitte zuerst prüfen.');
    }
    final draft = await createCreditNoteDraft(companyId: companyId, invoiceId: invoiceId);
    final now = DateTime.now();
    final project = source.projectId == null
        ? null
        : await (_db.select(_db.projects)..where((p) => p.id.equals(source.projectId!))).getSingleOrNull();
    final year = project?.projectNumber == null ? now.year : project!.foundingYear!;
    final sequence = await _numberSequences.allocateNext(companyId: companyId, documentType: 'creditNote', year: year);
    final number = formatDocumentNumber(
      kind: DocumentKind.creditNote,
      year: year,
      number: sequence,
      projectNumber: project?.projectNumber,
    );
    // Kopiert bewusst die eingefrorenen Parteien und Darstellungsdaten,
    // nicht zwischenzeitlich geänderte Firmen-/Kundenstammdaten.
    await (_db.update(_db.invoices)..where((i) => i.id.equals(draft.id))).write(
      source
          .toCompanion(false)
          .copyWith(
            id: Value(draft.id),
            kind: const Value(DocumentKind.creditNote),
            isCancellation: const Value(true),
            invoiceNumber: Value(number),
            numberYear: Value(year),
            issueDate: Value(DateTime(now.year, now.month, now.day)),
            convertedFromId: Value(source.id),
            notes: Value('Storno zu Rechnung ${source.invoiceNumber}.'),
            createdAt: Value(now),
            updatedAt: Value(now),
            finalizedAt: Value(now),
            paymentStatus: const Value(PaymentStatus.open),
            paidAt: const Value(null),
            dueDate: const Value(null),
            paymentTerms: const Value(null),
            paymentTermId: const Value(null),
            paymentTermLabel: const Value(null),
            paymentNetDays: const Value(null),
            skontoPercent: const Value(null),
            skontoDays: const Value(null),
            isAdvancePayment: const Value(false),
            isFixedPrice: const Value(false),
            stockBooked: const Value(false),
            pdfIntroTextSnapshot: Value('Storno zu Rechnung ${source.invoiceNumber}.'),
            pdfClosingTextSnapshot: const Value(null),
          ),
    );
    return (await findById(companyId: companyId, id: draft.id))!;
  });

  /// Gutschriften (Kay-Entscheidung 2026-10-19: "Gutschriften bekommen
  /// einen eigenen Nummernkreis"). **Bewusst NICHT über [convertTo]**,
  /// obwohl die Mechanik (Positionen kopieren, Entwurf mit
  /// `convertedFromId` anlegen) identisch wäre: [convertTo] setzt
  /// voraus, dass die Quelle ein Eintrag in [allowedConversionTargets]
  /// ist, und genau DAS würde [isEditable] für JEDE Rechnung bis zur
  /// ersten Gutschrift wieder aufschließen (siehe Doc-Kommentar dort) —
  /// eine finalisierte Rechnung muss aber immer sofort unveränderlich
  /// bleiben. Deshalb eine eigenständige, schlankere Methode, die
  /// `invoices.kind` nie in [allowedConversionTargets] einträgt.
  ///
  /// Kopiert die Positionen 1:1 (volle Gutschrift) — Kay kann den
  /// entstandenen Entwurf vor dem Finalisieren wie jeden anderen
  /// Entwurf auf eine Teil-Gutschrift herunterkürzen. Arbeitsvorgabe
  /// wie bei C13: volle USt der Originalpositionen, keine
  /// Nettobetrachtung.
  Future<Invoice> createCreditNoteDraft({
    required String companyId,
    required String invoiceId,
  }) async {
    return _db.transaction(() async {
      final source = await findById(companyId: companyId, id: invoiceId);
      if (source == null) {
        throw StateError('Rechnung $invoiceId existiert nicht in Firma $companyId.');
      }
      if (source.kind != DocumentKind.invoice) {
        throw ArgumentError('Eine Gutschrift kann nur zu einer Rechnung erstellt werden.');
      }
      if (source.status != InvoiceStatus.finalized || source.quoteRejected) {
        throw StateError('Nur eine finalisierte Rechnung kann eine Gutschrift erhalten.');
      }

      if ((await listConvertedFrom(invoiceId)).any((d) => d.isCancellation)) {
        throw StateError('Diese Rechnung wurde bereits storniert.');
      }
      final sourceItems = await itemsFor(invoiceId);
      final newItems = [
        for (final item in sourceItems)
          InvoiceItemInput(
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
          ),
      ];

      final id = _uuid.v4();
      final now = DateTime.now();
      await _db.into(_db.invoices).insert(
            InvoicesCompanion.insert(
              id: id,
              companyId: companyId,
              customerId: source.customerId,
              kind: const Value(DocumentKind.creditNote),
              status: InvoiceStatus.draft,
              issueDate: now,
              serviceDate: source.serviceDate,
              serviceDateEnd: Value(source.serviceDateEnd),
              projectId: Value(source.projectId),
              contactId: Value(source.contactId),
              siteId: Value(source.siteId),
              siteDetail: Value(source.siteDetail),
              addressChoice: Value(source.addressChoice),
              convertedFromId: Value(invoiceId),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _replaceItems(id, newItems);
      return (await findById(companyId: companyId, id: id))!;
    });
  }

  /// Alle **finalisierten** Gutschriften zu einer Rechnung — für die
  /// Anzeige im Rechnungseditor ("Gutschriften zu diesem Dokument") und
  /// als Abzug in Offene-Posten/EÜR (siehe `open_items_service.dart`/
  /// `euer_service.dart`). Arbeitsvorgabe wie bei
  /// [sumAdvancePaymentsForOrder]: volle USt der Gutschrift.
  Future<List<Invoice>> listCreditNotesForInvoice(String invoiceId) async {
    final converted = await listConvertedFrom(invoiceId);
    return [
      for (final doc in converted)
        if (doc.kind == DocumentKind.creditNote && doc.status == InvoiceStatus.finalized) doc,
    ];
  }

  /// Storniert oder durch finalisierte Gutschriften voll ausgeglichen — keine
  /// offene Forderung mehr (siehe `isInvoiceClosedByCredit` in `werkkern_core`).
  Future<bool> isClosed(String invoiceId) async {
    final credits = await listCreditNotesForInvoice(invoiceId);
    if (credits.isEmpty) return false;
    var credited = Money.zero();
    for (final doc in credits) {
      credited = credited + (await totalsFor(doc.id)).totalGross;
    }
    return isInvoiceClosedByCredit(
      cancelled: credits.any((d) => d.isCancellation),
      invoiceGrossCents: (await totalsFor(invoiceId)).totalGross.cents,
      creditedGrossCents: credited.cents,
    );
  }

  Future<Money> sumCreditNotesForInvoice(String invoiceId) async {
    var sum = Money.zero();
    for (final doc in await listCreditNotesForInvoice(invoiceId)) {
      sum = sum + (await totalsFor(doc.id)).totalGross;
    }
    return sum;
  }

  /// C12 Mahnwesen: manuell "als bezahlt markieren"/wieder zurücksetzen
  /// — kein Bankabgleich, keine Teilzahlungen (siehe Doc-Kommentar bei
  /// `Invoices.paymentStatus`). Nur für **finalisierte** Dokumente
  /// sinnvoll; ein Entwurf kennt keinen Zahlungsstatus im fachlichen
  /// Sinne.
  Future<Invoice?> markPaid({required String companyId, required String id}) async {
    final existing = await findById(companyId: companyId, id: id);
    if (existing == null || existing.status != InvoiceStatus.finalized) return null;
    await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(
      InvoicesCompanion(
        paymentStatus: const Value(PaymentStatus.paid),
        paidAt: Value(DateTime.now()),
      ),
    );
    return findById(companyId: companyId, id: id);
  }

  Future<Invoice?> markOpen({required String companyId, required String id}) async {
    final existing = await findById(companyId: companyId, id: id);
    if (existing == null || existing.status != InvoiceStatus.finalized) return null;
    await (_db.update(_db.invoices)..where((i) => i.id.equals(id))).write(
      const InvoicesCompanion(
        paymentStatus: Value(PaymentStatus.open),
        paidAt: Value(null),
      ),
    );
    return findById(companyId: companyId, id: id);
  }

  /// C12 Mahnwesen — Nachbesserung (Kay-Feedback 2026-10-17): das
  /// Fälligkeitsdatum muss sich **auch nachträglich an einer bereits
  /// finalisierten Rechnung** setzen/ändern lassen. Ursprünglich lief
  /// das ausschließlich über [update], das aber wie jedes andere Feld
  /// durch [isEditable] blockiert wird — eine Rechnung ist ab
  /// Finalisierung sofort gesperrt (siehe Doc-Kommentar dort), wodurch
  /// ein erst NACH der Finalisierung aktiviertes Mahnwesen-Modul für
  /// bereits bestehende Rechnungen nie ein Fälligkeitsdatum bekommen
  /// konnte — der eigentliche Grund für "es wird nirgends etwas
  /// angezeigt". Das Fälligkeitsdatum ist reine Nachverfolgung, kein
  /// Teil des festgeschriebenen Rechnungsinhalts (Positionen/Summen/
  /// Nummer bleiben unberührt) — deshalb hier bewusst **ohne**
  /// [isEditable]-Prüfung, analog zu [markPaid]/[markOpen].
  Future<Invoice?> setDueDate({required String companyId, required String id, DateTime? dueDate}) async {
    final existing = await findById(companyId: companyId, id: id);
    if (existing == null) return null;
    await (_db.update(_db.invoices)..where((i) => i.id.equals(id)))
        .write(InvoicesCompanion(dueDate: Value(dueDate)));
    return findById(companyId: companyId, id: id);
  }

  Future<bool> deleteDraft({required String companyId, required String id}) async {
    final existing = await findById(companyId: companyId, id: id);
    if (existing == null || existing.status != InvoiceStatus.draft) return false;
    // Wie online: gebuchte Zeiten sperren das Löschen.
    final times = await (_db.select(_db.timeEntries)..where((t) => t.invoiceId.equals(id))).get();
    if (times.isNotEmpty) {
      throw StateError('Auf diesen Entwurf sind Zeiten gebucht — erst die Zeitbuchungen umhängen oder löschen.');
    }
    final rows = await (_db.delete(_db.invoices)
          ..where((i) => i.id.equals(id) & i.companyId.equals(companyId)))
        .go();
    return rows > 0;
  }

  Future<InvoiceTotals> totalsFor(String invoiceId) async {
    final items = await itemsFor(invoiceId);
    return calculateInvoiceTotals([
      for (final item in items)
        InvoiceLineInput(
          quantity: Decimal.parse(item.quantity),
          unitPriceCents: item.unitPriceCents,
          vatRatePercent: item.vatRatePercent,
          discountPercent: item.discountPercent,
        ),
    ]);
  }

  Future<void> _replaceItems(String invoiceId, List<InvoiceItemInput> items) async {
    // Der Editor kennt die Herkunft nicht; bleibt die Position (gleiche
    // ID), bleibt auch ihre Herkunft (Kay 12.12.2026).
    final origins = {
      for (final old in await (_db.select(_db.invoiceItems)..where((i) => i.invoiceId.equals(invoiceId))).get())
        old.id: (old.sourceItemId, old.sourceReused),
    };
    await (_db.delete(_db.invoiceItems)..where((i) => i.invoiceId.equals(invoiceId))).go();
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      await _db.into(_db.invoiceItems).insert(
            InvoiceItemsCompanion.insert(
              id: item.id ?? _uuid.v4(),
              invoiceId: invoiceId,
              kind: item.kind,
              articleId: Value(item.articleId),
              description: item.description,
              quantity: item.quantity.toString(),
              unitPriceCents: item.unitPriceCents,
              vatRatePercent: item.vatRatePercent,
              unit: Value(item.unit),
              discountPercent: Value(item.discountPercent),
              groupLabel: Value(item.groupLabel),
              staffRoleId: Value(item.kind == InvoiceItemKind.hours ? item.staffRoleId : null),
              sortOrder: i,
              sourceItemId: Value(item.sourceItemId ?? origins[item.id]?.$1),
              sourceReused: Value(item.sourceItemId != null ? item.sourceReused : (origins[item.id]?.$2 ?? false)),
            ),
          );
    }
  }
}

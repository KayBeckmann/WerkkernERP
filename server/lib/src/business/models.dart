/// B1 Punkt 3 — Fachdaten im Online-Server (Kunden, Artikel, Dokumente).
/// Felder bewusst nah an der Offline-App (`lib/data/database/tables.dart`),
/// damit ein späterer Import (ADR-0001 B0.1) 1:1 abbildbar bleibt.
/// Jede Entität führt `companyId` direkt (ADR-0001 B0.5).
library;

import 'dart:convert';

import 'package:werkkern_core/werkkern_core.dart';

class Customer {
  const Customer({
    required this.id,
    required this.companyId,
    required this.name,
    this.address,
    this.email,
    this.phone,
    this.vatId,
    this.contactPerson,
    this.notes,
    required this.createdAt,
    this.invoiceEmail,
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
    this.sites = const [],
  });
  final String id;
  final String companyId;
  final String name;
  final String? address;

  /// Abweichende Rechnungsanschrift (Kay, 07.12.2026); gilt erst mit
  /// Straße, PLZ und Ort ([billingAddress]).
  final String? billingRecipient;
  final String? billingStreet;
  final String? billingPostalCode;
  final String? billingCity;
  final String? billingCountryCode;

  /// Standorte (Niederlassung, Objekt, Baustelle …), aktive zuerst.
  final List<CustomerSite> sites;

  PostalAddress? get billingAddress => billingAddressFromFields(
        recipient: billingRecipient,
        street: billingStreet,
        postalCode: billingPostalCode,
        city: billingCity,
        countryCode: billingCountryCode,
      );

  /// Hauptanschrift strukturiert, Freitext als Rückfall.
  PostalAddress get mainAddress => addressFromFields(
        street: street,
        postalCode: postalCode,
        city: city,
        countryCode: countryCode,
        freeText: address,
      );

  CustomerSite? site(String? id) => id == null ? null : sites.where((s) => s.id == id).firstOrNull;

  /// A2-Nachtrag: abweichende Zahlungsbedingung und Skonto-Modus
  /// (`company`/`none`/`custom`).
  final String? paymentTermId;
  final String skontoMode;
  final double? skontoPercent;
  final int? skontoDays;
  final String? email;
  final String? phone;
  final String? vatId;

  /// C15 E-Rechnung: strukturierte Anschrift (BG-8), Leitweg-ID (BT-10),
  /// Format `zugferd`/`xrechnung`.
  final String? street;
  final String? postalCode;
  final String? city;
  final String countryCode;
  final String? leitwegId;
  final String eInvoiceFormat;

  /// Altes Einzelfeld „Ansprechpartner“ — seit den Kontaktpersonen
  /// (Migration 22) leer; nur noch für ältere App-Fassungen gelesen.
  final String? contactPerson;
  final String? notes;
  final DateTime createdAt;

  /// Rechnungs-E-Mail (Kay 2026-11-09): hat beim Versand von
  /// Rechnungsdokumenten Vorrang vor Kontaktperson und allgemeiner E-Mail.
  final String? invoiceEmail;

  /// Kontaktpersonen in Anzeigereihenfolge.
  final List<CustomerContact> contacts;

  CustomerContact? contact(String? id) => id == null ? null : contacts.where((c) => c.id == id).firstOrNull;

  Customer withContacts(List<CustomerContact> contacts, {List<CustomerSite>? sites}) => Customer(
        id: id,
        companyId: companyId,
        name: name,
        address: address,
        email: email,
        phone: phone,
        vatId: vatId,
        contactPerson: contactPerson,
        notes: notes,
        createdAt: createdAt,
        invoiceEmail: invoiceEmail,
        contacts: contacts,
        street: street,
        postalCode: postalCode,
        city: city,
        countryCode: countryCode,
        leitwegId: leitwegId,
        eInvoiceFormat: eInvoiceFormat,
        paymentTermId: paymentTermId,
        skontoMode: skontoMode,
        skontoPercent: skontoPercent,
        skontoDays: skontoDays,
        billingRecipient: billingRecipient,
        billingStreet: billingStreet,
        billingPostalCode: billingPostalCode,
        billingCity: billingCity,
        billingCountryCode: billingCountryCode,
        sites: sites ?? this.sites,
      );

  Customer copyWithPaymentTerm(String? termId) => Customer(
        id: id,
        companyId: companyId,
        name: name,
        address: address,
        email: email,
        phone: phone,
        vatId: vatId,
        contactPerson: contactPerson,
        notes: notes,
        createdAt: createdAt,
        invoiceEmail: invoiceEmail,
        contacts: contacts,
        street: street,
        postalCode: postalCode,
        city: city,
        countryCode: countryCode,
        leitwegId: leitwegId,
        eInvoiceFormat: eInvoiceFormat,
        paymentTermId: termId,
        skontoMode: skontoMode,
        skontoPercent: skontoPercent,
        skontoDays: skontoDays,
        billingRecipient: billingRecipient,
        billingStreet: billingStreet,
        billingPostalCode: billingPostalCode,
        billingCity: billingCity,
        billingCountryCode: billingCountryCode,
        sites: sites,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'email': email,
        'phone': phone,
        'vatId': vatId,
        'contactPerson': contactPerson,
        'notes': notes,
        'createdAt': createdAt.toIso8601String(),
        'invoiceEmail': invoiceEmail,
        'contacts': [for (final c in contacts) c.toJson()],
        'street': street,
        'postalCode': postalCode,
        'city': city,
        'countryCode': countryCode,
        'leitwegId': leitwegId,
        'eInvoiceFormat': eInvoiceFormat,
        'paymentTermId': paymentTermId,
        'skontoMode': skontoMode,
        'skontoPercent': skontoPercent,
        'skontoDays': skontoDays,
        'billingRecipient': billingRecipient,
        'billingStreet': billingStreet,
        'billingPostalCode': billingPostalCode,
        'billingCity': billingCity,
        'billingCountryCode': billingCountryCode,
        'sites': [for (final s in sites) s.toJson()],
      };
}

/// Standort eines Kunden (Kay, 07.12.2026): Niederlassung, Filiale,
/// Mietobjekt, Baustelle oder Werk. Mit Belegen, Projekten oder
/// wiederkehrenden Rechnungen wird er archiviert statt gelöscht.
class CustomerSite {
  const CustomerSite({
    required this.id,
    required this.companyId,
    required this.customerId,
    required this.name,
    this.reference,
    this.street,
    this.postalCode,
    this.city,
    this.countryCode = 'DE',
    this.notes,
    this.archived = false,
    required this.createdAt,
  });
  final String id;
  final String companyId;
  final String customerId;
  final String name;

  /// Standort- oder Kostenstellennummer des Kunden.
  final String? reference;
  final String? street;
  final String? postalCode;
  final String? city;
  final String countryCode;
  final String? notes;
  final bool archived;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'customerId': customerId,
        'name': name,
        'reference': reference,
        'street': street,
        'postalCode': postalCode,
        'city': city,
        'countryCode': countryCode,
        'notes': notes,
        'archived': archived,
        'createdAt': createdAt.toIso8601String(),
      };
}

/// Kontaktperson eines Kunden (z. B. Max, Betriebstechniker) — kann
/// Angeboten/Aufträgen/Rechnungen zugewiesen werden.
class CustomerContact {
  const CustomerContact({
    required this.id,
    required this.companyId,
    required this.customerId,
    required this.name,
    this.role,
    this.email,
    this.phone,
    this.sortOrder = 0,
    this.siteId,
  });
  final String id;
  final String companyId;
  final String customerId;
  final String name;

  /// Funktion beim Kunden, z. B. „Buchhaltung“.
  final String? role;
  final String? email;
  final String? phone;
  final int sortOrder;

  /// Ansprechpartner vor Ort an diesem Standort; `null` = ganzer Kunde.
  final String? siteId;

  Map<String, Object?> toJson() =>
      {'id': id, 'name': name, 'role': role, 'email': email, 'phone': phone, 'siteId': siteId};
}

/// Artikel wie offline: [salePriceCents] ist der **manuelle** Netto-
/// Verkaufspreis; ohne ihn kalkuliert der Server aus Standardlieferant +
/// Artikelgruppen-Aufschlag (siehe `suppliers.dart`). Artikel werden wie
/// offline deaktiviert, nie gelöscht.
class Article {
  const Article({
    required this.id,
    required this.companyId,
    required this.name,
    this.unit,
    this.salePriceCents,
    required this.active,
    required this.createdAt,
    this.articleGroupId,
    this.defaultSupplierId,
    this.stockQuantity = '0',
    this.minimumStock,
    this.barcode,
  });
  final String id;
  final String companyId;
  final String name;
  final String? unit;

  /// A1-Nachtrag (Kay, 16.11.2026): Barcode der Verpackung — Text, je
  /// Firma eindeutig, nur Identifikation.
  final String? barcode;
  final int? salePriceCents;
  final bool active;
  final DateTime createdAt;
  final String? articleGroupId;
  final String? defaultSupplierId;

  /// C5.1 Lagerbestand als Dezimaltext — ändert sich ausschließlich über
  /// Bestandsbewegungen (nie über die Artikelpflege).
  final String stockQuantity;
  final String? minimumStock;

  Article withReferences({required String? articleGroupId, required String? defaultSupplierId}) => Article(
        id: id,
        companyId: companyId,
        name: name,
        unit: unit,
        salePriceCents: salePriceCents,
        active: active,
        createdAt: createdAt,
        articleGroupId: articleGroupId,
        defaultSupplierId: defaultSupplierId,
        stockQuantity: stockQuantity,
        minimumStock: minimumStock,
        barcode: barcode,
      );

  Article withStock(String quantity) => Article(
        id: id,
        companyId: companyId,
        name: name,
        unit: unit,
        salePriceCents: salePriceCents,
        active: active,
        createdAt: createdAt,
        articleGroupId: articleGroupId,
        defaultSupplierId: defaultSupplierId,
        stockQuantity: quantity,
        minimumStock: minimumStock,
        barcode: barcode,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'unit': unit,
        'barcode': barcode,
        'salePriceCents': salePriceCents,
        'active': active,
        'createdAt': createdAt.toIso8601String(),
        'articleGroupId': articleGroupId,
        'defaultSupplierId': defaultSupplierId,
        'stockQuantity': stockQuantity,
        'minimumStock': minimumStock,
      };
}

/// Dokumentarten wie `DocumentKind` der Offline-App. Rechnung ist
/// Kernfunktion; alle anderen setzen ihr Firmenmodul voraus.
const documentKindModules = <String, String?>{
  'invoice': null,
  'quote': 'quotes',
  'order': 'orders',
  'deliveryNote': 'deliveryNotes',
  'proforma': 'proforma',
  'creditNote': 'creditNotes',
};

const documentStatuses = {'draft', 'finalized'};
const itemKinds = {'article', 'hours', 'text'};

/// Ein Dokument (Rechnung/Angebot/...). [version] steigt bei jeder
/// Änderung — Grundlage für die Konflikterkennung in B2 ("Kein last
/// write wins"): ein Update mit veralteter Version wird mit 409
/// abgewiesen statt still zu überschreiben.
/// A2-Nachtrag: Zahlungsbedingung eines Belegs (Schnappschuss).
/// A5-Nachtrag: Bindefrist eines Angebots.
typedef QuoteValidity = ({int? days, DateTime? from, DateTime? until});

typedef DocTerms = ({String? termId, String label, int netDays, double? skontoPercent, int? skontoDays});

class Document {
  const Document({
    required this.id,
    required this.companyId,
    required this.customerId,
    required this.kind,
    required this.status,
    this.number,
    this.numberYear,
    required this.issueDate,
    required this.serviceDate,
    this.serviceDateEnd,
    this.paymentTerms,
    this.notes,
    this.customerSnapshotName,
    this.customerSnapshotAddress,
    this.customerSnapshotVatId,
    this.companySnapshotName,
    this.companySnapshotAddress,
    this.companySnapshotTaxNumber,
    this.companySnapshotVatId,
    this.companySnapshotIban,
    this.companySnapshotBic,
    required this.createdByUserId,
    required this.createdAt,
    required this.updatedAt,
    this.finalizedAt,
    required this.version,
    this.convertedFromId,
    this.paymentStatus = 'open',
    this.paidAt,
    this.dueDate,
    this.projectId,
    this.isAdvancePayment = false,
    this.isFixedPrice = false,
    this.introTextSnapshot,
    this.closingTextSnapshot,
    this.footerTextSnapshot,
    this.footerColumnsSnapshot,
    this.smallBusinessExemptSnapshot = false,
    this.stockBooked = false,
    this.isCancellation = false,
    this.quoteRejected = false,
    this.contactId,
    this.eInvoiceSnapshot,
    this.paymentTermId,
    this.paymentTermLabel,
    this.paymentNetDays,
    this.skontoPercent,
    this.skontoDays,
    this.quoteValidityDays,
    this.quoteValidFrom,
    this.quoteValidUntil,
    this.pdfLayoutSnapshot,
    this.pdfLogoSnapshot,
    this.siteId,
    this.siteDetail,
    this.siteSnapshot,
    this.addressChoice,
  });
  final String id;

  /// Standort des Kunden, Bereich als Freitext und beim Finalisieren
  /// eingefrorener Stand (JSON, `SiteSnapshot`) — Kay, 07.12.2026.
  final String? siteId;
  final String? siteDetail;
  final String? siteSnapshot;

  /// `null` = Anschrift nach Dokumentart, sonst `main`/`billing`.
  final String? addressChoice;
  final String? pdfLayoutSnapshot;
  final String? pdfLogoSnapshot;
  final String companyId;
  final String customerId;
  final String kind;

  /// A5-Nachtrag: Bindefrist eines Angebots — Dauer (Entwurf), beim
  /// Finalisieren Fristbeginn und „bindend bis“.
  final int? quoteValidityDays;
  final DateTime? quoteValidFrom;
  final DateTime? quoteValidUntil;
  final String status;
  final String? number;
  final int? numberYear;
  final DateTime issueDate;
  final DateTime serviceDate;

  /// Ende des Leistungszeitraums (Kay, 02.12.2026); `null` =
  /// einzelnes Leistungsdatum [serviceDate].
  final DateTime? serviceDateEnd;
  final String? paymentTerms;
  final String? notes;
  final String? customerSnapshotName;
  final String? customerSnapshotAddress;
  final String? customerSnapshotVatId;
  final String? companySnapshotName;
  final String? companySnapshotAddress;
  final String? companySnapshotTaxNumber;
  final String? companySnapshotVatId;
  final String? companySnapshotIban;
  final String? companySnapshotBic;
  final String createdByUserId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? finalizedAt;
  final int version;

  /// Quelldokument einer Umwandlung (Angebot -> Auftrag -> Rechnung).
  final String? convertedFromId;

  /// `open`/`paid` — Folge-Metadatum wie offline (C12), ändert nie den
  /// Dokumentinhalt und ist daher auch nach Finalisierung setzbar.
  final String paymentStatus;
  final DateTime? paidAt;
  final DateTime? dueDate;

  /// C1 online: optionale Projektzuordnung (jede Dokumentart).
  final String? projectId;

  /// C13: Abschlagsrechnung (nur Rechnung) — eine spätere Schlussrechnung
  /// aus demselben Auftrag zieht sie einzeln ab.
  final bool isAdvancePayment;

  /// C3.2: Festpreis vereinbart (Angebot/Auftrag). Ohne Festpreis ersetzt
  /// die Umwandlung Auftrag -> Rechnung die geplanten Stunden durch die
  /// gebuchten Ist-Stunden (Zeit und Material).
  final bool isFixedPrice;

  final String? introTextSnapshot;
  final String? closingTextSnapshot;
  final String? footerTextSnapshot;
  final Map<String, String?>? footerColumnsSnapshot;
  final bool smallBusinessExemptSnapshot;

  /// C5.1: dieses Dokument hat beim Finalisieren Bestand gebucht —
  /// spätere Bearbeitungen (Auftrag bis zur Umwandlung) buchen die
  /// Mengendifferenz nach.
  final bool stockBooked;
  final bool isCancellation;
  final bool quoteRejected;

  /// Kontaktperson des Kunden (optional, Kay 2026-11-09) — Empfänger beim
  /// Versand, sofern keine Rechnungs-E-Mail Vorrang hat.
  final String? contactId;

  /// C15 E-Rechnung: beim Finalisieren eingefrorene Parteien als JSON
  /// (`EInvoiceSnapshot` aus `werkkern_core`), nur bei Rechnung/Gutschrift.
  final String? eInvoiceSnapshot;

  /// A2-Nachtrag: Zahlungsbedingung als Schnappschuss am Beleg.
  final String? paymentTermId;
  final String? paymentTermLabel;
  final int? paymentNetDays;
  final double? skontoPercent;
  final int? skontoDays;

  DocumentPaymentTerms? get terms => paymentTermLabel == null || paymentNetDays == null || kind == 'creditNote'
      ? null
      : DocumentPaymentTerms(label: paymentTermLabel!, netDays: paymentNetDays!, skontoPercent: skontoPercent, skontoDays: skontoDays);

  bool get isDraft => status == 'draft';

  /// Kopie mit geänderten Feldern — verhindert, dass beim Aktualisieren
  /// einzelner Felder andere stillschweigend verloren gehen.
  Document copyWith({
    bool? quoteRejected,
    Customer? customerSnapshot,
    String? customerId,
    String? status,
    String? number,
    int? numberYear,
    DateTime? issueDate,
    DateTime? serviceDate,
    DateTime? Function()? serviceDateEnd,
    String? Function()? paymentTerms,
    String? Function()? notes,
    String? customerSnapshotName,
    String? customerSnapshotAddress,
    String? customerSnapshotVatId,
    CompanySnapshot? company,
    DateTime? updatedAt,
    DateTime? finalizedAt,
    int? version,
    String? paymentStatus,
    DateTime? Function()? paidAt,
    DateTime? Function()? dueDate,
    String? Function()? projectId,
    bool? isAdvancePayment,
    bool? isFixedPrice,
    bool? stockBooked,
    String? Function()? contactId,
    String? eInvoiceSnapshot,
    DocTerms? Function()? terms,
    QuoteValidity? Function()? quoteValidity,
    String? pdfLayoutSnapshot,
    String? pdfLogoSnapshot,
    String? Function()? siteId,
    String? Function()? siteDetail,
    String? Function()? siteSnapshot,
    String? Function()? addressChoice,
  }) =>
      Document(
        id: id,
        companyId: companyId,
        customerId: customerId ?? this.customerId,
        kind: kind,
        status: status ?? this.status,
        number: number ?? this.number,
        numberYear: numberYear ?? this.numberYear,
        issueDate: issueDate ?? this.issueDate,
        serviceDate: serviceDate ?? this.serviceDate,
        serviceDateEnd: serviceDateEnd != null ? serviceDateEnd() : this.serviceDateEnd,
        paymentTerms: paymentTerms != null ? paymentTerms() : this.paymentTerms,
        notes: notes != null ? notes() : this.notes,
        customerSnapshotName: customerSnapshot != null ? customerSnapshot.name : customerSnapshotName ?? this.customerSnapshotName,
        customerSnapshotAddress: customerSnapshot != null ? customerSnapshot.address : customerSnapshotAddress ?? this.customerSnapshotAddress,
        customerSnapshotVatId: customerSnapshot != null ? customerSnapshot.vatId : customerSnapshotVatId ?? this.customerSnapshotVatId,
        companySnapshotName: company?.name ?? companySnapshotName,
        companySnapshotAddress: company != null ? company.address : companySnapshotAddress,
        companySnapshotTaxNumber: company != null ? company.taxNumber : companySnapshotTaxNumber,
        companySnapshotVatId: company != null ? company.vatId : companySnapshotVatId,
        companySnapshotIban: company != null ? company.iban : companySnapshotIban,
        companySnapshotBic: company != null ? company.bic : companySnapshotBic,
        createdByUserId: createdByUserId,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        finalizedAt: finalizedAt ?? this.finalizedAt,
        version: version ?? this.version,
        convertedFromId: convertedFromId,
        paymentStatus: paymentStatus ?? this.paymentStatus,
        paidAt: paidAt != null ? paidAt() : this.paidAt,
        dueDate: dueDate != null ? dueDate() : this.dueDate,
        projectId: projectId != null ? projectId() : this.projectId,
        isAdvancePayment: isAdvancePayment ?? this.isAdvancePayment,
        isFixedPrice: isFixedPrice ?? this.isFixedPrice,
        introTextSnapshot: company != null ? company.introText : introTextSnapshot,
        closingTextSnapshot: company != null ? company.closingText : closingTextSnapshot,
        footerTextSnapshot: company != null ? company.footerText : footerTextSnapshot,
        footerColumnsSnapshot: company != null ? company.footerColumns : footerColumnsSnapshot,
        smallBusinessExemptSnapshot: company != null ? company.smallBusinessExempt : smallBusinessExemptSnapshot,
        stockBooked: stockBooked ?? this.stockBooked,
        isCancellation: isCancellation,
        quoteRejected: quoteRejected ?? this.quoteRejected,
        contactId: contactId != null ? contactId() : this.contactId,
        eInvoiceSnapshot: eInvoiceSnapshot ?? this.eInvoiceSnapshot,
        paymentTermId: terms != null ? terms()?.termId : paymentTermId,
        paymentTermLabel: terms != null ? terms()?.label : paymentTermLabel,
        paymentNetDays: terms != null ? terms()?.netDays : paymentNetDays,
        skontoPercent: terms != null ? terms()?.skontoPercent : skontoPercent,
        skontoDays: terms != null ? terms()?.skontoDays : skontoDays,
        quoteValidityDays: quoteValidity != null ? quoteValidity()?.days : quoteValidityDays,
        quoteValidFrom: quoteValidity != null ? quoteValidity()?.from : quoteValidFrom,
        quoteValidUntil: quoteValidity != null ? quoteValidity()?.until : quoteValidUntil,
        pdfLayoutSnapshot: pdfLayoutSnapshot ?? company?.pdfLayout ?? this.pdfLayoutSnapshot,
        pdfLogoSnapshot: pdfLogoSnapshot ?? company?.pdfLogoBase64 ?? this.pdfLogoSnapshot,
        siteId: siteId != null ? siteId() : this.siteId,
        siteDetail: siteDetail != null ? siteDetail() : this.siteDetail,
        siteSnapshot: siteSnapshot != null ? siteSnapshot() : this.siteSnapshot,
        addressChoice: addressChoice != null ? addressChoice() : this.addressChoice,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'customerId': customerId,
        'kind': kind,
        'status': status,
        'number': number,
        'numberYear': numberYear,
        'issueDate': _date(issueDate),
        'serviceDate': _date(serviceDate),
        'serviceDateEnd': serviceDateEnd == null ? null : _date(serviceDateEnd!),
        'paymentTerms': paymentTerms,
        'notes': notes,
        'customerSnapshot': customerSnapshotName == null
            ? null
            : {'name': customerSnapshotName, 'address': customerSnapshotAddress, 'vatId': customerSnapshotVatId},
        'companySnapshot': companySnapshotName == null
            ? null
            : {
                'name': companySnapshotName,
                'address': companySnapshotAddress,
                'taxNumber': companySnapshotTaxNumber,
                'vatId': companySnapshotVatId,
                'iban': companySnapshotIban,
                'bic': companySnapshotBic,
              },
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'finalizedAt': finalizedAt?.toIso8601String(),
        'version': version,
        'pdfLayoutSnapshot': pdfLayoutSnapshot,
        'pdfLogoSnapshot': pdfLogoSnapshot,
        'convertedFromId': convertedFromId,
        'isCancellation': isCancellation,
        'quoteRejected': quoteRejected,
        'paymentStatus': paymentStatus,
        'paidAt': paidAt?.toIso8601String(),
        'dueDate': dueDate == null ? null : _date(dueDate!),
        'projectId': projectId,
        'contactId': contactId,
        'siteId': siteId,
        'siteDetail': siteDetail,
        'siteSnapshot': siteSnapshot == null ? null : jsonDecode(siteSnapshot!),
        'addressChoice': addressChoice,
        'eInvoiceSnapshot': eInvoiceSnapshot == null ? null : jsonDecode(eInvoiceSnapshot!),
        'paymentTerm': paymentTermLabel == null
            ? null
            : {
                'termId': paymentTermId,
                'label': paymentTermLabel,
                'netDays': paymentNetDays,
                'skontoPercent': skontoPercent,
                'skontoDays': skontoDays,
              },
        'isAdvancePayment': isAdvancePayment,
        'isFixedPrice': isFixedPrice,
        'stockBooked': stockBooked,
        'quoteValidityDays': quoteValidityDays,
        'quoteValidFrom': quoteValidFrom == null ? null : _date(quoteValidFrom!),
        'quoteValidUntil': quoteValidUntil == null ? null : _date(quoteValidUntil!),
        'textSnapshot': isDraft
            ? null
            : {
                'intro': introTextSnapshot,
                'closing': closingTextSnapshot,
                'footer': footerTextSnapshot,
                'footerColumns': footerColumnsSnapshot,
                'smallBusinessExempt': smallBusinessExemptSnapshot,
              },
      };
}

class DocumentItem {
  const DocumentItem({
    required this.id,
    required this.documentId,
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
    required this.sortOrder,
    this.sourceItemId,
    this.sourceReused = false,
  });
  final String id;
  final String documentId;
  final String kind;
  final String? articleId;
  final String description;

  /// Dezimal als String (z. B. "2.5") — wie offline, nie `double` (F2).
  final String quantity;
  final int unitPriceCents;
  final double vatRatePercent;
  final String? unit;
  final double discountPercent;
  final String? groupLabel;

  /// Rolle einer Stunden-Position (C3.4) — `null` = ohne Rolle.
  final String? staffRoleId;
  final int sortOrder;

  /// Herkunft beim Umwandeln/Aufteilen (Kay 12.12.2026): Position im
  /// Quellbeleg und ob sie bewusst über die offene Menge hinaus erneut
  /// verwendet wurde.
  final String? sourceItemId;
  final bool sourceReused;

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'articleId': articleId,
        'description': description,
        'quantity': quantity,
        'unitPriceCents': unitPriceCents,
        'vatRatePercent': vatRatePercent,
        'unit': unit,
        'discountPercent': discountPercent,
        'groupLabel': groupLabel,
        'staffRoleId': staffRoleId,
        'sortOrder': sortOrder,
        'sourceItemId': sourceItemId,
        'sourceReused': sourceReused,
      };
}

/// Firmendaten, die beim Finalisieren eingefroren werden — eine
/// spätere Änderung der Stammdaten verändert ein finalisiertes Dokument
/// nicht mehr (gleicher Audit-Befund wie offline, Abweichungen.md 2.1).
class CompanySnapshot {
  const CompanySnapshot({
    required this.name,
    this.address,
    this.taxNumber,
    this.vatId,
    this.iban,
    this.introText,
    this.closingText,
    this.footerText,
    this.footerColumns,
    this.smallBusinessExempt = false,
    this.street,
    this.postalCode,
    this.city,
    this.countryCode = 'DE',
    this.bic,
    this.email,
    this.phone,
    this.pdfLayout = 'classic',
    this.pdfLogoBase64,
  });
  final String name;
  final String pdfLayout;
  final String? pdfLogoBase64;
  final String? address;
  final String? taxNumber;
  final String? vatId;
  final String? iban;

  /// C15 E-Rechnung: strukturierte Verkäuferdaten für den Schnappschuss.
  final String? street;
  final String? postalCode;
  final String? city;
  final String countryCode;
  final String? bic;
  final String? email;
  final String? phone;

  /// Texte der Dokumentart + Fußzeile + § 19 zum Finalisierungszeitpunkt
  /// (spätere Änderungen verändern das PDF nicht — Audit-Befund 2.1).
  final String? introText;
  final String? closingText;
  final String? footerText;
  final Map<String, String?>? footerColumns;
  final bool smallBusinessExempt;
}

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// C1 online: Projekt. [foundingYear] + [projectNumber] (PP) werden bei
/// Anlage eingefroren und nie neu vergeben (C2-Entscheidung).
class Project {
  const Project({
    required this.id,
    required this.companyId,
    required this.name,
    this.customerId,
    this.notes,
    required this.status,
    required this.foundingYear,
    required this.projectNumber,
    required this.createdAt,
    this.siteId,
  });
  final String id;
  final String companyId;
  final String name;
  final String? customerId;

  /// Standort des Kunden (Kay, 07.12.2026) — Vorbelegung neuer Belege.
  final String? siteId;

  /// Freitext wie offline (z. B. Ansprechpartner vor Ort, Zugang).
  final String? notes;

  /// `active` | `archived`
  final String status;
  final int foundingYear;
  final int projectNumber;
  final DateTime createdAt;

  /// Anzeige "JJ/PP", z. B. "26/03".
  String get displayNumber =>
      '${(foundingYear % 100).toString().padLeft(2, '0')}/${projectNumber.toString().padLeft(2, '0')}';

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'customerId': customerId,
        'notes': notes,
        'status': status,
        'foundingYear': foundingYear,
        'projectNumber': projectNumber,
        'displayNumber': displayNumber,
        'createdAt': createdAt.toIso8601String(),
        'siteId': siteId,
      };
}

/// C3 online: Zeitbuchung eines echten Nutzers auf einen Auftrag bzw.
/// eine Rechnung. [hourlyCostCents] ist der beim Buchen eingefrorene
/// Stundensatz — der der gewählten Rolle ([staffRoleId], wie offline),
/// sonst der des Mitglieds (spätere Satzänderungen ändern keine
/// gebuchten Kosten).
class TimeEntry {
  const TimeEntry({
    required this.id,
    required this.companyId,
    required this.userId,
    required this.documentId,
    this.projectId,
    required this.workDate,
    required this.hours,
    this.note,
    this.hourlyCostCents,
    this.staffRoleId,
    required this.createdAt,
    required this.updatedAt,
  });
  final String id;
  final String companyId;
  final String userId;
  final String? documentId;
  final String? projectId;
  final DateTime workDate;

  /// Dezimal als Text (z. B. "1.5") — nie double.
  final String hours;
  final String? note;
  final int? hourlyCostCents;
  final String? staffRoleId;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'userId': userId,
        'documentId': documentId,
        'projectId': projectId,
        'date': _date(workDate),
        'hours': hours,
        'note': note,
        'hourlyCostCents': hourlyCostCents,
        'staffRoleId': staffRoleId,
      };
}

/// Fachlicher Konflikt (409) — z. B. Bearbeiten eines finalisierten
/// Dokuments, veraltete Version, Löschen eines referenzierten Kunden.
class BusinessConflict implements Exception {
  const BusinessConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

/// C15: Parteien-Schnappschuss fürs Finalisieren (JSON) — `null` für
/// Dokumentarten, die keine E-Rechnung sind.
String? buildEInvoiceSnapshotJson({
  required String kind,
  required CompanySnapshot company,
  required Customer customer,
  CustomerContact? contact,
  DocumentAddressing? addressing,
}) {
  if (!isEInvoiceDocumentKind(kind)) return null;
  return jsonEncode(
    EInvoiceSnapshot(
      seller: EInvoiceParty(
        name: company.name,
        address: addressFromFields(
          street: company.street,
          postalCode: company.postalCode,
          city: company.city,
          countryCode: company.countryCode,
          freeText: company.address,
        ),
        vatId: company.vatId,
        taxNumber: company.taxNumber,
        email: company.email,
        phone: company.phone,
        iban: company.iban,
        bic: company.bic,
      ),
      buyer: EInvoiceParty(
        name: customer.name,
        address: addressing?.billingAddress ?? customer.mainAddress,
        vatId: customer.vatId,
        email: customer.invoiceEmail ?? contact?.email ?? customer.email,
        phone: customer.phone,
        contactName: contact?.name,
        leitwegId: customer.leitwegId,
      ),
      format: EInvoiceFormat.parse(customer.eInvoiceFormat),
      shipTo: addressing?.site?.shipTo,
    ).toJson(),
  );
}

/// Anschrift und Standort eines Belegs zum Finalisierungszeitpunkt (Kay,
/// 07.12.2026). [billingAddress] ist gesetzt, wenn der Beleg an die
/// abweichende Rechnungsanschrift geht; [customerAddress] ist der Text
/// fürs Adressfeld (Empfängerzeile, Straße, PLZ Ort).
class DocumentAddressing {
  const DocumentAddressing({this.billingAddress, this.customerAddress, this.site});
  final PostalAddress? billingAddress;
  final String? customerAddress;
  final SiteSnapshot? site;
}

/// Ansprechpartner vor Ort: die Kontaktperson des Belegs, wenn sie zum
/// Standort gehört, sonst die erste des Standorts.
DocumentAddressing resolveDocumentAddressing({
  required String kind,
  required Customer customer,
  String? addressChoice,
  String? siteId,
  String? siteDetail,
  String? contactId,
}) {
  final billing = customer.billingAddress;
  final useBilling = usesBillingAddress(kind: kind, choice: addressChoice, hasBillingAddress: billing != null);
  final site = customer.site(siteId);
  final siteContacts = [for (final c in customer.contacts) if (site != null && c.siteId == site.id) c];
  final onSite = siteContacts.where((c) => c.id == contactId).firstOrNull ?? siteContacts.firstOrNull;
  return DocumentAddressing(
    billingAddress: useBilling ? billing : null,
    // Ohne Freitext die strukturierte Hauptanschrift (bisher blieb das Feld leer).
    customerAddress: useBilling ? billing!.display : (customer.address ?? customer.mainAddress.display),
    site: siteSnapshotFrom(
      name: site?.name,
      reference: site?.reference,
      street: site?.street,
      postalCode: site?.postalCode,
      city: site?.city,
      countryCode: site?.countryCode,
      detail: siteDetail,
      contactName: onSite?.name,
      contactPhone: onSite?.phone,
    ),
  );
}

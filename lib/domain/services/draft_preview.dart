import '../../data/database/database.dart';
import '../../data/database/tables.dart';
import '../../data/repositories/invoice_repository.dart' show DocumentTermsInput;
import 'document_addressing.dart';
import 'company_address.dart';

/// Unverbindlicher Beleg für die Entwurfsvorschau (`buildDraftPreviewPdf`)
/// aus dem aktuellen Editorstand und den Live-Stammdaten — vor der
/// Finalisierung gibt es noch keinen Schnappschuss.
///
/// Parität offline/online (Nachtrag 26.11.2026): Die Online-Vorschau zeigt
/// Zahlungsbedingung/Skonto und Bindefrist des Entwurfs; offline fehlten
/// sie bis dahin, weil die Vorschau sie nicht übernahm.
Invoice draftPreviewInvoice({
  required String id,
  required Company company,
  required Customer customer,
  required DocumentKind kind,
  required DateTime issueDate,
  required DateTime serviceDate,
  DateTime? serviceDateEnd,
  required DateTime now,
  String? paymentTerms,
  String? notes,
  bool isAdvancePayment = false,
  DateTime? dueDate,
  bool isFixedPrice = false,
  DocumentTermsInput? terms,
  int? quoteValidityDays,
  DateTime? quoteValidUntil,
  // Rechnungsanschrift und Standort (Kay, 07.12.2026), wie die
  // Finalisierung sie einfrieren würde (`InvoiceRepository.addressingFor`).
  DocumentAddressing? addressing,
  String? siteId,
  String? siteDetail,
  String? addressChoice,
}) =>
    Invoice(
      id: id,
      companyId: company.id,
      customerId: customer.id,
      kind: kind,
      status: InvoiceStatus.draft,
      invoiceNumber: null,
      numberYear: null,
      issueDate: issueDate,
      serviceDate: serviceDate,
      serviceDateEnd: serviceDateEnd,
      paymentTerms: paymentTerms,
      notes: notes,
      customerSnapshotName: customer.name,
      customerSnapshotAddress: addressing == null ? customer.address : addressing.customerAddress,
      customerSnapshotVatId: customer.vatId,
      companySnapshotName: company.name,
      companySnapshotAddress: companyAddressOf(company),
      companySnapshotTaxNumber: company.taxNumber,
      companySnapshotVatId: company.vatId,
      companySnapshotIban: company.iban,
      companySnapshotBic: company.bic,
      paymentTermId: terms?.termId,
      paymentTermLabel: terms?.label,
      paymentNetDays: terms?.netDays,
      skontoPercent: terms?.skontoPercent,
      skontoDays: terms?.skontoDays,
      quoteValidityDays: quoteValidityDays,
      quoteValidUntil: quoteValidUntil,
      finalizedAt: null,
      createdAt: now,
      updatedAt: now,
      isAdvancePayment: isAdvancePayment,
      dueDate: dueDate,
      isFixedPrice: isFixedPrice,
      stockBooked: false,
      isCancellation: false,
      quoteRejected: false,
      paymentStatus: PaymentStatus.open,
      paidAt: null,
      siteId: siteId,
      siteDetail: siteDetail,
      siteSnapshot: addressing?.site?.encode(),
      addressChoice: addressChoice,
    );

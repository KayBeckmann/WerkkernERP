import 'package:uuid/uuid.dart';
import 'package:werkkern_core/werkkern_core.dart';

import '../repository.dart';
import 'models.dart';
import 'payment_terms.dart';
import 'repository.dart';

const _uuid = Uuid();

/// Bedingungen der Firma; beim ersten Zugriff entstehen die Vorgaben
/// (Sofort/7/14/30, 14 Tage Standard) — wie offline.
Future<List<PaymentTerm>> ensurePaymentTerms(BusinessRepository business, String companyId) async {
  final existing = await business.listPaymentTerms(companyId);
  if (existing.isNotEmpty) return existing;
  for (final (index, preset) in defaultPaymentTermPresets.indexed) {
    await business.savePaymentTerm(PaymentTerm(
      id: _uuid.v4(),
      companyId: companyId,
      label: preset.label,
      netDays: preset.netDays,
      isDefault: preset.isDefault,
      sortOrder: index,
    ));
  }
  return business.listPaymentTerms(companyId);
}

/// Kundenstandard vor Firmenstandard, Skonto nach Kundenmodus. Neue
/// Belege und der Job für wiederkehrende Rechnungen nutzen dieselbe
/// Vorbelegung (P4-Paritätsdurchgang: wie offline `createDraft`).
Future<DocTerms?> defaultDocumentTerms(
  BusinessRepository business,
  PhaseBRepository repository,
  String companyId,
  Customer customer,
) async {
  final terms = await ensurePaymentTerms(business, companyId);
  final profile = await repository.getCompanyProfile(companyId);
  final resolved = resolvePaymentDefaults(
    customerTermId: terms.any((t) => t.id == customer.paymentTermId) ? customer.paymentTermId : null,
    companyDefaultTermId: terms.where((t) => t.isDefault).firstOrNull?.id,
    customerSkontoMode: customer.skontoMode,
    customerSkontoPercent: customer.skontoPercent,
    customerSkontoDays: customer.skontoDays,
    companySkontoPercent: profile.skontoPercent,
    companySkontoDays: profile.skontoDays,
  );
  final term = terms.where((t) => t.id == resolved.termId).firstOrNull;
  if (term == null) return null;
  final skonto = resolved.skontoPercent != null && resolved.skontoDays != null;
  return (
    termId: term.id,
    label: term.label,
    netDays: term.netDays,
    skontoPercent: skonto ? resolved.skontoPercent : null,
    skontoDays: skonto ? resolved.skontoDays : null,
  );
}

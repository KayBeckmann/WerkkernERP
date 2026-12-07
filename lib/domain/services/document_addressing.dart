import 'package:werkkern_core/werkkern_core.dart';

import '../../data/database/database.dart';

/// Anschrift und Standort eines Belegs (Kay, 07.12.2026) — gleiche Regeln
/// wie der Server (`resolveDocumentAddressing`): [billingAddress] ist
/// gesetzt, wenn der Beleg an die abweichende Rechnungsanschrift geht,
/// [customerAddress] ist der Text fürs Adressfeld.
class DocumentAddressing {
  const DocumentAddressing({this.billingAddress, this.customerAddress, this.site});
  final PostalAddress? billingAddress;
  final String? customerAddress;
  final SiteSnapshot? site;
}

PostalAddress? customerBillingAddress(Customer customer) => billingAddressFromFields(
      recipient: customer.billingRecipient,
      street: customer.billingStreet,
      postalCode: customer.billingPostalCode,
      city: customer.billingCity,
      countryCode: customer.billingCountryCode,
    );

/// [siteContacts] sind die Kontaktpersonen des Standorts in
/// Anzeigereihenfolge; Ansprechpartner vor Ort ist die Kontaktperson des
/// Belegs ([contactId]), wenn sie dazugehört, sonst die erste.
DocumentAddressing resolveDocumentAddressing({
  required String kind,
  required Customer customer,
  String? addressChoice,
  CustomerSite? site,
  String? siteDetail,
  List<CustomerContact> siteContacts = const [],
  String? contactId,
}) {
  final billing = customerBillingAddress(customer);
  final useBilling = usesBillingAddress(kind: kind, choice: addressChoice, hasBillingAddress: billing != null);
  final onSite = siteContacts.where((c) => c.id == contactId).firstOrNull ?? siteContacts.firstOrNull;
  final main = addressFromFields(
    street: customer.street,
    postalCode: customer.postalCode,
    city: customer.city,
    countryCode: customer.countryCode,
    freeText: customer.address,
  );
  return DocumentAddressing(
    billingAddress: useBilling ? billing : null,
    customerAddress: useBilling ? billing!.display : (customer.address ?? main.display),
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

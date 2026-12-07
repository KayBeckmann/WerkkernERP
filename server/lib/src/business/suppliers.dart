/// Lieferanten, Artikelgruppen und Einkaufspreise je Lieferant online
/// (A1 der Offline-App). Kalkulation des Verkaufspreises über
/// `calculateSalePrice` aus `werkkern_core` — identisch zur Offline-App.
library;

import 'package:decimal/decimal.dart';
import 'package:werkkern_core/werkkern_core.dart' show SupplierPriceBasis;

class Supplier {
  const Supplier({
    required this.id,
    required this.companyId,
    required this.name,
    this.address,
    this.email,
    this.phone,
    this.vatId,
    this.contactPerson,
    this.notes,
    this.minimumOrderQuantity,
    this.deliveryTerms,
    required this.createdAt,
    this.ourCustomerNumber,
  });
  final String id;
  final String companyId;
  final String name;
  final String? address;
  final String? email;
  final String? phone;
  final String? vatId;
  final String? contactPerson;
  final String? notes;

  /// Dezimal als String (wie Mengen in Positionen), z. B. "10" oder "2.5".
  final String? minimumOrderQuantity;
  final String? deliveryTerms;
  final DateTime createdAt;

  /// C5.2-Nachtrag: unsere Kundennummer beim Lieferanten (Text, führende Nullen bleiben).
  final String? ourCustomerNumber;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'email': email,
        'phone': phone,
        'vatId': vatId,
        'contactPerson': contactPerson,
        'notes': notes,
        'minimumOrderQuantity': minimumOrderQuantity,
        'deliveryTerms': deliveryTerms,
        'createdAt': createdAt.toIso8601String(),
        'ourCustomerNumber': ourCustomerNumber,
      };
}

/// Artikelgruppe mit prozentualem Aufschlag (≠ Positionsgruppe im Dokument).
class ArticleGroup {
  const ArticleGroup({
    required this.id,
    required this.companyId,
    required this.name,
    required this.markupPercent,
    required this.createdAt,
  });
  final String id;
  final String companyId;
  final String name;
  final double markupPercent;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'markupPercent': markupPercent,
        'createdAt': createdAt.toIso8601String(),
      };
}

/// Einkaufspreis eines Artikels bei genau einem Lieferanten (je Paar
/// höchstens ein Preis).
class ArticleSupplierPrice {
  const ArticleSupplierPrice({
    required this.articleId,
    required this.supplierId,
    required this.purchasePriceCents,
    this.supplierArticleNumber,
    this.orderUnit,
    this.packQuantity,
    this.priceIsGross = false,
    this.vatRatePercent = 19,
  });
  final String articleId;
  final String supplierId;

  /// Preis je Bestelleinheit, netto oder ([priceIsGross]) brutto.
  final int purchasePriceCents;

  /// A1/C5-Nachtrag (Kay, 07.12.2026): Bestelleinheit dieses Lieferanten
  /// und Inhalt in Verbrauchseinheiten (Dezimaltext, `null` = 1).
  final String? orderUnit;
  final String? packQuantity;
  final bool priceIsGross;
  final double vatRatePercent;

  SupplierPriceBasis get basis => SupplierPriceBasis(
        priceCents: purchasePriceCents,
        packQuantity: packQuantity == null ? null : Decimal.tryParse(packQuantity!),
        isGross: priceIsGross,
        vatRatePercent: vatRatePercent,
      );

  /// C5.2-Nachtrag: Bestellnummer dieses Lieferanten (Text, führende
  /// Nullen bleiben). Nur für Bestellungen, nie auf Kundenbelegen.
  final String? supplierArticleNumber;

  Map<String, Object?> toJson() => {
        'articleId': articleId,
        'supplierId': supplierId,
        'purchasePriceCents': purchasePriceCents,
        'supplierArticleNumber': supplierArticleNumber,
        'orderUnit': orderUnit,
        'packQuantity': packQuantity,
        'priceIsGross': priceIsGross,
        'vatRatePercent': vatRatePercent,
      };
}

/// Teil von `BusinessRepository` — wie dort ist jede Methode
/// firmengebunden; eine fremde ID verhält sich wie eine nicht existierende.
abstract interface class SupplierStore {
  Future<List<Supplier>> listSuppliers(String companyId, {String? query});
  Future<Supplier?> findSupplier(String companyId, String id);
  Future<void> createSupplier(Supplier supplier);
  Future<bool> updateSupplier(Supplier supplier);

  /// Entfernt auch seine Einkaufspreise; Artikel verlieren ihn als
  /// Standardlieferanten (wie offline `onDelete: setNull`).
  Future<bool> deleteSupplier(String companyId, String id);

  Future<List<ArticleGroup>> listArticleGroups(String companyId);
  Future<ArticleGroup?> findArticleGroup(String companyId, String id);
  Future<void> createArticleGroup(ArticleGroup group);
  Future<bool> updateArticleGroup(ArticleGroup group);

  Future<int?> articleGroupImpact(String companyId, String id);
  /// Atomar mit erneuter Zählung; FK-Konflikte (Lagerhistorie) brechen alles ab.
  Future<bool> deleteArticleGroup(String companyId, String id, {required bool deleteArticles, required int expectedCount});

  /// Alle Einkaufspreise der Firma, optional nur eines Artikels.
  Future<List<ArticleSupplierPrice>> listArticlePrices(String companyId, {String? articleId});

  /// Legt den Preis an oder ersetzt ihn (je Artikel/Lieferant einer).
  /// Aufrufer prüft vorher, dass Artikel und Lieferant zur Firma gehören.
  Future<void> setArticlePrice(String companyId, ArticleSupplierPrice price);
  Future<bool> removeArticlePrice(String companyId, String articleId, String supplierId);
}

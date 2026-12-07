/// Bestellwesen online (C5.2): Bestellungen an Lieferanten mit Nummer
/// `B-JJxxx`, Wareneingang (auch Teillieferungen) mit Bestandsbuchung und
/// automatischem Beleg — gleiche Regeln wie offline.
library;

import 'package:decimal/decimal.dart';
import 'package:werkkern_core/werkkern_core.dart' show SupplierPriceBasis, unitsForPacks;

import 'request_util.dart';

/// Zählerkreis der Bestellnummern (wie offline `purchaseOrderDocumentType`).
const purchaseOrderSequenceType = 'purchaseOrder';

class PurchaseOrder {
  const PurchaseOrder({
    required this.id,
    required this.companyId,
    required this.supplierId,
    required this.status,
    this.number,
    this.numberYear,
    required this.issueDate,
    this.notes,
    this.supplierSnapshotName,
    this.supplierSnapshotAddress,
    this.supplierSnapshotCustomerNumber,
    this.finalizedAt,
    this.sourceOrderId,
    this.projectId,
    this.expenseCategoryId,
    required this.createdByUserId,
    required this.createdAt,
    required this.updatedAt,
    required this.version,
  });
  final String id;
  final String companyId;
  final String supplierId;

  /// `draft`, `finalized`, `partiallyReceived`, `fullyReceived`.
  final String status;
  final String? number;
  final int? numberYear;
  final DateTime issueDate;
  final String? notes;
  final String? supplierSnapshotName;
  final String? supplierSnapshotAddress;

  /// C5.2-Nachtrag: beim Finalisieren eingefrorene Kundennummer beim Lieferanten.
  final String? supplierSnapshotCustomerNumber;
  final DateTime? finalizedAt;

  /// Auftrag, aus dem die Bestellung erzeugt wurde (Nachvollziehbarkeit).
  final String? sourceOrderId;

  /// Wird an den Wareneingangs-Beleg weitergegeben (Projektkosten).
  final String? projectId;

  /// SKR03-Kategorie des Wareneingangs-Belegs.
  final String? expenseCategoryId;
  final String createdByUserId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int version;

  bool get isDraft => status == 'draft';
  bool get canReceive => status == 'finalized' || status == 'partiallyReceived';

  Map<String, Object?> toJson() => {
        'id': id,
        'supplierId': supplierId,
        'status': status,
        'number': number,
        'issueDate': dateJson(issueDate),
        'notes': notes,
        'supplierSnapshot': supplierSnapshotName == null
            ? null
            : {'name': supplierSnapshotName, 'address': supplierSnapshotAddress, 'ourCustomerNumber': supplierSnapshotCustomerNumber},
        'finalizedAt': finalizedAt?.toIso8601String(),
        'sourceOrderId': sourceOrderId,
        'projectId': projectId,
        'expenseCategoryId': expenseCategoryId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'version': version,
      };
}

class PurchaseOrderItem {
  const PurchaseOrderItem({
    required this.id,
    required this.purchaseOrderId,
    this.articleId,
    required this.description,
    required this.quantity,
    this.purchasePriceCents,
    this.receivedQuantity = '0',
    required this.sortOrder,
    this.supplierArticleNumber,
    this.orderUnit,
    this.packQuantity,
    this.priceIsGross = false,
    this.vatRatePercent = 19,
  });

  /// C5.2-Nachtrag: beim Finalisieren aus der Zuordnung Artikel ×
  /// Lieferant eingefroren.
  final String? supplierArticleNumber;

  /// Packungseinheit als Schnappschuss (A1/C5-Nachtrag): [quantity] und
  /// [receivedQuantity] zählen Bestelleinheiten, der Wareneingang bucht
  /// Bestelleinheiten × Inhalt in den Bestand.
  final String? orderUnit;
  final String? packQuantity;
  final bool priceIsGross;
  final double vatRatePercent;

  /// Verbrauchseinheiten für [packs] Bestelleinheiten.
  Decimal unitsFor(Decimal packs) =>
      unitsForPacks(packs, packQuantity == null ? null : Decimal.tryParse(packQuantity!));

  PurchaseOrderItem withReceived(String received) => PurchaseOrderItem(
        id: id,
        purchaseOrderId: purchaseOrderId,
        articleId: articleId,
        description: description,
        quantity: quantity,
        purchasePriceCents: purchasePriceCents,
        receivedQuantity: received,
        sortOrder: sortOrder,
        supplierArticleNumber: supplierArticleNumber,
        orderUnit: orderUnit,
        packQuantity: packQuantity,
        priceIsGross: priceIsGross,
        vatRatePercent: vatRatePercent,
      );

  PurchaseOrderItem withSupplierArticleNumber(String? number) => PurchaseOrderItem(
        id: id,
        purchaseOrderId: purchaseOrderId,
        articleId: articleId,
        description: description,
        quantity: quantity,
        purchasePriceCents: purchasePriceCents,
        receivedQuantity: receivedQuantity,
        sortOrder: sortOrder,
        supplierArticleNumber: number,
        orderUnit: orderUnit,
        packQuantity: packQuantity,
        priceIsGross: priceIsGross,
        vatRatePercent: vatRatePercent,
      );
  final String id;
  final String purchaseOrderId;
  final String? articleId;
  final String description;

  /// Dezimaltext.
  final String quantity;

  /// Netto-Einkaufspreis je Einheit (Richtwert, keine USt).
  final int? purchasePriceCents;
  final String receivedQuantity;
  final int sortOrder;

  Decimal get open => Decimal.parse(quantity) - Decimal.parse(receivedQuantity);

  Map<String, Object?> toJson() => {
        'id': id,
        'articleId': articleId,
        'description': description,
        'quantity': quantity,
        'purchasePriceCents': purchasePriceCents,
        'receivedQuantity': receivedQuantity,
        'supplierArticleNumber': supplierArticleNumber,
        'orderUnit': orderUnit,
        'packQuantity': packQuantity,
        'priceIsGross': priceIsGross,
        'vatRatePercent': vatRatePercent,
      };
}

/// Beleg eines Wareneingangs je Steuersatz, brutto in Cent (A1/C5-
/// Nachtrag): Preise je Bestelleinheit netto oder brutto; bei § 19 UStG
/// ohne Vorsteuer (Satz 0). Offline wie online.
Map<double, int> receiptGrossByVat(
  Map<String, Decimal> receipts,
  Map<String, PurchaseOrderItem> items, {
  required bool smallBusinessExempt,
}) {
  final sums = <double, Decimal>{};
  for (final entry in receipts.entries) {
    final item = items[entry.key];
    if (item == null || item.purchasePriceCents == null || entry.value <= Decimal.zero) continue;
    final basis = SupplierPriceBasis(
      priceCents: item.purchasePriceCents!,
      isGross: item.priceIsGross,
      vatRatePercent: item.vatRatePercent,
    );
    final rate = smallBusinessExempt ? 0.0 : item.vatRatePercent;
    sums[rate] = (sums[rate] ?? Decimal.zero) + basis.packGrossCents * entry.value;
  }
  return {
    for (final e in sums.entries)
      if (e.value.round().toBigInt().toInt() > 0) e.key: e.value.round().toBigInt().toInt(),
  };
}

abstract interface class PurchasingStore {
  Future<List<PurchaseOrder>> listPurchaseOrders(String companyId, {String? status, String? sourceOrderId});
  Future<PurchaseOrder?> findPurchaseOrder(String companyId, String id);
  Future<List<PurchaseOrderItem>> purchaseOrderItems(String companyId, String id);
  Future<void> createPurchaseOrder(PurchaseOrder order, List<PurchaseOrderItem> items);

  /// Ersetzt Kopf + Positionen eines Entwurfs; [BusinessConflict] bei
  /// finalisierter Bestellung oder veralteter [expectedVersion].
  Future<PurchaseOrder?> updatePurchaseOrderDraft(
    PurchaseOrder order,
    List<PurchaseOrderItem> items, {
    required int expectedVersion,
  });
  Future<bool> deletePurchaseOrderDraft(String companyId, String id);

  /// Nummer im Firmen-/Jahreskreis, Lieferanten-Schnappschuss — atomar.
  Future<PurchaseOrder?> finalizePurchaseOrder(String companyId, String id, {required int expectedVersion, required DateTime now});

  /// Wareneingang (additiv je Positions-ID) in einer Transaktion:
  /// Eingangsmengen, Bestandsbewegungen der Artikel, **ein** Beleg über
  /// den Wert genau dieses Eingangs (ohne USt, wie offline), Status.
  /// [BusinessConflict] bei Überlieferung oder fremder Position.
  Future<PurchaseOrder?> receivePurchaseOrder(
    String companyId,
    String id, {
    required Map<String, Decimal> receipts,
    Map<String, String> targetBins = const {},
    required String userId,
    required DateTime now,
    bool smallBusinessExempt = false,
  });
}

import 'package:decimal/decimal.dart';

/// Dokumentfluss-Nachtrag (Kay 12.12.2026): ein Angebot auf mehrere
/// Aufträge und/oder Rechnungen aufteilen und Belege als neuen Entwurf
/// kopieren — Regeln, die App und Server teilen.

/// Dokumentarten, die sich als neuer Entwurf kopieren lassen. Die
/// Gutschrift nicht: sie entsteht nur aus ihrer Rechnung (Kay 12.12.2026).
const copyableDocumentKinds = {'quote', 'order', 'deliveryNote', 'proforma', 'invoice'};

/// Aus welchen Arten sich ein Beleg aufteilen lässt und in welche Ziele.
const splitTargetKinds = <String, Set<String>>{
  'quote': {'order', 'invoice'},
};

/// Eine Position des Quellbelegs, wie die Aufteilung sie braucht.
class SplitSourceItem {
  const SplitSourceItem({
    required this.id,
    required this.description,
    required this.quantity,
    this.articleId,
    this.groupLabel,
    this.unitPriceCents = 0,
  });
  final String id;
  final String description;
  final Decimal quantity;
  final String? articleId;
  final String? groupLabel;
  final int unitPriceCents;
}

/// Eine Position eines bereits entstandenen Nachfolgers.
class SuccessorItem {
  const SuccessorItem({
    required this.description,
    required this.quantity,
    this.sourceItemId,
    this.articleId,
    this.groupLabel,
    this.unitPriceCents = 0,
  });
  final String? sourceItemId;
  final String description;
  final Decimal quantity;
  final String? articleId;
  final String? groupLabel;
  final int unitPriceCents;
}

/// Wie viel jeder Quellposition schon in Nachfolgern steckt.
///
/// Nachfolger-Positionen mit Herkunft ([SuccessorItem.sourceItemId])
/// zählen für genau diese Quellposition. Ältere Nachfolger (vor dem
/// 12.12.2026 umgewandelt) haben keine Herkunft; sie werden über
/// Artikel, Bezeichnung, Gruppe und Preis zugeordnet — bei mehreren
/// gleichen Quellpositionen der Reihe nach, bis deren Menge voll ist.
Map<String, Decimal> allocatedQuantities(List<SplitSourceItem> source, List<SuccessorItem> successors) {
  final allocated = {for (final item in source) item.id: Decimal.zero};
  final legacy = <SuccessorItem>[];
  for (final item in successors) {
    final id = item.sourceItemId;
    if (id != null && allocated.containsKey(id)) {
      allocated[id] = allocated[id]! + item.quantity;
    } else if (id == null) {
      legacy.add(item);
    }
  }
  bool sameLine(SplitSourceItem s, SuccessorItem n) =>
      s.description == n.description &&
      s.articleId == n.articleId &&
      s.groupLabel == n.groupLabel &&
      s.unitPriceCents == n.unitPriceCents;
  for (final item in legacy) {
    final candidates = source.where((s) => sameLine(s, item)).toList();
    if (candidates.isEmpty) continue;
    var rest = item.quantity;
    for (final (index, candidate) in candidates.indexed) {
      final isLast = index == candidates.length - 1;
      final free = candidate.quantity - allocated[candidate.id]!;
      final take = isLast ? rest : (rest < free ? rest : (free > Decimal.zero ? free : Decimal.zero));
      allocated[candidate.id] = allocated[candidate.id]! + take;
      rest -= take;
      if (rest <= Decimal.zero) break;
    }
  }
  return allocated;
}

/// Restmenge je Quellposition (nie unter null).
Map<String, Decimal> remainingQuantities(List<SplitSourceItem> source, Map<String, Decimal> allocated) => {
      for (final item in source)
        item.id: () {
          final rest = item.quantity - (allocated[item.id] ?? Decimal.zero);
          return rest > Decimal.zero ? rest : Decimal.zero;
        }(),
    };

/// Ein geplanter Nachfolger: Zielart und Menge je Quellposition.
class SplitTarget {
  const SplitTarget({required this.kind, required this.quantities});
  final String kind;

  /// Quellpositions-ID → Menge; Positionen ohne Eintrag oder mit 0 fehlen
  /// im Nachfolger.
  final Map<String, Decimal> quantities;
}

/// Prüft eine Aufteilung. Liefert die Fehlermeldung oder `null`.
///
/// Mehr als die Restmenge einer Position geht nur mit [reuse] (bewusst
/// erneut verwenden, Kay 12.12.2026); solche Positionen werden am
/// Nachfolger gekennzeichnet, siehe [reusedItemIds].
String? validateSplit({
  required String sourceKind,
  required List<SplitSourceItem> source,
  required Map<String, Decimal> allocated,
  required List<SplitTarget> targets,
  required bool reuse,
}) {
  final allowed = splitTargetKinds[sourceKind];
  if (allowed == null) return 'Dieser Beleg lässt sich nicht aufteilen.';
  if (targets.isEmpty) return 'Mindestens einen Nachfolger anlegen.';
  final ids = {for (final s in source) s.id};
  for (final (index, target) in targets.indexed) {
    if (!allowed.contains(target.kind)) return 'Nachfolger ${index + 1}: Zielart nicht erlaubt.';
    final lines = target.quantities.entries.where((e) => e.value != Decimal.zero).toList();
    if (lines.isEmpty) return 'Nachfolger ${index + 1} hat keine Positionen.';
    for (final line in lines) {
      if (!ids.contains(line.key)) return 'Nachfolger ${index + 1}: unbekannte Position.';
      if (line.value < Decimal.zero) return 'Nachfolger ${index + 1}: negative Menge.';
    }
  }
  if (!reuse) {
    final over = reusedItemIds(source: source, allocated: allocated, targets: targets);
    if (over.isNotEmpty) {
      final names = [for (final s in source) if (over.contains(s.id)) s.description];
      return 'Mehr als die offene Menge verteilt: ${names.join(', ')}. '
          'Bitte Mengen kürzen oder „bewusst erneut verwenden“ wählen.';
    }
  }
  return null;
}

/// Quellpositionen, die mit dieser Aufteilung über ihre Menge hinaus
/// verteilt würden.
Set<String> reusedItemIds({
  required List<SplitSourceItem> source,
  required Map<String, Decimal> allocated,
  required List<SplitTarget> targets,
}) {
  final over = <String>{};
  for (final item in source) {
    var total = allocated[item.id] ?? Decimal.zero;
    for (final target in targets) {
      total += target.quantities[item.id] ?? Decimal.zero;
    }
    if (total > item.quantity) over.add(item.id);
  }
  return over;
}

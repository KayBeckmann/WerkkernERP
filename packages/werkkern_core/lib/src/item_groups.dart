/// Positionsgruppen eines Belegs in Anzeige- und Druckreihenfolge
/// (A3-Nachtrag, Kay 12.12.2026).
///
/// Eine Regel für Editor, Vorschau und beide PDF-Layouts, offline wie
/// online:
/// - Gruppen in der Reihenfolge ihrer ersten Position.
/// - Alle Positionen einer Gruppe stehen zusammen, in ihrer gespeicherten
///   Reihenfolge. Eine später angehängte Position einer Gruppe rutscht in
///   ihre Gruppe, nicht ans Belegende.
/// - Positionen ohne Gruppe bilden einen eigenen Abschnitt am Ende.
List<({String? label, List<T> items})> orderedItemGroups<T>(
  Iterable<T> items,
  String? Function(T item) labelOf,
) {
  final byLabel = <String, List<T>>{};
  final ungrouped = <T>[];
  for (final item in items) {
    final label = labelOf(item);
    if (label == null) {
      ungrouped.add(item);
    } else {
      byLabel.putIfAbsent(label, () => []).add(item);
    }
  }
  return [
    for (final entry in byLabel.entries) (label: entry.key, items: entry.value),
    if (ungrouped.isNotEmpty) (label: null, items: ungrouped),
  ];
}

/// Verschiebt [item] innerhalb seiner Gruppe um [delta] Plätze (−1 nach
/// oben, +1 nach unten) und liefert die neue Gesamtreihenfolge, bereits
/// nach [orderedItemGroups] geordnet. Am Gruppenrand bleibt alles, wie
/// es ist.
List<T> moveItemInGroup<T>(List<T> items, T item, int delta, String? Function(T item) labelOf) {
  final groups = orderedItemGroups(items, labelOf);
  for (final group in groups) {
    final index = group.items.indexOf(item);
    if (index < 0) continue;
    final target = index + delta;
    if (target >= 0 && target < group.items.length) {
      group.items
        ..removeAt(index)
        ..insert(target, item);
    }
  }
  return [for (final group in groups) ...group.items];
}

/// Verschiebt die Gruppe [label] um [delta] Plätze unter den benannten
/// Gruppen. Der Abschnitt ohne Gruppe bleibt immer am Ende.
List<T> moveGroup<T>(List<T> items, String label, int delta, String? Function(T item) labelOf) {
  final groups = orderedItemGroups(items, labelOf);
  final named = groups.where((g) => g.label != null).toList();
  final index = named.indexWhere((g) => g.label == label);
  final target = index + delta;
  if (index >= 0 && target >= 0 && target < named.length) {
    named.insert(target, named.removeAt(index));
  }
  return [
    for (final group in named) ...group.items,
    for (final group in groups) if (group.label == null) ...group.items,
  ];
}

import 'package:flutter/material.dart';

/// Überschrift einer Positionsgruppe im Beleg-Editor, mit Knöpfen zum
/// Verschieben der ganzen Gruppe (A3-Nachtrag, Kay 12.12.2026). Offline
/// und online gleich.
class ItemGroupHeader extends StatelessWidget {
  const ItemGroupHeader({super.key, required this.label, this.onUp, this.onDown});

  /// `null` = Positionen ohne Gruppe.
  final String? label;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label ?? 'Ohne Gruppe', style: Theme.of(context).textTheme.titleSmall)),
          if (onUp != null || onDown != null) ...[
            IconButton(
              tooltip: 'Gruppe nach oben',
              icon: const Icon(Icons.keyboard_double_arrow_up, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: onUp,
            ),
            IconButton(
              tooltip: 'Gruppe nach unten',
              icon: const Icon(Icons.keyboard_double_arrow_down, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: onDown,
            ),
          ],
        ],
      ),
    );
  }
}

/// Position innerhalb ihrer Gruppe nach oben/unten schieben.
class ItemMoveButtons extends StatelessWidget {
  const ItemMoveButtons({super.key, this.onUp, this.onDown});

  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    if (onUp == null && onDown == null) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Position nach oben',
          icon: const Icon(Icons.arrow_upward, size: 18),
          visualDensity: VisualDensity.compact,
          onPressed: onUp,
        ),
        IconButton(
          tooltip: 'Position nach unten',
          icon: const Icon(Icons.arrow_downward, size: 18),
          visualDensity: VisualDensity.compact,
          onPressed: onDown,
        ),
      ],
    );
  }
}

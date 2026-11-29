import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart';

String? quoteStatusLabel({
  required bool finalized,
  required bool rejected,
  required bool hasConversions,
  required DateTime? validUntil,
  DateTime? now,
}) {
  if (rejected) return 'Abgelehnt';
  if (quoteNeedsFollowUp(
    isFinalized: finalized,
    rejected: rejected,
    hasConversions: hasConversions,
    validUntil: validUntil,
    now: now ?? DateTime.now(),
  )) {
    return 'Bindefrist abgelaufen – beim Kunden nachfragen';
  }
  return null;
}

class RejectedQuoteFilter extends StatelessWidget {
  const RejectedQuoteFilter({super.key, required this.selected, required this.onChanged});
  final bool selected;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: FilterChip(label: const Text('Abgelehnte anzeigen'), selected: selected, onSelected: onChanged),
  );
}

Future<bool> confirmQuoteRejection(BuildContext context, {required bool rejected}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(rejected ? 'Angebot als abgelehnt markieren?' : 'Ablehnung aufheben?'),
        content: Text(
          rejected
              ? 'Das Angebot bleibt erhalten und wird in der Liste ausgeblendet. Über „Abgelehnte anzeigen“ kannst du es wieder öffnen.'
              : 'Das Angebot wird wieder in der normalen Liste angezeigt und kann weiterverarbeitet werden.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(rejected ? 'Als abgelehnt markieren' : 'Ablehnung aufheben'),
          ),
        ],
      ),
    ) ??
    false;

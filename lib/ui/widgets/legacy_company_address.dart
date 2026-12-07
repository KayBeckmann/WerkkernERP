import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show PostalAddress, legacyCompanyAddressProposal;

/// Hinweis auf eine alte Freitext-Firmenanschrift (A5/C15-Nachtrag): sie
/// wird nicht mehr bearbeitet. Solange Straße/PLZ/Ort leer sind, gilt sie
/// noch; ein eindeutig zerlegbarer Text lässt sich mit einem Tipp in die
/// Felder übernehmen — gespeichert wird erst mit „Speichern“, also nach
/// Prüfung durch den Nutzer. Offline und online gleich.
class LegacyCompanyAddressNotice extends StatelessWidget {
  const LegacyCompanyAddressNotice({
    super.key,
    required this.legacy,
    required this.street,
    required this.postalCode,
    required this.city,
    required this.onApply,
  });

  final String? legacy;
  final String? street;
  final String? postalCode;
  final String? city;
  final ValueChanged<PostalAddress> onApply;

  @override
  Widget build(BuildContext context) {
    final text = legacy?.trim();
    final structuredEmpty = [street, postalCode, city].every((v) => v == null || v.trim().isEmpty);
    if (text == null || text.isEmpty || !structuredEmpty) return const SizedBox.shrink();
    final proposal = legacyCompanyAddressProposal(legacy: text);
    return Card(
      key: const Key('legacy-company-address'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Bisherige Anschrift (Freitext)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(text),
            const SizedBox(height: 8),
            Text(
              proposal == null
                  ? 'Der Freitext lässt sich nicht eindeutig zerlegen. Bitte Straße, PLZ und Ort unten eintragen — '
                      'danach gilt nur noch diese Anschrift.'
                  : 'Künftig gilt nur noch die Anschrift aus Straße, PLZ und Ort. Vorschlag: '
                      '${proposal.inline}. Bitte prüfen und speichern.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (proposal != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('legacy-company-address-apply'),
                  onPressed: () => onApply(proposal),
                  icon: const Icon(Icons.call_split),
                  label: const Text('In die Felder übernehmen'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

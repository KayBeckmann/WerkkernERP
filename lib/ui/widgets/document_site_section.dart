import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show DocumentAddressChoice, SiteSnapshot, usesBillingAddress;

import 'customer_sites.dart';

/// Standort/Leistungsort, Bereich und Anschrift eines Belegs (Kay,
/// 07.12.2026) — offline und online gleich. Ohne Standorte beim Kunden
/// bleibt der Standortteil unsichtbar, ohne abweichende Rechnungsanschrift
/// die Anschriftwahl.
class DocumentSiteSection extends StatelessWidget {
  const DocumentSiteSection({
    super.key,
    required this.sites,
    required this.siteId,
    required this.detailController,
    required this.addressChoice,
    required this.kind,
    required this.billingAddress,
    required this.mainAddress,
    required this.locked,
    required this.onSiteChanged,
    required this.onAddressChoiceChanged,
    this.snapshot,
    this.onCreateSite,
  });

  final List<SiteData> sites;
  final String? siteId;
  final TextEditingController detailController;

  /// `null` = automatisch, sonst `main`/`billing`.
  final String? addressChoice;

  /// Dokumentart (`invoice`, `quote` …) für die automatische Anschrift.
  final String kind;

  /// Mehrzeilige Rechnungsanschrift, `null` = der Kunde hat keine.
  final String? billingAddress;
  final String? mainAddress;

  /// Gesperrt (finalisiert): nur Anzeige, bevorzugt aus [snapshot].
  final bool locked;
  final SiteSnapshot? snapshot;
  final ValueChanged<String?> onSiteChanged;
  final ValueChanged<String?> onAddressChoiceChanged;
  final Future<String?> Function()? onCreateSite;

  bool get _usesBilling =>
      usesBillingAddress(kind: kind, choice: addressChoice, hasBillingAddress: billingAddress != null);

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final current = sites.where((s) => s.id == siteId).firstOrNull;
    final hasSites = sites.isNotEmpty || siteId != null;
    if (locked) {
      final line = snapshot?.line ??
          (current == null
              ? null
              : [current.title, ?current.addressLine, if (detailController.text.trim().isNotEmpty) detailController.text.trim()]
                  .join(' · '));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (line != null) ...[const SizedBox(height: 8), Text('Leistungsort: $line', style: style)],
          if (billingAddress != null) ...[
            const SizedBox(height: 4),
            Text('Anschrift: ${_usesBilling ? 'Rechnungsanschrift' : 'Hauptanschrift'}', style: style),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasSites) ...[
          const SizedBox(height: 8),
          SitePicker(sites: sites, value: siteId, onChanged: onSiteChanged, onCreate: onCreateSite),
          TextField(
            key: const Key('document-site-detail'),
            controller: detailController,
            decoration: const InputDecoration(
              labelText: 'Bereich (optional)',
              hintText: 'z. B. Whg. 3, 2. OG links oder Halle 4',
            ),
          ),
        ],
        if (billingAddress != null) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            key: const Key('document-address-choice'),
            isExpanded: true,
            initialValue: DocumentAddressChoice.parse(addressChoice).stored,
            decoration: InputDecoration(
              labelText: 'Anschrift',
              helperText: (_usesBilling ? billingAddress : mainAddress)?.replaceAll('\n', ', '),
              helperMaxLines: 2,
            ),
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(
                  'Automatisch (${usesBillingAddress(kind: kind, hasBillingAddress: true) ? 'Rechnungsanschrift' : 'Hauptanschrift'})',
                ),
              ),
              const DropdownMenuItem(value: 'main', child: Text('Hauptanschrift')),
              const DropdownMenuItem(value: 'billing', child: Text('Rechnungsanschrift')),
            ],
            onChanged: onAddressChoiceChanged,
          ),
        ],
      ],
    );
  }
}

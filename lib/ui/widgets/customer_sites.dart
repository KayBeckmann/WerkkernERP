import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show PostalAddress, siteSnapshotFrom;

/// Standort eines Kunden als reine Anzeige-/Eingabedaten — offline
/// (Drift) und online (Server) gleich. Kay, 07.12.2026: Niederlassung,
/// Filiale, Mietobjekt, Baustelle oder Werk.
class SiteData {
  const SiteData({
    this.id,
    required this.name,
    this.reference,
    this.street,
    this.postalCode,
    this.city,
    this.countryCode = 'DE',
    this.notes,
    this.archived = false,
  });

  /// `null` = neu, noch nicht gespeichert.
  final String? id;
  final String name;

  /// Standort- oder Kostenstellennummer des Kunden.
  final String? reference;
  final String? street;
  final String? postalCode;
  final String? city;
  final String countryCode;
  final String? notes;
  final bool archived;

  /// „Niederlassung Kiel (Nr. 4711)“
  String get title => siteSnapshotFrom(name: name, reference: reference)?.title ?? name;

  /// „Hauptstr. 5, 24103 Kiel“, `null` ohne Anschrift.
  String? get addressLine =>
      PostalAddress(street: street, postalCode: postalCode, city: city, countryCode: countryCode).inline;

  SiteData copyWith({bool? archived}) => SiteData(
        id: id,
        name: name,
        reference: reference,
        street: street,
        postalCode: postalCode,
        city: city,
        countryCode: countryCode,
        notes: notes,
        archived: archived ?? this.archived,
      );
}

String? _trimmedOrNull(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

/// Standort anlegen/bearbeiten.
class SiteFormDialog extends StatefulWidget {
  const SiteFormDialog({super.key, this.existing});
  final SiteData? existing;

  @override
  State<SiteFormDialog> createState() => _SiteFormDialogState();
}

class _SiteFormDialogState extends State<SiteFormDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _reference = TextEditingController(text: widget.existing?.reference);
  late final _street = TextEditingController(text: widget.existing?.street);
  late final _postalCode = TextEditingController(text: widget.existing?.postalCode);
  late final _city = TextEditingController(text: widget.existing?.city);
  late final _countryCode = TextEditingController(text: widget.existing?.countryCode ?? 'DE');
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late bool _archived = widget.existing?.archived ?? false;

  @override
  void dispose() {
    for (final c in [_name, _reference, _street, _postalCode, _city, _countryCode, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      SiteData(
        id: widget.existing?.id,
        name: _name.text.trim(),
        reference: _trimmedOrNull(_reference),
        street: _trimmedOrNull(_street),
        postalCode: _trimmedOrNull(_postalCode),
        city: _trimmedOrNull(_city),
        countryCode: (_trimmedOrNull(_countryCode) ?? 'DE').toUpperCase(),
        notes: _trimmedOrNull(_notes),
        archived: _archived,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Neuer Standort' : 'Standort bearbeiten'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('site-name'),
                controller: _name,
                autofocus: widget.existing == null,
                decoration: const InputDecoration(
                  labelText: 'Bezeichnung *',
                  hintText: 'z. B. Niederlassung Kiel, MFH Hauptstraße 5',
                ),
              ),
              TextField(
                key: const Key('site-reference'),
                controller: _reference,
                decoration: const InputDecoration(
                  labelText: 'Standortnummer',
                  helperText: 'Nummer oder Kostenstelle beim Kunden, steht mit auf dem Beleg.',
                  helperMaxLines: 2,
                ),
              ),
              TextField(
                key: const Key('site-street'),
                controller: _street,
                decoration: const InputDecoration(labelText: 'Straße und Hausnummer'),
              ),
              Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: TextField(
                      key: const Key('site-postal-code'),
                      controller: _postalCode,
                      decoration: const InputDecoration(labelText: 'PLZ'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('site-city'),
                      controller: _city,
                      decoration: const InputDecoration(labelText: 'Ort'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 70,
                    child: TextField(
                      controller: _countryCode,
                      maxLength: 2,
                      decoration: const InputDecoration(labelText: 'Land', counterText: ''),
                    ),
                  ),
                ],
              ),
              TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notizen')),
              if (widget.existing != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Archiviert'),
                  subtitle: const Text('Archivierte Standorte stehen bei neuen Belegen nicht mehr zur Auswahl.'),
                  value: _archived,
                  onChanged: (value) => setState(() => _archived = value),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          key: const Key('site-save'),
          onPressed: _submit,
          child: Text(widget.existing == null ? 'Anlegen' : 'Speichern'),
        ),
      ],
    );
  }
}

/// Auswahl eines Standorts im Beleg-, Projekt- oder Vorlageneditor.
/// Archivierte Standorte erscheinen nur, wenn sie schon gewählt sind.
/// Ohne Standorte beim Kunden bleibt das Feld unsichtbar.
class SitePicker extends StatelessWidget {
  const SitePicker({
    super.key,
    required this.sites,
    required this.value,
    required this.onChanged,
    this.onCreate,
    this.enabled = true,
  });

  final List<SiteData> sites;
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Legt direkt einen neuen Standort an; liefert dessen ID.
  final Future<String?> Function()? onCreate;
  final bool enabled;

  static const _create = '__neu__';

  @override
  Widget build(BuildContext context) {
    final visible = [for (final s in sites) if (!s.archived || s.id == value) s];
    if (visible.isEmpty && onCreate == null) return const SizedBox.shrink();
    // Neuer Schlüssel bei geänderter Auswahl/Liste: das Formularfeld
    // übernimmt sonst `initialValue` nicht neu (z. B. nach „Neuer Standort“).
    return KeyedSubtree(
      key: ValueKey('site-picker-$value-${visible.length}'),
      child: _dropdown(visible),
    );
  }

  Widget _dropdown(List<SiteData> visible) {
    return DropdownButtonFormField<String?>(
      key: const Key('document-site'),
      isExpanded: true,
      initialValue: visible.any((s) => s.id == value) ? value : null,
      decoration: const InputDecoration(labelText: 'Standort / Leistungsort'),
      items: [
        const DropdownMenuItem(value: null, child: Text('Kein Standort')),
        for (final s in visible)
          DropdownMenuItem(
            value: s.id,
            child: Text(
              [s.title, ?s.addressLine, if (s.archived) 'archiviert'].join(' · '),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (onCreate != null) const DropdownMenuItem(value: _create, child: Text('+ Neuer Standort …')),
      ],
      onChanged: !enabled
          ? null
          : (selected) async {
              if (selected == _create) {
                final id = await onCreate!();
                onChanged(id ?? value);
                return;
              }
              onChanged(selected);
            },
    );
  }
}

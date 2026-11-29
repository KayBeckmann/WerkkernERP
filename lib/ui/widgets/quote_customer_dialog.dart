import 'package:flutter/material.dart';

/// Auswahl und ausdrückliche Bestätigung vor der sofortigen Speicherung.
class QuoteCustomerDialog extends StatefulWidget {
  const QuoteCustomerDialog({super.key, required this.customers});
  final List<({String id, String name, String? address})> customers;

  @override
  State<QuoteCustomerDialog> createState() => _QuoteCustomerDialogState();
}

class _QuoteCustomerDialogState extends State<QuoteCustomerDialog> {
  String _query = '';
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final filtered = widget.customers.where(
      (c) => '${c.name} ${c.address ?? ''}'.toLowerCase().contains(_query.trim().toLowerCase()),
    );
    return AlertDialog(
      title: const Text('Kunde des Angebots ändern'),
      content: SizedBox(
        width: 440,
        height: 380,
        child: Column(
          children: [
            const Text(
              'Der neue Kunde und seine Adresse werden sofort im Angebot gespeichert. '
              'Die bisherige Kontaktperson wird entfernt. Nummer, Positionen und Bindefrist bleiben erhalten. '
              'Bereits archivierte oder versandte PDFs bleiben unverändert.',
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: const InputDecoration(labelText: 'Kunde suchen', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => setState(() => _query = value),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(child: Text('Kein anderer Kunde gefunden.'))
                  : ListView(
                      children: [
                        for (final customer in filtered)
                          ListTile(
                            title: Text(customer.name),
                            subtitle: customer.address == null ? null : Text(customer.address!),
                            selected: customer.id == _selected,
                            trailing: customer.id == _selected ? const Icon(Icons.check) : null,
                            onTap: () => setState(() => _selected = customer.id),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: _selected == null ? null : () => Navigator.pop(context, _selected),
          child: const Text('Kundenwechsel speichern'),
        ),
      ],
    );
  }
}

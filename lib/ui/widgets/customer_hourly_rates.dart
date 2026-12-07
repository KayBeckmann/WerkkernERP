import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show Money;

/// Eigener Stundensatz eines Kunden für eine Rolle (A5/C15-Nachtrag, Kay
/// 07.12.2026). Ohne eigenen Satz gilt der Verrechnungssatz der Rolle —
/// offline und online gleich.
class HourlyRateRow {
  const HourlyRateRow({
    required this.roleId,
    required this.roleName,
    required this.roleBillingCents,
    this.customerCents,
  });
  final String roleId;
  final String roleName;

  /// Verrechnungssatz der Rolle; 0 = nicht hinterlegt.
  final int roleBillingCents;

  /// `null` = kein eigener Satz.
  final int? customerCents;
}

/// Zeilen aus Rollen und Kundensätzen, in Reihenfolge der Rollen.
List<HourlyRateRow> hourlyRateRows(
  Iterable<({String id, String name, int billingCents})> roles,
  Map<String, int> customerRates,
) =>
    [
      for (final r in roles)
        HourlyRateRow(roleId: r.id, roleName: r.name, roleBillingCents: r.billingCents, customerCents: customerRates[r.id]),
    ];

String _roleRateText(HourlyRateRow row) =>
    row.roleBillingCents > 0 ? 'Rollensatz ${Money.fromCents(row.roleBillingCents).formatEuro()} €' : 'kein Rollensatz';

/// Abschnitt der Kunden-Detailseite; [onEdit] `null` = nur lesen.
class CustomerHourlyRatesSection extends StatelessWidget {
  const CustomerHourlyRatesSection({super.key, required this.rows, this.onEdit});
  final List<HourlyRateRow> rows;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final own = [for (final r in rows) if (r.customerCents != null) r];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (own.isEmpty)
          const ListTile(
            title: Text('Keine eigenen Stundensätze.'),
            subtitle: Text('Es gelten die Verrechnungssätze der Rollen.'),
          ),
        for (final row in own)
          ListTile(
            key: Key('customer-rate-${row.roleId}'),
            leading: const Icon(Icons.schedule_outlined),
            title: Text('${row.roleName}: ${Money.fromCents(row.customerCents!).formatEuro()} € / h'),
            subtitle: Text(_roleRateText(row)),
          ),
        if (onEdit != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextButton.icon(
                key: const Key('customer-rates-edit'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Stundensätze bearbeiten'),
              ),
            ),
          ),
      ],
    );
  }
}

/// Dialog: je Rolle ein Feld, leer = Rollensatz. Liefert Rollen-ID →
/// Cent (`null` = eigenen Satz entfernen) für alle Rollen.
class CustomerHourlyRatesDialog extends StatefulWidget {
  const CustomerHourlyRatesDialog({super.key, required this.rows});
  final List<HourlyRateRow> rows;

  @override
  State<CustomerHourlyRatesDialog> createState() => _CustomerHourlyRatesDialogState();
}

class _CustomerHourlyRatesDialogState extends State<CustomerHourlyRatesDialog> {
  late final _controllers = {
    for (final r in widget.rows)
      r.roleId: TextEditingController(text: r.customerCents == null ? '' : Money.fromCents(r.customerCents!).formatEuro()),
  };
  String? _error;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final result = <String, int?>{};
    for (final row in widget.rows) {
      final text = _controllers[row.roleId]!.text.replaceAll('€', '').trim();
      if (text.isEmpty) {
        result[row.roleId] = null;
        continue;
      }
      final int cents;
      try {
        cents = Money.fromEuroString(text).cents;
      } on FormatException {
        setState(() => _error = '${row.roleName}: kein gültiger Betrag.');
        return;
      }
      if (cents < 0) {
        setState(() => _error = '${row.roleName}: Betrag darf nicht negativ sein.');
        return;
      }
      result[row.roleId] = cents == 0 ? null : cents;
    }
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Eigene Stundensätze'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Leer lassen, damit der Verrechnungssatz der Rolle gilt.'),
              for (final row in widget.rows)
                TextField(
                  key: Key('customer-rate-field-${row.roleId}'),
                  controller: _controllers[row.roleId],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: row.roleName,
                    suffixText: '€ / h',
                    helperText: _roleRateText(row),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: _submit, child: const Text('Speichern')),
      ],
    );
  }
}

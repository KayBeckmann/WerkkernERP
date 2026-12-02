import 'package:flutter/material.dart';
import 'package:werkkern_core/werkkern_core.dart' show servicePeriodLine;

/// Belegdatum und Leistungsdatum/-zeitraum im Entwurf (Kay, 02.12.2026),
/// offline und online gleich. „Leistung von“ und „bis“: Ist nur eins
/// gesetzt, ist es das Leistungsdatum, sonst ein Zeitraum (siehe
/// `normalizeServicePeriod`). Gesperrt zeigt es die Zeilen wie im PDF.
class DocumentDatesSection extends StatelessWidget {
  const DocumentDatesSection({
    super.key,
    required this.issueLabel,
    required this.issueDate,
    required this.serviceFrom,
    required this.serviceTo,
    required this.locked,
    required this.onChanged,
  });

  /// „Rechnungsdatum“, „Angebotsdatum“, …
  final String issueLabel;
  final DateTime issueDate;
  final DateTime? serviceFrom;
  final DateTime? serviceTo;
  final bool locked;
  final void Function(DateTime issueDate, DateTime? serviceFrom, DateTime? serviceTo) onChanged;

  static String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<DateTime?> _pick(BuildContext context, DateTime? initial) => showDatePicker(
        context: context,
        initialDate: initial ?? issueDate,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (locked) {
      final start = serviceFrom ?? serviceTo ?? issueDate;
      final end = serviceFrom == null ? null : serviceTo;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text('$issueLabel: ${_fmt(issueDate)}\n${servicePeriodLine(start, end)}', style: theme.textTheme.bodyMedium),
      );
    }
    final invalid = serviceFrom != null && serviceTo != null && serviceTo!.isBefore(serviceFrom!);
    Widget dateField({
      required Key key,
      required String label,
      required DateTime? value,
      required ValueChanged<DateTime> onPicked,
      VoidCallback? onClear,
    }) =>
        InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: value != null && onClear != null
                ? IconButton(tooltip: 'Leeren', icon: const Icon(Icons.clear), onPressed: onClear)
                : const Icon(Icons.calendar_today_outlined),
          ),
          child: InkWell(
            key: key,
            onTap: () async {
              final picked = await _pick(context, value);
              if (picked != null) onPicked(picked);
            },
            child: Text(value == null ? '—' : _fmt(value)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          dateField(
            key: const Key('document-issue-date'),
            label: issueLabel,
            value: issueDate,
            onPicked: (d) => onChanged(d, serviceFrom, serviceTo),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: dateField(
                  key: const Key('document-service-from'),
                  label: 'Leistung von',
                  value: serviceFrom,
                  onPicked: (d) => onChanged(issueDate, d, serviceTo),
                  onClear: () => onChanged(issueDate, null, serviceTo),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: dateField(
                  key: const Key('document-service-to'),
                  label: 'Leistung bis (optional)',
                  value: serviceTo,
                  onPicked: (d) => onChanged(issueDate, serviceFrom, d),
                  onClear: () => onChanged(issueDate, serviceFrom, null),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            invalid
                ? 'Das Ende liegt vor dem Beginn.'
                : 'Ein Datum = Leistungsdatum, zwei verschiedene = Leistungszeitraum. '
                    'Ohne Angabe gilt das $issueLabel.',
            style: theme.textTheme.bodySmall?.copyWith(color: invalid ? theme.colorScheme.error : null),
          ),
        ],
      ),
    );
  }
}

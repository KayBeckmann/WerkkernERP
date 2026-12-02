/// Leistungsdatum oder Leistungszeitraum (Kay, 02.12.2026): Zwei Felder
/// „von“ und „bis“. Ist nur eins gesetzt oder sind beide gleich, ist es
/// ein Leistungsdatum, kein Zeitraum.
library;

DateTime _day(DateTime d) => d.isUtc ? DateTime.utc(d.year, d.month, d.day) : DateTime(d.year, d.month, d.day);

/// Normalisiert die Eingabe zu Beginn (= Leistungsdatum) und optionalem
/// Ende. `null`, wenn keins der beiden Daten gesetzt ist oder das Ende vor
/// dem Beginn liegt.
({DateTime start, DateTime? end})? normalizeServicePeriod(DateTime? from, DateTime? to) {
  if (from == null && to == null) return null;
  if (from == null || to == null) return (start: _day((from ?? to)!), end: null);
  final start = _day(from), end = _day(to);
  if (end.isBefore(start)) return null;
  return (start: start, end: end == start ? null : end);
}

/// `true`, wenn [end] einen echten Zeitraum ab [start] beschreibt.
bool isServicePeriod(DateTime start, DateTime? end) => end != null && _day(end).isAfter(_day(start));

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// Zeile für Beleg-PDFs: „Leistungsdatum: 01.12.2026“ oder
/// „Leistungszeitraum: 01.12.2026 – 05.12.2026“.
String servicePeriodLine(DateTime start, DateTime? end) => isServicePeriod(start, end)
    ? 'Leistungszeitraum: ${_date(start)} – ${_date(end!)}'
    : 'Leistungsdatum: ${_date(start)}';

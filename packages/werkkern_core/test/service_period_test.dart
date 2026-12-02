import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

/// Leistungsdatum oder -zeitraum (Kay, 02.12.2026).
void main() {
  final a = DateTime(2026, 12, 1), b = DateTime(2026, 12, 5);

  test('nur ein Datum ist ein Leistungsdatum, egal welches Feld', () {
    expect(normalizeServicePeriod(a, null), (start: a, end: null));
    expect(normalizeServicePeriod(null, b), (start: b, end: null));
    expect(normalizeServicePeriod(a, DateTime(2026, 12, 1, 15)), (start: a, end: null));
  });

  test('zwei verschiedene Daten sind ein Zeitraum, Ende vor Beginn ist ungültig', () {
    expect(normalizeServicePeriod(a, b), (start: a, end: b));
    expect(normalizeServicePeriod(b, a), isNull);
    expect(normalizeServicePeriod(null, null), isNull);
  });

  test('Zeile im Beleg', () {
    expect(servicePeriodLine(a, null), 'Leistungsdatum: 01.12.2026');
    expect(servicePeriodLine(a, a), 'Leistungsdatum: 01.12.2026');
    expect(servicePeriodLine(a, b), 'Leistungszeitraum: 01.12.2026 – 05.12.2026');
  });
}

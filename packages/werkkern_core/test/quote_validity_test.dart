import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

void main() {
  test('Enddatum ab Finalisierung, über Monatsgrenze, ohne Uhrzeit', () {
    expect(quoteValidUntil(DateTime(2026, 11, 16, 23, 59), 14), DateTime(2026, 11, 30));
    expect(quoteValidUntil(DateTime(2026, 12, 20), 14), DateTime(2027, 1, 3));
    expect(quoteValidityDaysBetween(DateTime(2026, 11, 16, 15), DateTime(2026, 12, 16)), 30);
  });

  test('Nachfassen erst nach Bindefrist, nur offen und ohne Folgebeleg', () {
    final until = DateTime.utc(2026, 11, 29);
    bool check({
      bool finalized = true,
      bool rejected = false,
      bool converted = false,
      DateTime? end,
      required DateTime now,
    }) => quoteNeedsFollowUp(
      isFinalized: finalized,
      rejected: rejected,
      hasConversions: converted,
      validUntil: end ?? until,
      now: now,
    );
    expect(check(now: DateTime(2026, 11, 29, 23, 59)), isFalse);
    expect(check(now: DateTime(2026, 11, 30)), isTrue);
    expect(check(now: DateTime(2026, 12, 1), rejected: true), isFalse);
    expect(check(now: DateTime(2026, 12, 1), converted: true), isFalse);
    expect(check(now: DateTime(2026, 12, 1), finalized: false), isFalse);
    expect(
      quoteNeedsFollowUp(
        isFinalized: true,
        rejected: false,
        hasConversions: false,
        validUntil: null,
        now: DateTime(2026, 12, 1),
      ),
      isFalse,
    );
  });

  test('Text: finalisiert mit Datum, Entwurf mit Dauer, ohne Frist keiner', () {
    expect(
      quoteValidityText(days: 14, validUntil: DateTime(2026, 11, 30)),
      'Dieses Angebot ist gültig bis 30.11.2026.',
    );
    expect(quoteValidityText(days: 14), 'Dieses Angebot ist 14 Tage ab Ausstellung gültig.');
    expect(quoteValidityText(days: 1), 'Dieses Angebot ist 1 Tag ab Ausstellung gültig.');
    expect(quoteValidityText(), isNull);
    expect(isValidQuoteValidityDays(-1), isFalse);
    expect(isValidQuoteValidityDays(null), isTrue);
  });
}

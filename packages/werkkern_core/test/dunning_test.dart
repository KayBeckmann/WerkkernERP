import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

/// Schonfrist für „sofort“ fällige Rechnungen (Kay, 02.12.2026).
void main() {
  DunningConfig config({int grace = 14}) => DunningConfig(
        reminder2AfterDays: 14,
        reminder3AfterDays: 28,
        feeLevel1: Money.zero(),
        feeLevel2: Money.zero(),
        feeLevel3: Money.zero(),
        interestRatePercent: 0,
        immediateGraceDays: grace,
      );

  DunningLevel level({required DateTime due, DateTime? issue, required DateTime now, int grace = 14}) => dunningLevelForDue(
        isFinalized: true,
        isPaid: false,
        dueDate: due,
        issueDate: issue,
        now: now,
        config: config(grace: grace),
      );

  final issue = DateTime(2026, 12, 1);

  test('Vorgabe der Schonfrist ist 14 Tage', () {
    expect(DunningConfig.defaultImmediateGraceDays, 14);
    expect(
      const DunningConfig(
        reminder2AfterDays: 14,
        reminder3AfterDays: 28,
        feeLevel1: Money.fromCents(0),
        feeLevel2: Money.fromCents(0),
        feeLevel3: Money.fromCents(0),
        interestRatePercent: 0,
      ).immediateGraceDays,
      14,
    );
  });

  test('sofort fällig: erst nach der Schonfrist überfällig', () {
    expect(level(due: issue, issue: issue, now: DateTime(2026, 12, 2, 10)), DunningLevel.none);
    expect(level(due: issue, issue: issue, now: DateTime(2026, 12, 15, 0)), DunningLevel.none);
    expect(level(due: issue, issue: issue, now: DateTime(2026, 12, 15, 10)), DunningLevel.overdue);
    expect(dunningReferenceDate(dueDate: issue, issueDate: issue, config: config()), DateTime(2026, 12, 15));
  });

  test('Mahnstufen und Tage zählen ab dem Stichtag', () {
    final now = DateTime(2026, 12, 30, 10);
    expect(level(due: issue, issue: issue, now: now), DunningLevel.reminder2);
    expect(dunningOverdueDays(dueDate: issue, issueDate: issue, now: now, config: config()), 15);
  });

  test('Schonfrist 0 verhält sich wie bisher', () {
    expect(level(due: issue, issue: issue, now: DateTime(2026, 12, 1, 10), grace: 0), DunningLevel.overdue);
  });

  test('Rechnungen mit Zahlungsziel bleiben unverändert', () {
    final due = DateTime(2026, 12, 8);
    expect(dunningReferenceDate(dueDate: due, issueDate: issue, config: config()), due);
    expect(level(due: due, issue: issue, now: DateTime(2026, 12, 8, 10)), DunningLevel.overdue);
  });

  test('ohne Rechnungsdatum gilt die Fälligkeit', () {
    expect(level(due: issue, now: DateTime(2026, 12, 2)), DunningLevel.overdue);
  });

  test('UTC-Daten des Servers bleiben UTC', () {
    final utc = DateTime.utc(2026, 12, 1);
    expect(dunningReferenceDate(dueDate: utc, issueDate: utc, config: config()), DateTime.utc(2026, 12, 15));
  });
}

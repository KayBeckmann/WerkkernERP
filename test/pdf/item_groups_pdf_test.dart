import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/pdf/invoice_pdf_builder.dart';

import 'nord_letterhead_test.dart' show fixture, pages;

/// A3-Nachtrag (Kay 12.12.2026): Positionen einer Gruppe stehen im PDF
/// zusammen unter ihrer Überschrift und vor ihrer Summe, egal wann sie
/// angelegt wurden — in beiden Layouts.
PdfLine line(String description, String? group, {String quantity = '1'}) => PdfLine(
      description: description,
      quantity: quantity,
      unitPriceCents: 10000,
      vatRatePercent: 0,
      groupLabel: group,
    );

PdfDocumentData withLines(List<PdfLine> lines) {
  final base = fixture();
  return PdfDocumentData(
    kind: DocumentKind.order,
    invoiceNumber: base.invoiceNumber,
    issueDate: base.issueDate,
    serviceDate: base.serviceDate,
    companySnapshotName: base.companySnapshotName,
    companySnapshotAddress: base.companySnapshotAddress,
    companySnapshotTaxNumber: base.companySnapshotTaxNumber,
    companySnapshotIban: base.companySnapshotIban,
    customerSnapshotName: base.customerSnapshotName,
    customerSnapshotAddress: base.customerSnapshotAddress,
    isSmallBusinessExempt: true,
    lines: lines,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final layout in PdfLayout.values) {
    test('${layout.name}: nachträglich angehängter Artikel steht in seiner Gruppe, Gruppenlose am Ende', () async {
      final text = (await pages(
        await renderDocumentPdf(
          withLines([
            line('Kabel Küche', 'Küche'),
            line('Lose Position', null),
            line('Dose Bad', 'Bad'),
            line('Nachgetragen Küche', 'Küche', quantity: '2'),
          ]),
          isPreview: false,
          layout: layout,
        ),
        'gruppen-${layout.name}',
      ))
          .join(' ');
      final order = [
        text.indexOf('Kabel Küche'),
        text.indexOf('Nachgetragen Küche'),
        layout == PdfLayout.nordLetterhead ? text.indexOf('Summe 1 Küche') : text.indexOf('Gruppensumme: 300'),
        text.indexOf('Dose Bad'),
        text.indexOf(ungroupedSectionTitle),
        text.indexOf('Lose Position'),
      ];
      expect(order.every((i) => i >= 0), isTrue, reason: '$order\n$text');
      expect(order, List.of(order)..sort());
    });
  }

  test('lange Gruppe über den Seitenwechsel: Überschrift wiederholt, nie allein am Seitenende', () async {
    // Verschieden langer Vorlauf: die Gruppen beginnen an wechselnden
    // Stellen der Seite, auch knapp vor dem Seitenende.
    for (final (vorlauf, layout) in [
      for (final n in [0, 6, 10, 12, 13, 14, 15, 16, 18, 22]) for (final l in PdfLayout.values) (n, l),
    ]) {
    final lines = [
      for (var i = 1; i <= vorlauf; i++) line('Vorlauf $i ${'mit Text ' * 8}', 'Vorlauf'),
      for (var i = 1; i <= 60; i++) line('Lang $i', 'Lange Gruppe'),
      for (var i = 1; i <= 3; i++) line('Kurz $i', 'Kurze Gruppe'),
      for (var i = 1; i <= 40; i++) line('Nachlauf $i', 'Nachlauf'),
      for (var i = 1; i <= 4; i++) line('Ende $i', 'Endgruppe'),
    ];
      final text = await pages(await renderDocumentPdf(withLines(lines), isPreview: false, layout: layout), 'seiten-${layout.name}');
      expect(text.length, greaterThan(1));
      for (final (index, page) in text.indexed) {
        final rows = page.split('\n').map((l) => l.trim()).toList();
        for (final (group, prefix) in [('Lange Gruppe', 'Lang '), ('Kurze Gruppe', 'Kurz '), ('Endgruppe', 'Ende ')]) {
          // Überschriftenzeile: nur (Nummer +) Gruppenname, ohne Betrag.
          final heading = rows.indexWhere((l) => RegExp('^(\\d+\\s+)?${RegExp.escape(group)}\$').hasMatch(l));
          if (heading < 0) continue;
          expect(rows.skip(heading).any((l) => l.contains(prefix)), isTrue,
              reason: '${layout.name}/$vorlauf Seite ${index + 1}: Überschrift „$group“ ohne Position');
        }
      }
      // Fortsetzung: die lange Gruppe hat auf jeder Seite mit ihren
      // Positionen wieder ihre Überschrift.
      for (final page in text.where((p) => RegExp(r'Lang \d').hasMatch(p))) {
        expect(page, contains('Lange Gruppe'));
      }
      // Kurze Gruppen werden nicht zerrissen.
      expect(text.where((p) => p.contains('Kurz ')).length, 1, reason: '${layout.name}/$vorlauf');
      expect(text.where((p) => p.contains('Ende ')).length, 1, reason: '${layout.name}/$vorlauf');
    }
  });
}

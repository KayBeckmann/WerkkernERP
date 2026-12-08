import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Zeitbuchungen offline ändern wie online.
void main() {
  testWidgets('Zeitbuchung ändern: Stunden und Notiz', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    late String entryId;
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(timeTrackingEnabled: true, projectsEnabled: true));
      final project = await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbau');
      entryId = (await TimeEntryRepository(db)
              .create(companyId: company.id, date: DateTime(2026, 12, 8), hours: 2, projectId: project.id, note: 'Kabel'))
          .id;
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Zeiterfassung'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('2 Std.'));
    await tester.pumpAndSettle();
    expect(find.text('Speichern'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '2'), '3,5');
    await tester.enterText(find.widgetWithText(TextField, 'Kabel'), 'Kabel verlegt');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final entry = await tester.runAsync(() => (db.select(db.timeEntries)..where((t) => t.id.equals(entryId))).getSingle());
    expect((entry!.hours, entry.note), (3.5, 'Kabel verlegt'));
    expect(find.textContaining('3.5 Std.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

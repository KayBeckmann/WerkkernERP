import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/main.dart';
import 'package:werkkernerp/ui/widgets/sidebar_nav_item.dart';

/// P4-Paritätsdurchgang (08.12.2026): Projekt offline bearbeiten wie online.
void main() {
  testWidgets('Projektname und Notizen ändern', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    await tester.runAsync(() async {
      final companies = CompanyRepository(db);
      final company = await companies.create(name: 'Firma');
      await companies.update(company.copyWith(projectsEnabled: true));
      await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbua');
    });
    await tester.pumpWidget(WerkkernErpApp(database: db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Firma'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SidebarNavItem, 'Projekte'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Altbua').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Altbua'), 'Altbau Hafenstraße');
    await tester.enterText(find.widgetWithText(TextField, 'Notizen'), 'Schlüssel beim Hausmeister');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Altbau Hafenstraße'), findsWidgets);
    expect(find.text('Schlüssel beim Hausmeister'), findsOneWidget);
    final project = await tester.runAsync(() => db.select(db.projects).getSingle());
    expect((project!.name, project.notes), ('Altbau Hafenstraße', 'Schlüssel beim Hausmeister'));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}

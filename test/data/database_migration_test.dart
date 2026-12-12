import 'dart:io';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:werkkernerp/data/database/database.dart';
import 'package:werkkernerp/data/database/tables.dart';
import 'package:werkkernerp/data/repositories/article_repository.dart';
import 'package:werkkernerp/data/repositories/company_repository.dart';
import 'package:werkkernerp/data/repositories/customer_repository.dart';
import 'package:werkkernerp/data/repositories/invoice_repository.dart';
import 'package:werkkernerp/data/repositories/number_sequence_repository.dart';
import 'package:werkkernerp/data/repositories/project_repository.dart';
import 'package:werkkernerp/data/repositories/staff_role_repository.dart';
import 'package:werkkernerp/data/repositories/supplier_repository.dart';
import 'package:werkkernerp/data/repositories/time_entry_repository.dart';
import 'package:werkkernerp/data/repositories/time_sheet_repository.dart';

/// Migrationen dieser App (v1→v2 A5: Angebot/Auftrag; v2→v3: erweiterte
/// Kunden-/Lieferantenfelder; v3→v4: anpassbare PDF-Texte; v4→v5:
/// Lieferschein + Dokumentumwandlung; v5→v6: Einheit + Rabatt pro
/// Position; v6→v7: PDF-Texte pro Dokumentart; v7→v8: C10
/// Proforma-Rechnungen; v8→v9: C1 Projekte; v9→v10: C6 Fuhrpark; v10→v11:
/// PDF-Text-Schnappschuss; v11→v12: C11 Wiederkehrende Rechnungen;
/// v12→v13: C13 Abschlagsrechnungen; v13→v14: C12 Mahnwesen; v14→v15:
/// C12 Mahnwesen — Nachbesserung (konfigurierbare Fristen/Gebühren/Zins +
/// Mahnschreiben-Texte, Kay-Feedback 2026-10-17); v15→v16: C7a
/// SMTP-Versand; v16→v17: C14 Buchhaltung-Modulschalter; v17→v18:
/// C14.2 Belege/Ausgaben; v18→v19: C14.4 Bankabgleich/CSV; v19→v20:
/// C14.5 DATEV-Export; v20→v21: Gutschriften mit eigenem Nummernkreis +
/// optionale Projektzuordnung bei Belegen, Kay-Entscheidung 2026-10-19;
/// v21→v22: Artikel deaktivierbar, Nachtrag 2026-10-18; v22→v23:
/// Kleinunternehmerregelung §19 UStG, Nachtrag 2026-10-18; v23→v24:
/// C5.1 Lagerbestand, Nachtrag 2026-10-19; v24→v25: C5.2 Bestellwesen,
/// Nachtrag 2026-10-19; v25→v26: C5.3 Inventur/Bewegungsprotokoll +
/// SKR03-Kontierung/Projektzuordnung, Nachtrag 2026-10-19; v26→v27:
/// C3.1 Zeiterfassungs-Grundlage, Nachtrag 2026-10-20; v27→v28: C3.2
/// Festpreis-Kennzeichen, Nachtrag 2026-10-20; v28→v29: C6-Nachtrag
/// Tilgungs-/Zinsanteil bei Fahrzeug-Finanzierungskosten,
/// Nachtrag 2026-10-21; v29→v30: C2-Nachtrag Projektnummer-
/// Nummernkreise, Nachtrag 2026-10-21; v30→v31: C3-Rest
/// Kunden-Stundenzettel/Unterschrift, Nachtrag 2026-10-21; v31→v32:
/// C5.1-Fix Merker stock_booked; v32→v33: B4 Umzugsvermerk; v33→v34:
/// C3.4 Stunden je Rolle).
/// Statt das Spaltentyp-/
/// Datumsspeicherformat von drifts NativeDatabase zu raten,
/// wird eine ECHTE aktuelle Datenbank von drift selbst erzeugt und
/// dann über `ALTER TABLE ... DROP COLUMN` mechanisch auf den exakten
/// v1-Zustand zurückgebaut (nur die seither hinzugekommenen Spalten
/// entfernt, alles andere bleibt drifts eigene, authentische DDL).
/// Erst danach wird die Datei neu geöffnet — das triggert drifts
/// reguläre Migrationslogik durch ALLE onUpgrade-Stufen genauso, wie
/// es ein echtes App-Update über mehrere Versionen hinweg täte.
void main() {
  late Directory tempDir;
  late String dbPath;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('werkkernerp_migration_test_');
    dbPath = p.join(tempDir.path, 'test.sqlite');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test(
    'Migration v1→v28 (A5 + erweiterte Kunden-/Lieferantenfelder + PDF-Texte + Lieferschein + '
    'Einheit/Rabatt pro Position + PDF-Texte pro Dokumentart + C10 Proforma-Rechnungen + '
    'C1 Projekte + C6 Fuhrpark + PDF-Text-Schnappschuss + C11 Wiederkehrende Rechnungen + '
    'C13 Abschlagsrechnungen + C12 Mahnwesen + C12 Mahnwesen-Nachbesserung + C7a '
    'SMTP-Versand + C14 Buchhaltung-Modulschalter + C14.2 Belege/Ausgaben + '
    'C14.4 Bankabgleich/CSV + C14.5 DATEV-Export + Gutschriften/Projektzuordnung '
    'Belege + Artikel deaktivierbar + Kleinunternehmerregelung + C5.1 Lagerbestand + '
    'C5.2 Bestellwesen + C5.3 Inventur/SKR03/Projektzuordnung + C3.1 Zeiterfassung + '
    'C3.2 Festpreis): '
    'Bestandsdaten '
    'bekommen automatisch die neuen Default-Werte — ohne '
    'Datenverlust an bestehenden Spalten',
    () async {
      // Schritt 1: Eine echte aktuelle Datenbank mit Nutzdaten anlegen
      // (reales onCreate, drifts eigene DDL).
      final file = File(dbPath);
      var db = AppDatabase.forTesting(
        NativeDatabase(file, setup: (raw) => raw.execute('PRAGMA foreign_keys = ON;')),
      );
      final companyRepo = CompanyRepository(db);
      final customerRepo = CustomerRepository(db);
      final invoiceRepo = InvoiceRepository(db, NumberSequenceRepository(db));
      final articleRepo = ArticleRepository(db);
      final supplierRepo = SupplierRepository(db);

      final company = await companyRepo.create(name: 'Migrations-Testfirma');
      final customer = await customerRepo.create(
        companyId: company.id,
        name: 'Bestandskunde',
        address: 'Alte Anschrift 1',
      );
      final supplier = await supplierRepo.create(companyId: company.id, name: 'Bestandslieferant');
      final article = await articleRepo.create(companyId: company.id, name: 'Bestandsartikel');
      final invoice = await invoiceRepo.createDraft(
        companyId: company.id,
        customerId: customer.id,
        issueDate: DateTime(2026, 1, 10),
        serviceDate: DateTime(2026, 1, 10),
        items: [
          InvoiceItemInput(
            kind: InvoiceItemKind.text,
            description: 'Bestandsposition',
            quantity: Decimal.one,
            unitPriceCents: 1000,
            vatRatePercent: 19,
          ),
        ],
      );
      await db.close();

      // Schritt 2: Mechanisch auf v1 zurückbauen — alle seit v1
      // hinzugekommenen Spalten entfernen, PRAGMA user_version auf 1
      // setzen. Das ist byte-genau das, was ein echtes v1-Bestandsgerät
      // auf der Platte hätte (keine Annahme über Spaltenformate nötig,
      // da die restliche DDL drifts eigene ist).
      final raw = sqlite3.open(dbPath);
      // v1 -> v2 (A5):
      // v42 -> v43 (Lieferantenbestellungstexte).
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_purchase_order;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_purchase_order;');
      // v41 -> v42 (A5-Nachtrag: Angebotsbindefrist).
      raw.execute('ALTER TABLE companies DROP COLUMN quote_validity_days;');
      for (final c in ['quote_validity_days', 'quote_valid_from', 'quote_valid_until']) {
        raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
      }
      // v40 -> v41 (C5.2-Nachtrag: Lieferantenartikelnummer).
      raw.execute('ALTER TABLE article_supplier_prices DROP COLUMN supplier_article_number;');
      raw.execute('ALTER TABLE purchase_order_items DROP COLUMN supplier_article_number;');
      // v39 -> v40 (C5.4-Nachtrag: Lagerorte und Plätze).
      raw.execute('DROP TABLE IF EXISTS article_bin_stocks;');
      raw.execute('DROP TABLE IF EXISTS storage_bins;');
      raw.execute('DROP TABLE IF EXISTS storage_locations;');
      raw.execute('ALTER TABLE articles DROP COLUMN default_bin_id;');
      raw.execute('ALTER TABLE stock_movements DROP COLUMN bin_key;');
      raw.execute('ALTER TABLE inventory_counts DROP COLUMN location_id;');
      raw.execute('ALTER TABLE inventory_count_items DROP COLUMN bin_key;');
      raw.execute('ALTER TABLE invoices DROP COLUMN kind;');
      raw.execute('ALTER TABLE companies DROP COLUMN quotes_enabled;');
      raw.execute('ALTER TABLE companies DROP COLUMN orders_enabled;');
      // v2 -> v3 (erweiterte Kunden-/Lieferantenfelder):
      raw.execute('ALTER TABLE customers DROP COLUMN vat_id;');
      raw.execute('ALTER TABLE customers DROP COLUMN contact_person;');
      raw.execute('ALTER TABLE customers DROP COLUMN notes;');
      raw.execute('ALTER TABLE suppliers DROP COLUMN vat_id;');
      raw.execute('ALTER TABLE suppliers DROP COLUMN contact_person;');
      raw.execute('ALTER TABLE suppliers DROP COLUMN notes;');
      raw.execute('ALTER TABLE invoices DROP COLUMN customer_snapshot_vat_id;');
      // v3 -> v4 (anpassbare PDF-Texte):
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_footer_text;');
      // v4 -> v5 (Lieferschein + Dokumentumwandlung):
      raw.execute('ALTER TABLE companies DROP COLUMN delivery_notes_enabled;');
      raw.execute('ALTER TABLE invoices DROP COLUMN converted_from_id;');
      // v5 -> v6 (Einheit + Rabatt pro Position):
      raw.execute('ALTER TABLE invoice_items DROP COLUMN unit;');
      raw.execute('ALTER TABLE invoice_items DROP COLUMN discount_percent;');
      // v6 -> v7 (PDF-Texte pro Dokumentart):
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_quote;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_quote;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_order;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_order;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_delivery_note;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_delivery_note;');
      // v7 -> v8 (C10 Proforma-Rechnungen):
      raw.execute('ALTER TABLE companies DROP COLUMN proforma_enabled;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_proforma;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_proforma;');
      // v8 -> v9 (C1 Projekte): die Invoices-Spalte zuerst entfernen,
      // DANACH die Tabelle, auf die sie verweist (umgekehrte Reihenfolge
      // der Migration selbst — beim Rückbau muss die FK-Spalte weg, bevor
      // ihr Ziel verschwindet).
      raw.execute('ALTER TABLE invoices DROP COLUMN project_id;');
      raw.execute('ALTER TABLE companies DROP COLUMN projects_enabled;');
      raw.execute('DROP TABLE projects;');
      // v9 -> v10 (C6 Fuhrpark): abhängige Tabelle zuerst, dann die
      // Tabelle, auf die sie verweist.
      raw.execute('DROP TABLE vehicle_cost_entries;');
      raw.execute('DROP TABLE vehicles;');
      raw.execute('ALTER TABLE companies DROP COLUMN fleet_enabled;');
      // v10 -> v11 (PDF-Text-Schnappschuss, Audit-Befund 2026-10-17):
      raw.execute('ALTER TABLE invoices DROP COLUMN pdf_intro_text_snapshot;');
      raw.execute('ALTER TABLE invoices DROP COLUMN pdf_closing_text_snapshot;');
      raw.execute('ALTER TABLE invoices DROP COLUMN pdf_footer_text_snapshot;');
      // v11 -> v12 (C11 Wiederkehrende Rechnungen):
      raw.execute('DROP TABLE recurring_invoice_template_items;');
      raw.execute('DROP TABLE recurring_invoice_templates;');
      raw.execute('ALTER TABLE companies DROP COLUMN recurring_invoices_enabled;');
      // v12 -> v13 (C13 Abschlagsrechnungen):
      raw.execute('ALTER TABLE invoices DROP COLUMN is_advance_payment;');
      raw.execute('ALTER TABLE companies DROP COLUMN advance_payment_invoices_enabled;');
      // v13 -> v14 (C12 Mahnwesen):
      raw.execute('ALTER TABLE invoices DROP COLUMN due_date;');
      raw.execute('ALTER TABLE invoices DROP COLUMN payment_status;');
      raw.execute('ALTER TABLE invoices DROP COLUMN paid_at;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_enabled;');
      // v14 -> v15 (C12 Mahnwesen — Nachbesserung: konfigurierbare
      // Fristen/Gebühren/Zins + Mahnschreiben-Texte):
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_reminder2_after_days;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_reminder3_after_days;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_fee_level1_cents;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_fee_level2_cents;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_fee_level3_cents;');
      raw.execute('ALTER TABLE companies DROP COLUMN dunning_interest_rate_percent;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_dunning;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_dunning;');
      // v15 -> v16 (C7a SMTP-Versand, Kay-Nachfrage 2026-10-17):
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_enabled;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_host;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_port;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_username;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_from_address;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_from_name;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_use_tls;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_invoice_subject_template;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_invoice_body_template;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_dunning_subject_template;');
      raw.execute('ALTER TABLE companies DROP COLUMN smtp_dunning_body_template;');
      // v16 -> v17 (C14 Buchhaltung, Kay-Priorisierungsentscheidung
      // 2026-10-18):
      raw.execute('ALTER TABLE companies DROP COLUMN buchhaltung_enabled;');
      // v17 -> v18 (C14.2 Belege/Ausgaben): abhängige Tabelle zuerst.
      // Vorher die project_id-Spalte entfernen, die erst bei v20->v21
      // hinzukam — sonst schlägt DROP TABLE auf einer bereits um diese
      // Spalte erweiterten Tabelle fehl.
      raw.execute('ALTER TABLE expenses DROP COLUMN project_id;');
      raw.execute('DROP TABLE expenses;');
      raw.execute('DROP TABLE expense_categories;');
      // v18 -> v19 (C14.4 Bankabgleich/CSV):
      raw.execute('DROP TABLE bank_transactions;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_delimiter;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_has_header_row;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_date_column;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_amount_column;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_purpose_column;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_counterparty_column;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_date_format;');
      raw.execute('ALTER TABLE companies DROP COLUMN bank_csv_decimal_separator;');
      // v19 -> v20 (C14.5 DATEV-Export):
      raw.execute('ALTER TABLE companies DROP COLUMN datev_berater_nummer;');
      raw.execute('ALTER TABLE companies DROP COLUMN datev_mandant_nummer;');
      raw.execute('ALTER TABLE companies DROP COLUMN datev_bank_gegenkonto;');
      raw.execute('ALTER TABLE companies DROP COLUMN datev_sachkontenlaenge;');
      // v20 -> v21 (Gutschriften eigener Nummernkreis + optionale
      // Projektzuordnung bei Belegen, Kay-Entscheidung 2026-10-19):
      raw.execute('ALTER TABLE companies DROP COLUMN credit_notes_enabled;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_credit_note;');
      raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_credit_note;');
      // v21 -> v22 (Artikel deaktivierbar, Nachtrag 2026-10-18):
      raw.execute('ALTER TABLE articles DROP COLUMN active;');
      // v22 -> v23 (Kleinunternehmerregelung §19 UStG, Nachtrag 2026-10-18):
      raw.execute('ALTER TABLE companies DROP COLUMN is_small_business_exempt;');
      // v23 -> v24 (C5.1 Lagerbestand, Nachtrag 2026-10-19):
      raw.execute('ALTER TABLE companies DROP COLUMN lagerbestand_enabled;');
      raw.execute('ALTER TABLE articles DROP COLUMN stock_quantity;');
      raw.execute('ALTER TABLE articles DROP COLUMN minimum_stock;');
      // v24 -> v25 (C5.2 Bestellwesen, Nachtrag 2026-10-19):
      // purchase_order_items zuerst (verweist auf purchase_orders).
      raw.execute('DROP TABLE purchase_order_items;');
      raw.execute('DROP TABLE purchase_orders;');
      raw.execute('ALTER TABLE suppliers DROP COLUMN minimum_order_quantity;');
      raw.execute('ALTER TABLE suppliers DROP COLUMN delivery_terms;');
      raw.execute('ALTER TABLE companies DROP COLUMN bestellwesen_enabled;');
      // v25 -> v26 (C5.3 Inventur/Bewegungsprotokoll + SKR03-Kontierung/
      // Projektzuordnung, Nachtrag 2026-10-19). purchase_orders.
      // project_id/expense_category_id brauchen hier KEINEN separaten
      // Drop — die ganze Tabelle wurde oben (v24 -> v25) bereits
      // komplett entfernt, inkl. dieser beiden Spalten.
      raw.execute('DROP TABLE inventory_count_items;');
      raw.execute('DROP TABLE inventory_counts;');
      raw.execute('DROP TABLE stock_movements;');
      // v26 -> v27 (C3.1 Zeiterfassungs-Grundlage, Nachtrag 2026-10-20).
      // time_entries zuerst (verweist auf staff_roles).
      raw.execute('DROP TABLE time_entries;');
      raw.execute('DROP TABLE staff_roles;');
      raw.execute('ALTER TABLE companies DROP COLUMN time_tracking_enabled;');
      // v27 -> v28 (C3.2 Festpreis-Kennzeichen, Nachtrag 2026-10-20).
      raw.execute('ALTER TABLE invoices DROP COLUMN is_fixed_price;');
      // v28 -> v29 (C6-Nachtrag: Tilgungs-/Zinsanteil, 2026-10-21) —
      // kein eigener Rückbau-Schritt nötig: `vehicle_cost_entries` ist
      // beim Rückbau von v9→v10 oben bereits komplett gedroppt, die
      // beiden neuen Spalten existieren in dieser Testdatenbank also
      // gar nicht mehr und müssen nicht separat entfernt werden (siehe
      // den `from >= 10`-Guard in database.dart).
      // v29 -> v30 (C2-Nachtrag: Projektnummer-Nummernkreise,
      // 2026-10-21) — aus demselben Grund ebenfalls kein eigener
      // Rückbau-Schritt: `projects` ist beim Rückbau von v8→v9 oben
      // bereits komplett gedroppt (siehe den `from >= 9`-Guard in
      // database.dart).
      // v30 -> v31 (C3-Rest: Kunden-Stundenzettel/Unterschrift,
      // 2026-10-21) — ebenfalls kein eigener Rückbau-Schritt:
      // `time_sheets` ist eine komplett neue Tabelle (existierte vor
      // v31 nie) und `time_entries.time_sheet_id` wird beim Rückbau von
      // v26→v27 oben bereits mit der ganzen Tabelle gedroppt (siehe den
      // `from >= 27`-Guard in database.dart).
      // v31 -> v32 (C5.1-Fix: Merker stock_booked am Dokument).
      raw.execute('ALTER TABLE invoices DROP COLUMN stock_booked;');
      // v32 -> v33 (B4: Umzugsvermerk an der Firma).
      raw.execute('ALTER TABLE companies DROP COLUMN migrated_at;');
      raw.execute('ALTER TABLE companies DROP COLUMN migrated_to_server;');
      raw.execute('ALTER TABLE companies DROP COLUMN migrated_to_company_name;');
      // v33 -> v34 (C3.4: Rolle an der Position; `staff_roles` ist oben
      // schon komplett gedroppt, siehe `from >= 27`-Guard).
      raw.execute('ALTER TABLE invoice_items DROP COLUMN staff_role_id;');
      // v34 -> v35 (Kontaktpersonen, Rechnungs-E-Mail, Kontakt am Dokument).
      raw.execute('ALTER TABLE invoices DROP COLUMN contact_id;');
      raw.execute('DROP TABLE customer_contacts;');
      raw.execute('ALTER TABLE customers DROP COLUMN invoice_email;');
      // v35 -> v36 (C15 E-Rechnung: strukturierte Anschriften, BIC, Leitweg-ID, Schnappschuss).
      for (final column in ['street', 'postal_code', 'city', 'country_code', 'bic', 'e_invoice_enabled']) {
        raw.execute('ALTER TABLE companies DROP COLUMN $column;');
      }
      for (final column in ['street', 'postal_code', 'city', 'country_code', 'leitweg_id', 'e_invoice_format']) {
        raw.execute('ALTER TABLE customers DROP COLUMN $column;');
      }
      raw.execute('ALTER TABLE invoices DROP COLUMN e_invoice_snapshot;');
      // v36 -> v37 (C5.2-Nachtrag: Kundennummer beim Lieferanten).
      raw.execute('ALTER TABLE suppliers DROP COLUMN our_customer_number;');
      // v37 -> v38 (A1-Nachtrag: Barcode je Artikel).
      raw.execute('DROP INDEX IF EXISTS articles_company_barcode_idx;');
      raw.execute('ALTER TABLE articles DROP COLUMN barcode;');
      // v38 -> v39 (A2-Nachtrag: Zahlungsbedingungen und Skonto).
      raw.execute('DROP TABLE IF EXISTS payment_terms;');
      for (final c in ['skonto_percent', 'skonto_days']) {
        raw.execute('ALTER TABLE companies DROP COLUMN $c;');
      }
      for (final c in ['payment_term_id', 'skonto_mode', 'skonto_percent', 'skonto_days']) {
        raw.execute('ALTER TABLE customers DROP COLUMN $c;');
      }
      for (final c in ['payment_term_id', 'payment_term_label', 'payment_net_days', 'skonto_percent', 'skonto_days']) {
        raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
      }
      raw.execute('PRAGMA user_version = 1;');
      raw.close();

      // Schritt 3: Neu öffnen — drift erkennt user_version=1 < schemaVersion
      // und muss automatisch BEIDE onUpgrade-Stufen durchlaufen, exakt wie
      // bei einem echten App-Update über mehrere Versionen hinweg.
      db = AppDatabase.forTesting(
        NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')),
      );
      try {
        final migratedCompany = await (db.select(db.companies)..where((c) => c.id.equals(company.id)))
            .getSingle();
        expect(migratedCompany.quotesEnabled, isFalse);
        expect(migratedCompany.ordersEnabled, isFalse);
        expect(migratedCompany.pdfIntroText, isNull);
        expect(migratedCompany.pdfClosingText, isNull);
        expect(migratedCompany.pdfFooterText, isNull);
        expect(migratedCompany.deliveryNotesEnabled, isFalse);
        expect(migratedCompany.pdfIntroTextQuote, isNull);
        expect(migratedCompany.pdfClosingTextQuote, isNull);
        expect(migratedCompany.pdfIntroTextOrder, isNull);
        expect(migratedCompany.pdfClosingTextOrder, isNull);
        expect(migratedCompany.pdfIntroTextDeliveryNote, isNull);
        expect(migratedCompany.pdfClosingTextDeliveryNote, isNull);
        expect(migratedCompany.proformaEnabled, isFalse);
        expect(migratedCompany.pdfIntroTextProforma, isNull);
        expect(migratedCompany.pdfClosingTextProforma, isNull);
        expect(migratedCompany.projectsEnabled, isFalse);
        expect(migratedCompany.fleetEnabled, isFalse);
        expect(migratedCompany.recurringInvoicesEnabled, isFalse);
        expect(migratedCompany.advancePaymentInvoicesEnabled, isFalse);
        expect(migratedCompany.dunningEnabled, isFalse);
        expect(migratedCompany.dunningReminder2AfterDays, 14);
        expect(migratedCompany.dunningReminder3AfterDays, 28);
        expect(migratedCompany.dunningFeeLevel1Cents, 0);
        expect(migratedCompany.dunningFeeLevel2Cents, 0);
        expect(migratedCompany.dunningFeeLevel3Cents, 0);
        expect(migratedCompany.dunningInterestRatePercent, 0);
        expect(migratedCompany.pdfIntroTextDunning, isNull);
        expect(migratedCompany.pdfClosingTextDunning, isNull);
        expect(migratedCompany.smtpEnabled, isFalse);
        expect(migratedCompany.smtpHost, isNull);
        expect(migratedCompany.smtpPort, 587);
        expect(migratedCompany.smtpUsername, isNull);
        expect(migratedCompany.smtpFromAddress, isNull);
        expect(migratedCompany.smtpFromName, isNull);
        expect(migratedCompany.smtpUseTls, isTrue);
        expect(migratedCompany.smtpInvoiceSubjectTemplate, isNull);
        expect(migratedCompany.smtpInvoiceBodyTemplate, isNull);
        expect(migratedCompany.smtpDunningSubjectTemplate, isNull);
        expect(migratedCompany.smtpDunningBodyTemplate, isNull);
        expect(migratedCompany.buchhaltungEnabled, isFalse);
        expect(migratedCompany.bankCsvDelimiter, ';');
        expect(migratedCompany.bankCsvHasHeaderRow, isTrue);
        expect(migratedCompany.bankCsvDateColumn, isNull);
        expect(migratedCompany.bankCsvAmountColumn, isNull);
        expect(migratedCompany.bankCsvPurposeColumn, isNull);
        expect(migratedCompany.bankCsvCounterpartyColumn, isNull);
        expect(migratedCompany.bankCsvDateFormat, 'dd.MM.yyyy');
        expect(migratedCompany.bankCsvDecimalSeparator, ',');
        expect(migratedCompany.datevBeraterNummer, isNull);
        expect(migratedCompany.datevMandantNummer, isNull);
        expect(migratedCompany.datevBankGegenkonto, isNull);
        expect(migratedCompany.datevSachkontenlaenge, 4);
        expect(migratedCompany.creditNotesEnabled, isFalse);
        expect(migratedCompany.pdfIntroTextCreditNote, isNull);
        expect(migratedCompany.pdfClosingTextCreditNote, isNull);
        expect(migratedCompany.isSmallBusinessExempt, isFalse);
        expect(migratedCompany.lagerbestandEnabled, isFalse);
        expect(migratedCompany.bestellwesenEnabled, isFalse);
        expect(migratedCompany.timeTrackingEnabled, isFalse);
        expect(migratedCompany.name, 'Migrations-Testfirma', reason: 'Bestandsdaten dürfen nicht verändert werden');
        expect(migratedCompany.migratedAt, isNull, reason: 'v33: Bestandsfirmen sind nicht umgezogen');

        final migratedInvoice =
            await (db.select(db.invoices)..where((i) => i.id.equals(invoice.id))).getSingle();
        expect(migratedInvoice.kind, DocumentKind.invoice);
        expect(migratedInvoice.customerId, customer.id, reason: 'Bestandsdaten dürfen nicht verändert werden');
        expect(migratedInvoice.customerSnapshotVatId, isNull);
        expect(migratedInvoice.convertedFromId, isNull);
        expect(migratedInvoice.stockBooked, isFalse, reason: 'v32: Altdokumente gelten als nicht gebucht');
        expect(migratedInvoice.projectId, isNull);
        expect(migratedInvoice.pdfIntroTextSnapshot, isNull);
        expect(migratedInvoice.pdfClosingTextSnapshot, isNull);
        expect(migratedInvoice.pdfFooterTextSnapshot, isNull);
        expect(migratedInvoice.isAdvancePayment, isFalse);
        expect(migratedInvoice.isFixedPrice, isFalse);
        expect(migratedInvoice.dueDate, isNull);
        expect(migratedInvoice.paymentStatus, PaymentStatus.open);
        expect(migratedInvoice.paidAt, isNull);

        // Projects-Tabelle existiert nach der Migration und ist nutzbar
        // (nicht nur die Spalte auf Invoices).
        await db.into(db.projects).insert(
              ProjectsCompanion.insert(
                id: 'project-nach-migration',
                companyId: company.id,
                name: 'Testprojekt nach Migration',
                createdAt: DateTime.now(),
              ),
            );
        final createdProject = await (db.select(db.projects)
              ..where((p) => p.id.equals('project-nach-migration')))
            .getSingle();
        expect(createdProject.status, ProjectStatus.active);
        expect(createdProject.foundingYear, isNull, reason: 'erst durch den Backfill belegt');
        expect(createdProject.projectNumber, isNull);

        // v29 -> v30: foundingYear/projectNumber nutzbar.
        await (db.update(db.projects)..where((p) => p.id.equals('project-nach-migration'))).write(
          const ProjectsCompanion(foundingYear: Value(2026), projectNumber: Value(1)),
        );
        final updatedProject = await (db.select(db.projects)
              ..where((p) => p.id.equals('project-nach-migration')))
            .getSingle();
        expect(updatedProject.foundingYear, 2026);
        expect(updatedProject.projectNumber, 1);

        // Vehicles/VehicleCostEntries-Tabellen existieren nach der
        // Migration und sind nutzbar.
        await db.into(db.vehicles).insert(
              VehiclesCompanion.insert(
                id: 'vehicle-nach-migration',
                companyId: company.id,
                name: 'Transporter 1',
                createdAt: DateTime.now(),
              ),
            );
        await db.into(db.vehicleCostEntries).insert(
              VehicleCostEntriesCompanion.insert(
                id: 'cost-nach-migration',
                companyId: company.id,
                vehicleId: 'vehicle-nach-migration',
                date: DateTime.now(),
                amountCents: 5000,
                category: VehicleCostCategory.fuel,
                createdAt: DateTime.now(),
              ),
            );
        final createdCost = await (db.select(db.vehicleCostEntries)
              ..where((c) => c.id.equals('cost-nach-migration')))
            .getSingle();
        expect(createdCost.amountCents, 5000);
        expect(createdCost.principalAmountCents, isNull);
        expect(createdCost.interestAmountCents, isNull);

        // v28 -> v29: Tilgungs-/Zinsanteil nutzbar.
        await (db.update(db.vehicleCostEntries)..where((c) => c.id.equals('cost-nach-migration')))
            .write(
          const VehicleCostEntriesCompanion(
            principalAmountCents: Value(4000),
            interestAmountCents: Value(1000),
          ),
        );
        final updatedCost = await (db.select(db.vehicleCostEntries)
              ..where((c) => c.id.equals('cost-nach-migration')))
            .getSingle();
        expect(updatedCost.principalAmountCents, 4000);
        expect(updatedCost.interestAmountCents, 1000);

        // RecurringInvoiceTemplates/-Items existieren nach der Migration
        // und sind nutzbar.
        await db.into(db.recurringInvoiceTemplates).insert(
              RecurringInvoiceTemplatesCompanion.insert(
                id: 'template-nach-migration',
                companyId: company.id,
                customerId: customer.id,
                label: 'Hosting monatlich',
                interval: RecurrenceInterval.monthly,
                nextDueDate: DateTime(2026, 11, 1),
                createdAt: DateTime.now(),
              ),
            );
        final createdTemplate = await (db.select(db.recurringInvoiceTemplates)
              ..where((t) => t.id.equals('template-nach-migration')))
            .getSingle();
        expect(createdTemplate.active, isTrue);

        // ExpenseCategories/Expenses existieren nach der Migration und
        // sind nutzbar.
        await db.into(db.expenseCategories).insert(
              ExpenseCategoriesCompanion.insert(
                id: 'category-nach-migration',
                companyId: company.id,
                label: 'Material',
                createdAt: DateTime.now(),
              ),
            );
        await db.into(db.expenses).insert(
              ExpensesCompanion.insert(
                id: 'expense-nach-migration',
                companyId: company.id,
                date: DateTime.now(),
                description: 'Testbeleg',
                amountGrossCents: 1190,
                vatRatePercent: 19,
                categoryId: const Value('category-nach-migration'),
                projectId: const Value('project-nach-migration'),
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
              ),
            );
        final createdExpense = await (db.select(db.expenses)
              ..where((e) => e.id.equals('expense-nach-migration')))
            .getSingle();
        expect(createdExpense.amountGrossCents, 1190);
        expect(
          createdExpense.projectId,
          'project-nach-migration',
          reason: 'C14.2 Belege können seit v21 optional einem Projekt zugeordnet werden (Projekt-Ergebnisrechnung)',
        );

        // BankTransactions existiert nach der Migration und ist nutzbar.
        await db.into(db.bankTransactions).insert(
              BankTransactionsCompanion.insert(
                id: 'bank-tx-nach-migration',
                companyId: company.id,
                date: DateTime.now(),
                amountCents: 11900,
                importHash: 'hash-nach-migration',
                importedAt: DateTime.now(),
              ),
            );
        final createdBankTransaction = await (db.select(db.bankTransactions)
              ..where((t) => t.id.equals('bank-tx-nach-migration')))
            .getSingle();
        expect(createdBankTransaction.amountCents, 11900);

        final migratedCustomer =
            await (db.select(db.customers)..where((c) => c.id.equals(customer.id))).getSingle();
        expect(migratedCustomer.vatId, isNull);
        expect(migratedCustomer.contactPerson, isNull);
        expect(migratedCustomer.notes, isNull);
        expect(
          migratedCustomer.address,
          'Alte Anschrift 1',
          reason: 'Bestandsdaten dürfen nicht verändert werden',
        );

        final migratedItem =
            await (db.select(db.invoiceItems)..where((i) => i.invoiceId.equals(invoice.id))).getSingle();
        expect(migratedItem.unit, isNull);
        expect(migratedItem.discountPercent, 0);
        expect(migratedItem.staffRoleId, isNull, reason: "v34: Bestandspositionen haben keine Rolle");
        expect(
          migratedItem.description,
          'Bestandsposition',
          reason: 'Bestandsdaten dürfen nicht verändert werden',
        );

        final migratedArticle =
            await (db.select(db.articles)..where((a) => a.id.equals(article.id))).getSingle();
        expect(
          migratedArticle.active,
          isTrue,
          reason: 'Bestandsartikel gelten nach der Migration als aktiv (withDefault(true))',
        );
        expect(
          migratedArticle.name,
          'Bestandsartikel',
          reason: 'Bestandsdaten dürfen nicht verändert werden',
        );
        expect(
          migratedArticle.stockQuantity,
          0,
          reason: 'C5.1 Lagerbestand: Bestandsartikel starten bei 0, kein geratener Altbestand',
        );
        expect(
          migratedArticle.minimumStock,
          isNull,
          reason: 'C5.1 Lagerbestand: null = keine Mindestbestand-Überwachung (nicht 0)',
        );

        final migratedSupplier =
            await (db.select(db.suppliers)..where((s) => s.id.equals(supplier.id))).getSingle();
        expect(
          migratedSupplier.minimumOrderQuantity,
          isNull,
          reason: 'C5.2 Bestellwesen: null = keine Mindestbestellmenge bekannt (nicht 0)',
        );
        expect(migratedSupplier.deliveryTerms, isNull);
        expect(
          migratedSupplier.name,
          'Bestandslieferant',
          reason: 'Bestandsdaten dürfen nicht verändert werden',
        );

        // PurchaseOrders/PurchaseOrderItems existieren nach der Migration
        // und sind nutzbar.
        await db.into(db.purchaseOrders).insert(
              PurchaseOrdersCompanion.insert(
                id: 'purchase-order-nach-migration',
                companyId: company.id,
                supplierId: supplier.id,
                issueDate: DateTime.now(),
                createdAt: DateTime.now(),
                updatedAt: DateTime.now(),
              ),
            );
        await db.into(db.purchaseOrderItems).insert(
              PurchaseOrderItemsCompanion.insert(
                id: 'purchase-order-item-nach-migration',
                purchaseOrderId: 'purchase-order-nach-migration',
                articleId: Value(article.id),
                description: 'Testposition',
                quantity: 5,
              ),
            );
        final createdPurchaseOrderItem = await (db.select(db.purchaseOrderItems)
              ..where((i) => i.id.equals('purchase-order-item-nach-migration')))
            .getSingle();
        expect(createdPurchaseOrderItem.quantity, 5);
        expect(createdPurchaseOrderItem.receivedQuantity, 0);

        // C5.3: PurchaseOrders.projectId/expenseCategoryId existieren
        // nach der Migration (null, da beim Anlegen oben nicht gesetzt).
        final migratedPurchaseOrder = await (db.select(db.purchaseOrders)
              ..where((o) => o.id.equals('purchase-order-nach-migration')))
            .getSingle();
        expect(migratedPurchaseOrder.projectId, isNull);
        expect(migratedPurchaseOrder.expenseCategoryId, isNull);

        // StockMovements/InventoryCounts/InventoryCountItems existieren
        // nach der Migration und sind nutzbar.
        await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                id: 'stock-movement-nach-migration',
                companyId: company.id,
                articleId: article.id,
                type: StockMovementType.inventoryCorrection,
                quantityDelta: 3,
                resultingQuantity: 3,
                createdAt: DateTime.now(),
              ),
            );
        await db.into(db.inventoryCounts).insert(
              InventoryCountsCompanion.insert(
                id: 'inventory-count-nach-migration',
                companyId: company.id,
                label: 'Testinventur',
                date: DateTime.now(),
                createdAt: DateTime.now(),
              ),
            );
        await db.into(db.inventoryCountItems).insert(
              InventoryCountItemsCompanion.insert(
                id: 'inventory-count-item-nach-migration',
                inventoryCountId: 'inventory-count-nach-migration',
                articleId: article.id,
                expectedQuantity: 0,
              ),
            );
        final createdInventoryCountItem = await (db.select(db.inventoryCountItems)
              ..where((i) => i.id.equals('inventory-count-item-nach-migration')))
            .getSingle();
        expect(createdInventoryCountItem.expectedQuantity, 0);
        expect(createdInventoryCountItem.countedQuantity, isNull);

        // StaffRoles/TimeEntries existieren nach der Migration und sind
        // nutzbar.
        await db.into(db.staffRoles).insert(
              StaffRolesCompanion.insert(
                id: 'staff-role-nach-migration',
                companyId: company.id,
                name: 'Monteur',
                createdAt: DateTime.now(),
              ),
            );
        await db.into(db.timeEntries).insert(
              TimeEntriesCompanion.insert(
                id: 'time-entry-nach-migration',
                companyId: company.id,
                date: DateTime.now(),
                hours: 2.5,
                staffRoleId: const Value('staff-role-nach-migration'),
                invoiceId: Value(invoice.id),
                createdAt: DateTime.now(),
              ),
            );
        final createdTimeEntry = await (db.select(db.timeEntries)
              ..where((t) => t.id.equals('time-entry-nach-migration')))
            .getSingle();
        expect(createdTimeEntry.hours, 2.5);
        expect(createdTimeEntry.staffRoleId, 'staff-role-nach-migration');

        // v30 -> v31: TimeSheets existiert und time_entries.time_sheet_id
        // ist nutzbar (C3-Rest, Kunden-Stundenzettel/Unterschrift).
        await db.into(db.timeSheets).insert(
              TimeSheetsCompanion.insert(
                id: 'time-sheet-nach-migration',
                companyId: company.id,
                date: DateTime.now(),
                invoiceId: Value(invoice.id),
                createdAt: DateTime.now(),
              ),
            );
        await (db.update(db.timeEntries)..where((t) => t.id.equals('time-entry-nach-migration')))
            .write(const TimeEntriesCompanion(timeSheetId: Value('time-sheet-nach-migration')));
        final linkedTimeEntry = await (db.select(db.timeEntries)
              ..where((t) => t.id.equals('time-entry-nach-migration')))
            .getSingle();
        expect(linkedTimeEntry.timeSheetId, 'time-sheet-nach-migration');
        final createdTimeSheet = await (db.select(db.timeSheets)
              ..where((s) => s.id.equals('time-sheet-nach-migration')))
            .getSingle();
        expect(createdTimeSheet.status, TimeSheetStatus.draft);
        expect(createdTimeSheet.signatureImage, isNull);
      } finally {
        await db.close();
      }
    },
  );

  test('Migration v33→v34 (C3.4): bestehende Rolle bekommt Verrechnungssatz 0, Positionen keine Rolle', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma mit Rollen');
    await db.into(db.staffRoles).insert(StaffRolesCompanion.insert(
          id: 'role-alt',
          companyId: company.id,
          name: 'Monteur',
          createdAt: DateTime(2026, 10, 20),
          hourlyCostRateCents: const Value(4200),
        ));
    await db.close();

    final raw = sqlite3.open(dbPath);
    raw.execute('ALTER TABLE staff_roles DROP COLUMN hourly_billing_rate_cents;');
    raw.execute('ALTER TABLE invoice_items DROP COLUMN staff_role_id;');
    // v35 (Kontaktpersonen) gab es bei v33 noch nicht.
    raw.execute('ALTER TABLE invoices DROP COLUMN contact_id;');
    raw.execute('DROP TABLE customer_contacts;');
    raw.execute('ALTER TABLE customers DROP COLUMN invoice_email;');
    // v35 -> v36 (C15 E-Rechnung: strukturierte Anschriften, BIC, Leitweg-ID, Schnappschuss).
    for (final column in ['street', 'postal_code', 'city', 'country_code', 'bic', 'e_invoice_enabled']) {
      raw.execute('ALTER TABLE companies DROP COLUMN $column;');
    }
    for (final column in ['street', 'postal_code', 'city', 'country_code', 'leitweg_id', 'e_invoice_format']) {
      raw.execute('ALTER TABLE customers DROP COLUMN $column;');
    }
    raw.execute('ALTER TABLE invoices DROP COLUMN e_invoice_snapshot;');
    // v36 -> v37 (C5.2-Nachtrag: Kundennummer beim Lieferanten).
    raw.execute('ALTER TABLE suppliers DROP COLUMN our_customer_number;');
    // v37 -> v38 (A1-Nachtrag: Barcode je Artikel).
    raw.execute('DROP INDEX IF EXISTS articles_company_barcode_idx;');
    raw.execute('ALTER TABLE articles DROP COLUMN barcode;');
    // v42 -> v43 (Lieferantenbestellungstexte).
    raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_purchase_order;');
    raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_purchase_order;');
    // v41 -> v42 (A5-Nachtrag: Angebotsbindefrist).
    raw.execute('ALTER TABLE companies DROP COLUMN quote_validity_days;');
    for (final c in ['quote_validity_days', 'quote_valid_from', 'quote_valid_until']) {
      raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
    }
    // v40 -> v41 (C5.2-Nachtrag: Lieferantenartikelnummer).
    raw.execute('ALTER TABLE article_supplier_prices DROP COLUMN supplier_article_number;');
    raw.execute('ALTER TABLE purchase_order_items DROP COLUMN supplier_article_number;');
    // v39 -> v40 (C5.4-Nachtrag: Lagerorte und Plätze).
    raw.execute('DROP TABLE IF EXISTS article_bin_stocks;');
    raw.execute('DROP TABLE IF EXISTS storage_bins;');
    raw.execute('DROP TABLE IF EXISTS storage_locations;');
    raw.execute('ALTER TABLE articles DROP COLUMN default_bin_id;');
    raw.execute('ALTER TABLE stock_movements DROP COLUMN bin_key;');
    raw.execute('ALTER TABLE inventory_counts DROP COLUMN location_id;');
    raw.execute('ALTER TABLE inventory_count_items DROP COLUMN bin_key;');
    // v38 -> v39 (A2-Nachtrag: Zahlungsbedingungen und Skonto).
    raw.execute('DROP TABLE IF EXISTS payment_terms;');
    for (final c in ['skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE companies DROP COLUMN $c;');
    }
    for (final c in ['payment_term_id', 'skonto_mode', 'skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE customers DROP COLUMN $c;');
    }
    for (final c in ['payment_term_id', 'payment_term_label', 'payment_net_days', 'skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
    }
    raw.execute('ALTER TABLE purchase_orders DROP COLUMN supplier_snapshot_customer_number;');
    raw.execute('PRAGMA user_version = 33;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final role = await (db.select(db.staffRoles)..where((r) => r.id.equals('role-alt'))).getSingle();
      expect(role.hourlyCostRateCents, 4200, reason: 'Bestandsdaten dürfen nicht verändert werden');
      expect(role.hourlyBillingRateCents, 0);
    } finally {
      await db.close();
    }
  });

  test('Migration v34→v35: Ansprechpartner wird erste Kontaktperson, Dokumente ohne Kontakt', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma mit Ansprechpartner');
    final customers = CustomerRepository(db);
    final musterwerk = await customers.create(companyId: company.id, name: 'Musterwerk', email: 'info@musterwerk.example');
    await db.customStatement("UPDATE customers SET contact_person = ' Max ' WHERE id = '${musterwerk.id}'");
    final ohne = await customers.create(companyId: company.id, name: 'Ohne Ansprechpartner');
    final invoice = await InvoiceRepository(db, NumberSequenceRepository(db)).createDraft(
      companyId: company.id,
      customerId: musterwerk.id,
      issueDate: DateTime(2026, 11, 1),
      serviceDate: DateTime(2026, 11, 1),
    );
    await db.close();

    final raw = sqlite3.open(dbPath);
    raw.execute('ALTER TABLE invoices DROP COLUMN contact_id;');
    raw.execute('DROP TABLE customer_contacts;');
    raw.execute('ALTER TABLE customers DROP COLUMN invoice_email;');
    // v35 -> v36 (C15 E-Rechnung: strukturierte Anschriften, BIC, Leitweg-ID, Schnappschuss).
    for (final column in ['street', 'postal_code', 'city', 'country_code', 'bic', 'e_invoice_enabled']) {
      raw.execute('ALTER TABLE companies DROP COLUMN $column;');
    }
    for (final column in ['street', 'postal_code', 'city', 'country_code', 'leitweg_id', 'e_invoice_format']) {
      raw.execute('ALTER TABLE customers DROP COLUMN $column;');
    }
    raw.execute('ALTER TABLE invoices DROP COLUMN e_invoice_snapshot;');
    // v36 -> v37 (C5.2-Nachtrag: Kundennummer beim Lieferanten).
    raw.execute('ALTER TABLE suppliers DROP COLUMN our_customer_number;');
    // v37 -> v38 (A1-Nachtrag: Barcode je Artikel).
    raw.execute('DROP INDEX IF EXISTS articles_company_barcode_idx;');
    raw.execute('ALTER TABLE articles DROP COLUMN barcode;');
    // v42 -> v43 (Lieferantenbestellungstexte).
    raw.execute('ALTER TABLE companies DROP COLUMN pdf_intro_text_purchase_order;');
    raw.execute('ALTER TABLE companies DROP COLUMN pdf_closing_text_purchase_order;');
    // v41 -> v42 (A5-Nachtrag: Angebotsbindefrist).
    raw.execute('ALTER TABLE companies DROP COLUMN quote_validity_days;');
    for (final c in ['quote_validity_days', 'quote_valid_from', 'quote_valid_until']) {
      raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
    }
    // v40 -> v41 (C5.2-Nachtrag: Lieferantenartikelnummer).
    raw.execute('ALTER TABLE article_supplier_prices DROP COLUMN supplier_article_number;');
    raw.execute('ALTER TABLE purchase_order_items DROP COLUMN supplier_article_number;');
    // v39 -> v40 (C5.4-Nachtrag: Lagerorte und Plätze).
    raw.execute('DROP TABLE IF EXISTS article_bin_stocks;');
    raw.execute('DROP TABLE IF EXISTS storage_bins;');
    raw.execute('DROP TABLE IF EXISTS storage_locations;');
    raw.execute('ALTER TABLE articles DROP COLUMN default_bin_id;');
    raw.execute('ALTER TABLE stock_movements DROP COLUMN bin_key;');
    raw.execute('ALTER TABLE inventory_counts DROP COLUMN location_id;');
    raw.execute('ALTER TABLE inventory_count_items DROP COLUMN bin_key;');
    // v38 -> v39 (A2-Nachtrag: Zahlungsbedingungen und Skonto).
    raw.execute('DROP TABLE IF EXISTS payment_terms;');
    for (final c in ['skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE companies DROP COLUMN $c;');
    }
    for (final c in ['payment_term_id', 'skonto_mode', 'skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE customers DROP COLUMN $c;');
    }
    for (final c in ['payment_term_id', 'payment_term_label', 'payment_net_days', 'skonto_percent', 'skonto_days']) {
      raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
    }
    raw.execute('ALTER TABLE purchase_orders DROP COLUMN supplier_snapshot_customer_number;');
    // v47 -> v48 (Schonfrist für „sofort“ fällige Rechnungen).
    raw.execute('ALTER TABLE companies DROP COLUMN dunning_immediate_grace_days;');
    // v48 -> v49 (Leistungszeitraum).
    raw.execute('ALTER TABLE invoices DROP COLUMN service_date_end;');
    raw.execute('PRAGMA user_version = 34;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final contacts = await CustomerContactRepository(db).listForCustomer(companyId: company.id, customerId: musterwerk.id);
      expect([for (final c in contacts) c.name], ['Max']);
      expect(await CustomerContactRepository(db).listForCustomer(companyId: company.id, customerId: ohne.id), isEmpty);
      final migrated = (await CustomerRepository(db).findById(companyId: company.id, id: musterwerk.id))!;
      expect(migrated.contactPerson, isNull);
      expect(migrated.invoiceEmail, isNull);
      expect(migrated.email, 'info@musterwerk.example', reason: 'Bestandsdaten bleiben');
      final doc = (await InvoiceRepository(db, NumberSequenceRepository(db)).findById(companyId: company.id, id: invoice.id))!;
      expect(doc.contactId, isNull);
      final migratedCompany = await (db.select(db.companies)..where((c) => c.id.equals(company.id))).getSingle();
      expect(migratedCompany.dunningImmediateGraceDays, 14);
      expect(doc.serviceDateEnd, isNull, reason: 'Bestandsbelege behalten ihr Leistungsdatum');
    } finally {
      await db.close();
    }
  });

  test('Migration v49→v50: Rechnungsanschrift und Standorte, Bestand unverändert', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma vor Standorten');
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Vermietung Nord', address: 'Am Markt 1, 23966 Wismar');
    final invoice = await InvoiceRepository(db, NumberSequenceRepository(db)).createDraft(
      companyId: company.id,
      customerId: customer.id,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
    );
    await db.close();

    final raw = sqlite3.open(dbPath);
    for (final c in ['billing_recipient', 'billing_street', 'billing_postal_code', 'billing_city', 'billing_country_code']) {
      raw.execute('ALTER TABLE customers DROP COLUMN $c;');
    }
    raw.execute('ALTER TABLE customer_contacts DROP COLUMN site_id;');
    for (final c in ['site_id', 'site_detail', 'site_snapshot', 'address_choice']) {
      raw.execute('ALTER TABLE invoices DROP COLUMN $c;');
    }
    raw.execute('ALTER TABLE projects DROP COLUMN site_id;');
    raw.execute('ALTER TABLE recurring_invoice_templates DROP COLUMN site_id;');
    raw.execute('ALTER TABLE recurring_invoice_templates DROP COLUMN site_detail;');
    raw.execute('DROP TABLE customer_sites;');
    raw.execute('PRAGMA user_version = 49;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final migrated = (await CustomerRepository(db).findById(companyId: company.id, id: customer.id))!;
      expect(migrated.address, 'Am Markt 1, 23966 Wismar');
      expect(migrated.billingStreet, isNull);
      expect(await CustomerSiteRepository(db).listForCustomer(companyId: company.id, customerId: customer.id), isEmpty);
      final doc = (await InvoiceRepository(db, NumberSequenceRepository(db)).findById(companyId: company.id, id: invoice.id))!;
      expect(doc.siteId, isNull);
      expect(doc.addressChoice, isNull);
      final site = await CustomerSiteRepository(db).create(companyId: company.id, customerId: customer.id, name: 'Objekt Hafen');
      expect(site.countryCode, 'DE');
    } finally {
      await db.close();
    }
  });

  test('Migration v51→v52: Kundenstundensätze als neue, leere Tabelle', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma vor Kundensätzen');
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    final role = await StaffRoleRepository(db).create(companyId: company.id, name: 'Monteur', hourlyBillingRateCents: 6500);
    await db.close();

    final raw = sqlite3.open(dbPath);
    raw.execute('DROP TABLE customer_hourly_rates;');
    raw.execute('PRAGMA user_version = 51;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final rates = CustomerHourlyRateRepository(db);
      expect(await rates.ratesFor(companyId: company.id, customerId: customer.id), isEmpty);
      await rates.setRate(companyId: company.id, customerId: customer.id, staffRoleId: role.id, billingRateCents: 5900);
      expect(await rates.ratesFor(companyId: company.id, customerId: customer.id), {role.id: 5900});
    } finally {
      await db.close();
    }
  });

  test('Migration v52→v53: Name des Unterzeichners am Stundenzettel, Altdaten leer', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma vor Unterzeichnername');
    final project = await ProjectRepository(db, NumberSequenceRepository(db)).create(companyId: company.id, name: 'Altbau');
    final sheet = await TimeSheetRepository(db).createDraft(companyId: company.id, date: DateTime(2026, 12, 1), projectId: project.id);
    await db.close();

    final raw = sqlite3.open(dbPath);
    raw.execute('ALTER TABLE time_sheets DROP COLUMN signer_name;');
    raw.execute('PRAGMA user_version = 52;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final sheets = TimeSheetRepository(db);
      expect((await sheets.findById(companyId: company.id, id: sheet.id))!.signerName, isNull);
      final entry = await TimeEntryRepository(db)
          .create(companyId: company.id, date: DateTime(2026, 12, 1), hours: 2, projectId: project.id);
      await sheets.addEntries(companyId: company.id, timeSheetId: sheet.id, entryIds: {entry.id});
      final signed = await sheets.sign(
        companyId: company.id,
        id: sheet.id,
        signatureImage: Uint8List.fromList([1, 2, 3]),
        signerName: ' Frau Meyer ',
      );
      expect(signed.signerName, 'Frau Meyer');
    } finally {
      await db.close();
    }
  });

  test('Migration v53→v54: Herkunft der Positionen, Altdaten ohne Herkunft', () async {
    final file = File(dbPath);
    var db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    final company = await CompanyRepository(db).create(name: 'Firma vor Herkunft');
    final customer = await CustomerRepository(db).create(companyId: company.id, name: 'Meyer');
    final invoices = InvoiceRepository(db, NumberSequenceRepository(db));
    final draft = await invoices.createDraft(
      companyId: company.id,
      customerId: customer.id,
      kind: DocumentKind.quote,
      issueDate: DateTime(2026, 12, 1),
      serviceDate: DateTime(2026, 12, 1),
      items: [
        InvoiceItemInput(
            kind: InvoiceItemKind.text, description: 'Montage', quantity: Decimal.one, unitPriceCents: 100, vatRatePercent: 19),
      ],
    );
    await db.close();

    final raw = sqlite3.open(dbPath);
    raw.execute('ALTER TABLE invoice_items DROP COLUMN source_item_id;');
    raw.execute('ALTER TABLE invoice_items DROP COLUMN source_reused;');
    raw.execute('PRAGMA user_version = 53;');
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase(file, setup: (r) => r.execute('PRAGMA foreign_keys = ON;')));
    try {
      final repo = InvoiceRepository(db, NumberSequenceRepository(db));
      final item = (await repo.itemsFor(draft.id)).single;
      expect((item.sourceItemId, item.sourceReused), (null, false));
      final quote = (await repo.finalize(companyId: company.id, id: draft.id))!;
      final order = await repo.convertTo(companyId: company.id, sourceId: quote.id, targetKind: DocumentKind.order);
      expect((await repo.itemsFor(order.id)).single.sourceItemId, item.id);
    } finally {
      await db.close();
    }
  });
}

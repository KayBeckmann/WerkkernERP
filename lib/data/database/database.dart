import 'package:drift/drift.dart';

import 'connection.dart';
import 'tables.dart';

part 'database.g.dart';

/// Lokale Datenbank (A0 Punkt 2: "lokale SQLite mit schema-versionierten
/// Migrationen"). Jede Schemaänderung erhöht [schemaVersion] und bekommt
/// eine Migrationsstufe in [migration] — von Anfang an, auch wenn es bei
/// Version 1 noch nichts zu migrieren gibt.
@DriftDatabase(
  tables: [
    Companies,
    Customers,
    CustomerSites,
    PaymentTerms,
    CustomerContacts,
    Suppliers,
    ArticleGroups,
    Articles,
    ArticleSupplierPrices,
    Invoices,
    InvoiceItems,
    NumberSequences,
    Projects,
    Vehicles,
    VehicleCostEntries,
    RecurringInvoiceTemplates,
    RecurringInvoiceTemplateItems,
    ExpenseCategories,
    Expenses,
    BankTransactions,
    PurchaseOrders,
    PurchaseOrderItems,
    StockMovements,
    StorageLocations,
    StorageBins,
    ArticleBinStocks,
    InventoryCounts,
    InventoryCountItems,
    StaffRoles,
    TimeEntries,
    TimeSheets,
    CustomerHourlyRates,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// [encryptionKey] siehe Doc-Kommentar bei `openConnection()` (F4,
  /// Kay-Entscheidung 2026-10-19) — `null` bleibt unverschlüsselt
  /// (Standard, Bestandsverhalten).
  AppDatabase({String? encryptionKey}) : super(openConnection(encryptionKey: encryptionKey));

  /// Für Tests: eigene Verbindung injizieren (z. B. in-memory).
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 54;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (migrator) async {
          await migrator.createAll();
          await _createArticleBarcodeIndex();
        },
        // Niemals eine bestehende Stufe nachträglich ändern, nur neue
        // anhängen (A0: "schema-versionierte Migrationen").
        onUpgrade: (migrator, from, to) async {
          if (from < 2) {
            // A5: Angebot/Auftrag. `addColumn` nutzt den in tables.dart
            // definierten withDefault()-Wert, Bestandszeilen bekommen
            // also automatisch quotesEnabled=false/ordersEnabled=false
            // bzw. kind='invoice' — keine bestehende Rechnung wechselt
            // dadurch die Dokumentart.
            await migrator.addColumn(invoices, invoices.kind);
            await migrator.addColumn(companies, companies.quotesEnabled);
            await migrator.addColumn(companies, companies.ordersEnabled);
          }
          if (from < 3) {
            // Kay-Nachtrag 2026-10-16: erweiterte Kunden-/Lieferanten-
            // Datenfelder + USt-IdNr.-Snapshot bei Finalisierung.
            await migrator.addColumn(customers, customers.vatId);
            await migrator.addColumn(customers, customers.contactPerson);
            await migrator.addColumn(customers, customers.notes);
            await migrator.addColumn(suppliers, suppliers.vatId);
            await migrator.addColumn(suppliers, suppliers.contactPerson);
            await migrator.addColumn(suppliers, suppliers.notes);
            await migrator.addColumn(invoices, invoices.customerSnapshotVatId);
          }
          if (from < 4) {
            // Kay-Nachtrag 2026-10-16: anpassbare PDF-Texte.
            await migrator.addColumn(companies, companies.pdfIntroText);
            await migrator.addColumn(companies, companies.pdfClosingText);
            await migrator.addColumn(companies, companies.pdfFooterText);
          }
          if (from < 5) {
            // Kay-Nachtrag 2026-10-16: Lieferschein + Dokumentumwandlung.
            await migrator.addColumn(companies, companies.deliveryNotesEnabled);
            await migrator.addColumn(invoices, invoices.convertedFromId);
          }
          if (from < 6) {
            // Kay-Nachtrag 2026-10-16: Einheit + Rabatt pro Position.
            await migrator.addColumn(invoiceItems, invoiceItems.unit);
            await migrator.addColumn(invoiceItems, invoiceItems.discountPercent);
          }
          if (from < 7) {
            // Kay-Nachtrag 2026-10-16 (zweiter Nachtrag): Einleitungs-/
            // Schlusstext pro Dokumentart statt eines gemeinsamen Satzes.
            await migrator.addColumn(companies, companies.pdfIntroTextQuote);
            await migrator.addColumn(companies, companies.pdfClosingTextQuote);
            await migrator.addColumn(companies, companies.pdfIntroTextOrder);
            await migrator.addColumn(companies, companies.pdfClosingTextOrder);
            await migrator.addColumn(companies, companies.pdfIntroTextDeliveryNote);
            await migrator.addColumn(companies, companies.pdfClosingTextDeliveryNote);
          }
          if (from < 8) {
            // C10 Proforma-Rechnungen (Kay-Priorisierungsentscheidung
            // 2026-10-17, vor Phase B).
            await migrator.addColumn(companies, companies.proformaEnabled);
            await migrator.addColumn(companies, companies.pdfIntroTextProforma);
            await migrator.addColumn(companies, companies.pdfClosingTextProforma);
          }
          if (from < 9) {
            // C1 Projekte (Kay-Priorisierungsentscheidung 2026-10-17).
            // Neue Tabelle zuerst anlegen, DANACH die auf sie
            // verweisende Spalte ergänzen (Invoices.projectId).
            await migrator.createTable(projects);
            await migrator.addColumn(companies, companies.projectsEnabled);
            await migrator.addColumn(invoices, invoices.projectId);
          }
          if (from < 10) {
            // C6 Fuhrpark/Auswärtsmontage (Kay-Priorisierungsentscheidung
            // 2026-10-17). vehicleCostEntries verweist auf vehicles UND
            // projects — beide müssen vorher existieren (projects seit
            // v9 bereits vorhanden).
            await migrator.createTable(vehicles);
            await migrator.createTable(vehicleCostEntries);
            await migrator.addColumn(companies, companies.fleetEnabled);
          }
          if (from < 11) {
            // Audit-Befund 2026-10-17 (Abweichungen.md Abschnitt 2.1):
            // PDF-Text-Schnappschuss, damit ein später geänderter
            // Einleitungs-/Schluss-/Fußzeilentext eine bereits
            // finalisierte Rechnung nicht nachträglich anders aussehen
            // lässt. Bestehende finalisierte Dokumente bekommen hier
            // bewusst KEINEN rückwirkenden Schnappschuss (die zum
            // damaligen Finalisierungszeitpunkt tatsächlich verwendeten
            // Texte sind nicht mehr rekonstruierbar) — `null` bedeutet
            // für sie weiterhin "kein Text", genau wie zuvor.
            await migrator.addColumn(invoices, invoices.pdfIntroTextSnapshot);
            await migrator.addColumn(invoices, invoices.pdfClosingTextSnapshot);
            await migrator.addColumn(invoices, invoices.pdfFooterTextSnapshot);
          }
          if (from < 12) {
            // C11 Wiederkehrende Rechnungen (Kay-Priorisierungsentscheidung
            // 2026-10-17). Vorlagen-Tabelle zuerst, dann die Positionen,
            // die auf sie verweisen.
            await migrator.createTable(recurringInvoiceTemplates);
            await migrator.createTable(recurringInvoiceTemplateItems);
            await migrator.addColumn(companies, companies.recurringInvoicesEnabled);
          }
          if (from < 13) {
            // C13 Abschlagsrechnungen (Kay-Priorisierungsentscheidung
            // 2026-10-17).
            await migrator.addColumn(invoices, invoices.isAdvancePayment);
            await migrator.addColumn(companies, companies.advancePaymentInvoicesEnabled);
          }
          if (from < 14) {
            // C12 Mahnwesen (Kay-Priorisierungsentscheidung 2026-10-17).
            await migrator.addColumn(invoices, invoices.dueDate);
            await migrator.addColumn(invoices, invoices.paymentStatus);
            await migrator.addColumn(invoices, invoices.paidAt);
            await migrator.addColumn(companies, companies.dunningEnabled);
          }
          if (from < 15) {
            // C12 Mahnwesen — Nachbesserung (Kay-Feedback 2026-10-17):
            // konfigurierbare Fristen/Gebühren/Zins + Mahnschreiben-Texte.
            await migrator.addColumn(companies, companies.dunningReminder2AfterDays);
            await migrator.addColumn(companies, companies.dunningReminder3AfterDays);
            await migrator.addColumn(companies, companies.dunningFeeLevel1Cents);
            await migrator.addColumn(companies, companies.dunningFeeLevel2Cents);
            await migrator.addColumn(companies, companies.dunningFeeLevel3Cents);
            await migrator.addColumn(companies, companies.dunningInterestRatePercent);
            await migrator.addColumn(companies, companies.pdfIntroTextDunning);
            await migrator.addColumn(companies, companies.pdfClosingTextDunning);
          }
          if (from < 16) {
            // C7a SMTP-Versand (Kay-Nachfrage 2026-10-17: "Gibt es schon
            // den SMTP Versand?"). Das Passwort ist bewusst keine Spalte
            // hier — siehe Doc-Kommentar bei `Companies.smtpEnabled`.
            await migrator.addColumn(companies, companies.smtpEnabled);
            await migrator.addColumn(companies, companies.smtpHost);
            await migrator.addColumn(companies, companies.smtpPort);
            await migrator.addColumn(companies, companies.smtpUsername);
            await migrator.addColumn(companies, companies.smtpFromAddress);
            await migrator.addColumn(companies, companies.smtpFromName);
            await migrator.addColumn(companies, companies.smtpUseTls);
            await migrator.addColumn(companies, companies.smtpInvoiceSubjectTemplate);
            await migrator.addColumn(companies, companies.smtpInvoiceBodyTemplate);
            await migrator.addColumn(companies, companies.smtpDunningSubjectTemplate);
            await migrator.addColumn(companies, companies.smtpDunningBodyTemplate);
          }
          if (from < 17) {
            // C14 Buchhaltung (Kay-Priorisierungsentscheidung 2026-10-18,
            // voller Umfang: Offene Posten + Belege + Bankabgleich +
            // DATEV-Export, SKR03, CSV-Bankimport).
            await migrator.addColumn(companies, companies.buchhaltungEnabled);
          }
          if (from < 18) {
            // C14.2 Belege/Ausgaben (Kern).
            await migrator.createTable(expenseCategories);
            await migrator.createTable(expenses);
          }
          if (from < 19) {
            // C14.4 Bankabgleich (CSV).
            await migrator.addColumn(companies, companies.bankCsvDelimiter);
            await migrator.addColumn(companies, companies.bankCsvHasHeaderRow);
            await migrator.addColumn(companies, companies.bankCsvDateColumn);
            await migrator.addColumn(companies, companies.bankCsvAmountColumn);
            await migrator.addColumn(companies, companies.bankCsvPurposeColumn);
            await migrator.addColumn(companies, companies.bankCsvCounterpartyColumn);
            await migrator.addColumn(companies, companies.bankCsvDateFormat);
            await migrator.addColumn(companies, companies.bankCsvDecimalSeparator);
            await migrator.createTable(bankTransactions);
          }
          if (from < 20) {
            // C14.5 DATEV-Export (SKR03).
            await migrator.addColumn(companies, companies.datevBeraterNummer);
            await migrator.addColumn(companies, companies.datevMandantNummer);
            await migrator.addColumn(companies, companies.datevBankGegenkonto);
            await migrator.addColumn(companies, companies.datevSachkontenlaenge);
          }
          if (from < 21) {
            // Gutschriften (Kay-Entscheidung 2026-10-19: "Gutschriften
            // bekommen einen eigenen Nummernkreis") + Projekt-
            // Direktkosten bei Belegen (Kay-Anfrage 2026-10-19:
            // Projekt-Ergebnisrechnung).
            await migrator.addColumn(companies, companies.creditNotesEnabled);
            await migrator.addColumn(companies, companies.pdfIntroTextCreditNote);
            await migrator.addColumn(companies, companies.pdfClosingTextCreditNote);
            // Nur nachträglich hinzufügen, wenn `expenses` schon VOR diesem
            // Schritt existierte (from >= 18) — sonst hat `createTable`
            // oben (from < 18) die Tabelle bereits mit dem aktuellen
            // Schema inkl. project_id angelegt, und ein addColumn hier
            // würde mit "duplicate column name" fehlschlagen.
            if (from >= 18) {
              await migrator.addColumn(expenses, expenses.projectId);
            }
          }
          if (from < 22) {
            // Nachtrag 2026-10-18: Artikel müssen deaktiviert werden
            // können — `articles` existiert seit v1, hier reicht ein
            // einfaches addColumn.
            await migrator.addColumn(articles, articles.active);
          }
          if (from < 23) {
            // Nachtrag 2026-10-18: Kleinunternehmerregelung (§19 UStG).
            await migrator.addColumn(companies, companies.isSmallBusinessExempt);
          }
          if (from < 24) {
            // C5.1 Lagerbestand (Nachtrag 2026-10-19). `bestellwesenEnabled`
            // kommt erst mit C5.2 in einer eigenen, späteren Migration.
            await migrator.addColumn(companies, companies.lagerbestandEnabled);
            await migrator.addColumn(articles, articles.stockQuantity);
            await migrator.addColumn(articles, articles.minimumStock);
          }
          if (from < 25) {
            // C5.2 Bestellwesen (Nachtrag 2026-10-19). purchaseOrderItems
            // verweist auf purchaseOrders UND articles — purchaseOrders
            // muss vorher existieren (articles seit v1 bereits vorhanden).
            await migrator.addColumn(companies, companies.bestellwesenEnabled);
            await migrator.addColumn(suppliers, suppliers.minimumOrderQuantity);
            await migrator.addColumn(suppliers, suppliers.deliveryTerms);
            await migrator.createTable(purchaseOrders);
            await migrator.createTable(purchaseOrderItems);
          }
          if (from < 26) {
            // C5.3 Inventur/Bewegungsprotokoll + SKR03-Kontierung/
            // Projektzuordnung bei Bestellungen (Nachtrag 2026-10-19).
            // stockMovements/inventoryCountItems referenzieren articles
            // (seit v1 vorhanden) — unkritisch. inventoryCountItems
            // referenziert zusätzlich inventoryCounts, muss also danach
            // angelegt werden.
            await migrator.createTable(stockMovements);
            await migrator.createTable(inventoryCounts);
            await migrator.createTable(inventoryCountItems);
            // Nur nachträglich hinzufügen, wenn `purchaseOrders` schon VOR
            // diesem Schritt existierte (from >= 25) — sonst hat
            // `createTable` oben (from < 25) die Tabelle bereits mit dem
            // aktuellen Schema inkl. projectId/expenseCategoryId angelegt,
            // und ein addColumn hier würde mit "duplicate column name"
            // fehlschlagen (gleicher Bug wie schon einmal bei
            // Expenses.projectId in der v20->v21-Migration gefunden).
            if (from >= 25) {
              await migrator.addColumn(purchaseOrders, purchaseOrders.projectId);
              await migrator.addColumn(purchaseOrders, purchaseOrders.expenseCategoryId);
            }
          }
          if (from < 27) {
            // C3.1 Zeiterfassungs-Grundlage (Nachtrag 2026-10-20).
            // timeEntries referenziert staffRoles/invoices/projects (alle
            // seit vorherigen Versionen bzw. v1 vorhanden) — muss also
            // nach staffRoles angelegt werden.
            await migrator.addColumn(companies, companies.timeTrackingEnabled);
            await migrator.createTable(staffRoles);
            await migrator.createTable(timeEntries);
          }
          if (from < 28) {
            // C3.2 Festpreis-Kennzeichen (Nachtrag 2026-10-20).
            await migrator.addColumn(invoices, invoices.isFixedPrice);
          }
          if (from < 29) {
            // C6-Nachtrag (2026-10-21): Tilgungs-/Zinsanteil je
            // Fahrzeug-Kostenbuchung. Guard wie bei
            // `purchaseOrders.projectId`/`expenses.projectId`: wird in
            // EINEM Upgrade-Lauf auch die `from < 10`-Stufe durchlaufen
            // (C6 Fuhrpark), legt deren `createTable(vehicleCostEntries)`
            // die Tabelle bereits mit der aktuellen, vollen Dart-
            // Definition inkl. dieser beiden Spalten an — ein
            // zusätzliches `addColumn` hier wäre dann "duplicate column
            // name". Nur nötig, wenn die Tabelle schon VOR diesem
            // Upgrade-Lauf existierte.
            if (from >= 10) {
              await migrator.addColumn(vehicleCostEntries, vehicleCostEntries.principalAmountCents);
              await migrator.addColumn(vehicleCostEntries, vehicleCostEntries.interestAmountCents);
            }
          }
          if (from < 30) {
            // C2 Projektnummer-Nummernkreise (Nachtrag 2026-10-21).
            // Gleicher Guard wie oben: `projects` wird bei `from < 9`
            // per `createTable()` bereits mit der aktuellen, vollen
            // Definition inkl. dieser beiden Spalten angelegt.
            if (from >= 9) {
              await migrator.addColumn(projects, projects.foundingYear);
              await migrator.addColumn(projects, projects.projectNumber);
            }
          }
          if (from < 31) {
            // C3-Rest Kunden-Stundenzettel/Unterschrift (Nachtrag
            // 2026-10-21). `timeSheets` ist eine neue Tabelle, daher
            // immer per createTable — `timeEntries` existiert dagegen
            // schon seit v27 (C3.1), gleicher Guard wie oben: nur
            // addColumn, wenn die Tabelle VOR diesem Upgrade-Lauf schon
            // existierte, sonst hat `createTable(timeEntries)` bei
            // `from < 27` die Spalte schon mit der aktuellen Definition
            // angelegt.
            await migrator.createTable(timeSheets);
            if (from >= 27) {
              await migrator.addColumn(timeEntries, timeEntries.timeSheetId);
            }
          }
          if (from < 32) {
            // C5.1-Fix: Merker, ob ein Dokument Bestand gebucht hat. Bereits
            // gebuchte Altdokumente bleiben `false` (Nachbuchung erst für
            // ab jetzt finalisierte) — eine rückwirkende Erkennung über die
            // Bewegungen wäre nur geraten.
            await migrator.addColumn(invoices, invoices.stockBooked);
          }
          if (from < 33) {
            // B4 Umzug auf den Server: Vermerk an der Firma (Bestand: nie
            // umgezogen → alle drei leer).
            await migrator.addColumn(companies, companies.migratedAt);
            await migrator.addColumn(companies, companies.migratedToServer);
            await migrator.addColumn(companies, companies.migratedToCompanyName);
          }
          if (from < 34) {
            // C3.4 Stunden je Rolle: Verrechnungssatz an der Rolle (Tabelle
            // erst seit v27 — davor legt `createTable` sie schon mit der
            // Spalte an) und Rolle an der Position (Bestand: ohne Rolle).
            if (from >= 27) {
              await migrator.addColumn(staffRoles, staffRoles.hourlyBillingRateCents);
            }
            await migrator.addColumn(invoiceItems, invoiceItems.staffRoleId);
          }
          if (from < 35) {
            // Kontaktpersonen je Kunde, Rechnungs-E-Mail, Kontakt am
            // Dokument (Kay 2026-11-09). Der bisherige Ansprechpartner
            // wird zur ersten Kontaktperson.
            await migrator.createTable(customerContacts);
            await migrator.addColumn(customers, customers.invoiceEmail);
            await migrator.addColumn(invoices, invoices.contactId);
            await customStatement(
              'INSERT INTO customer_contacts (id, company_id, customer_id, name, sort_order) '
              "SELECT lower(hex(randomblob(16))), company_id, id, trim(contact_person), 0 FROM customers "
              "WHERE trim(coalesce(contact_person, '')) <> ''",
            );
            await customStatement('UPDATE customers SET contact_person = NULL WHERE contact_person IS NOT NULL');
          }
          if (from < 36) {
            // C15.1 E-Rechnung (Kay 2026-11-15): strukturierte Anschriften,
            // BIC, Leitweg-ID, Format je Kunde, Modul-Schalter und der
            // Parteien-Schnappschuss am Dokument. Bestandsdaten bleiben im
            // Freitext — der Fallback-Parser zerlegt sie bei Bedarf.
            for (final column in [
              companies.street,
              companies.postalCode,
              companies.city,
              companies.countryCode,
              companies.bic,
              companies.eInvoiceEnabled,
            ]) {
              await migrator.addColumn(companies, column);
            }
            for (final column in [
              customers.street,
              customers.postalCode,
              customers.city,
              customers.countryCode,
              customers.leitwegId,
              customers.eInvoiceFormat,
            ]) {
              await migrator.addColumn(customers, column);
            }
            await migrator.addColumn(invoices, invoices.eInvoiceSnapshot);
          }
          if (from < 37) {
            // C5.2-Nachtrag (Kay, 15.11.2026): eigene Kundennummer beim
            // Lieferanten, Schnappschuss an der Bestellung. `purchase_orders`
            // gibt es erst seit v25 — davor legt `createTable` die Spalte an.
            await migrator.addColumn(suppliers, suppliers.ourCustomerNumber);
            if (from >= 25) {
              await migrator.addColumn(purchaseOrders, purchaseOrders.supplierSnapshotCustomerNumber);
            }
          }
          if (from < 38) {
            // A1-Nachtrag (Kay, 16.11.2026): Barcode je Artikel, je Firma eindeutig.
            await migrator.addColumn(articles, articles.barcode);
            await _createArticleBarcodeIndex();
          }
          if (from < 39) {
            // A2-Nachtrag (Kay, 15./16.11.2026): Zahlungsbedingungen und
            // Skonto. Vorgaben (Sofort/7/14/30) entstehen beim ersten Lesen
            // je Firma, nicht hier.
            await migrator.createTable(paymentTerms);
            await migrator.addColumn(companies, companies.skontoPercent);
            await migrator.addColumn(companies, companies.skontoDays);
            for (final column in [customers.paymentTermId, customers.skontoMode, customers.skontoPercent, customers.skontoDays]) {
              await migrator.addColumn(customers, column);
            }
            for (final column in [
              invoices.paymentTermId,
              invoices.paymentTermLabel,
              invoices.paymentNetDays,
              invoices.skontoPercent,
              invoices.skontoDays,
            ]) {
              await migrator.addColumn(invoices, column);
            }
          }
          if (from < 40) {
            // C5.4-Nachtrag (Kay, 16.11.2026): Lagerorte/Plätze. Bisherige
            // Bestände haben keinen belegten Platz → „noch nicht zugeordnet“
            // (keinen Regalplatz erfinden). Der Unique-Schlüssel der
            // Inventurpositionen entfällt (jetzt je Artikel und Platz).
            await migrator.createTable(storageLocations);
            await migrator.createTable(storageBins);
            await migrator.createTable(articleBinStocks);
            await migrator.addColumn(articles, articles.defaultBinId);
            // Ab v26 angelegte Lagertabellen haben die Spalten schon
            // (createTable nutzt das aktuelle Schema).
            if (from >= 26) {
              await migrator.addColumn(stockMovements, stockMovements.binKey);
              await migrator.addColumn(inventoryCounts, inventoryCounts.locationId);
              await migrator.alterTable(TableMigration(inventoryCountItems, newColumns: [inventoryCountItems.binKey]));
            }
            await customStatement(
              "INSERT INTO article_bin_stocks (company_id, article_id, bin_key, quantity) "
              "SELECT company_id, id, '', stock_quantity FROM articles WHERE stock_quantity <> 0",
            );
          }
          if (from < 41) {
            // C5.2-Nachtrag (Kay, 16.11.2026): Lieferantenartikelnummer je
            // Zuordnung und als Schnappschuss an der Bestellposition.
            await migrator.addColumn(articleSupplierPrices, articleSupplierPrices.supplierArticleNumber);
            if (from >= 25) {
              await migrator.addColumn(purchaseOrderItems, purchaseOrderItems.supplierArticleNumber);
            }
          }
          if (from < 42) {
            // A5-Nachtrag (Kay, 16.11.2026): Angebotsbindefrist. Firmen
            // bekommen 14 Tage als Vorbelegung; bestehende Angebote bleiben
            // ohne Frist (kein rückwirkender Eingriff).
            await migrator.addColumn(companies, companies.quoteValidityDays);
            await migrator.addColumn(invoices, invoices.quoteValidityDays);
            await migrator.addColumn(invoices, invoices.quoteValidFrom);
            await migrator.addColumn(invoices, invoices.quoteValidUntil);
          }
          if (from < 43) {
            await migrator.addColumn(companies, companies.pdfIntroTextPurchaseOrder);
            await migrator.addColumn(companies, companies.pdfClosingTextPurchaseOrder);
          }
          if (from < 44) {
            final invoiceColumns = await customSelect('PRAGMA table_info(invoices)').get();
            if (!invoiceColumns.any((row) => row.read<String>('name') == 'company_snapshot_bic')) {
              await migrator.addColumn(invoices, invoices.companySnapshotBic);
            }
          }
          if (from < 45) {
            // Ältere TableMigration-Schritte können die aktuelle Tabellendefinition
            // bereits aufgebaut haben. Die neue Spalte dann nicht doppelt anlegen.
            final columns = await customSelect('PRAGMA table_info(invoices)').get();
            if (!columns.any((row) => row.read<String>('name') == 'is_cancellation')) {
              await migrator.addColumn(invoices, invoices.isCancellation);
            }
          }
          if (from < 46) {
            // Parität offline/online: Layout, Logo, dreispaltige Fußzeile.
            // Altbelege behalten `null` und damit ihre bisherige Darstellung.
            final companyColumns = await _columnNames('companies');
            for (final column in [companies.pdfLayout, companies.pdfLogoBase64, companies.pdfFooterColumns]) {
              if (!companyColumns.contains(column.name)) await migrator.addColumn(companies, column);
            }
            final invoiceColumns = await _columnNames('invoices');
            for (final column in [invoices.pdfLayoutSnapshot, invoices.pdfLogoSnapshot, invoices.pdfFooterColumnsSnapshot]) {
              if (!invoiceColumns.contains(column.name)) await migrator.addColumn(invoices, column);
            }
          }
          if (from < 47 && !(await _columnNames('invoices')).contains('quote_rejected')) {
            await migrator.addColumn(invoices, invoices.quoteRejected);
          }
          if (from < 48 && !(await _columnNames('companies')).contains('dunning_immediate_grace_days')) {
            await migrator.addColumn(companies, companies.dunningImmediateGraceDays);
          }
          if (from < 49 && !(await _columnNames('invoices')).contains('service_date_end')) {
            await migrator.addColumn(invoices, invoices.serviceDateEnd);
          }
          if (from < 50) {
            // Rechnungsanschrift und Standorte (Kay, 07.12.2026). Tabellen,
            // die ältere Stufen per createTable angelegt haben, tragen die
            // Spalten schon — deshalb je Spalte prüfen.
            await migrator.createTable(customerSites);
            Future<void> add(TableInfo table, String name, List<GeneratedColumn> columns) async {
              final existing = await _columnNames(name);
              for (final column in columns) {
                if (!existing.contains(column.name)) await migrator.addColumn(table, column);
              }
            }

            await add(customers, 'customers', [
              customers.billingRecipient,
              customers.billingStreet,
              customers.billingPostalCode,
              customers.billingCity,
              customers.billingCountryCode,
            ]);
            await add(customerContacts, 'customer_contacts', [customerContacts.siteId]);
            await add(invoices, 'invoices', [
              invoices.siteId,
              invoices.siteDetail,
              invoices.siteSnapshot,
              invoices.addressChoice,
            ]);
            await add(projects, 'projects', [projects.siteId]);
            await add(recurringInvoiceTemplates, 'recurring_invoice_templates', [
              recurringInvoiceTemplates.siteId,
              recurringInvoiceTemplates.siteDetail,
            ]);
          }
          if (from < 51) {
            // Packungs- und Verbrauchseinheit (A1/C5-Nachtrag, Kay 07.12.2026).
            // Bestand bleibt unverändert: ohne Inhalt gilt 1:1 wie bisher.
            for (final (table, name, columns) in [
              (
                articleSupplierPrices,
                'article_supplier_prices',
                [
                  articleSupplierPrices.orderUnit,
                  articleSupplierPrices.packQuantity,
                  articleSupplierPrices.priceIsGross,
                  articleSupplierPrices.vatRatePercent,
                ],
              ),
              (
                purchaseOrderItems,
                'purchase_order_items',
                [
                  purchaseOrderItems.orderUnit,
                  purchaseOrderItems.packQuantity,
                  purchaseOrderItems.priceIsGross,
                  purchaseOrderItems.vatRatePercent,
                ],
              ),
            ]) {
              final existing = await _columnNames(name);
              for (final column in columns) {
                if (!existing.contains(column.name)) await migrator.addColumn(table as TableInfo, column);
              }
            }
          }
          if (from < 52) {
            // Kundenspezifische Stundensätze je Rolle (Kay, 07.12.2026).
            await migrator.createTable(customerHourlyRates);
          }
          if (from < 53) {
            // Name des Unterzeichners am Stundenzettel (P4, 08.12.2026).
            if (!(await _columnNames('time_sheets')).contains('signer_name')) {
              await migrator.addColumn(timeSheets, timeSheets.signerName);
            }
          }
          if (from < 54) {
            // Herkunft der Positionen beim Umwandeln/Aufteilen (Kay, 12.12.2026).
            final existing = await _columnNames('invoice_items');
            if (!existing.contains('source_item_id')) {
              await migrator.addColumn(invoiceItems, invoiceItems.sourceItemId);
            }
            if (!existing.contains('source_reused')) {
              await migrator.addColumn(invoiceItems, invoiceItems.sourceReused);
            }
          }
        },
      );

  Future<Set<String>> _columnNames(String table) async => {
        for (final row in await customSelect('PRAGMA table_info($table)').get()) row.read<String>('name'),
      };

  /// Barcode je Firma eindeutig; leere Barcodes (NULL) beliebig oft.
  Future<void> _createArticleBarcodeIndex() => customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS articles_company_barcode_idx '
        'ON articles (company_id, barcode) WHERE barcode IS NOT NULL',
      );

}

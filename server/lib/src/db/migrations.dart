import 'package:postgres/postgres.dart';

import '../business/schema.dart';
import 'schema.dart';

/// Versionierte Schema-Migrationen — ersetzt das reine
/// `CREATE TABLE IF NOT EXISTS`-Bootstrap, das bestehenden Datenbanken
/// nie neue Spalten hinzufügen könnte. Gleiches Prinzip wie die
/// Offline-App (`MigrationStrategy.onUpgrade`): Stufen werden nur
/// angehängt, nie nachträglich geändert.
///
/// Stufe 1 und 2 sind die bisherigen idempotenten Bootstraps — eine
/// vor Einführung dieser Tabelle angelegte Datenbank durchläuft sie
/// gefahrlos erneut.
final List<Future<void> Function(Session db)> _steps = [
  ensureSchema, // 1: B1 Mitgliedschaften/Gruppen/Sitzungen/Einladungen
  ensureBusinessSchema, // 2: B1.3 Kunden/Artikel/Dokumente/Nummernkreise
  _step3CompanyProfileAuditSnapshots,
  _step4ConversionAndPayment,
  _step5IdempotencyKeys,
  _step6AgentTokensApprovals,
  _step7TimeTracking,
  _step8Projects,
  _step9AdvanceFixedPrice,
  _step10DocumentTextsSmallBusiness,
  _step11SuppliersArticleGroups,
  _step12Fleet,
  _step13Stock,
  _step14Accounting,
  _step15Purchasing,
  _step16Dunning,
  _step17Recurring,
  _step18TimeSheets,
  _step19Platform,
  _step20StaffRolesProjectNotes,
  _step21HoursPerRole,
  _step22CustomerContacts,
  _step23EInvoice,
  _step24SupplierCustomerNumber,
  _step25ArticleBarcode,
  _step26PaymentTerms,
  _step27StorageLocations,
  _step28SupplierArticleNumber,
  _step29QuoteValidity,
  _step30PdfLayout,
  _step31FooterColumns,
  _step32PdfLogo,
  _step33PdfArchive,
  _step34DocumentBicSnapshot,
  _step35InvoiceCancellation,
  _step36QuoteRejection,
  _step37ServicePeriod,
  _step38CustomerSites,
  _step39PackagingUnits,
  _step40CustomerHourlyRates,
  _step41ItemOrigin,
];

/// Herkunft der Positionen beim Umwandeln/Aufteilen (Dokumentfluss-
/// Nachtrag, Kay 12.12.2026): Quellposition und „bewusst erneut
/// verwendet“. Bewusst ohne Fremdschlüssel — die Quelle darf fehlen.
Future<void> _step41ItemOrigin(Session db) async {
  await db.execute('ALTER TABLE document_items ADD COLUMN IF NOT EXISTS source_item_id TEXT');
  await db.execute('ALTER TABLE document_items ADD COLUMN IF NOT EXISTS source_reused BOOLEAN NOT NULL DEFAULT false');
}

/// Eigene Stundensätze je Kunde und Rolle (A5/C15-Nachtrag, Kay
/// 07.12.2026): Vorrang vor dem Verrechnungssatz der Rolle; ohne Eintrag
/// gilt der Rollensatz wie bisher.
Future<void> _step40CustomerHourlyRates(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS customer_hourly_rates (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      customer_id TEXT NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
      staff_role_id TEXT NOT NULL REFERENCES staff_roles(id) ON DELETE CASCADE,
      billing_rate_cents INTEGER NOT NULL,
      PRIMARY KEY (customer_id, staff_role_id)
    );
  ''');
}

/// Packungs- und Verbrauchseinheit (A1/C5-Nachtrag, Kay 07.12.2026):
/// Bestelleinheit und Inhalt je Lieferantenpreis, Preis netto/brutto mit
/// Steuersatz; dasselbe als Schnappschuss an der Bestellposition. Ohne
/// Inhalt gilt 1:1 wie bisher — der Bestand bleibt unverändert.
Future<void> _step39PackagingUnits(Session db) async {
  for (final table in ['article_supplier_prices', 'purchase_order_items']) {
    await db.execute('ALTER TABLE $table ADD COLUMN IF NOT EXISTS order_unit TEXT');
    await db.execute('ALTER TABLE $table ADD COLUMN IF NOT EXISTS pack_quantity TEXT');
    await db.execute('ALTER TABLE $table ADD COLUMN IF NOT EXISTS price_is_gross BOOLEAN NOT NULL DEFAULT FALSE');
    await db.execute('ALTER TABLE $table ADD COLUMN IF NOT EXISTS vat_rate_percent DOUBLE PRECISION NOT NULL DEFAULT 19');
  }
}

/// Abweichende Rechnungsanschrift und Standorte je Kunde (Kay,
/// 07.12.2026). Belege, Projekte und wiederkehrende Rechnungen verweisen
/// auf einen Standort; finalisierte Belege frieren ihn als JSON ein.
Future<void> _step38CustomerSites(Session db) async {
  for (final column in ['billing_recipient', 'billing_street', 'billing_postal_code', 'billing_city', 'billing_country_code']) {
    await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  await db.execute('''
    CREATE TABLE IF NOT EXISTS customer_sites (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      customer_id TEXT NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      reference TEXT,
      street TEXT,
      postal_code TEXT,
      city TEXT,
      country_code TEXT NOT NULL DEFAULT 'DE',
      notes TEXT,
      archived BOOLEAN NOT NULL DEFAULT FALSE,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS customer_sites_customer_idx ON customer_sites (company_id, customer_id)');
  await db.execute(
    'ALTER TABLE customer_contacts ADD COLUMN IF NOT EXISTS site_id TEXT REFERENCES customer_sites(id) ON DELETE SET NULL',
  );
  await db.execute(
    'ALTER TABLE documents ADD COLUMN IF NOT EXISTS site_id TEXT REFERENCES customer_sites(id) ON DELETE SET NULL',
  );
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS site_detail TEXT');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS site_snapshot TEXT');
  await db.execute(
    "ALTER TABLE documents ADD COLUMN IF NOT EXISTS address_choice TEXT CHECK (address_choice IN ('main', 'billing'))",
  );
  await db.execute(
    'ALTER TABLE projects ADD COLUMN IF NOT EXISTS site_id TEXT REFERENCES customer_sites(id) ON DELETE SET NULL',
  );
  await db.execute(
    'ALTER TABLE recurring_templates ADD COLUMN IF NOT EXISTS site_id TEXT REFERENCES customer_sites(id) ON DELETE SET NULL',
  );
  await db.execute('ALTER TABLE recurring_templates ADD COLUMN IF NOT EXISTS site_detail TEXT');
}

/// Leistungszeitraum (Kay, 02.12.2026): Ende, `NULL` = Leistungsdatum.
Future<void> _step37ServicePeriod(Session db) async {
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS service_date_end DATE');
}

Future<void> _step36QuoteRejection(Session db) async {
  await db.execute('ALTER TABLE documents ADD COLUMN quote_rejected BOOLEAN NOT NULL DEFAULT FALSE');
}

Future<void> _step35InvoiceCancellation(Session db) async {
  await db.execute('ALTER TABLE documents ADD COLUMN is_cancellation BOOLEAN NOT NULL DEFAULT FALSE');
  await db.execute("CREATE UNIQUE INDEX documents_one_cancellation ON documents (company_id, converted_from_id) WHERE is_cancellation");
}

Future<void> _step34DocumentBicSnapshot(Session db) async {
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS company_snapshot_bic TEXT');
}

Future<void> _step33PdfArchive(Session db) async {
  await db.execute('''
    CREATE TABLE pdf_archive (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE RESTRICT,
      source_type TEXT NOT NULL CHECK (source_type IN ('document', 'purchase-order', 'time-sheet')),
      source_id TEXT NOT NULL,
      version INTEGER NOT NULL CHECK (version > 0),
      created_at TIMESTAMPTZ NOT NULL,
      sha256 TEXT NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}\$'),
      pdf_bytes BYTEA NOT NULL,
      PRIMARY KEY (company_id, source_type, source_id, version)
    )
  ''');
  await db.execute('''
    CREATE FUNCTION reject_pdf_archive_change() RETURNS trigger LANGUAGE plpgsql AS \$\$
    BEGIN
      RAISE EXCEPTION 'Archived PDFs are immutable';
    END;
    \$\$
  ''');
  await db.execute('''
    CREATE TRIGGER pdf_archive_immutable BEFORE UPDATE OR DELETE ON pdf_archive
    FOR EACH ROW EXECUTE FUNCTION reject_pdf_archive_change()
  ''');
}

Future<void> _step32PdfLogo(Session db) async {
  await db.execute('ALTER TABLE companies ADD COLUMN pdf_logo_base64 TEXT');
  await db.execute('ALTER TABLE documents ADD COLUMN pdf_logo_snapshot TEXT');
}

int get latestSchemaVersion => _steps.length;

Future<void> _step31FooterColumns(Session db) async {
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS pdf_footer_columns TEXT');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS footer_columns_snapshot TEXT');
}

/// Führt alle ausstehenden Stufen in **einer** Transaktion aus. Der
/// transaktionsgebundene Advisory-Lock verhindert, dass zwei parallel
/// startende Server-Instanzen dieselbe Stufe doppelt ausführen.
Future<int> migrate(SessionExecutor db) => db.runTx((tx) async {
      await tx.execute('SELECT pg_advisory_xact_lock(7340211)');
      await tx.execute('CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY)');
      final result = await tx.execute('SELECT coalesce(max(version), 0) FROM schema_migrations');
      final current = result.first.first as int;
      for (var version = current + 1; version <= _steps.length; version++) {
        await _steps[version - 1](tx);
        await tx.execute(Sql.named('INSERT INTO schema_migrations (version) VALUES (@v)'), parameters: {'v': version});
      }
      return _steps.length;
    });

Future<void> _step3CompanyProfileAuditSnapshots(Session db) async {
  for (final column in ['address', 'tax_number', 'vat_id', 'iban', 'email', 'phone']) {
    await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  for (final column in [
    'company_snapshot_address',
    'company_snapshot_tax_number',
    'company_snapshot_vat_id',
    'company_snapshot_iban',
  ]) {
    await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  await db.execute('''
    CREATE TABLE IF NOT EXISTS audit_log (
      id BIGSERIAL PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      user_id TEXT REFERENCES app_users(id) ON DELETE SET NULL,
      action TEXT NOT NULL,
      entity_type TEXT NOT NULL,
      entity_id TEXT,
      at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS audit_log_company_at_idx ON audit_log (company_id, at DESC)');
}

Future<void> _step4ConversionAndPayment(Session db) async {
  await db.execute(
    'ALTER TABLE documents ADD COLUMN IF NOT EXISTS converted_from_id TEXT REFERENCES documents(id) ON DELETE SET NULL',
  );
  await db.execute("ALTER TABLE documents ADD COLUMN IF NOT EXISTS payment_status TEXT NOT NULL DEFAULT 'open'");
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS due_date DATE');
}

/// B2: Antworten auf Schreibaufrufe mit `Idempotency-Key` — eine
/// erneut gesendete Offline-Änderung (Antwort ging verloren) liefert
/// die gespeicherte Antwort statt ein zweites Mal zu wirken.
Future<void> _step5IdempotencyKeys(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS idempotency_keys (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
      key TEXT NOT NULL,
      request_fingerprint TEXT NOT NULL,
      status INTEGER NOT NULL,
      body TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      PRIMARY KEY (company_id, user_id, key)
    );
  ''');
}

/// C8: Agent-Token (LLM/MCP) und Freigaben irreversibler Aktionen.
Future<void> _step6AgentTokensApprovals(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS agent_tokens (
      id TEXT PRIMARY KEY,
      token_hash TEXT NOT NULL UNIQUE,
      membership_id TEXT NOT NULL REFERENCES memberships(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      last_used_at TIMESTAMPTZ
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS pending_approvals (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
      agent_token_id TEXT NOT NULL,
      method TEXT NOT NULL,
      path TEXT NOT NULL,
      body TEXT NOT NULL,
      summary TEXT NOT NULL,
      status TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      decided_at TIMESTAMPTZ,
      result_status INTEGER,
      result_body TEXT
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS pending_approvals_user_idx ON pending_approvals (company_id, user_id, status)');
}

/// C3 online: Zeiterfassung mit echten Benutzerkonten und Stundensatz je
/// Mitgliedschaft (beim Buchen eingefroren).
Future<void> _step7TimeTracking(Session db) async {
  await db.execute('ALTER TABLE memberships ADD COLUMN IF NOT EXISTS hourly_cost_cents BIGINT');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS time_entries (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      user_id TEXT NOT NULL REFERENCES app_users(id),
      document_id TEXT REFERENCES documents(id) ON DELETE RESTRICT,
      work_date DATE NOT NULL,
      hours TEXT NOT NULL,
      note TEXT,
      hourly_cost_cents BIGINT,
      created_at TIMESTAMPTZ NOT NULL,
      updated_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS time_entries_company_idx ON time_entries (company_id, work_date)');
  await db.execute('CREATE INDEX IF NOT EXISTS time_entries_document_idx ON time_entries (document_id)');
}

/// C1/C2 online: Projekte mit eingefrorener Projektnummer (PP je Firma
/// und Gründungsjahr), Zuordnung von Dokumenten und Zeitbuchungen.
Future<void> _step8Projects(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS projects (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      customer_id TEXT REFERENCES customers(id) ON DELETE SET NULL,
      status TEXT NOT NULL,
      founding_year INTEGER NOT NULL,
      project_number INTEGER NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      UNIQUE (company_id, founding_year, project_number)
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS projects_company_idx ON projects (company_id)');
  await db.execute(
    'ALTER TABLE documents ADD COLUMN IF NOT EXISTS project_id TEXT REFERENCES projects(id) ON DELETE RESTRICT',
  );
  await db.execute(
    'ALTER TABLE time_entries ADD COLUMN IF NOT EXISTS project_id TEXT REFERENCES projects(id) ON DELETE RESTRICT',
  );
}

/// C13 Abschlagsrechnung + C3.2 Festpreis-Kennzeichen online.
Future<void> _step9AdvanceFixedPrice(Session db) async {
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS is_advance_payment BOOLEAN NOT NULL DEFAULT false');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS is_fixed_price BOOLEAN NOT NULL DEFAULT false');
}

/// Dokumenttexte je Art, Fußzeile, Kleinunternehmerregelung (§ 19 UStG)
/// — und deren Schnappschuss im finalisierten Dokument.
Future<void> _step10DocumentTextsSmallBusiness(Session db) async {
  await db.execute("ALTER TABLE companies ADD COLUMN IF NOT EXISTS document_texts TEXT NOT NULL DEFAULT '{}'");
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS pdf_footer_text TEXT');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS small_business_exempt BOOLEAN NOT NULL DEFAULT false');
  for (final column in ['intro_text_snapshot', 'closing_text_snapshot', 'footer_text_snapshot']) {
    await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  await db.execute(
    'ALTER TABLE documents ADD COLUMN IF NOT EXISTS small_business_exempt_snapshot BOOLEAN NOT NULL DEFAULT false',
  );
}

/// A1 online: Lieferanten, Artikelgruppen, Einkaufspreise je Lieferant;
/// am Artikel Gruppe und Standardlieferant (beide wie offline `setNull`).
Future<void> _step11SuppliersArticleGroups(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS suppliers (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      address TEXT, email TEXT, phone TEXT, vat_id TEXT, contact_person TEXT, notes TEXT,
      minimum_order_quantity TEXT, delivery_terms TEXT,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS suppliers_company_idx ON suppliers (company_id)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS article_groups (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      markup_percent DOUBLE PRECISION NOT NULL,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS article_groups_company_idx ON article_groups (company_id)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS article_supplier_prices (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      article_id TEXT NOT NULL REFERENCES articles(id) ON DELETE CASCADE,
      supplier_id TEXT NOT NULL REFERENCES suppliers(id) ON DELETE CASCADE,
      purchase_price_cents BIGINT NOT NULL,
      PRIMARY KEY (article_id, supplier_id)
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS article_prices_company_idx ON article_supplier_prices (company_id)');
  await db.execute(
    'ALTER TABLE articles ADD COLUMN IF NOT EXISTS article_group_id TEXT REFERENCES article_groups(id) ON DELETE SET NULL',
  );
  await db.execute(
    'ALTER TABLE articles ADD COLUMN IF NOT EXISTS default_supplier_id TEXT REFERENCES suppliers(id) ON DELETE SET NULL',
  );
}

/// C6 online: Fahrzeuge und Kostenbuchungen (Gemeinkosten; projectId nur
/// Markierung).
Future<void> _step12Fleet(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS vehicles (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      license_plate TEXT, notes TEXT,
      next_inspection_date DATE,
      active BOOLEAN NOT NULL DEFAULT true,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS vehicles_company_idx ON vehicles (company_id)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS vehicle_costs (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      vehicle_id TEXT NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
      cost_date DATE NOT NULL,
      amount_cents BIGINT NOT NULL,
      category TEXT NOT NULL,
      description TEXT,
      principal_amount_cents BIGINT,
      interest_amount_cents BIGINT,
      project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS vehicle_costs_company_idx ON vehicle_costs (company_id, cost_date)');
}

/// C5.1/C5.3 online: Lagerbestand am Artikel (Dezimaltext wie Mengen),
/// unveränderliche Bewegungen, Inventurläufe; Dokument merkt sich, ob es
/// gebucht hat.
Future<void> _step13Stock(Session db) async {
  await db.execute("ALTER TABLE articles ADD COLUMN IF NOT EXISTS stock_quantity TEXT NOT NULL DEFAULT '0'");
  await db.execute('ALTER TABLE articles ADD COLUMN IF NOT EXISTS minimum_stock TEXT');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS stock_booked BOOLEAN NOT NULL DEFAULT false');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS stock_movements (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      article_id TEXT NOT NULL REFERENCES articles(id) ON DELETE RESTRICT,
      type TEXT NOT NULL,
      quantity_delta TEXT NOT NULL,
      resulting_quantity TEXT NOT NULL,
      reference_label TEXT, note TEXT,
      document_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS stock_movements_article_idx ON stock_movements (company_id, article_id, created_at)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS inventory_counts (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      count_date DATE NOT NULL,
      status TEXT NOT NULL,
      completed_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS inventory_count_items (
      id TEXT PRIMARY KEY,
      inventory_count_id TEXT NOT NULL REFERENCES inventory_counts(id) ON DELETE CASCADE,
      article_id TEXT NOT NULL REFERENCES articles(id) ON DELETE RESTRICT,
      expected_quantity TEXT NOT NULL,
      counted_quantity TEXT,
      counted_at TIMESTAMPTZ,
      UNIQUE (inventory_count_id, article_id)
    );
  ''');
}

/// C14 online: Beleg-Kategorien, Belege, Bankumsätze und Firmen-
/// Einstellungen (DATEV, CSV-Spaltenzuordnung) je Bereich als JSON.
Future<void> _step14Accounting(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS expense_categories (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      skr03_account TEXT,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS expenses (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      expense_date DATE NOT NULL,
      description TEXT NOT NULL,
      amount_gross_cents BIGINT NOT NULL,
      vat_rate_percent DOUBLE PRECISION NOT NULL,
      category_id TEXT REFERENCES expense_categories(id) ON DELETE SET NULL,
      supplier_reference TEXT,
      project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
      purchase_order_id TEXT,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      updated_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS expenses_company_idx ON expenses (company_id, expense_date)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS bank_transactions (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      transaction_date DATE NOT NULL,
      amount_cents BIGINT NOT NULL,
      purpose TEXT, counterparty TEXT,
      matched_document_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
      import_hash TEXT NOT NULL,
      imported_at TIMESTAMPTZ NOT NULL,
      UNIQUE (company_id, import_hash)
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS company_settings (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      section TEXT NOT NULL,
      settings TEXT NOT NULL,
      PRIMARY KEY (company_id, section)
    );
  ''');
}

/// C5.2 online: Bestellungen und Positionen; Lieferanten mit Bestellungen
/// sind nicht löschbar (RESTRICT wie offline).
Future<void> _step15Purchasing(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS purchase_orders (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      supplier_id TEXT NOT NULL REFERENCES suppliers(id) ON DELETE RESTRICT,
      status TEXT NOT NULL,
      number TEXT, number_year INTEGER,
      issue_date DATE NOT NULL,
      notes TEXT,
      supplier_snapshot_name TEXT, supplier_snapshot_address TEXT,
      finalized_at TIMESTAMPTZ,
      source_order_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
      project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
      expense_category_id TEXT REFERENCES expense_categories(id) ON DELETE SET NULL,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      updated_at TIMESTAMPTZ NOT NULL,
      version INTEGER NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS purchase_orders_company_idx ON purchase_orders (company_id, created_at)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS purchase_order_items (
      id TEXT PRIMARY KEY,
      purchase_order_id TEXT NOT NULL REFERENCES purchase_orders(id) ON DELETE CASCADE,
      article_id TEXT REFERENCES articles(id) ON DELETE SET NULL,
      description TEXT NOT NULL,
      quantity TEXT NOT NULL,
      purchase_price_cents BIGINT,
      received_quantity TEXT NOT NULL DEFAULT '0',
      sort_order INTEGER NOT NULL
    );
  ''');
  await db.execute(
    'ALTER TABLE expenses ADD CONSTRAINT expenses_purchase_order_fk FOREIGN KEY (purchase_order_id) '
    'REFERENCES purchase_orders(id) ON DELETE SET NULL',
  );
}

/// C12 online: Protokoll erstellter (und ggf. versendeter) Mahnungen.
Future<void> _step16Dunning(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS dunning_notices (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
      level INTEGER NOT NULL,
      invoice_gross_cents BIGINT NOT NULL,
      fee_cents BIGINT NOT NULL,
      interest_cents BIGINT NOT NULL,
      overdue_days INTEGER NOT NULL,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL,
      sent_at TIMESTAMPTZ
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS dunning_notices_document_idx ON dunning_notices (company_id, document_id)');
}

/// C11 online: Vorlagen wiederkehrender Rechnungen mit Positionen.
Future<void> _step17Recurring(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS recurring_templates (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      customer_id TEXT NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
      label TEXT NOT NULL,
      recurrence_interval TEXT NOT NULL,
      next_due_date DATE NOT NULL,
      payment_terms TEXT, notes TEXT,
      project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
      active BOOLEAN NOT NULL DEFAULT true,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS recurring_templates_due_idx ON recurring_templates (active, next_due_date)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS recurring_template_items (
      id TEXT PRIMARY KEY,
      template_id TEXT NOT NULL REFERENCES recurring_templates(id) ON DELETE CASCADE,
      kind TEXT NOT NULL,
      article_id TEXT REFERENCES articles(id) ON DELETE SET NULL,
      description TEXT NOT NULL,
      quantity TEXT NOT NULL,
      unit_price_cents BIGINT NOT NULL,
      vat_rate_percent DOUBLE PRECISION NOT NULL,
      unit TEXT,
      discount_percent DOUBLE PRECISION NOT NULL DEFAULT 0,
      group_label TEXT,
      sort_order INTEGER NOT NULL
    );
  ''');
}

/// C3-Rest online: Kunden-Stundenzettel mit Unterschrift (PNG), Zuordnung
/// Buchung → Zettel (je Buchung höchstens einer).
Future<void> _step18TimeSheets(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS time_sheets (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      sheet_date DATE NOT NULL,
      document_id TEXT REFERENCES documents(id) ON DELETE SET NULL,
      project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
      status TEXT NOT NULL,
      signature_png BYTEA,
      signer_name TEXT,
      signed_at TIMESTAMPTZ,
      supersedes_id TEXT REFERENCES time_sheets(id) ON DELETE SET NULL,
      created_by_user_id TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS time_sheets_company_idx ON time_sheets (company_id, sheet_date)');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS time_sheet_entries (
      sheet_id TEXT NOT NULL REFERENCES time_sheets(id) ON DELETE CASCADE,
      entry_id TEXT NOT NULL UNIQUE REFERENCES time_entries(id) ON DELETE CASCADE,
      PRIMARY KEY (sheet_id, entry_id)
    );
  ''');
}

/// SaaS-Betrieb: Abo/Sperre je Firma, Superadmins und deren Sitzungen.
Future<void> _step19Platform(Session db) async {
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS plan TEXT');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS paid_until DATE');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS billing_note TEXT');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS suspend_reason TEXT');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS platform_admins (
      user_id TEXT PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS platform_sessions (
      token_hash TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
      expires_at TIMESTAMPTZ NOT NULL
    );
  ''');
}

/// Rollen & Stundensätze wie offline (Monteur/Meister/…): firmenweiter
/// Stamm; eine Zeitbuchung kann eine Rolle tragen, deren Satz dann statt
/// des Mitgliedssatzes eingefroren wird. Dazu Notizen an Projekten.
Future<void> _step20StaffRolesProjectNotes(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS staff_roles (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      hourly_cost_cents BIGINT NOT NULL DEFAULT 0,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS staff_roles_company_idx ON staff_roles (company_id)');
  await db.execute(
    'ALTER TABLE time_entries ADD COLUMN IF NOT EXISTS staff_role_id TEXT REFERENCES staff_roles(id) ON DELETE SET NULL',
  );
  await db.execute('ALTER TABLE projects ADD COLUMN IF NOT EXISTS notes TEXT');
}

/// C3.4 Stunden je Rolle (Nachtrag 2026-11-03): Verrechnungssatz (Preis
/// für den Kunden) an der Rolle, getrennt vom Kostensatz; Rolle an der
/// Stunden-Position.
Future<void> _step21HoursPerRole(Session db) async {
  await db.execute('ALTER TABLE staff_roles ADD COLUMN IF NOT EXISTS hourly_billing_cents BIGINT NOT NULL DEFAULT 0');
  await db.execute(
    'ALTER TABLE document_items ADD COLUMN IF NOT EXISTS staff_role_id TEXT REFERENCES staff_roles(id) ON DELETE SET NULL',
  );
}

/// Kontaktpersonen je Kunde (Kay 2026-11-09), Rechnungs-E-Mail am Kunden
/// und Kontaktperson am Dokument. Das bisherige Einzelfeld
/// „Ansprechpartner“ wird zur ersten Kontaktperson und danach geleert.
Future<void> _step22CustomerContacts(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS customer_contacts (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      customer_id TEXT NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      role TEXT,
      email TEXT,
      phone TEXT,
      sort_order INTEGER NOT NULL DEFAULT 0
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS customer_contacts_customer_idx ON customer_contacts (company_id, customer_id)');
  await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS invoice_email TEXT');
  await db.execute(
    'ALTER TABLE documents ADD COLUMN IF NOT EXISTS contact_id TEXT REFERENCES customer_contacts(id) ON DELETE SET NULL',
  );
  await db.execute(
    'INSERT INTO customer_contacts (id, company_id, customer_id, name, sort_order) '
    "SELECT gen_random_uuid()::text, company_id, id, trim(contact_person), 0 FROM customers "
    "WHERE coalesce(trim(contact_person), '') <> ''",
  );
  await db.execute('UPDATE customers SET contact_person = NULL WHERE contact_person IS NOT NULL');
}

/// C15.1 E-Rechnung (Kay 2026-11-15): strukturierte Anschriften (BG-5/
/// BG-8), BIC, Leitweg-ID und Format je Kunde, Parteien-Schnappschuss am
/// Dokument. Freitext-Anschriften bleiben; die XML-Erzeugung zerlegt sie
/// bei leeren Feldern (`parsePostalAddress` in `werkkern_core`).
Future<void> _step23EInvoice(Session db) async {
  for (final column in ['street', 'postal_code', 'city', 'bic']) {
    await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  await db.execute("ALTER TABLE companies ADD COLUMN IF NOT EXISTS country_code TEXT NOT NULL DEFAULT 'DE'");
  for (final column in ['street', 'postal_code', 'city', 'leitweg_id']) {
    await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS $column TEXT');
  }
  await db.execute("ALTER TABLE customers ADD COLUMN IF NOT EXISTS country_code TEXT NOT NULL DEFAULT 'DE'");
  await db.execute("ALTER TABLE customers ADD COLUMN IF NOT EXISTS e_invoice_format TEXT NOT NULL DEFAULT 'zugferd'");
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS e_invoice_snapshot TEXT');
}

/// C5.2-Nachtrag (Kay, 15.11.2026): unsere Kundennummer beim Lieferanten
/// und ihr Schnappschuss an der finalisierten Bestellung.
Future<void> _step24SupplierCustomerNumber(Session db) async {
  await db.execute('ALTER TABLE suppliers ADD COLUMN IF NOT EXISTS our_customer_number TEXT');
  await db.execute('ALTER TABLE purchase_orders ADD COLUMN IF NOT EXISTS supplier_snapshot_customer_number TEXT');
}

/// A1-Nachtrag (Kay, 16.11.2026): Barcode je Artikel, je Firma eindeutig.
Future<void> _step25ArticleBarcode(Session db) async {
  await db.execute('ALTER TABLE articles ADD COLUMN IF NOT EXISTS barcode TEXT');
  await db.execute(
    'CREATE UNIQUE INDEX IF NOT EXISTS articles_company_barcode_idx ON articles (company_id, barcode) WHERE barcode IS NOT NULL',
  );
}

/// A2-Nachtrag (Kay, 15./16.11.2026): Zahlungsbedingungen je Firma,
/// Skonto-Vorgabe (Firma/Kunde) und Schnappschuss am Beleg.
Future<void> _step26PaymentTerms(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS payment_terms (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      net_days INTEGER NOT NULL,
      is_default BOOLEAN NOT NULL DEFAULT false,
      sort_order INTEGER NOT NULL DEFAULT 0
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS payment_terms_company_idx ON payment_terms (company_id)');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS skonto_percent DOUBLE PRECISION');
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS skonto_days INTEGER');
  await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS payment_term_id TEXT');
  await db.execute("ALTER TABLE customers ADD COLUMN IF NOT EXISTS skonto_mode TEXT NOT NULL DEFAULT 'company'");
  await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS skonto_percent DOUBLE PRECISION');
  await db.execute('ALTER TABLE customers ADD COLUMN IF NOT EXISTS skonto_days INTEGER');
  for (final column in ['payment_term_id TEXT', 'payment_term_label TEXT', 'payment_net_days INTEGER', 'skonto_percent DOUBLE PRECISION', 'skonto_days INTEGER']) {
    await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS $column');
  }
}

/// C5.4-Nachtrag (Kay, 16.11.2026): Lagerorte, Plätze (Reihe → Regal →
/// Fach) und Bestand je Artikel und Platz. `bin_key = ''` heißt „Platz
/// noch nicht zugeordnet“ — dorthin wandert der bisherige Bestand.
Future<void> _step27StorageLocations(Session db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS storage_locations (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at TIMESTAMPTZ NOT NULL
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS storage_bins (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      location_id TEXT NOT NULL REFERENCES storage_locations(id) ON DELETE CASCADE,
      row_label TEXT NOT NULL DEFAULT '',
      shelf TEXT NOT NULL DEFAULT '',
      compartment TEXT NOT NULL DEFAULT '',
      sort_order INTEGER NOT NULL DEFAULT 0
    );
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS article_bin_stock (
      company_id TEXT NOT NULL REFERENCES companies(id) ON DELETE CASCADE,
      article_id TEXT NOT NULL REFERENCES articles(id) ON DELETE CASCADE,
      bin_key TEXT NOT NULL,
      quantity TEXT NOT NULL DEFAULT '0',
      PRIMARY KEY (article_id, bin_key)
    );
  ''');
  await db.execute('CREATE INDEX IF NOT EXISTS storage_bins_company_idx ON storage_bins (company_id, location_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS article_bin_stock_company_idx ON article_bin_stock (company_id, bin_key)');
  await db.execute('ALTER TABLE articles ADD COLUMN IF NOT EXISTS default_bin_id TEXT');
  await db.execute('ALTER TABLE stock_movements ADD COLUMN IF NOT EXISTS bin_key TEXT');
  await db.execute('ALTER TABLE inventory_counts ADD COLUMN IF NOT EXISTS location_id TEXT');
  await db.execute('ALTER TABLE inventory_count_items ADD COLUMN IF NOT EXISTS bin_key TEXT');
  // Je Lauf jede Kombination Artikel/Platz höchstens einmal.
  await db.execute(
    'ALTER TABLE inventory_count_items DROP CONSTRAINT IF EXISTS inventory_count_items_inventory_count_id_article_id_key',
  );
  await db.execute(
    "CREATE UNIQUE INDEX IF NOT EXISTS inventory_count_items_article_bin_idx "
    "ON inventory_count_items (inventory_count_id, article_id, coalesce(bin_key, '*'))",
  );
  await db.execute(
    "INSERT INTO article_bin_stock (company_id, article_id, bin_key, quantity) "
    "SELECT company_id, id, '', stock_quantity FROM articles WHERE stock_quantity::numeric <> 0 "
    'ON CONFLICT DO NOTHING',
  );
}

/// C5.2-Nachtrag (Kay, 16.11.2026): Lieferantenartikelnummer je Artikel ×
/// Lieferant und ihr Schnappschuss an der finalisierten Bestellposition.
Future<void> _step28SupplierArticleNumber(Session db) async {
  await db.execute('ALTER TABLE article_supplier_prices ADD COLUMN IF NOT EXISTS supplier_article_number TEXT');
  await db.execute('ALTER TABLE purchase_order_items ADD COLUMN IF NOT EXISTS supplier_article_number TEXT');
}

/// A5-Nachtrag (Kay, 16.11.2026): Angebotsbindefrist — Firmenstandard
/// (14 Tage), am Angebot Dauer, Fristbeginn und „bindend bis“.
Future<void> _step30PdfLayout(Session db) async {
  await db.execute("ALTER TABLE companies ADD COLUMN IF NOT EXISTS pdf_layout TEXT NOT NULL DEFAULT 'classic' CHECK (pdf_layout IN ('classic', 'nordLetterhead'))");
  await db.execute("ALTER TABLE documents ADD COLUMN IF NOT EXISTS pdf_layout_snapshot TEXT NOT NULL DEFAULT 'classic' CHECK (pdf_layout_snapshot IN ('classic', 'nordLetterhead'))");
}

Future<void> _step29QuoteValidity(Session db) async {
  await db.execute('ALTER TABLE companies ADD COLUMN IF NOT EXISTS quote_validity_days INTEGER DEFAULT 14');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS quote_validity_days INTEGER');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS quote_valid_from DATE');
  await db.execute('ALTER TABLE documents ADD COLUMN IF NOT EXISTS quote_valid_until DATE');
}

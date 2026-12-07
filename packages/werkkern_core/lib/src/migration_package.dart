/// B4 — Umzugspaket Einzelplatz → Online-Firma. Die Offline-App baut es
/// aus ihrer lokalen Datenbank, der Server liest es in eine leere Firma
/// ein (`POST /company/import`). Eigene Formatversion, unabhängig vom
/// Backup-Schema: steigt, wenn sich der Aufbau ändert.
library;

const migrationPackageFormat = 'werkkernerp-migration';
/// Version 3 (Kay, 07.12.2026): Rechnungsanschrift und Standorte der
/// Kunden, Standort an Kontaktpersonen, Belegen, Projekten und Vorlagen.
/// Version 4 (Kay, 07.12.2026): Packungseinheit an Lieferantenpreisen und
/// Bestellpositionen.
const migrationPackageVersion = 4;

/// Schlüssel in `roleAssignments` für Zeitbuchungen ohne Rolle.
const migrationNoRoleKey = '-';

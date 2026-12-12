# Parität eigenständige Offline-Firma ↔ Online-Firma

Stand: 08.12.2026 (P4-Paritätsdurchgang, Branch `feat/p4-paritaet`);
Abschnitte 1–4 seit 26.11.2026. Grundlage ist der
Roadmap-Nachtrag „Funktionsparität eigenständige Offline-Firma ↔
Online-Firma“ vom 26.11.2026.

„Offline-Firma“ meint die lokal in SQLite angelegte Einzelplatzfirma, nicht
den verschlüsselten Offline-Cache einer Online-Firma.

Spalte **Prüfung**:

- **getestet:** durch automatische Tests abgedeckt (Speichern, Neuladen,
  PDF-Text bzw. PDF-Bilder).
- **Code:** nur am Code abgeglichen, noch nicht durchgespielt.
- **offen:** noch nicht geprüft.

Gerätetests auf echtem Android stehen für alle Zeilen noch aus.

## 1. Einstellungen

| Einstellung | Offline | Online | Bewertung | Prüfung |
|---|---|---|---|---|
| Darstellung (Hell/Dunkel) | ja | ja | gleich | Code |
| Firmendaten, strukturierte Anschrift, Steuer, Bank | ja | ja | gleich | Code |
| **PDF-Layout** (klassisch / Nord-Briefbogen) | **neu** | ja | war Lücke, behoben | getestet |
| **PDF-Kopflogo** hochladen/ersetzen/entfernen | **neu** | ja | war Lücke, behoben; gleiche Prüfung (PNG/JPEG, ≤ 1 MiB, ≤ 2048 px, wird dekodiert) | getestet |
| **Dreispaltige Fußzeile** mit Platzhaltern | **neu** | ja | war Lücke, behoben | getestet |
| Einspaltige Fußzeile (Altform) | ja | ja | gleich | getestet |
| Einleitung/Schluss je Dokumentart inkl. Lieferantenbestellung | ja | ja | gleich | Code |
| Standard-Bindefrist für Angebote | ja | ja | gleich | Code |
| Module | ja | ja | gleich; „KI-Agenten (MCP/API)“ nur online (Serverfunktion) | Code |
| Zahlungsbedingungen, Skonto | ja | ja | gleich | Code |
| Umsatzsteuer § 19 | ja | ja | gleich | Code |
| Mahnwesen (Fristen, Gebühren, Zins, Texte, Schonfrist für „sofort“) | ja | ja | gleich | getestet (Schonfrist), sonst Code |
| Versand (SMTP), Mailvorlagen | ja | ja | Transport unterschiedlich, siehe Abschnitt 4 | Code |
| Rollen & Stundensätze | ja | ja | gleich | Code |
| **Eigene Stundensätze je Kunde und Rolle** (07.12.2026) | neu | neu (Pflege nur Admin) | gleich | getestet (Vorschlag in der Position, Ist-Stunden aus Auftrag, In-Memory und PostgreSQL) |
| **Firmenanschrift nur strukturiert** (07.12.2026) | neu | neu | gleich; Warnung beim Finalisieren bei fehlenden Angaben | getestet |
| Daten & Sicherung | Backup/Restore der SQLite-Datei | Datenexport; Sicherung durch den Betreiber | bewusst verschieden (Infrastruktur) | Code |
| Datenbank-Verschlüsselung | ja | – | nur lokal sinnvoll | – |
| Mitglieder, Gruppen & Rechte, Einladungen, Protokoll | – | ja | bewusst online (Mehrbenutzer) | – |

## 2. Belege und PDF

Logo, Layout und dreispaltige Fußzeile gelten offline jetzt so wie online:

- **Entwurf:** Die Vorschau nutzt die aktuellen Einstellungen.
- **Finalisierung:** Layout, Logo und Fußzeilenspalten werden zusammen mit
  den Texten als Schnappschuss am Beleg gespeichert.
- **Altbelege ohne Schnappschuss:** bleiben klassisch, ohne Logo, mit der
  bisherigen Fußzeile. Am Altbestand wird nichts nachträglich geändert.

| Beleg/Weg | Offline | Online | Prüfung |
|---|---|---|---|
| Rechnung, Angebot, Auftrag, Lieferschein, Proforma, Gutschrift: Layout/Logo/Fußzeile | neu | ja | getestet (Rechnung); übrige Arten: gemeinsamer Renderer, Code |
| Abschlags-/Schlussrechnung, Storno | wie Rechnung | wie Rechnung | Code |
| Lieferantenbestellung: Logo, Fußzeilenspalten | **neu** (aktuelle Firmendaten, wie online) | ja | getestet |
| Mahnschreiben: Logo, Fußzeilenspalten | **neu** | **neu** | getestet (offline); online: Code |
| Mahnschreiben: einspaltiger Fußzeilentext | jetzt wie online (Text der Rechnung, sonst aktueller) | ja | Code |
| **Entwurfsvorschau: Zahlungsbedingung, Skonto, Bindefrist** | **behoben** (fehlten in der Vorschau) | ja | getestet |
| **Belegdatum änderbar, Leistungsdatum oder -zeitraum** (02.12.2026) | neu | neu | getestet (Speichern, Umwandlung, PDF beide Layouts, E-Rechnung KoSIT/Mustang) |
| **Rechnungsanschrift und Standort/Leistungsort** (07.12.2026) | neu | neu | getestet (Schnappschuss, PDF beide Layouts, Auftrag mit Ansprechpartner vor Ort, E-Rechnung KoSIT/Mustang, Umzug mit byte-gleichem PDF) |
| **Kapitel und Zusammenstellung im Nord-Briefbogen** (07.12.2026) | neu | neu (gleicher PDF-Baustein) | getestet (Nummerierung, Kapitelsumme, Zusammenstellung); klassisches Layout unverändert |
| **Positionsgruppen zusammenhängend, Umsortieren** (12.12.2026) | neu | neu (gleiche Regel, gleicher PDF-Baustein) | getestet (Editor beide Modi, PDF beide Layouts, Seitenwechsel) |
| **Kopie als neuen Entwurf, Angebot aufteilen** (12.12.2026) | neu | neu | getestet (Repository, Server In-Memory/PostgreSQL, Widget beide Modi, Umzug mit Herkunft) |
| **Packungseinheit beim Lieferanten** (07.12.2026): Bestellung in Packungen, Bestand und Kundenbeleg in Stück, Preis netto/brutto | neu | neu | getestet (Kalkulation, Wareneingang, Beleg je Steuersatz, Bestellvorschlag; In-Memory und PostgreSQL) |
| E-Rechnung (ZUGFeRD/XRechnung) | ja | ja | Code; das Logo ändert nur die Ansicht, nicht die XML |
| Teilen/Download, Mailanhang | ja | ja | Code |

## 3. Datenwege

| Weg | Stand | Prüfung |
|---|---|---|
| App-Update (Drift-Schema 45 → 46) | neue Spalten, Altdaten unverändert, Layout `classic` | getestet |
| Backup → Restore | sichert die komplette SQLite-Datei, die neuen Spalten sind also enthalten | Code |
| Umzugspaket Offline → Online | Layout, Logo und Fußzeilenspalten der Firma sowie Beleg-Schnappschüsse werden übertragen. Der Server prüft das Logo und weist kaputte Logos oder unbekannte Layouts ab. | getestet (App und Server, In-Memory) |
| App-Update (Drift-Schema 49 → 50) | Rechnungsanschrift, Kundenstandorte, Standort an Kontakten/Belegen/Projekten/Vorlagen; Altdaten unverändert | getestet |
| Umzugspaket Format 3 | Rechnungsanschrift, Standorte (neue IDs), Ansprechpartner vor Ort, Standort und Standort-Schnappschuss an Belegen, Projekten und Vorlagen; Format 1/2 weiter lesbar | getestet (App und Server, In-Memory und PostgreSQL) |
| App-Update (Drift-Schema 50 → 52) | Packungsfelder an Lieferantenpreisen/Bestellpositionen (ohne Inhalt 1:1), neue Tabelle für Kundenstundensätze; Altdaten unverändert | getestet |
| Umzugspaket Format 4/5 | Packungseinheit an Lieferantenpreisen und Bestellpositionen (4), eigene Stundensätze je Kunde und Rolle mit neuen IDs (5); ältere Formate weiter lesbar | getestet (App und Server, In-Memory und PostgreSQL) |
| App-Update (Drift-Schema 52 → 53) | Name des Unterzeichners am Stundenzettel; Altdaten leer | getestet |
| Umzugspaket: Unterzeichner, Bank-Duplikatschlüssel (08.12.2026) | `signerName` am Stundenzettel (optional, Format bleibt 5); der Duplikatschlüssel der Bankumsätze wird beim Import neu berechnet, damit ein späterer Online-Import derselben CSV nicht doppelt anlegt | getestet (App und Server) |

## 4. SMTP

| | Offline (Android) | Offline (Browser) | Online |
|---|---|---|---|
| Direktversand | ja, nach SMTP-Einrichtung | nein: Der Browser kann kein SMTP. Stattdessen PDF herunterladen oder teilen. | über den Server |
| Vorlagen für Betreff und Text | ja | ja | ja |

Diese technische Abweichung erklärt nicht fehlende Texte, Logo oder Fußzeile
– diese sind jetzt in allen Modi gleich. Ein Testversand an echte Kunden hat
nicht stattgefunden.

## 5. Fachmodule (P4-Paritätsdurchgang, 08.12.2026)

Je Modul wurden Regeln und Aktionen offline gegen online abgeglichen
(Repository/Oberfläche gegen Server-Routen und beide Server-Stores).
Abweichungen sind entweder behoben, als bewusst online bzw.
Plattformgrenze eingeordnet oder als Entscheidung für Kay offen.

### Behobene Abweichungen

| Modul | Abweichung | Jetzt |
|---|---|---|
| Zeiterfassung | Stunden über 24 nur offline möglich | offline wie online 0 < h ≤ 24, auch beim Ändern |
| Zeiterfassung | Buchung ändern fehlte offline | Tippen auf die Buchung öffnet den Dialog |
| Zeiterfassung | Buchungsziel: alle Aufträge/Rechnungen, offline auch fremder Firmen (nur Repository) | Aufträge/Rechnungen der Firma (auch finalisiert); Dialoge blenden Finalisierte per Filter aus, standardmäßig an (C3-Nachtrag 08.12.2026) |
| Stundenzettel | Projekt-Zettel bot online fremde Buchungen an; Server prüfte den Bezug nicht | nur Buchungen zum Auftrag bzw. Projekt (Server, Online-Auswahl, offline Repository) |
| Stundenzettel | offline stilles Umhängen von einem anderen Zettel | abgelehnt wie online |
| Stundenzettel | Entwurf löschen fehlte offline | vorhanden, Buchungen werden frei |
| Stundenzettel | Unterzeichner und Kunde fehlten im Offline-PDF | Name wird vor der Unterschrift erfasst, beides im PDF |
| Projekte | offline löschbar trotz Zeitbuchungen | gesperrt wie online |
| Projekte | Name/Kunde/Notizen offline nicht änderbar | bearbeitbar |
| Fuhrpark | negative Beträge, Tilgung + Zins über der Rate offline möglich | abgelehnt wie online |
| Fuhrpark | Fahrzeug bearbeiten, Kosten löschen fehlten offline | vorhanden |
| Wiederkehrende Rechnungen | online ohne Zahlungsziel und Fälligkeit; archivierter Standort übernommen | Kunden-/Firmenstandard und Fälligkeit wie offline, archivierter Standort fällt weg |
| Wiederkehrende Rechnungen | offline ließen sich Zahlungsbedingungs-/Notiztext nicht leeren | leerbar |
| Belege | § 19 UStG: offline Finalisieren mit USt-Positionen möglich | abgelehnt wie online |
| Belege | Server nahm Lieferschein mit Stunden an (nur API) | abgelehnt wie offline |
| Belege | Entwurf löschen fehlte offline | vorhanden; gebuchte Zeiten sperren |
| Kunden | Server prüfte eigenes Skonto nicht | Prozentsatz über 0 und unter 100, Frist ab 0 Tagen |
| Kunden | Kunde mit Vorlage für wiederkehrende Rechnungen: In-Memory gelöscht, PostgreSQL Fehler 500 | 409 wie offline |
| Artikel | manueller Verkaufspreis fehlte offline | Feld im Artikelformular |
| Lieferanten | Lieferant löschen, Preis entfernen fehlten offline | vorhanden; mit Bestellungen gesperrt |
| Einkauf | negativer Einkaufspreis offline möglich | abgelehnt |
| Einkauf | Teillieferungen offline mit Rundungsfehler (0,1 + 0,2 > 0,3) | dezimal gerechnet |
| Bestellungen | Entwurf löschen fehlte offline | vorhanden |
| Lager | online ging die Rückbuchung nach Mengenreduktion auf den Standardplatz | an den Entnahmeplatz wie offline |
| Inventur | negative Zählmenge offline; geleertes Feld blieb gezählt | abgelehnt bzw. wieder ungezählt |
| Inventur | Stichtag, „alle Artikel“, Position entfernen fehlten offline | vorhanden |
| Buchhaltung | negativer Beleg offline möglich | abgelehnt |
| Buchhaltung | DATEV offline mit Ende vor Anfang; Sachkontenlänge offline nicht wählbar | abgelehnt bzw. wählbar |
| Buchhaltung | Kategorien offline nicht umbenennbar | umbenennbar |
| Buchhaltung | EÜR offline nur laufender Monat/laufendes Jahr | jedes Jahr und jeder Monat |
| Bankabgleich | Abbuchungen offline einer Rechnung zuordenbar; Server prüfte das Vorzeichen nicht | nur Zahlungseingänge |
| Bankabgleich | Duplikatschlüssel offline/online verschieden | beim Umzug neu berechnet |
| Dokumentarchiv | Server archivierte auch Entwürfe (nur API) | abgelehnt wie offline |

### Bewusst online

Rechte und Gruppen, Versionsschutz gegen gleichzeitiges Bearbeiten,
Freigabe von Agenten-Aktionen, Audit-Protokoll, Prüfung firmenfremder
IDs, „nur eigene Buchungen“ ohne Leserecht, Versand über den Server.

### Plattformgrenze

- Wiederkehrende Rechnungen: offline beim Öffnen des Rechnungsbereichs,
  online als Tagesjob des Servers.
- Abgeschlossene Inventur: offline sperrt die Oberfläche, online der
  Server — im Ergebnis gleich.

### Offen — Entscheidung von Kay

1. Inventurabschluss: Abweichung gegen den Bestand beim Anlegen oder beim
   Abschluss? (offline je nach Art verschieden, online immer Abschluss)
2. Stundenkosten im Projektergebnis: Satz beim Buchen eingefroren
   (online) oder aktueller Rollensatz (offline)?
3. Dashboard „überfällig“: mit Schonfrist wie das Mahnwesen (offline) oder
   Fälligkeit vor heute? Online zeigen zwei Kacheln derzeit verschiedene
   Zahlen.
4. Bankabgleich: nur exakter Betrag (offline) oder alle offenen nach
   Betragsnähe inkl. Skonto/Teilzahlung (online)?
5. Projekt an finalisiertem Angebot/Auftrag ändern: offline ja, online nein.
6. Dokumentarchiv: offline jede geteilte Fassung, online nur der erste
   Mailversand, Bestellungen online nie.
7. Zeitzone: Server rechnet in UTC (Jahreswechsel-Nummer, Dashboard-Monat).
8. Belege abgeschalteter Module im Projektdetail: offline mitgezählt,
   online ausgelassen.

## Offen

- Echter Android-Gerätetest: Logo wählen, Fußzeile, Layout, PDF teilen,
  Neustart, Backup → Restore.
- Sichtprüfung der erzeugten PDFs durch Kay.
- Entscheidungen aus Abschnitt 5 („Offen“).

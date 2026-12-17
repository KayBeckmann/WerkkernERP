# WerkkernERP

Lokal-first ERP für ein Elektro-Kleingewerbe (Android + Web), gebaut mit
Flutter/Dart. Zwei Betriebsarten in derselben App:

- **Offline (Single-User):** lokale SQLite-Datenbank (Drift), mehrere
  vollständig getrennte Firmen, Kunden/Artikel, Angebote, Aufträge,
  Lieferscheine, Proforma-, Abschlags- und echte Rechnungen bis zum
  PDF — ohne Server, Konto, Login oder Internetzwang.
- **Online (Multi-User):** eigener Server (`server/`, Dart + PostgreSQL)
  mit Mitgliedschaften, Gruppen, serverseitiger Rechteprüfung,
  verschlüsseltem selektiven Offline-Bestand und einer Schnittstelle
  für KI-Agenten (MCP). Der Offline-Modus bleibt davon unberührt.

## Status

**Arbeitsstand, keine Zusage für Rechtskonformität oder einen festen
Veröffentlichungstermin.** Die Offline-Single-User-Variante (Android +
eine LAN-Web-Vorschau) ist feature-vollständig für den unten
beschriebenen Umfang und durchgängig automatisiert getestet, aber:

- **Kein fachlich/rechtlich geprüftes Produkt.** Rechnungs-, Umsatzsteuer-,
  GoBD- und E-Rechnungs-Anforderungen sind technisch als Arbeitsgrundlage
  umgesetzt (siehe unten), aber **nicht** von einem Steuerberater/Juristen
  abgenommen. Vor produktivem Einsatz für echte Geschäftsvorgänge selbst
  prüfen bzw. prüfen lassen.
- **Zwei Testschritte sind nur auf einem echten Android-Gerät möglich**
  und stehen noch aus: ein Navigations-/Formulardurchlauf auf einem
  kleinen Bildschirm, sowie ein Backup/Restore-Test über Neustart,
  App-Update und eine frische Installation hinweg.
- Die **Online-Betriebsart** deckt inzwischen dieselben Fachmodule ab
  wie offline (siehe unten) und ist ebenfalls durchgängig automatisiert
  getestet (In-Memory und echtes PostgreSQL). Ein Betrieb mit echten
  Mitarbeitern, Mailversand über einen echten SMTP-Server und ein
  Lasttest stehen noch aus.

## Umfang (umgesetzt)

**Grundgerüst**
- Mehrere Firmen vollständig datenseitig getrennt, ohne Login/Konto.
- **Navigation** (offline und online gleich): breit eine gruppierte
  Sidebar, schmal eine Bottom-Bar mit **Schnellzugriff** plus „Mehr“.
  Welche Bereiche fest in der Leiste stehen (1–4), legt jeder Nutzer
  unter „Mehr“ per Stecknadel selbst fest — gespeichert je Gerät und
  Firma, nicht in den Firmendaten. **Zurück** (Android-Taste/-Geste)
  geht immer nur einen Schritt: erst eine offene Detailseite, dann die
  zuvor besuchten Bereiche, erst vom Ausgangsbereich aus die Firma.
- Kunden, Lieferanten, Artikel/Artikelgruppen mit prozentualem Aufschlag
  auf den Einkaufspreis des Standardlieferanten. Die Artikelliste lässt
  sich nach Artikelgruppe (inkl. „ohne Gruppe“) und — mit Lagerorten —
  nach Lagerort filtern.
- **Barcode je Artikel** (EAN o. Ä., je Firma eindeutig, führende Nullen
  bleiben erhalten). Im Auftrag/in der Rechnung fügt „Barcode scannen“
  (Kamera, Android) die Position hinzu: Menge ist Pflicht, eine
  Positionsgruppe (z. B. Raum) wählbar; derselbe Artikel kann in
  mehreren Gruppen stehen, bei gleicher Gruppe wird gefragt, ob addiert
  oder eine neue Position angelegt wird. Ein Scan bucht keinen Bestand.
- Beim Lieferanten lässt sich **unsere Kundennummer** hinterlegen; sie
  steht auf jeder Bestellung und wird beim Finalisieren eingefroren.
- Je Artikel und Lieferant eine eigene **Lieferantenartikelnummer**
  (derselbe Artikel hat bei AZ und Sonepar verschiedene Nummern). Sie
  steht nur auf Bestellungen an genau diesen Lieferanten („Ihre
  Art.-Nr.“), wird beim Finalisieren je Position eingefroren und
  erscheint nie auf Angeboten, Aufträgen oder Rechnungen.
- **Packungs- und Verbrauchseinheit** (Kay, 07.12.2026): je Artikel und
  Lieferant eine Bestelleinheit („Packung“, „Karton“) mit Inhalt in
  Artikeleinheiten (z. B. 100 Stk) und ein Preis je Bestelleinheit, als
  netto oder brutto mit USt-Satz gekennzeichnet. Bestellt wird in
  Packungen, der Wareneingang bucht Packungen × Inhalt in den Bestand,
  Lager und Kundenbelege zählen in Stück. Der Verkaufspreis wird je
  Stück kalkuliert (brutto → netto, bei § 19 brutto als Kostenbasis,
  gerundet erst am Ende); Bestellvorschläge nehmen den günstigsten
  Lieferanten je Stück und runden auf ganze Packungen auf. Der
  Wareneingangsbeleg wird je Steuersatz brutto gebucht. Ohne Inhalt
  gilt 1:1 wie bisher (Umzugspaket Format 4).
- Kunden mit mehreren **Kontaktpersonen** (Name, Funktion, E-Mail,
  Telefon) und eigener **Rechnungs-E-Mail**; Telefonnummern lassen sich
  aus der Kundenansicht direkt anrufen. Angebote, Aufträge und Rechnungen
  können einer Kontaktperson zugewiesen werden. Beim Versand gilt:
  Rechnungen, Gutschriften, Proforma-Rechnungen und Mahnungen gehen an
  die Rechnungs-E-Mail, sonst an die Kontaktperson des Dokuments, sonst
  an die allgemeine E-Mail des Kunden (offline und online gleich).
- **Abweichende Rechnungsanschrift und Standorte** (Kay, 07.12.2026):
  je Kunde höchstens eine Rechnungsanschrift (mit optionaler
  Empfängerzeile wie „c/o Hausverwaltung …“ oder „Buchhaltung“) und
  beliebig viele Standorte (Niederlassung, Mietobjekt, Baustelle, Werk)
  mit Standortnummer, Anschrift und Ansprechpartnern vor Ort. Rechnungen,
  Gutschriften, Proforma und Mahnungen gehen automatisch an die
  Rechnungsanschrift, Angebote/Aufträge/Lieferscheine an die
  Hauptanschrift; je Beleg umschaltbar. Belege, Projekte und
  wiederkehrende Rechnungen tragen einen Standort plus Bereich
  („Whg. 3“, „Halle 4“); das PDF zeigt „Leistungsort: …“ (Auftrag,
  Lieferschein und Stundenzettel zusätzlich den Ansprechpartner vor Ort),
  die E-Rechnung den Standort als Lieferanschrift (BG-13/BG-15, KoSIT und
  Mustang geprüft). Beim Finalisieren eingefroren; ein benutzter Standort
  wird archiviert statt gelöscht. Die Kundensuche findet auch
  Standortname, -nummer und -anschrift; je Standort gibt es eine
  Übersicht mit Belegen, Projekten und Umsatz. Offline, online, im
  Umzugspaket (Format 3) und über MCP gleich.
- Geldbeträge durchgängig als Integer-Cent mit kaufmännischer Rundung
  (`package:decimal`), nie als Fließkommazahl.
- Lokale, schema-versionierte SQLite-Datenbank mit automatischer
  Migration bei App-Updates (Stufen werden nur angehängt, nie
  rückwirkend geändert).
- **Dashboard** als Einstiegspunkt nach Firmenwahl: Rechnungssumme
  Monat/Jahr, offene/überfällige Rechnungen, Fuhrpark-TÜV, aktive
  Projekte, wiederkehrende Vorlagen — je nach aktiviertem Modul.

**Dokumente**
- Rechnung, Angebot, Auftrag, Lieferschein, Proforma-Rechnung und
  Gutschrift als eigenständige, pro Firma ein-/ausblendbare
  Dokumentarten mit eigenen Nummernkreisen (`R`/`An`/`A`/`LS`/`PF`/`G`,
  optional mit Projektnummer `R-JJPPxxx`), eigenem PDF-Titel und eigenem
  Einleitungs-/Schlusstext. **Kleinunternehmerregelung (§ 19 UStG):**
  Preise werden als Bruttopreise erfasst, und Umsatzsteuer taucht auf
  keinem Beleg mehr auf (keine MwSt.-Spalte, keine Netto-/MwSt.-Zeilen,
  keine Auswahl im Positions- und Belegformular); nur der gesetzliche
  Hinweis bleibt auf dem PDF. Enthält ein Dokument trotz Schalter noch
  eine Position mit Steuersatz, verweigert das PDF mit Hinweis, statt
  die Steuer stillschweigend zu verstecken.
- Entwurf frei editierbar; Finalisierung vergibt atomar die nächste
  Nummer im Firmen-/Typ-/Jahreskreis und ist danach unveränderlich —
  mit einer Ausnahme: ein finalisiertes Angebot/Auftrag/Proforma bleibt
  editierbar, bis daraus tatsächlich ein Folgedokument entstanden ist.
- **Angebotsbindefrist**: je Firma eine Standard-Bindefrist in Tagen
  (Vorgabe 14), im Angebotsentwurf änderbar. Die Frist beginnt mit der
  Finalisierung; „bindend bis“ wird festgehalten und steht im PDF
  („Dieses Angebot ist gültig bis …“). Eine spätere Änderung des
  Firmenstandards ändert alte Angebote nicht. Wird ein finalisiertes,
  noch nicht umgewandeltes Angebot geändert, fragt die App, ob die Frist
  angepasst werden soll: „Nein“ behält sie, „Ja“ übernimmt nur ein
  ausdrücklich bestätigtes neues Enddatum.
- Umwandlung Angebot → Auftrag → Lieferschein/Rechnung; Abschlags-
  rechnungen mit automatischem Abzug bereits gestellter Abschläge
  (inkl. USt.) in der Schlussrechnung.
- **Positionsgruppen:** Editor, Vorschau und PDF (beide Layouts) zeigen
  Gruppen in der Reihenfolge ihrer ersten Position; alle Positionen einer
  Gruppe stehen zusammen, auch wenn sie später angelegt wurden. Positionen
  ohne Gruppe folgen am Ende („Weitere Positionen“). Pfeile im Editor
  verschieben Positionen innerhalb ihrer Gruppe und ganze Gruppen. Im PDF
  bleibt eine kurze Gruppe auf einer Seite; eine lange läuft mit
  wiederholter Überschrift weiter. Archivierte PDF-Fassungen bleiben, wie
  sie ausgestellt wurden.
- **Kopie als neuen Entwurf:** Jeder Beleg außer der Gutschrift lässt sich
  kopieren, auch ein Entwurf. Die Positionen sind wählbar, ganze Gruppen per
  Häkchen an der Gruppe. Die Kopie ist ein
  eigener Entwurf ab heute ohne Nummer, Status, PDF-Fassungen und ohne Bezug
  zum Original; Fristen werden ab heute neu gerechnet.
- **Umwandeln mit Auswahl:** Beim Umwandeln zeigt ein Dialog alle
  Positionen und Gruppen, alles angehakt; übernommen wird, was nicht aktiv
  abgewählt ist. Gruppen bleiben erhalten. Beim Auftrag ohne Festpreis →
  Rechnung bleiben die geplanten Stunden in ihren Gruppen; die gebuchten
  Ist-Stunden je Rolle stehen zusätzlich im Dialog und werden nur übernommen,
  wenn sie angehakt sind (bis 0.22.1 ersetzten sie die geplanten Stunden
  automatisch und landeten alle in einer Gruppe).
- **Angebot aufteilen:** Ein finalisiertes Angebot lässt sich auf mehrere
  Auftrags- und/oder Rechnungsentwürfe verteilen, mit Menge je Position und
  Nachfolger („Gruppe zuordnen“ übernimmt eine ganze Gruppe oder lässt sie mit
  „Gruppe nicht übernehmen“ ganz weg). Der Dialog zeigt
  je Position, wie viel schon in Folgebelegen steckt, und was noch nicht
  zugeordnet ist. Mehr als die offene Menge geht nur mit „bewusst erneut
  verwenden“; die Position trägt dann diese Markierung. Alle Entwürfe
  entstehen gemeinsam oder gar nicht, nichts wird finalisiert oder versendet.
  Jede Position merkt sich ihre Herkunft, auch nach dem Bearbeiten und nach
  dem Umzug; ältere Folgebelege werden über Bezeichnung, Gruppe und Preis
  zugeordnet. Das Angebot selbst bleibt ab dem ersten Folgebeleg gesperrt.
- **Angebote nachverfolgen:** Finalisierte Angebote ohne Folgebeleg können
  über „Als abgelehnt markieren“ ausgeblendet werden. Der Filter „Abgelehnte
  anzeigen“ macht sie wieder sichtbar; „Ablehnung aufheben“ gibt sie für die
  weitere Bearbeitung/Umwandlung frei. Offene, noch nicht umgewandelte Angebote
  werden ab dem Tag nach „Bindend bis“ mit „Bindefrist abgelaufen – beim Kunden
  nachfragen“ markiert. Angebote ohne Bindefrist erhalten keine Fristwarnung.
- **Kunde eines Angebots korrigieren:** Ein finalisiertes Angebot lässt sich
  über „Kunde ändern“ einem anderen Kunden derselben Firma zuordnen, solange
  daraus noch kein Folgebeleg (auch kein Entwurf) entstanden ist. Nach Auswahl
  und Bestätigung werden Kunde und Empfänger-Schnappschuss sofort gespeichert;
  die Kontaktperson des bisherigen Kunden wird entfernt. Nummer, Positionen,
  Konditionen und Bindefrist bleiben erhalten. Vorhandene PDF-Fassungen bleiben
  im Archiv, neu erzeugte bzw. versandte PDFs enthalten den korrigierten Empfänger.
  Online benötigt die Aktion das Modul **Angebote** und Schreibrecht für Belege;
  die Kundenauswahl benötigt zusätzlich Leserecht für Kunden.
- **Rechnungen stornieren und neu ausstellen:** Im Menü „Rechnungsaktionen“
  einer finalisierten Rechnung „Rechnung stornieren“ wählen (Modul
  **Gutschriften**, online Schreib- und Finalisierungsrecht). Nach Bestätigung
  entsteht atomar eine endgültige **Stornorechnung im G-Nummernkreis** mit
  den ursprünglichen Positionen, Steuerbeträgen und Partei-Schnappschüssen.
  Das Original bleibt erhalten; offene Posten und Mahnwesen berücksichtigen
  das Storno. Bestehende Gutschriften oder Gutschriftentwürfe verhindern ein
  zusätzliches Vollstorno und müssen zuerst geprüft werden.
  „Rechnung kopieren“ erstellt einen neuen Entwurf mit Positionen, Rabatten,
  Gruppen, Rollen, Projekt, Kontakt und Zahlungsbedingungen. Nummer, Zahlstatus,
  PDF-Archiv und alte Fälligkeit werden nicht übernommen; die Fälligkeit folgt
  dem neuen Belegdatum. Den Entwurf bearbeiten und wie gewohnt finalisieren.
  Bei Kopie nach Storno bleibt die Leistungskette erhalten: keine doppelte
  Lagerabbuchung, stornierte Abschläge werden nicht nochmals abgezogen.
  Das Storno selbst ist eine Belegkorrektur, keine Warenrückgabe oder Erstattung.
- **Zahlungsbedingungen und Skonto**: je Firma eine Liste (Vorgaben
  „Sofort netto“, 7, 14, 30 Tage) mit Standard, je Kunde eine eigene
  Bedingung und Skonto (Firmenvorgabe, kein, eigenes). Aufträge und
  Rechnungen übernehmen die Bedingung, sie ist je Beleg änderbar und
  wird beim Finalisieren eingefroren; das Fälligkeitsdatum ergibt sich
  aus Belegdatum + Zahlungsziel. Skonto wird ohne § 19 auf den
  Nettobetrag, mit § 19 auf den Rechnungsbetrag berechnet und steht im
  PDF und in der E-Rechnung (`#SKONTO#`).
- Eigenständig erzeugtes PDF (keine Vorlage/kein Asset aus RechnungsFee
  übernommen) mit Firmendaten, Positionsgruppen, Steueraufschlüsselung
  nach 19/7/0 % und einem bei Finalisierung eingefrorenen Text-
  Schnappschuss (eine spätere Änderung der Firmentexte verändert kein
  bereits finalisiertes PDF mehr).
- **Kapitel im Nord-Briefbogen** (Kay, 07.12.2026): Positionsgruppen
  werden nummerierte Kapitel („1 Küche“) mit Positionsnummern 1.1, 1.2 …
  und einer Zeile „Summe 1 Küche“; ab zwei Kapiteln folgt eine
  „Zusammenstellung“ aller Kapitelsummen. Positionen ohne Gruppe werden
  fortlaufend nummeriert. Das klassische Layout bleibt unverändert.
- **Firmenanschrift nur strukturiert** (Kay, 07.12.2026): Straße, PLZ,
  Ort und Land statt eines Freitextfelds; die Anzeige wird daraus
  abgeleitet. Für Altdaten mit Freitext schlagen die Einstellungen eine
  Aufteilung vor. Beim Finalisieren warnt die App, wenn Pflichtangaben
  der Anschrift fehlen.

**Weitere Module (pro Firma einzeln aktivierbar)**
- **Projekte**: Dokumente aller Arten einem Projekt zuordnen, einfache
  Ergebnisrechnung (Erlöse − Belege − Stundenkosten, Stunden Soll/Ist).
- **Zeiterfassung** mit Rollen-Stundensätzen, Festpreis-Kennzeichen,
  Materialabschlag und **Kunden-Stundenzettel mit Touch-Unterschrift**
  (keine qualifizierte elektronische Signatur). Beim Buchen blendet ein
  Filter (standardmäßig an) finalisierte Aufträge und Rechnungen aus;
  ausgeschaltet lassen sie sich weiter bebuchen (Zeit und Material).
- **Stunden je Rolle abrechnen**: jede Rolle hat einen Verrechnungssatz
  (Preis je Stunde für den Kunden) neben dem Kostensatz. Stunden-Positionen
  bekommen die Einheit „h“ und eine Rolle, deren Satz als Preis
  vorgeschlagen wird. Sobald es Rollen gibt, braucht jede Zeitbuchung eine.
  Auftrag und Rechnung zeigen geplant/gebucht je Rolle; aus einem Auftrag
  ohne Festpreis lässt sich beim Umwandeln je Rolle eine Ist-Stunden-Position
  zusätzlich anhaken (Preis aus der Auftrags-Position dieser Rolle, sonst
  Verrechnungssatz).
- **Eigene Stundensätze je Kunde** (Kay, 07.12.2026): in der
  Kundenansicht je Rolle ein eigener Satz, der Vorrang vor dem
  Verrechnungssatz der Rolle hat — bei der Stunden-Position als
  Preisvorschlag und bei den Ist-Stunden aus einem Auftrag (Reihenfolge:
  Preis der Auftrags-Position, Kundensatz, Rollensatz). Pflegen darf
  online nur der Admin; offline, online, im Umzugspaket (Format 5) und
  lesend über MCP gleich. Zuschläge (Nacht/Überstunden/Wochenende)
  bleiben vorerst manuell.
- **Lagerbestand, Inventur, Bewegungsprotokoll und Bestellwesen**
  (Mindestbestand, Mindestbestellmenge, Wareneingang, SKR03-Beleg).
- **Lagerorte und Lagerplätze**: frei benannte Lagerorte (Lager, Halle,
  Fahrzeug …) mit Plätzen nach Reihe → Regal → Fach, je Artikel ein
  Standardplatz. Der Bestand wird je Platz geführt; die Summe der
  Plätze ist immer der Gesamtbestand. Bestand aus der Zeit davor steht
  als „Platz noch nicht zugeordnet“ und wird per Umlagerung oder
  Inventur zugeordnet. Beim Finalisieren wird je Artikel ein
  Entnahmeplatz vorgeschlagen (Platz mit dem meisten Bestand, sonst
  Standardplatz), der Wareneingang bucht auf einen wählbaren Zielplatz.
  Die Inventur kann nach Lagerort Platz für Platz in Laufreihenfolge
  gezählt werden — mit leeren Plätzen, Funden und Klärfällen.
- **Fuhrpark**: Fahrzeuge, TÜV-Fälligkeit, Kostenbuchungen inkl.
  Tilgungs-/Zinsanteil, als Gemeinkosten in der EÜR.
- **Wiederkehrende Rechnungen**: Vorlagen erzeugen bei Fälligkeit einen
  neuen Entwurf (nie automatisch finalisiert), holen beim nächsten
  App-Start alle inzwischen fälligen Perioden nach.
- **Mahnwesen**: Fälligkeitsdatum/Zahlungsstatus, konfigurierbare
  Mahnfristen/-gebühren/Verzugszins, eigenständiges Mahnschreiben-PDF.
- **SMTP-Versand**: Rechnungen, Angebote und Aufträge direkt aus der App
  per E-Mail versenden (Android echt per SMTP; im Web-Build aus
  Browser-Sicherheitsgründen nur als PDF-Download, siehe unten).
- **Buchhaltung** (Kontenrahmen SKR03): Offene-Posten-Übersicht je
  Kunde, Belege/Ausgaben-Erfassung mit frei konfigurierbaren
  Kategorien (SKR03-Kontonummer ist deine eigene Angabe, keine
  Vorgabe durch die App), interne EÜR-Übersicht (Monat/Jahr,
  **keine** steuerliche Erklärung nach § 4 Abs. 3 EStG), Bankabgleich
  per CSV-Import mit konfigurierbarer Spaltenzuordnung (nie
  automatisches Buchen — jede Zuordnung bestätigst du selbst) und ein
  DATEV-Export (EXTF-Buchungsstapel) für Belege, bei dem das
  BU-Schlüssel-Feld bewusst immer leer bleibt und dein Steuerberater
  es ergänzt.

**E-Rechnung (EN 16931, Modul „E-Rechnung“)**
- Rechnungen und Gutschriften (auch Abschlags- und Schlussrechnungen)
  als **ZUGFeRD-Hybrid-PDF** (PDF/A-3b mit eingebetteter
  `factur-x.xml`, Profil EN 16931) oder als **XRechnung 3.0** (reines
  XML, CII-Syntax, Leitweg-ID als Käuferreferenz) — das Format wird je
  Kunde gewählt. Offline und online derselbe Generator
  (`packages/werkkern_core`), Beträge aus demselben Rechenkern wie PDF
  und Server.
- Strukturierte Anschriften (Straße, PLZ, Ort, Land) für Firma und
  Kunde, BIC, Leitweg-ID; Bestandsanschriften im Freitext werden
  automatisch zerlegt. Offline neue Einstellungsseite „Firmendaten“.
- Beim Finalisieren werden Verkäufer- und Käuferdaten eingefroren.
  „E-Rechnung prüfen“ zeigt fehlende Pflichtangaben, vor dem
  Finalisieren gibt es eine nicht blockierende Warnung. XML speichern;
  beim Mailversand an XRechnung-Kunden geht die XML zusätzlich mit.
- Kleinunternehmer (§ 19 UStG): Steuerkategorie `E` mit
  Befreiungsgrund; 0 % ohne § 19: Kategorie `Z`.
- Geprüft mit dem **KoSIT-Validator** (XRechnung 3.0.2) und
  **Mustang** (PDF/A-3 + ZUGFeRD): `tool/validate-einvoice.sh`
  (lädt die Werkzeuge einmalig, braucht Java). **Keine Rechtsprüfung:**
  syntaktisch gültig nach den amtlichen Regeln, die fachliche Abnahme
  bleibt beim Steuerberater. Nicht enthalten: Empfang/Import fremder
  E-Rechnungen, Peppol-Versand, weitere ZUGFeRD-Profile, UBL-Syntax.

**Backup & Sicherheit**
- Transaktional konsistentes Backup (SQLite `VACUUM INTO`, nicht die
  laufende Datei kopieren) als Zip mit Manifest, optional mit
  Passphrase verschlüsselt (PBKDF2 + AES-256-GCM).
- Restore validiert Format/App-Kennung/Schemaversion/Integrität
  **vollständig vor** jedem Eingriff in die bestehenden Daten; Schreiben
  über eine Temp-Datei + atomares `rename()`.
- SMTP-Passwörter liegen in `flutter_secure_storage` (Android Keystore /
  Web WebCrypto), nie in der SQLite-Datenbank oder im Backup-Zip.
- Optionale Verschlüsselung der laufenden Datenbank (SQLite3 Multiple
  Ciphers) mit Geräteschlüssel **oder** Passwort — Android; Web
  bewusst ohne.

**Online-Betriebsart (Phase B)** — Details in [`server/README.md`](server/README.md)
- Server `server/` (Dart/shelf + PostgreSQL, versionierte Migrationen,
  Docker Compose, optionaler TLS-Proxy). Nutzer ↔ Firmen viele-zu-viele,
  Gruppen + individuelle Ausnahmen, Einladungen, Firmenmodule,
  Audit-Protokoll, Login-Drosselung, verschlüsseltes Backup/Restore.
- Jede Abfrage firmengebunden, fremde IDs verhalten sich wie nicht
  existierende; optimistische Versionierung statt „last write wins“.
- In der App: „Online anmelden“ (Wolken-Symbol); Online-Firmen mit
  denselben Bereichen, Namen und Bildschirmen wie lokale (Dashboard, ein
  Bereich je Dokumentart, Stammdaten, Buchhaltung, Einstellungen; Sidebar
  breit, Bottom-Bar + „Mehr“ schmal). Bereiche erscheinen nach Rechten
  und Modulen; Mitglieder, Gruppen, Einladungen und Protokoll stehen für
  Admins in den Einstellungen. PDF mit demselben Generator wie offline,
  „Daten & Sicherung“ als Firmen-Datenexport (JSON).
- **Online-Firmen auf der Startseite:** nach der ersten Anmeldung mit
  einem Klick öffnen. „Angemeldet bleiben“ speichert nur das
  Sitzungs-Token (Android: Keystore, Web: Browser-Speicher; nie das Passwort); die Sitzung gilt
  7 Tage ab der letzten Nutzung (jede Nutzung verlängert, ohne Obergrenze),
  danach meldet die App automatisch ab.
  Weitere Firmen desselben Kontos öffnen ohne erneutes Passwort.
- **SaaS-Betrieb:** eigenes Superadmin-Panel (`superadmin/`, eigener
  Container) — alle Firmen mit Abo (Tarif, „bezahlt bis“, Notiz),
  Überfällige markiert, Firmen von Hand sperren/entsperren (gesperrt =
  kein Login, laufende Sitzungen enden). Online-Betrieb auf Strato über
  `deploy/strato/deploy.sh` (lokal gebaute Images).
- **Fachmodule online** (je Firma schaltbar, Rechte je Gruppe;
  Standardrechte für Projektleiter/Monteur/Buchhaltung): Projekte mit
  Ergebnisrechnung, Zeiterfassung je Benutzer, Kunden-Stundenzettel mit
  Unterschrift, Lieferanten/Artikelgruppen mit Mehrlieferanten-
  Kalkulation, Lager mit Inventur, Bestellwesen mit Wareneingang,
  Buchhaltung (Belege, offene Posten, EÜR, Bankabgleich per CSV,
  DATEV-Export), Mahnwesen, wiederkehrende Rechnungen (der Server legt
  fällige Entwürfe täglich selbst an), Fuhrpark.
- **Mailversand über den Server** (SMTP je Firma, Passwort verschlüsselt
  mit `WERKKERN_SECRET_KEY`): Dokumente, Mahnungen, Bestellungen,
  Einladungen — auch aus der Web-Version.
- **Selektiver Offline-Bestand:** ausdrücklich markierte Dokumente
  liegen AES-256-GCM-verschlüsselt auf dem Gerät, Entwürfe sind offline
  bearbeitbar (Outbox, idempotenter Abgleich, Konflikte sichtbar).
- **KI-Agenten (MCP):** persönliche Agent-Token mit genau den Rechten
  des Nutzers, irreversible Aktionen nur nach Bestätigung in der App;
  MCP-Server in [`packages/werkkern_mcp`](packages/werkkern_mcp/README.md).
- **Umzug Einzelplatz → Online-Firma** (Offline-App: Einstellungen →
  Daten & Sicherung → „Auf Server umziehen“): einmalig und ohne Zurück
  (deutlicher Warnhinweis), nur in eine neue, leere Online-Firma. Alle
  Daten inkl. finalisierter Dokumente mit Nummern ziehen unverändert
  um, Nummernkreise laufen weiter; offline gebuchte Zeiten werden je
  Rolle einem Mitglied zugeordnet. Probelauf vorab, Sicherung vor dem
  Umzug; die lokale Firma bleibt danach als schreibgeschütztes Archiv
  (PDFs, Sicherung). SMTP wird online neu eingerichtet.
- **Parität lokale Firma ↔ Online-Firma** (Nachtrag 26.11.2026): PDF-Layout,
  Kopflogo und dreispaltige Fußzeile sind auch in der rein lokalen Firma
  einstellbar (Firmendaten bzw. Dokumenttexte). Entwürfe nutzen die
  aktuellen Einstellungen, finalisierte Belege ihren Schnappschuss.
  Mahnschreiben tragen in beiden Modi Logo und Fußzeile. Stand und offene
  Punkte: [`docs/PARITAET.md`](docs/PARITAET.md).
- Gemeinsame reine Dart-Pakete: `packages/werkkern_core` (Geld, Summen,
  Nummernformat, Umwandlungsregeln — App und Server rechnen identisch)
  und `packages/werkkern_client` (API-Client, Offline-Abgleich).

## Bewusst nicht umgesetzt / offen

- **DATEV-Export für Rechnungen/Einnahmen** — braucht eine eigene
  fachliche/rechtliche Prüfung. E-Rechnung: siehe oben; Empfang fremder
  E-Rechnungen und Peppol-Versand sind offen.
- Konfigurierbare Steuersätze, Nummernmuster und PDF-Layouts mit
  Migration vorhandener Dokumente.
- Personal-/Einsatzplanung (Disposition, Urlaub, Überstunden).
- **Online-Betriebsart:** Offline-Anlage neuer Dokumente/Kunden im
  Online-Modus ist nicht vorgesehen (offline nur Bearbeiten markierter
  Entwürfe).
- Import von Materiallisten aus LibreECAD (Format noch offen).
- Rückweg Online → Offline und Zusammenführen von Firmen (bewusst nicht
  vorgesehen).
- Lokaler KI-Adapter für die reine Offline-App (ohne Server).

## E-Mail-Versand: Android vs. Web

Im **Online-Modus** verschickt der Server (siehe oben) — das geht auch
aus der Web-Version. Für die **Offline-App** gilt:

Ein echter SMTP-Versand braucht einen rohen Netzwerk-Socket. Das ist im
Browser aus Sicherheitsgründen grundsätzlich nicht möglich — ohne einen
eigenen Relay-Server zu betreiben, was dem Offline-/Kein-Server-Prinzip
dieser App widersprechen würde. Deshalb:

- **Android:** versendet echt per SMTP (Server/Port/Zugangsdaten je
  Firma, Betreff/Text frei editierbar vor dem Senden).
- **Web (nur LAN-Vorschau, kein Ziel-Build dieser Roadmap):** bietet statt
  eines zum Scheitern verurteilten Senden-Buttons nur den PDF-Download/
  Teilen-Weg an.

## Build & Ausführen

```bash
flutter pub get

# Android (Debug)
flutter build apk --debug

# Web-Vorschau (nur fürs LAN, kein Produktionsziel)
flutter build web --release
docker compose build web
docker compose up -d web
# erreichbar unter http://<LAN-IP>:8085
```

Tests und statische Analyse:

```bash
flutter analyze
flutter test
(cd server && dart analyze && dart test -x postgres -j 6)   # + echtes Postgres: siehe server/README.md
(cd packages/werkkern_core && dart test)
(cd packages/werkkern_client && dart test)
tool/validate-einvoice.sh   # E-Rechnungen gegen KoSIT/Mustang prüfen (Netz + Java)
```

Online-Server lokal starten:

```bash
docker compose up -d --build server-db server   # http://<LAN-IP>:8190
```

## Android-Release

Paketkennung: `de.werkkern.erp` (festgelegt 2026-11-06, nicht mehr
ändern — Android behandelt eine neue Kennung als neue App).

Release-Builds werden mit Kays globalem Release-Schlüssel (Alias
`kbrelease`) signiert. Gradle liest ihn aus der lokalen, git-ignorierten
`android/key.properties`:

```properties
storeFile=/home/kay/.android-keys/kaybeckmann-release-key.jks
storePassword=…
keyAlias=kbrelease
keyPassword=…
```

Fehlt die Datei, bricht `flutter build apk --release` ab — es wird nie
still mit dem Debug-Schlüssel signiert.

```bash
flutter analyze && flutter test
flutter build apk --release          # build/app/outputs/flutter-apk/app-release.apk
/opt/android-sdk/build-tools/37.0.0/apksigner verify --print-certs \
  build/app/outputs/flutter-apk/app-release.apk   # DN: CN=Kay Beckmann, SHA-256 8346cbaf…
```

Version in `pubspec.yaml` (`0.11.0+6`): bis zur ersten echten
Veröffentlichung bleibt sie unter 1.0 (Kay 2026-11-07). Die Build-Nummer
hinter dem `+` vor jeder weitergegebenen APK um eins erhöhen — Android
installiert keine APK mit kleinerer Build-Nummer über eine vorhandene.

Debug- und Release-APK haben verschiedene Signaturen: Eine installierte
Debug-App muss vor der Release-App deinstalliert werden (lokale
Offline-Daten vorher per Backup sichern).

## Referenz und Lizenz

[RechnungsFee](https://github.com/nicolettas-muggelbude/RechnungsFee)
(AGPL-3.0) diente ausschließlich als **fachliche/gestalterische**
Referenz für Dokumentfluss, optionale Module und Layoutmuster. Es wurde
zu keinem Zeitpunkt Code, eine Vorlage, ein Text, ein Icon oder ein
anderes Asset daraus übernommen — der gesamte Code in diesem Repository
ist eigenständig entwickelt.

WerkkernERP selbst steht unter der [MIT-Lizenz](LICENSE).

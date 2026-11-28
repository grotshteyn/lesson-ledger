# Lesson Ledger – Screen-Katalog und UI-Regression

Stand: 2026-11-28. Basis: Quellcode auf main nach #162 (14c05d48daa505870bd5d8da050de455104b0872). Keine Browserabnahme dieses Katalogs. IDs stabil halten; neue Ansichten ergänzen, entfernte als retired kennzeichnen.

## Verbindliche UI-Regeln
- Hauptübersichten Stunden, Schüler, Rechnungen: gemeinsamer FAB, schwarz, weißes Plus, 56 × 56 px, fixed rechts unten oberhalb der Hauptnavigation.
- Unterseiten und Dialoge: gemeinsame actionBar, kein FAB. Ein einzelner Navigationsbutton weiß, volle Breite. Zwei Buttons gleich breit: links weiß Zurück/Abbrechen, rechts schwarz konkrete Aktion. Feste Höhe 48 px (auch bei zwei Textzeilen), Schriftgröße 16 px, Zeilenhöhe 18 px, Schriftgewicht 700, Radius 10 px, Rahmen 2 px. Text vertikal zentriert, keine dynamische Schriftverkleinerung. Deaktivierte Aktionen erkennbar.
- Action Bar im Inhaltsfluss direkt nach kurzem Inhalt; bei langem Inhalt sticky unten. Keine Überlagerung von Inhalt, Tastatur oder Safe Area.
- Hauptnavigation nur auf Hauptübersichten; Rückkehr zum passenden Ausgangskontext.
- Dialoge: Abbrechen ohne Änderung; explizite Bestätigung bei verbindlichen Aktionen; Fokus und Tastatur prüfen.
- Auth/Onboarding: bestehende Sondernavigation (Weiter, Bestätigen, Überspringen, Links) dokumentiert; nicht als vollständig auf actionBar migriert betrachten.
- Quellen: frontend/action-bar.js, frontend/action-bar.css, frontend/floating-action.js, frontend/confirmation.js, frontend/shell.js.

## Abnahme-Checkliste
Kästchen pro Testlauf neu kopieren; nicht als bereits bestanden verstehen. Pro ID prüfen: Erreichbarkeit, Layout, Beschriftung, Aktion, Zurück/Abbrechen, kurze/lange Inhalte, Fehlerzustände soweit relevant.

### A – Anmeldung (app.js)
- [ ] A01 Anmeldung mit E-Mail und Passwort (login)
- [ ] A02 Anmeldung per E-Mail-Code/Link (emailCodeLogin)
- [ ] A03 Postfach prüfen / sechsstelligen Code bestätigen (verify)
- [ ] A04 Konto erstellen (register)
- [ ] A05 Postfach prüfen nach Registrierung
- [ ] A06 Passwort festlegen oder zurücksetzen (passwordRecovery)
- [ ] A07 Postfach prüfen nach Passwort-Reset
- [ ] A08 Neues Passwort festlegen (choosePassword)

### O – Einrichtung (app.js, setup)
- [ ] O01 Rechnungsname
- [ ] O02 Postanschrift
- [ ] O03 Kontakt-E-Mail
- [ ] O04 Steuernummer
- [ ] O05 Umsatzsteuer
- [ ] O06 Bankverbindung
- [ ] O07 Zahlungsfrist
- [ ] O08 Stornoregel
- [ ] O09 Rechnungsnummerierung (neu beginnen / fortführen)
- [ ] O10 Zusammenfassung / Bestätigen
- [ ] O11 Varianten: Pflichtfeldfehler, optionale Angaben überspringen, Zurück/Weiter, Wiederaufnahme nach Reload

### L – Stunden (lessons/lessons.js)
- [ ] L01 Stundenübersicht: FAB, Wochen-/Monatsgruppen
- [ ] L02 Neue Stunde: Schüler auswählen, Abbrechen / Speichern
- [ ] L03 Neue Stunde aus Schülerdetail: Schüler vorausgewählt, Rückkehr zum Schüler
- [ ] L04 Nicht abgerechnete Stunde: bearbeiten, Verlauf, Abbrechen / Speichern
- [ ] L05 Abgerechnete Stunde: nur lesbar, Zurück volle Breite, Rechnung öffnen
- [ ] L06 Datum wählen: Kalenderdialog, Abbrechen volle Breite, Datum auswählen
- [ ] L07 Doppelte Stunde: Vergleich, Abbrechen / Zweite speichern
- [ ] L08 Inaktiver Schüler: Abbrechen / Trotzdem speichern
- [ ] L09 Stunde entfernen: Abbrechen / Entfernen
- [ ] L10 Varianten: Dauer/Preis, Status und Abrechnung, Kalender-Markierungen, Verlauf, leere Liste, Lade-/Fehlerzustand

### S – Schüler (students/students.js)
- [ ] S01 Schülerübersicht: FAB, Suche, aktive/pausierte/beendete Gruppen
- [ ] S02 Schüler hinzufügen: Abbrechen / Speichern
- [ ] S03 Doppelter Schüler: Abbrechen / Hinzufügen
- [ ] S04 Schülerdetail – Stunden: Zurück / Neue Stunde, kein FAB
- [ ] S05 Schülerdetail – Details: Zurück volle Breite, kein FAB
- [ ] S06 Grundlagen bearbeiten: Abbrechen / Speichern
- [ ] S07 Stunden und Preis bearbeiten: Abbrechen / Speichern, Gültigkeitsdatum
- [ ] S08 Zahlungspflichtige Person bearbeiten: Abbrechen / Speichern
- [ ] S09 Status ändern: Pausieren / Wieder starten / Beenden, Abbrechen / Speichern
- [ ] S10 Statusänderung bestätigen: Abbrechen / Speichern
- [ ] S11 Varianten: Einzelstunden/Monatspauschale, Schüler zahlt selbst, Pause bis, Verlauf, leere Suche, Lade-/Fehlerzustand

### I – Rechnungen (invoices/invoices.js)
- [ ] I01 Rechnungsübersicht: FAB, Suche, Monatsgruppen, Summen
- [ ] I02 Stornierte Rechnungen: eingeklappte/aufgeklappte Monatsgruppe, Suche nach beiden Nummern
- [ ] I03 Rechnungsentwurf: bereit / in Bearbeitung / fehlende Angaben, Zurück / Ausstellen & herunterladen (ggf. deaktiviert)
- [ ] I04 Ausgestellte Rechnung: Zurück / PDF herunterladen, Stornolink
- [ ] I05 Stornierte Rechnung: Original-PDF und Storno-PDF, Zurück; separate PDF-Aktionen noch nicht vollständig vereinheitlicht
- [ ] I06 Rechnungsauswahl: Abbrechen / Anzahl Rechnungen ausstellen
- [ ] I07 Warnung laufender Monat: Abbrechen / Fortfahren
- [ ] I08 Sammelausstellung bestätigen: Abbrechen / Ausstellen
- [ ] I09 Einzelausstellung bestätigen: Abbrechen / Ausstellen
- [ ] I10 Ergebnis der Ausstellung: Zurück / Alle herunterladen; Erfolg, Teilfehler, Fehler
- [ ] I11 Stornierung bestätigen: Abbrechen / Stornieren
- [ ] I12 Rechnungsbezogene Zahlungsinformationen bearbeiten: Abbrechen / Speichern
- [ ] I13 Rechnungsbezogene Kontaktinformationen bearbeiten: Abbrechen / Speichern
- [ ] I14 Rechnungsbezogene zahlungspflichtige Person bearbeiten: Abbrechen / Speichern
- [ ] I15 Ungeklärte Ausstellung: Hinweis, Ausstellung wiederherstellen, Retry ohne doppelte Rechnung
- [ ] I16 Varianten: keine ausstellbaren Rechnungen, fehlende Angaben, PDF-Fehler, Laden, leere Suche, Storno und erneute Abrechnung
- [ ] I17 Rückkehr zur abgerechneten Stunde nach Öffnen der Rechnung aus L05

### E – Einstellungen (app.js, frontend/settings-sections.js)
- [ ] E01 Einstellungen: Konto, Kontaktinformationen, Zahlungsinformationen; Zurück volle Breite
- [ ] E02 Konto bearbeiten: E-Mail/Passwort, Abbrechen / Speichern
- [ ] E03 Kontaktinformationen bearbeiten: Abbrechen / Speichern
- [ ] E04 Zahlungsinformationen bearbeiten: Abbrechen / Speichern
- [ ] E05 Rechnungsnummerierung: editierbar / gesperrt / nicht verfügbar
- [ ] E06 Abmelden (lokal)
- [ ] E07 Überall abmelden
- [ ] E08 Varianten: Validierung, Speichern/Abbrechen, Reload, E-Mail-Bestätigungshinweis

### X – Querschnittstests
- [ ] X01 Android, iOS, Desktop: schmal/breit, Hoch-/Querformat
- [ ] X02 Kurzer Inhalt: Action Bar direkt nach Inhalt; ein- und zweizeilige Buttons exakt 48 px hoch, Schrift 16 px, kein Textüberlauf
- [ ] X03 Langer Inhalt: Action Bar haftet unten, letzter Inhalt erreichbar
- [ ] X04 FAB: feste Position beim Scrollen, gleiche Geometrie in allen drei Übersichten
- [ ] X05 Bildschirmtastatur: Eingaben und Aktionen erreichbar
- [ ] X06 Safe Area, keine Überlagerungen, keine horizontale Scrollleiste
- [ ] X07 Navigation, Icons, Fokus, Tastatur, Escape in Bestätigungen
- [ ] X08 Deaktivierte Aktionen, Mehrfachklicks, Lade-/Fehlerzustände
- [ ] X09 Abbrechen verwirft Änderungen, Speichern persistiert, Rückkehr korrekt
- [ ] X10 Cache-Versionen, Reload, Deployment-Version prüfen

## Separat: Demo und Legacy
Nicht Teil der regulären Live-Abnahme ohne Nachweis der Erreichbarkeit. Nicht stillschweigend löschen.
- D01 Demo-Rechnungsergebnis (demoResults)
- D02 Demo-Stornierung (demoCancelled)
- D03 Fixture-Rechnungsübersicht und Demo-Varianten (fixtureInvoiceAdapter)
- G01 Altes Dashboard (legacyHome)
- G02 Alte Stundenübersicht (allLessonsPage)
- G03 Alte Schülerübersicht und Anlage (studentsPage, studentForm)
- G04 Alte Schülerdetails und Verlauf (studentPage, loadLessonHistory)
- G05 Alte Änderungs-/Statusdialoge (studentChangeForm, studentStatusForm)
- G06 Alte Stundenanlage und Details (quickLogLesson, logLessonSheet, lessonDetails)
- G07 Alte Speicherbestätigung mit Rückgängig/Fertig sowie native confirm/alert-Dialoge in app.js

## Testprotokoll
Datum / Commit / Deployment / Gerät und Browser / getestete IDs / bestanden / fehlgeschlagen / nicht getestet / Issue-Link. Keine Abnahme allein aufgrund von Syntaxprüfung. Für produktive Rechnungsaktionen Testkonto verwenden.

## Pflege
Bei jeder neuen Seite, jedem Dialog oder geänderten Navigationspfad diesen Katalog aktualisieren. Bei globalen Komponentenänderungen alle betroffenen IDs und X-Tests erneut prüfen. Nicht implementierte Roadmap-Funktionen gehören erst nach Implementierung in den aktiven Katalog.

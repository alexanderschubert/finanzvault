# FinanzVault: Funktionsumfang

Eigenständige Finanz-App für den Mac. Name, Icon, Texte und Layout sind eigene.

## Version 0.1
- Konten, Umsätze, Suche, Filter, Notizen, Tags, Erledigt-Markierung
- Über den Umsätzen: Kontostand, IBAN, Verlauf je Monat oder Tag, Filter für Zeitraum, Status, Betrag und Kategorie, Tagessaldo
- CSV-Import mit Vorschau, Dublettenerkennung und "Vorzeichen umkehren"; CSV-Export
- Import aus MoneyMoney, Outbank, Banking4, StarMoney und Finanzguru sowie MT940, camt, OFX, QIF und Excel: mehrere Dateien und Konten auf einmal, Kategorien, Tags, Umbuchungen, Kontostand für neue Konten
- Seitenleiste mit verschiebbaren Konten und Kategoriebaum
- Kategorien mit einer Ebene Unterkategorien, Stichwortregeln und Monatsbudget
- Umsätze ohne Kategorie nach Empfänger zuordnen, mit Vorschlägen und Stichwort für neue Umsätze
- Umbuchungen zwischen eigenen Konten erkennen
- Wiederkehrende Buchungen, die sich am Termin selbst buchen; die Zahlung der Bank ersetzt die gebuchte
- Monatsplan mit Gruppen, Rhythmus und Zahlungstag: freier Betrag, Zahlungstage, bezahlte Posten werden an den Umsätzen erkannt; Kreditraten erscheinen von selbst
- Kredite mit Tilgungsplan und Sondertilgungen
- Kreditkarten mit Limit, Abrechnungszeitraum und Abbuchung
- Übersicht, Verlauf und Monatsbericht mit Vergleich zum üblichen Monat
- Verschlüsselte Datenbank mit Passwort, Sperre, Sicherung und Wiederherstellung
- Entsperren mit Touch ID oder PIN, gebunden an die Secure Enclave dieses Macs; die Touch-ID-Abfrage führt mit „Passwort verwenden“ direkt zum Passwortfeld
- Übernahme aus FinanzView (JSON-Backup): Konten, Buchungen, Kategorien, Regeln, Budgets, Monatsplan, Kredite; mit Vorschau, wiederholbar ohne Dubletten
- Optik wie in FinanzView: Farbflächen, Bankkarten mit Bank-Kachel (zwei Buchstaben auf Farbe, keine Logos), Ringdiagramme, Monatsbalken, Restschuldverlauf

- Konten in der Übersicht ein- und ausklappen oder in den Einstellungen (Darstellung) abschalten
- Umsätze drucken oder als PDF sichern: gezeigte Liste oder Auswahl, mit Monatssummen und Gesamtsumme
- Widgets für Mac, iPad und iPhone (Vermögen und Konten, dieser Monat, letzte Umsätze), nur nach Erlaubnis in den Einstellungen
- Regeln: eigener Name (sonst ein Vorschlag aus den Bedingungen); Bedingungen zu Name, Zweck, Betrag, Art und Konto ordnen neue Umsätze einer Kategorie zu; Reihenfolge, Treffer-Vorschau, Regel aus einem Umsatz, auf vorhandene anwenden
- Monatsplan als Tabelle: geplant, bezahlt, offen je Gruppe und Posten, mit Summe
- Kontogruppen in der Leiste (z. B. Sparbücher, Kreditkarten) mit Summe; anlegen, umbenennen, verschieben, auflösen
- Kategorien löschen (Seite Kategorien), in der Leiste nur ausblenden und wieder zeigen
- Kategorien in der Leiste verschieben: ziehen oder Rechtsklick, auch mehrere markierte (⌘, ⇧), in Gruppen hinein und heraus, mit Widerrufen
- Logo, Name und Sperrknopf unten in der Leiste (iPhone: unter „Mehr“)
- Kategorien und Gruppen in der Leiste anlegen
- Budget pro Monat oder als Gesamtsumme (auf Wunsch ab einem Datum); in der Leiste gesamt, bezahlt und Rest
- Kredit im Hauptfenster: Restschuld und Gesamtkosten, Rechner für höhere Raten (ändert nichts), Bearbeiten auf Knopfdruck mit Vorschau, Sondertilgungen, Tilgungsplan nach Jahren
- Startbildschirm mit Logo und Namen
- iPhone und iPad: alle Seiten, Face ID, automatische Sperre, verdeckte Beträge im App-Umschalter
- Abgleich zwischen Mac, iPhone und iPad über eine verschlüsselte Datei in iCloud Drive
- Einstellungen > Bankabruf: Zugang, eigene FinTS-Bankenliste laden, Banksuche füllt Bankleitzahl und Adresse
- Abruf manuell oder nach jedem Start; ohne Neues schließt sich das Fenster von selbst
- Vorgemerkte Umsätze aus dem Bankabruf: eigener Abschnitt über den Umsätzen, zählen in keiner Summe, jeder Abruf ersetzt sie
- Kontoauszüge auf iPhone und iPad: eigene Seite, PDFs über „Teilen“ annehmen (auch bei gesperrter App), verschlüsselter Abgleich über den Ordner „Kontoauszüge“ in iCloud Drive; am Mac auch „Öffnen mit“ und Dock
- iPhone und iPad wählen für den Abgleich den Ordner statt einer Datei, mit Hinweis auf jeder Seite, solange nichts ankommt
- Kontoauszüge am Mac: eigene Seite mit Liste und PDF-Ansicht, neue Auszüge im Download-Ordner erkennen und mit einem Klick übernehmen, Abruf per FinTS (HKEKP, HKEKA) mit Empfangsbestätigung erst nach dem Speichern, PDFs hinzufügen, exportieren, drucken, an Paperless-ngx senden; in der Sicherung enthalten
- Bankabruf per FinTS am Mac, nur lesend: Zugang im Schlüsselbund, Freigabe per pushTAN, Konten zuordnen, Vorschau mit Vergleich der Kontostände, ohne Dubletten; Kreditkarten der Bank (DKKKU, HKKKU), wenn sie das anbietet
- SEPA-Überweisung am Mac: Empfängerprüfung der Bank, Freigabe per pushTAN, Schutz vor doppeltem Senden, unklare Ausgänge werden gemerkt
- Echtzeitüberweisung, Terminüberweisung und neue Daueraufträge am Mac, nur was die Bank für das Konto anbietet; Fenster wie ein Überweisungsträger
- Seitenleiste in vier Gruppen
- Sechs Symbol-Pakete (Einstellungen > Darstellung) und 60 Symbole für Kategorien
- Kontoauszüge als Galerie mit Vorschau und Filtern, Abruf je Konto einstellbar (Webseite, FinTS, Downloads) mit Erinnerung
- Blauer Punkt an neuen Kontoauszügen, bis sie auf einem Gerät geöffnet wurden
- Webseite der Bank im eigenen Fenster: selbst anmelden, PDFs landen verschlüsselt im richtigen Konto, Umsatzdateien im Import, „Alles holen“ findet neue Auszüge und Umsätze selbst
- Bereich „Zahlungen“ am Mac: Ausgangskorb, Geplant (Daueraufträge und Termine der Bank), Vorlagen
- Grünes Häkchen, rotes X oder oranges Ausrufezeichen nach dem Überweisen

## Später
- Aus FinanzView: Empfänger-Verwaltung
- Bestehende Daueraufträge und Termine anzeigen, ändern, löschen

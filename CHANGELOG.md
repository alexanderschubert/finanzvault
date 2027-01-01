# Änderungen

## 6.1.1 (01.01.2027)

Alles, was seit 4.5.1 dazugekommen ist:

**Konten und Abruf**

- Abrufweg je Konto: FinTS oder PSD2, wählbar unter „Konto bearbeiten“ und gültig auf allen Geräten. Derselbe Umsatz aus beiden Wegen kommt nicht doppelt
- „Abrufen“ holt alle Konten nacheinander auf dem richtigen Weg
- Einstellungen: „Aktualisierung“ zeigt alle Konten an einem Ort, mit Abrufweg, letztem Abruf und Knopf zum Aktualisieren
- Zugänge für FinTS und PSD2 lassen sich verschlüsselt auf alle eigenen Geräte übertragen. Die anderen Geräte fragen einmal nach
- Neues Fenster „Konto hinzufügen“: IBAN oder Bankleitzahl eingeben oder einen anderen Anbieter wählen
- PayPal: Jeder Abruf liest auch das aktuelle Guthaben. „Alles holen“ geht immer bis zur ganzen Umsatzliste

**PAYBACK**

- PAYBACK als eigenes Konto: Punktestand und Punkte-Umsätze, getrennt vom Geld
- Du meldest dich einmal selbst an, danach liest die Mac-App die Punkte auf Wunsch einmal am Tag, solange die Anmeldung besteht

**Kontoauszüge**

- Sparkassen: Die Mac-App holt Kontoauszüge und Mitteilungen auf Wunsch selbst aus dem elektronischen Postfach. Anmeldename und PIN liegen nur im Schlüsselbund, eine abgelehnte PIN wird nicht noch einmal gesendet
- Mitteilungen der Bank stehen bei jedem Konto getrennt von den Kontoauszügen
- Meldet die Bank ein Konto als nicht freigeschaltet, lässt sich der Auszug trotzdem direkt anfragen
- Einstellungen für Kontoauszüge: alle Konten in einer Liste

**Aussehen und Bedienung**

- Sprache wählbar: Deutsch oder Englisch, unter „Einstellungen > Allgemein“. Ohne Auswahl gilt die Sprache des Geräts
- Neue Seitenleiste auf Mac und iPad mit Kacheln in drei Größen und allen Konten nach Bank. Die frühere Liste gibt es weiter unter „Darstellung“
- Am Mac lässt sich jedes Konto an jede Stelle ziehen, auch in eine andere Bank oder Gruppe
- Obere Leiste neu geordnet: nur Knöpfe, die auf der offenen Seite etwas tun, mit eigenen Symbolen
- Jeder Monat zeigt den Übertrag aus dem Vormonat, ein Minus auf dem Girokonto als Dispo, und den Stand am Monatsende
- Eigene Logos: Für jede Bank lässt sich ein eigenes Bild wählen. Es liegt nur in der eigenen Datenbank

## 4.5.1 (28.12.2026)

- Kredite: Anzahl der bezahlten Raten, gezahlte Summe und Restschuld passen immer zusammen, offene Raten zählen nicht als getilgt
- Kredite zeigen, wie viel von den gezahlten Raten Tilgung und wie viel Zinsen sind
- Der Kontostand kommt immer von der Bank: Jeder Abruf übernimmt ihn, fehlende oder doppelte Umsätze verschieben ihn nicht mehr
- Auch bei American Express übernimmt „Alles holen“ den Kontostand, wenn die Seite ihn zeigt. Sonst lässt er sich beim Konto eintragen
- Eindeutige Umbuchungen zwischen eigenen Konten und bezahlte Kartenabrechnungen werden von selbst erkannt
- Kreditkarten zeigen den Stand der Bank und erkennen Abrechnungstag, Abbuchungstag und bezahlte Abrechnungen aus den Umsätzen

## 4.4 (27.12.2026)

- Die Mac-App sucht auf Wunsch täglich nach neuen Versionen und installiert sie selbst
- FinanzVault steht jetzt unter der GPLv3 statt der MIT-Lizenz

## 4.3 (27.12.2026)

Erste öffentliche Version.

- PayPal und American Express auch am iPhone und iPad über die Webseite abrufen
- Bankzugänge (FinTS und PSD2) auf Wunsch verschlüsselt auf die anderen Geräte übernehmen, ohne PIN
- Paperless-Zugang mit eigenem Schalter abgleichen
- Verträge und Abos aus den Umsätzen erkennen, mit Laufzeit, Kündigungsfrist und eigenen Arten
- Kontostände in der Menüleiste des Macs
- Kleinkredite und Ratenkäufe mit Zahlungsplan

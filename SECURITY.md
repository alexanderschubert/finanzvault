# Sicherheit

## Eine Lücke melden

Bitte melde Sicherheitslücken **nicht** als öffentliches Issue, sondern vertraulich: [Lücke melden](https://github.com/alexanderschubert/finanzvault/security/advisories/new). FinanzVault ist ein privates Projekt, eine feste Antwortzeit kann ich nicht versprechen.

Schick nie echte PINs, Kontodaten, Schlüssel oder deine Datenbank mit.

Unterstützt wird immer nur die neueste Version.

## So schützt FinanzVault deine Daten

- **Datenbank:** AES-256-GCM mit einem zufälligen Schlüssel. Dein Passwort schützt ihn (PBKDF2-HMAC-SHA256, 600.000 Runden). Das Passwort wird nirgends gespeichert und lässt sich nicht zurücksetzen.
- **Touch ID, Face ID und PIN der App:** an die Secure Enclave des Geräts gebunden.
- **Bankzugänge:** im Schlüsselbund, nicht in der Datenbank und nicht in Sicherungen.
- **Abgleich:** nur verschlüsselte Dateien in deinem iCloud Drive. Bankzugänge und der Paperless-Zugang gehen nur mit, wenn du es einschaltest, und nie mit Bank-PIN.
- **Überweisungen:** nur nach deiner Bestätigung und mit der Freigabe deiner Bank. Ist unklar, ob ein Auftrag ankam, wird er nicht von selbst wiederholt.
- **Keine Telemetrie:** Es gibt keinen Server und keine Statistik. Netzverbindungen gehen nur zu deiner Bank, zu den Diensten, die du selbst einrichtest, und zu GitHub, wenn du die Suche nach Updates erlaubst.
- **Updates:** Die App installiert nur eine Version mit passender Prüfsumme, der Signatur desselben Entwicklers und der Bestätigung von Apple.

## Was FinanzVault nicht kann

- Ein kompromittiertes Gerät schützen: Wer dein entsperrtes Gerät steuert, sieht auch deine Daten.
- Exportierte CSV- und PDF-Dateien schützen: Sie sind nicht verschlüsselt.
- Werte in Widgets verstecken: Sie sind auch bei gesperrter App sichtbar und deshalb von Haus aus ausgeschaltet.
- Eine unabhängige Prüfung durch Fachleute hat es bisher nicht gegeben.

## Download prüfen

Die Mac-App ist mit einer Developer ID signiert und von Apple notarisiert. Zu jedem Release gibt es eine Prüfsumme:

```bash
shasum -a 256 ~/Downloads/FinanzVault.dmg
```

Das Ergebnis muss mit `SHA256SUMS.txt` im Release übereinstimmen.

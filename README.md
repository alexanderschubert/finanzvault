<div align="center">

<img src="website/img/icon.png" width="112" alt="FinanzVault Logo">

# FinanzVault

**Alle Konten in einer App, die nur du öffnen kannst.**

Native App für Mac, iPhone und iPad: Umsätze, Monatsplan, Kredite, Verträge und Kontoauszüge.<br>
Verschlüsselt auf deinen Geräten, ohne Server, ohne Benutzerkonto, ohne Abo.

[![Tests](https://github.com/alexanderschubert/finanzvault/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/alexanderschubert/finanzvault/actions/workflows/tests.yml)
[![Lizenz: MIT](https://img.shields.io/badge/Lizenz-MIT-green.svg)](LICENSE)

**[Zur Webseite](https://alexanderschubert.github.io/finanzvault/)**

</div>

![Übersicht mit Beispieldaten](website/img/uebersicht.jpg)

<sub>Alle Konten und Beträge in den Bildern sind Beispieldaten.</sub>

## Du brauchst eigene Zugänge

FinanzVault ist ein privates Open-Source-Projekt. Es gibt keinen gemeinsamen Zugang zu Banken. Wer Umsätze abrufen will, registriert seine Zugänge selbst:

| Weg | Was du brauchst |
| --- | --- |
| **FinTS** (Sparkassen und viele Banken) | eine eigene FinTS-Registrierungsnummer der Deutschen Kreditwirtschaft ([fints.org](https://www.fints.org)) und deine Zugangsdaten zum Online-Banking |
| **PSD2** (weitere Banken) | eine eigene Anwendung bei [Enable Banking](https://enablebanking.com) mit ID und Schlüssel (.pem) |
| **PayPal, American Express** | nur deine Anmeldung auf der Webseite, die sich in der App öffnet |
| **Ohne Zugang** | Import per Datei (CSV, Excel, camt, MT940, OFX, QIF) oder Eingabe von Hand |

Trage Registrierungsnummern, Schlüssel und Zugangsdaten nur in der App ein, nie in den Quellcode oder in ein Issue.

## Funktionen

- **Umsätze:** Suche, Filter, Kategorien mit Unterkategorien, Regeln, Tags, Notizen, Umbuchungen, vorgemerkte Umsätze
- **Planen:** Monatsplan, Budgets, wiederkehrende Buchungen, Auswertung
- **Kredite und Ratenkäufe:** Tilgungsplan, Restschuld, Rechner, Abgleich mit den Buchungen
- **Verträge und Abos:** aus den Umsätzen erkannt, mit Laufzeit und Kündigungsfrist
- **Überweisungen** per FinTS: normal, Echtzeit, Termin, Dauerauftrag, mit Prüfung des Empfängers
- **Kontoauszüge** verschlüsselt ablegen und an das eigene Paperless-ngx senden
- **Abgleich** zwischen Mac, iPhone und iPad über das eigene iCloud Drive
- **Widgets** und Kontostände in der Menüleiste

## Sicherheit

- Die Datenbank ist mit AES-256-GCM verschlüsselt. Der Schlüssel wird mit deinem Passwort geschützt (PBKDF2, 600.000 Runden). Ein vergessenes Passwort lässt sich nicht zurücksetzen.
- Entsperren mit Touch ID, Face ID oder PIN ist an die Secure Enclave des Geräts gebunden.
- Bankzugänge liegen im Schlüsselbund. Sie werden nur abgeglichen, wenn du es einschaltest, und nie mit PIN.
- Der Abruf liest nur. Eine Überweisung geht nur nach deiner Bestätigung und mit der Freigabe deiner Bank raus. Ist unklar, ob sie ankam, wird sie nicht von selbst noch einmal gesendet.

**Stand der Erprobung:** Die automatischen Prüfungen laufen gegen eine nachgebaute Bank und nachgebaute Webseiten. PSD2 wurde noch nicht mit dem echten Dienst erprobt. Die Nutzung geschieht auf eigene Verantwortung, siehe [LICENSE](LICENSE).

## Selbst bauen

Du brauchst einen Mac mit macOS 26 und Xcode 26 oder neuer.

```bash
git clone https://github.com/alexanderschubert/finanzvault.git
cd finanzvault
./build.sh --open
```

Das baut die Mac-App und legt sie in `~/Applications`. Signiert wird mit deinem Apple-Entwicklerzertifikat oder, falls keines da ist, nur für deinen Mac.

Für Widgets, iPhone und iPad brauchst du ein Apple-Entwicklerkonto und für iPhone und iPad zusätzlich [XcodeGen](https://github.com/yonaskolb/XcodeGen). Kopiere die Vorlage und trage deine eigene Team-ID und Kennung ein:

```bash
cp local.env.example local.env
```

`local.env` bleibt auf deinem Mac. `ios/build.sh` baut für den Simulator, `ios/export-ipa.sh` eine IPA für deine registrierten Geräte, `tools/export-mac.sh` eine von Apple geprüfte DMG für den Mac.

## Prüfen

```bash
swift test --scratch-path ~/Library/Developer/FinanzVault/test-build   # Regeln und Datenlogik
tools/selftest.sh                                                      # die gebaute Mac-App mit Beispieldaten
```

Teste nie mit falschen PINs gegen eine echte Bank, das kann deinen Zugang sperren. Für Tests gibt es die Übungsbank `PracticeBank`.

## Aufbau

| Ordner | Inhalt |
| --- | --- |
| `Sources/FinanzVault` | die App für alle Geräte (SwiftUI) |
| `Sources/FinanzVaultKit` | Verschlüsselung, FinTS, Import und Rechenregeln, ohne Oberfläche |
| `Sources/FinanzVaultWidget` | Widgets |
| `ios` | Projekt für iPhone und iPad |
| `tools` | Skripte zum Prüfen und Verpacken |
| `website` | die Webseite |

Entwickelt wird auf `dev`, `main` ist der freigegebene Stand. Pull Requests bitte nach `dev`.

## Lizenz

[MIT](LICENSE). Fremde Bestandteile stehen in [THIRD_PARTY.md](THIRD_PARTY.md).

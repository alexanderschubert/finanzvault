<div align="center">

<img src="website/img/icon.png" width="112" alt="FinanzVault Logo">

# FinanzVault

[![Aktuelle Version](https://img.shields.io/github/v/release/alexanderschubert/finanzvault?style=for-the-badge&label=Aktuelle%20Version&color=0b7155)](https://github.com/alexanderschubert/finanzvault/releases/latest)

**Alle Konten in einer App, die nur du öffnen kannst.**

Native App für Mac, iPhone und iPad: Umsätze, Monatsplan, Kredite, Verträge und Kontoauszüge.<br>
Verschlüsselt auf deinen Geräten, ohne Server, ohne Benutzerkonto, ohne Abo.

[![Tests](https://github.com/alexanderschubert/finanzvault/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/alexanderschubert/finanzvault/actions/workflows/tests.yml)
[![Lizenz: GPLv3](https://img.shields.io/badge/Lizenz-GPLv3-0b7155.svg)](LICENSE)

### [⬇︎ Für Mac laden](https://github.com/alexanderschubert/finanzvault/releases/latest/download/FinanzVault.dmg)

Von Apple notarisiert · Apple-Chip und Intel · ab macOS 26

[Webseite](https://alexanderschubert.github.io/finanzvault/) · [Installation](#installation) · [Bank verbinden](docs/bank-verbinden.md) · [Funktionen](#funktionen) · [Sicherheit](SECURITY.md) · [Selbst bauen](#selbst-bauen) · [Rechtliches](#rechtlicher-hinweis)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="website/img/uebersicht-dunkel.jpg">
  <img src="website/img/uebersicht.jpg" alt="Übersicht mit Gesamtvermögen, Einnahmen, Ausgaben und Budgets">
</picture>

<sub>Alle Konten und Beträge in den Bildern sind Beispieldaten.</sub>

## Installation

| Gerät | Voraussetzung | So geht es |
| --- | --- | --- |
| **Mac** | macOS 26 | [FinanzVault.dmg](https://github.com/alexanderschubert/finanzvault/releases/latest/download/FinanzVault.dmg) öffnen und die App in „Programme“ ziehen |
| **iPhone, iPad** | iOS 26, iPadOS 26 | [selbst bauen](#selbst-bauen), dafür brauchst du ein eigenes Apple-Entwicklerkonto |

Beim ersten Start legst du ein Passwort fest. Vergisst du es, lassen sich die Daten nicht mehr öffnen.

Ab Version 4.4 findet und installiert die Mac-App neue Versionen selbst, wenn du es erlaubst (Menü „FinanzVault“ > „Nach Updates suchen …“). Alle Versionen stehen unter [Releases](https://github.com/alexanderschubert/finanzvault/releases), was sich ändert, steht in [CHANGELOG.md](CHANGELOG.md).

## Du brauchst eigene Zugänge

FinanzVault ist ein privates Open-Source-Projekt. Es gibt keinen gemeinsamen Zugang zu Banken. Wer Umsätze abrufen will, registriert seine Zugänge selbst:

| Weg | Was du brauchst |
| --- | --- |
| **FinTS** (Sparkassen und viele Banken) | eine eigene FinTS-Registrierungsnummer der Deutschen Kreditwirtschaft ([fints.org](https://www.fints.org)) und deine Zugangsdaten zum Online-Banking |
| **PSD2** (weitere Banken) | eine eigene Anwendung bei [Enable Banking](https://enablebanking.com) mit ID und Schlüssel (.pem) |
| **PayPal, American Express, PAYBACK** | nur deine Anmeldung auf der Webseite, die sich in der App öffnet |
| **Ohne Zugang** | Import per Datei (CSV, Excel, camt, MT940, OFX, QIF) oder Eingabe von Hand |

Schritt für Schritt steht es in **[Bank verbinden](docs/bank-verbinden.md)**.

Trage Registrierungsnummern, Schlüssel und Zugangsdaten nur in der App ein, nie in den Quellcode oder in ein Issue.

## Funktionen

- **Umsätze:** Suche, Filter, Kategorien mit Unterkategorien, Regeln, Tags, Notizen, Umbuchungen, vorgemerkte Umsätze
- **Planen:** Monatsplan, Budgets, wiederkehrende Buchungen, Auswertung
- **Kredite und Ratenkäufe:** Tilgungsplan, Restschuld, Rechner, Abgleich mit den Buchungen
- **Verträge und Abos:** aus den Umsätzen erkannt, mit Laufzeit und Kündigungsfrist
- **Überweisungen** per FinTS: normal, Echtzeit, Termin, Dauerauftrag, mit Prüfung des Empfängers
- **Kontoauszüge** verschlüsselt ablegen und an das eigene Paperless-ngx senden
- **Mitteilungen und Auszüge** aus dem elektronischen Postfach der Sparkassen (Mac)
- **PAYBACK:** Punktestand und Punkte-Umsätze neben deinen Konten
- **Deutsch oder Englisch**, wählbar in den Einstellungen
- **Abgleich** zwischen Mac, iPhone und iPad über das eigene iCloud Drive
- **Widgets** und Kontostände in der Menüleiste

<table>
<tr><td width="50%"><img src="website/img/umsaetze.jpg" alt="Umsatzliste mit Kategorien und Tagessaldo"></td><td width="50%"><img src="website/img/monatsplan.jpg" alt="Monatsplan mit geplanten, bezahlten und offenen Beträgen"><br><img src="website/img/vertraege.jpg" alt="Erkannte Verträge"></td></tr>
</table>

<p align="center">
<img src="website/img/iphone-uebersicht.jpg" width="24%" alt="Übersicht auf dem iPhone">
<img src="website/img/iphone-umsaetze.jpg" width="24%" alt="Umsätze auf dem iPhone">
<img src="website/img/iphone-plan.jpg" width="24%" alt="Monatsplan auf dem iPhone">
</p>

## Sicherheit

- Die Datenbank ist mit AES-256-GCM verschlüsselt. Der Schlüssel wird mit deinem Passwort geschützt (PBKDF2, 600.000 Runden). Ein vergessenes Passwort lässt sich nicht zurücksetzen.
- Entsperren mit Touch ID, Face ID oder PIN ist an die Secure Enclave des Geräts gebunden.
- Bankzugänge liegen im Schlüsselbund. Sie werden nur abgeglichen, wenn du es einschaltest, und nie mit PIN.
- Der Abruf liest nur. Eine Überweisung geht nur nach deiner Bestätigung und mit der Freigabe deiner Bank raus. Ist unklar, ob sie ankam, wird sie nicht von selbst noch einmal gesendet.

**Stand der Erprobung:** Die automatischen Prüfungen laufen gegen eine nachgebaute Bank und nachgebaute Webseiten. PSD2, PAYBACK und das elektronische Postfach der Sparkassen sind bisher kaum im echten Betrieb erprobt. Die Nutzung geschieht auf eigene Verantwortung, siehe [LICENSE](LICENSE). Mehr dazu und der Weg, eine Lücke vertraulich zu melden, steht in [SECURITY.md](SECURITY.md).

## Selbst bauen

Du brauchst einen Mac mit macOS 26 und Xcode 26 oder neuer.

```bash
git clone https://github.com/alexanderschubert/finanzvault.git
cd finanzvault
./build.sh --open
```

Das baut die Mac-App als „FinanzVault Dev“ und legt sie in `~/Applications`. Sie hat eine eigene Datenbank und stört eine geladene FinanzVault-App nicht. Signiert wird mit deinem Apple-Entwicklerzertifikat oder, falls keines da ist, nur für deinen Mac.

Für Widgets, iPhone und iPad brauchst du ein Apple-Entwicklerkonto und für iPhone und iPad zusätzlich [XcodeGen](https://github.com/yonaskolb/XcodeGen). Kopiere die Vorlage und trage deine eigene Team-ID und Kennung ein:

```bash
cp local.env.example local.env
```

`local.env` bleibt auf deinem Mac. `ios/build.sh` baut für den Simulator, `ios/export-ipa.sh` eine IPA für deine registrierten Geräte, `tools/export-mac.sh` eine von Apple notarisierte DMG für den Mac.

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

Entwickelt wird auf `dev`, `main` ist der freigegebene Stand, siehe [Entwicklung und Veröffentlichung](docs/ENTWICKLUNG.md). Wie du mitmachst, steht in [CONTRIBUTING.md](CONTRIBUTING.md).

## Rechtlicher Hinweis

FinanzVault ist ein privates, kostenloses Werkzeug für die eigenen Konten. Es ist weder ein Zahlungsauslösedienst noch ein Kontoinformationsdienst nach dem Zahlungsdiensteaufsichtsgesetz (ZAG) und der Richtlinie (EU) 2015/2366 (PSD2) und wird auch nicht als solcher angeboten.

- **Deine Geräte, deine Zugänge:** Die App läuft nur bei dir und nutzt deine eigenen Zugangsdaten, deine FinTS-Registrierungsnummer und deine PSD2-Anwendung. Ich betreibe keinen Server und bekomme keine Konto-, Umsatz- oder Zugangsdaten.
- **Wohin Daten gehen:** Bei FinTS spricht dein Gerät direkt mit deiner Bank, bei PayPal, American Express und PAYBACK mit deren Webseite. Bei PSD2 läuft der Abruf über den Dienst Enable Banking, mit dem du selbst den Zugang einrichtest. Der Abgleich nutzt nur dein eigenes iCloud Drive, die Dateien darin sind verschlüsselt.
- **Überweisungen:** Prüfe Empfänger, IBAN und Betrag vor jeder Freigabe selbst. Verbindlich ist immer, was deine Bank anzeigt und ausführt.
- **Webseiten auslesen:** Der Abruf von PayPal, American Express, PAYBACK und Bankportalen ist keine offizielle Schnittstelle. Er kann jederzeit ausfallen und gegen Nutzungsbedingungen des Anbieters verstoßen. Prüfe das, bevor du ihn nutzt.
- **Nur für dich:** Wer FinanzVault für fremde Konten oder als Dienst für andere betreibt, braucht dafür möglicherweise eine Erlaubnis der BaFin. Dafür ist die App nicht gedacht.
- **Keine Beratung:** Auswertungen, Kreditrechner und Kündigungsfristen sind Rechenhilfen ohne Gewähr und ersetzen keine Finanz-, Steuer- oder Rechtsberatung.
- **Keine Gewährleistung:** Du nutzt FinanzVault auf eigene Verantwortung, im Umfang der [GPLv3](LICENSE).
- **Marken** gehören ihren Inhabern und stehen hier nur zur Beschreibung, siehe [THIRD_PARTY.md](THIRD_PARTY.md).

## Lizenz

Copyright © 2026–2027 Alexander Schubert. FinanzVault ist freie Software unter der [GNU General Public License, Version 3](LICENSE) (GPLv3): Du darfst sie nutzen, ändern und weitergeben. Gibst du sie oder eine geänderte Fassung weiter, muss der Quellcode unter derselben Lizenz dabei sein. Es gibt keine Gewährleistung.

Version 4.3 und der Quellcode dazu sind noch unter der MIT-Lizenz erschienen. Fremde Bestandteile stehen in [THIRD_PARTY.md](THIRD_PARTY.md).

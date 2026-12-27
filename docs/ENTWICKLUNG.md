# Entwicklung und Veröffentlichung

Aus demselben Quellcode entstehen zwei getrennte Mac-Apps, die nebeneinander laufen können:

| | FinanzVault Dev | FinanzVault |
| --- | --- | --- |
| Wofür | entwickeln und ausprobieren | die freigegebene Version für alle |
| Gebaut mit | `./build.sh` | `tools/release.sh` |
| Zweig | `feature/…` und `dev` | nur `main` |
| Liegt in | `~/Applications` | „Programme“, von GitHub geladen |
| Kennung | `FV_ID` mit `.dev` | `FV_ID` |
| Datenbank | `Application Support/FinanzVault Dev` | `Application Support/FinanzVault` |
| iCloud Drive | Ordner `FinanzVault Dev` | Ordner `FinanzVault` |
| Bankzugänge, Einstellungen | eigene | eigene |
| Updates | nie von selbst | findet neue Versionen auf GitHub |
| Erkennbar an | „DEV“ am Symbol im Dock | |

Willst du in „FinanzVault Dev“ mit deinen Daten arbeiten, speichere in FinanzVault eine Sicherung und stelle sie dort wieder her. Zurück geht nichts von selbst.

## Ordner

- **Dieser Ordner** ist zum Entwickeln, mit `dev` und den Zweigen dafür.
- **`GitHub-Version`** daneben zeigt immer den freigegebenen Stand von `main`. `tools/release.sh` legt ihn an und baut nur dort. Die fertige DMG mit Prüfsumme und Text liegt in `GitHub-Version/Fertig`. Dort wird nichts bearbeitet.

## Ablauf

1. Zweig von `dev`, Pull Request nach `dev`. Die Tests müssen bestehen.
2. Vor einer Veröffentlichung: Version in `Info.plist.in`, `ios/project.yml` und `website/index.html` erhöhen und in `CHANGELOG.md` den Abschnitt „## Version (Datum)“ schreiben. Dieser Text erscheint auch im Update-Fenster.
3. Nach der Freigabe: Pull Request `dev` nach `main`, als Merge-Commit.
4. `tools/release.sh` holt den Stand von `main` in den Ordner `GitHub-Version`, prüft und baut ihn dort, `tools/release.sh --publish` veröffentlicht. Danach finden alle Geräte mit Version 4.4 oder neuer das Update.

## So prüft die App ein Update

`tools/update-test.sh <FinanzVault.dmg>` spielt es mit einer Kopie durch, auch mit veränderten und fremden Dateien.

Sie fragt GitHub nach dem neuesten Release, lädt nur von dort, vergleicht Größe und Prüfsumme und installiert nur eine App mit derselben Kennung, demselben Entwicklerteam und der Bestätigung von Apple. Die bisherige App landet im Papierkorb.

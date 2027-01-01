# Deutsch und Englisch

Man wählt die Sprache unter „Einstellungen > Allgemein > Sprache / Language“. „Wie das Gerät“ ist voreingestellt. Die Wahl gilt ab dem nächsten Start, auch für Menüs und Fenster des Systems.

- Deutsch steht im Quellcode, Englisch in `Localization/en.json`. Texte, die in beiden Sprachen gleich sind, stehen in `Localization/same.json`.
- `Text("…")`, `Button("…")` und andere Texte von SwiftUI übersetzt das System. Ein `String` braucht `loc("…")` (`Sources/FinanzVaultKit/Loc.swift`), auch mit eingesetzten Werten: `loc("\(n) Umsätze")`.
- Ein Platz für einen Wert heißt in `en.json` immer `%@`. Die Reihenfolge bleibt in beiden Sprachen gleich.
- Nicht übersetzen: Texte, die gespeichert und später verglichen werden, Wörter zum Erkennen von Dateien und Webseiten und alles, was an die Bank geht.
- Beträge und Tage bleiben, wie deutsche Banken sie schreiben. Namen von Monaten kommen aus `german` (`Language.locale`).

Nach jeder Änderung an Texten:

```bash
tools/localize.py
```

Das Skript nennt Texte ohne englische Fassung und schreibt `Resources/en.lproj/Localizable.strings`. Bilder auf Englisch: `APP_LANG=en tools/snap.sh` und `APP_LANG=en ios/shots.sh …`.

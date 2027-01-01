# Logos von Banken und Vertragspartnern

FinanzVault enthält keine Logos von Firmen und lädt auch keine aus dem Internet. Logos sind Marken, und für eine öffentliche App fehlt die Erlaubnis.

## Was angezeigt wird

1. Das Bild, das du selbst unter „Einstellungen > Darstellung > Eigene Logos“ gewählt hast. Es liegt verschlüsselt in deiner Datenbank und kommt über den Abgleich auf deine anderen Geräte.
2. Bei Banken eine farbige Kachel mit zwei Buchstaben, bei Verträgen das Symbol der Vertragsart, bei Umsätzen das Symbol der Kategorie.

## Eigene Logos beim Selbstbauen

Baust du die App für dich selbst, kannst du Logos auch fest einbauen. Sie kommen in `Logos/Firmen.xcassets`. Diesen Ordner kennt git nicht, und `tools/release.sh` bricht ab, wenn in der öffentlichen Version Logos stecken.

```bash
tools/add-logo.sh Bank dkb ~/Downloads/dkb.svg
```

- **Kennung:** Banken stehen in `Provider.all`, Vertragspartner in `Provider.companies` (`Sources/FinanzVaultKit/Provider.swift`). Für Vertragspartner steht `Contract` statt `Bank`.
- **Format:** am besten SVG, sonst PDF oder PNG (mindestens 120 Pixel), mit durchsichtigem Grund.
- **Einfarbig** (normal): Die App zeichnet das Logo weiß oder schwarz auf der Farbe des Anbieters.
- **Mehrfarbig:** `--original` anhängen. Das Bild ist dann die ganze Kachel: quadratisch, 240 Pixel, mit Grund und etwas Rand.

Gib eine App mit solchen Logos nicht weiter. Die Rechte an Namen und Logos haben die Firmen.

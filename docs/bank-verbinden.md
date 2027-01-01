# Bank verbinden

FinanzVault bringt keinen eigenen Zugang zu Banken mit. Du registrierst dich einmal selbst. Zugangsdaten trägst du nur in der App ein, nie in ein Issue.

## Welcher Weg passt?

| Deine Bank | Weg |
| --- | --- |
| Sparkasse, Volksbank und andere mit FinTS | [FinTS](#fints) |
| Banken ohne FinTS | [PSD2](#psd2-über-enable-banking) |
| PayPal, American Express, PAYBACK | [Webseite in der App](#paypal-american-express-und-payback) |
| Alle anderen | [Datei importieren](#datei-importieren) |

## FinTS

1. **Registrierungsnummer beantragen.** Fülle das Formular der Deutschen Kreditwirtschaft aus: [Produktregistrierung auf fints.org](https://www.fints.org/de/hersteller/produktregistrierung). Dort steht auch, wohin du es schickst. Die Nummer kommt laut fints.org meist nach 10 bis 15 Werktagen.
2. **Nummer eintragen.** Öffne am Mac Einstellungen > Bankzugang, ebenso am iPhone und iPad. Trage Bankleitzahl, FinTS-Adresse, Anmeldename und Registrierungsnummer ein. Die FinTS-Adresse nennt dir deine Bank.
3. **Bankenliste laden (freiwillig).** Registrierte Produkte bekommen eine Liste der Banken. Lädst du sie in der App, findest du deine Bank per Suche, und die Adresse wird von selbst eingetragen.
4. **Abrufen.** Gib deine PIN ein und bestätige die Freigabe in der App deiner Bank. Danach ordnest du die Konten zu und prüfst die Umsätze, bevor sie übernommen werden.

Nach mehreren falschen PINs sperrt die Bank den Zugang. FinanzVault vergisst eine abgelehnte PIN sofort und schickt sie nicht noch einmal.

## PSD2 über Enable Banking

1. Lege bei [Enable Banking](https://enablebanking.com) ein Konto und dort eine Anwendung für den echten Betrieb („Production“) an. Als Rücksprungadresse nimmst du die, die FinanzVault in den Einstellungen unter „PSD2“ vorschlägt.
2. Lade den Schlüssel (.pem) auf dein Gerät. Heb ihn sicher auf und gib ihn niemandem.
3. Schalte die Anwendung frei, indem du dort deine eigenen Konten verknüpfst. Ein Vertrag ist dafür laut Enable Banking nicht nötig, abrufbar sind dann nur diese Konten.
4. Trage in FinanzVault unter „PSD2“ die Anwendungs-ID ein und wähle die .pem-Datei.
5. Tippe auf „Bank verbinden …“ und melde dich auf der Seite deiner Bank an.
6. Erreichst du ein Konto über FinTS und PSD2, wähle unter „Einstellungen > Aktualisierung“ oder unter „Konto bearbeiten“, welcher Weg gilt. Ohne Auswahl läuft es über FinTS.

Deine Umsätze laufen bei diesem Weg über den Dienst Enable Banking. Dieser Weg wurde bisher nur mit einem nachgebauten Dienst geprüft. Klappt etwas nicht, schreib bitte ein Issue.

## PayPal, American Express und PAYBACK

Füge das Konto in den Einstellungen hinzu. Beim Abruf öffnet sich die Webseite in FinanzVault. Du meldest dich selbst an und wählst „Alles holen“. Dein Passwort speichert die App nicht von selbst. Nur für PAYBACK und für das Postfach einer Sparkasse kannst du am Mac Anmeldedaten im Schlüsselbund hinterlegen.

Bei PAYBACK liest die Mac-App Punktestand und Punkte-Umsätze danach auf Wunsch einmal am Tag, solange die Anmeldung besteht. Ändert der Anbieter seine Seite, kann dieser Weg zeitweise ausfallen.

## Datei importieren

CSV, Excel, camt, MT940, OFX und QIF, auch aus MoneyMoney, Outbank, Banking4, StarMoney und Finanzguru. Vor dem Übernehmen siehst du eine Vorschau, doppelte Umsätze werden erkannt.

## Mehrere Geräte

Schaltest du den Abgleich über iCloud Drive und „Bankzugänge mit abgleichen“ ein, kommen die Zugänge verschlüsselt auf deine anderen Geräte. Die PIN gibst du dort einmal selbst ein.

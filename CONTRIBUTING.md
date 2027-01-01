# Mitmachen

Fehler und Ideen sind als [Issue](https://github.com/alexanderschubert/finanzvault/issues) willkommen. Bei größeren Änderungen schreib bitte zuerst ein Issue, damit keine Arbeit umsonst ist.

- Zweige gehen von `dev` ab, Pull Requests gehen nach `dev`.
- Entwicklungsversion und Veröffentlichung sind in [docs/ENTWICKLUNG.md](docs/ENTWICKLUNG.md) beschrieben.
- `swift test` muss bestehen. Nach Änderungen an der App auch `tools/selftest.sh`.
- Regeln und Datenlogik gehören mit Tests in `FinanzVaultKit`, die Oberfläche in `FinanzVault`.
- Teste nie mit falschen PINs gegen eine echte Bank. Dafür gibt es `PracticeBank` und `PracticeSite`.
- Keine echten Kontodaten, Schlüssel, Registrierungsnummern oder Bankenlisten einreichen, auch nicht in Tests oder Bildern.
- Keine Logos von Banken oder Firmen einreichen. Die App zeigt Kacheln mit zwei Buchstaben, jeder kann für sich eigene Bilder wählen ([docs/provider-logos.md](docs/provider-logos.md)).
- Dein Beitrag steht unter der [GPLv3](LICENSE), wie das ganze Projekt.

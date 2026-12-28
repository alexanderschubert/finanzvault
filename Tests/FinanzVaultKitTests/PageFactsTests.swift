import Foundation
import Testing
@testable import FinanzVaultKit

struct PageFactsTests {
    @Test func points() {
        for (texts, value) in [(["PAYBACK Punkte 12.345"], 12_345), (["Ihr PAYBACK Punktestand: 980 °P"], 980), (["1.234 PAYBACK Punkte"], 1_234), (["PAYBACK Punkte: 0"], 0)] as [([String], Int?)] { #expect(PaybackPoints.read(texts) == value, "\(texts)") }
        for text in ["Sammeln Sie 1 PAYBACK Punkt pro 2 €", "Bis zu 4.000 PAYBACK Punkte", "PAYBACK American Express Karte 1005", "12.345 Punkte", "3.000 Extra PAYBACK Punkte"] { #expect(PaybackPoints.read([text]) == nil, "\(text)") }
        // An advert beside it does not hide the state.
        #expect(PaybackPoints.read(["3.000 Extra PAYBACK Punkte sichern", "PAYBACK Punkte 777"]) == 777)
    }

    @Test func statementsAlreadyHere() {
        var a = StatementInfo(), b = StatementInfo()
        (a.to, b.number, b.year) = (Day.parse("06.12.2026"), 3, 2026)
        #expect(StatementRow.isHere("06 Dez. 2026", in: [a, b]) && StatementRow.isHere("Kontoauszug 3/2026", in: [a, b]))
        #expect(!StatementRow.isHere("06 Nov. 2026", in: [a, b]) && !StatementRow.isHere("Kontoauszug 4/2026", in: [a, b]) && !StatementRow.isHere("Dezember 2026", in: [a, b]))
    }

    @Test func balanceOfACard() {
        for (texts, value) in [(["Gesamtsaldo 1.234,56 €"], -123_456), (["Aktueller Saldo € 87,10"], -8_710), (["Offener Betrag: 0,00 €"], 0), (["Aktueller Saldo -12,00 €"], 1_200),
                               (["Kontostand 50,00 €", "Gesamtsaldo 70,00 €"], -7_000), (["Saldo der letzten Abrechnung 300,00 € Gesamtsaldo 412,30 € Verfügbar 900,00 €"], -41_230)] as [([String], Int?)] { #expect(PageBalance.read(texts) == value, "\(texts)") }
        for texts in [["Saldo der letzten Abrechnung 300,00 €"], ["Verfügbarer Betrag 900,00 €"], ["Gesamtsaldo 10,00 €", "Gesamtsaldo 20,00 €"], ["Letzter Kontostand 5,00 €"], ["Kontostand der Abrechnung 5,00 €"], ["Gesamtsaldo 12.345 Punkte"], []] { #expect(PageBalance.read(texts) == nil, "\(texts)") }
    }
}

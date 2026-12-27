import Foundation
import Testing
@testable import FinanzVaultKit

struct SlipReaderTests {
    let iban = "DE02120300000000202051"

    @Test func codes() {
        let s = SlipReader.read("BCD\n002\n1\nSCT\nBYLADEM1001\nMuster GmbH\n\(iban)\nEUR89.5\n\n\nRechnung 4711\n")
        #expect(s.payee == "Muster GmbH" && s.iban == iban && s.cents == 8_950 && s.purpose == "Rechnung 4711")
        let b = SlipReader.read("bank://singlepaymentsepa?name=Muster%20GmbH&iban=\(iban)&amount=12,30&reason=Beitrag")
        #expect(b.payee == "Muster GmbH" && b.cents == 1_230 && b.purpose == "Beitrag")
    }

    @Test func labelledText() {
        let s = SlipReader.read("Empfänger: Erika Beispiel\nIBAN: DE02 1203 0000 0000 2020 51\nBIC: BYLADEM1001\nBetrag: 1.234,50 €\nVerwendungszweck: Miete Januar")
        #expect(s.payee == "Erika Beispiel" && s.iban == iban && s.cents == 123_450 && s.purpose == "Miete Januar" && !s.hasMoreIBANs)
    }

    @Test func aMessage() {
        let s = SlipReader.read("Hallo, hier meine Daten:\nErika Beispiel\nDE02 1203 0000 0000 2020 51\nEs waren 50 €, danke!")
        #expect(s.payee == "Erika Beispiel" && s.iban == iban && s.cents == 5_000 && s.purpose.isEmpty)
    }

    @Test func aBill() {
        let s = SlipReader.read("Handwerk Muster GmbH\nRechnungsnummer: 2026-118\nDatum 21.12.2026\nNettobetrag 210,00 €\n19 % MwSt 39,90 €\nGesamtbetrag 249,90 €\nKontoinhaber\nHandwerk Muster GmbH\nIBAN DEO2 1203 0000 0000 2020 51 BIC BYLADEM1001")
        #expect(s.payee == "Handwerk Muster GmbH" && s.iban == iban && s.cents == 24_990 && s.purpose == "Rechnung 2026-118")
    }

    @Test func nothingIsGuessed() {
        // A wrong digit, two amounts without a word for them.
        let s = SlipReader.read("DE03 1203 0000 0000 2020 51\n12,00 € oder 13,00 €\nTermin 21.12.2026")
        #expect(s.isEmpty)
        #expect(SlipReader.read("DE02 1203 0000 0000 2020 51\nDE74 9999 9999 0000 0056 78").hasMoreIBANs)
    }
}

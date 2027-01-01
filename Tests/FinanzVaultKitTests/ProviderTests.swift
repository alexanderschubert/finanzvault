import Foundation
import Testing
@testable import FinanzVaultKit

struct ProviderTests {
    @Test(arguments: [("ING", "ing"), ("ING-DiBa AG", "ing"), ("Kreissparkasse Musterstadt", "sparkasse"), ("VR-Bank Nord", "volksbank"),
                      ("Santander Consumer Bank", "santander-consumer"), ("Santander", "santander"), ("AMEX Gold", "american-express"),
                      ("PayPal", "paypal"), ("Deutsche Kreditbank", "dkb"), ("Ärztebank", "apobank"), ("Amazon Visa", "amazon-pay")])
    func known(text: String, id: String) { #expect(Provider.find(in: text)?.id == id) }

    @Test(arguments: ["", "Sparing", "Girokonto", "Visaginas", "Musterbank", "Haushaltskonto"])
    func unknown(text: String) { #expect(Provider.find(in: text) == nil) }

    @Test(arguments: [("Telekom Deutschland GmbH", "Handy", "telekom"), ("", "NETFLIX.COM Abo", "netflix"), ("1&1 Telecom", "", "1und1"), ("1und1", "", "1und1"),
                      ("Apple Music", "", "apple-music"), ("GOOGLE *YouTube", "", "youtube"), ("Unbekannt AG", "Spotify", "spotify"), ("Telefonica Germany", "", "o2"),
                      ("Deutsche Bank", "", "deutsche-bank"), ("PayPal Europe", "", "paypal"), ("Hausrat", "ADAC", "adac"), ("Amazon Prime", "", "amazon-prime"), ("Amazon", "", "amazon-pay"), ("Magenta TV Telekom", "", "magentatv"),
                      ("E.ON Energie Deutschland", "", "eon"), ("R+V Versicherung", "", "ruv"), ("Disney+", "", "disney"), ("auxmoney GmbH", "", "auxmoney")])
    func contract(provider: String, name: String, id: String) { #expect(Provider.find(contract: provider, name)?.id == id) }

    @Test(arguments: ["", "NetCologne Telekommunikation", "Miete ab 1.1.2027", "Stadtwerke", "Skyline Fitness", "Applebee", "Hotel Zürich", "Gewerbe", "Adakus"])
    func unknownContract(text: String) { #expect(Provider.find(contract: text) == nil) }

    @Test(arguments: [("Allianz Versicherungs-AG", "Hausrat", "allianz"), ("PayPal Europe S.a.r.l.", "1234567890 PP.1234.PP . NETFLIX, Ihr Einkauf bei NETFLIX", "netflix"), ("PayPal Europe S.a.r.l.", "", "paypal"), ("SPOTIFY*P12345", "", "spotify")])
    func booking(payee: String, purpose: String, id: String) { #expect(Provider.find(payee: payee, purpose: purpose)?.id == id) }

    /// The purpose alone says nothing about who it is, and a first name is no company.
    @Test(arguments: [("Erika Muster", "Rückzahlung Netflix"), ("Claude Muster", ""), ("Bäckerei Übung", "Kartenzahlung")])
    func noCompany(payee: String, purpose: String) { #expect(Provider.find(payee: payee, purpose: purpose) == nil) }

    @Test func companiesAreNoBanks() {
        #expect(Set((Provider.all + Provider.companies).map(\.id)).count == Provider.all.count + Provider.companies.count)
        #expect(Provider.companies.allSatisfy { $0.short.count == 2 && Provider.with(id: $0.id) == nil && Provider.find(contract: $0.name)?.id == $0.id })
    }

    @Test func bankBeatsName() {
        #expect(Provider.find(in: "DKB", "Visa")?.id == "dkb")
        #expect(Provider.find(in: "", "Visa")?.id == "visa")
        #expect(Set(Provider.all.map(\.id)).count == Provider.all.count)
        #expect(Set(Provider.all.map(\.short)).count == Provider.all.count && Provider.all.allSatisfy { $0.short.count == 2 })
    }
}

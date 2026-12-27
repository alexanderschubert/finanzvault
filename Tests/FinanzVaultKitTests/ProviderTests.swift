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

    @Test func bankBeatsName() {
        #expect(Provider.find(in: "DKB", "Visa")?.id == "dkb")
        #expect(Provider.find(in: "", "Visa")?.id == "visa")
        #expect(Set(Provider.all.map(\.id)).count == Provider.all.count)
        #expect(Set(Provider.all.map(\.short)).count == Provider.all.count && Provider.all.allSatisfy { $0.short.count == 2 })
    }
}

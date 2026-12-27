import Foundation
import Testing
@testable import FinanzVaultKit

struct PayeeGroupTests {
    private func item(_ payee: String, _ purpose: String = "", _ category: UUID? = nil) -> PayeeGroup.Item {
        .init(id: UUID(), payee: payee, purpose: purpose, category: category)
    }

    @Test func spellingsComeTogether() {
        let groups = PayeeGroup.make([item("Funknetz GmbH"), item("FUNKNETZ GmbH & Co. KG 4711"), item("Funknetz"), item("Bäcker Korn")])
        #expect(groups.count == 2)
        let net = groups.first { $0.items.count == 3 }
        #expect(net?.keyword.map(CategoryRule.fold) == "funknetz")
    }

    @Test func payPalSplitsByShop() {
        let pay = "PayPal (Europe) S.a r.l. et Cie, S.C.A."
        let groups = PayeeGroup.make([item(pay, "1234 Ihr Einkauf bei Musterladen, 99"), item(pay, "77 Ihr Einkauf bei Musterladen"), item(pay, "Ihr Einkauf bei Spielekiste"), item(pay, "Guthaben")])
        #expect(Set(groups.map(\.name)) == ["Musterladen (PayPal)", "Spielekiste (PayPal)", pay])
        #expect(groups.first { $0.items.count == 2 }?.keyword == "Musterladen")
        #expect(groups.first { $0.name == pay }.map { $0.keyword == nil } == true)
    }

    @Test func legalFormsAreNoKeyword() {
        #expect(PayeeGroup.make([item("Laden Nord GmbH")]).first?.keyword == "Laden Nord")
        #expect(PayeeGroup.make([item("Laden AG 12")]).first?.keyword == "Laden")
    }

    @Test func keywordIsInEveryText() {
        let list = [item("Aral Station 12", "Karte"), item("ARAL AG", "Karte")]
        let groups = PayeeGroup.make(list)
        for group in groups {
            let texts = list.filter { group.items.contains($0.id) }.map(\.text)
            if let word = group.keyword { #expect(texts.allSatisfy { $0.contains(CategoryRule.fold(word)) }) }
            #expect(group.keyword?.contains(",") != true)
        }
        #expect(PayeeGroup.make([item("OBI")]).first?.keyword == nil)
    }

    @Test func suggestionNeedsAMajority() {
        let a = UUID(), b = UUID()
        #expect(PayeeGroup.make([item("Laden", "", a), item("Laden", "", a), item("Laden", "", b), item("Laden")]).first?.suggestion == a)
        #expect(PayeeGroup.make([item("Laden", "", a), item("Laden", "", b), item("Laden")]).first?.suggestion == nil)
        #expect(PayeeGroup.make([item("Laden", "", a)]).isEmpty)
    }

    @Test func emptyTextsStayApart() {
        let groups = PayeeGroup.make([item(""), item("", "123")])
        #expect(groups.count == 1 && groups[0].keyword == nil && groups[0].name == "Ohne Namen")
    }
}

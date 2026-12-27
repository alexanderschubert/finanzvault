import Foundation
import Testing
@testable import FinanzVaultKit

struct WalletFundingTests {
    func item(_ day: String, _ cents: Int) -> WalletFunding.Item { .init(id: UUID(), date: Day.parse(day)!, cents: cents) }

    @Test func withoutCreditEverythingComesFromOutside() {
        let list = [item("01.12.2026", -1_299), item("02.12.2026", -30_000)]
        #expect(WalletFunding.outside(list, opening: 0) == Set(list.map(\.id)))
    }

    @Test func creditPaysWhatItCovers() {
        let a = item("03.12.2026", -1_500), b = item("04.12.2026", -1_000), c = item("05.12.2026", -500), into = item("03.12.2026", 2_000)
        // 20 pay 15, 10 are too much for the rest, and 5 fit again.
        #expect(WalletFunding.outside([c, b, a, into], opening: 0) == [b.id])
    }

    @Test func idsAreStable() {
        let id = UUID()
        #expect(WalletFunding.id(for: id) == WalletFunding.id(for: id) && WalletFunding.id(for: id) != id)
        #expect(WalletFunding.payment(in: WalletFunding.key(for: id)) == id && WalletFunding.payment(in: "2026-12-01|Laden") == nil)
    }
}

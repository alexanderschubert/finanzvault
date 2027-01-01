import FinanzVaultKit
import Foundation
import Testing

struct AccountPartsTests {
    private let ids = (0..<5).map { _ in UUID() }
    /// Two at one bank, one at another, points without a bank, and a group.
    private var all: [AccountGroups.Member] {
        [("", "Sparkasse"), ("", "Sparkasse"), ("", "DKB"), ("", ""), ("Karten", "Amex")].enumerated().map { .init(id: ids[$0.offset], group: $0.element.0, bank: $0.element.1) }
    }
    private func show(_ list: [AccountGroups.Member]?) -> [String]? {
        list.map { AccountGroups.parts($0, byBank: true, rest: "Weitere").map { part in part.name + ":" + part.accounts.map { String(ids.firstIndex(of: $0)!) }.joined() } }
    }
    private func drop(_ i: Int, _ spot: AccountGroups.Spot) -> [AccountGroups.Member]? { AccountGroups.dropping(ids[i], at: spot, all, byBank: true, rest: "Weitere") }

    @Test func partsAsShown() { #expect(show(all) == ["Karten:4", "Sparkasse:01", "Weitere:23"]) }

    @Test func insideAPartNothingBecomesAGroup() {
        let new = drop(3, .before(ids[2]))
        #expect(show(new) == ["Karten:4", "Sparkasse:01", "Weitere:32"] && new?.filter { !$0.group.isEmpty }.count == 1)
        #expect(drop(2, .before(ids[3])) == nil && drop(2, .before(ids[2])) == nil)
    }

    @Test func anyAccountGoesAnywhere() {
        #expect(show(drop(3, .after(ids[0]))) == ["Karten:4", "Sparkasse:031", "Weitere:2"])
        #expect(show(drop(0, .after(ids[3]))) == ["Karten:4", "Sparkasse:1", "Weitere:230"])
        #expect(show(drop(2, .end("Karten"))) == ["Karten:42", "Sparkasse:01", "Weitere:3"])
        #expect(show(drop(4, .before(ids[1]))) == ["Sparkasse:041", "Weitere:23"])
        for a in ids.indices { for b in ids.indices where a != b {
            #expect(drop(a, .after(ids[b])).map { Set($0.map(\.id)) == Set(ids) } ?? true)
        } }
    }

    @Test func wholePartsMove() {
        #expect(show(AccountGroups.moving(part: "Weitere", by: -1, all, byBank: true, rest: "Weitere")) == ["Karten:4", "Weitere:23", "Sparkasse:01"])
        #expect(AccountGroups.moving(part: "Karten", by: -1, all, byBank: true, rest: "Weitere") == nil)
    }
}

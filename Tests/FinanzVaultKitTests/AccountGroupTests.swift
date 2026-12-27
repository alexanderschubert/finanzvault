import Foundation
import Testing
@testable import FinanzVaultKit

@Suite struct AccountGroupTests {
    let ids = (0..<5).map { _ in UUID() }
    /// giro, spar A, karte A, spar B, karte B
    var groups: AccountGroups { AccountGroups(zip(ids, ["", "Sparen", "Karten", "Sparen", "Karten"]).map { ($0, $1) }) }

    @Test func sortsByFirstAccount() {
        #expect(groups.loose == [ids[0]] && groups.groups.map(\.name) == ["Sparen", "Karten"])
        #expect(groups.order == [ids[0], ids[1], ids[3], ids[2], ids[4]])
        #expect(AccountGroups([]).order.isEmpty)
    }

    @Test func movesStayInTheGroup() {
        #expect(groups.moving(ids[3], by: -1) == [ids[0], ids[3], ids[1], ids[2], ids[4]])
        #expect(groups.moving(ids[3], by: 1) == nil && groups.moving(ids[0], by: 1) == nil && groups.moving(UUID(), by: 1) == nil)
        #expect(groups.moving(group: "Karten", by: -1) == [ids[0], ids[2], ids[4], ids[1], ids[3]])
        #expect(groups.moving(group: "Karten", by: 1) == nil && groups.moving(group: "x", by: 1) == nil)
        #expect(groups.replacing([ids[2], ids[4]], with: [ids[4], ids[2]]) == [ids[0], ids[1], ids[3], ids[4], ids[2]])
    }
}

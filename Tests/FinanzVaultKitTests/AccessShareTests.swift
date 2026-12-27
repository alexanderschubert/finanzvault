import Foundation
import Testing
@testable import FinanzVaultKit

struct AccessShareTests {
    private let giro = UUID(), savings = UUID()

    private func fints(_ user: String = "erika", _ links: [String: UUID?] = [:]) -> AccessShare {
        var share = AccessShare()
        share.bank = .init(product: "P", address: "https://bank.example", code: "99999999", user: user)
        share.links = links.mapValues { .init(account: $0, name: nil) }
        return share
    }
    private func psd2(_ id: String, days: Double, app: String = "a") -> AccessShare {
        var share = AccessShare()
        share.key = .init(app: app, pem: "x", back: "https://localhost")
        let one = AccessShare.Connection(id: id, bank: "Übungsbank", country: "DE", until: Date(timeIntervalSinceReferenceDate: days * 86_400), places: [])
        share.connections = [one.slot: one]
        return share
    }

    @Test func anEmptyDeviceTakesEverything() {
        var theirs = fints(links: ["A": giro])
        (theirs.key, theirs.connections) = (psd2("s1", days: 1).key, psd2("s1", days: 1).connections)
        #expect(AccessShare.merge(base: .init(), mine: .init(), theirs: theirs) == theirs)
        #expect(AccessShare.merge(base: .init(), mine: theirs, theirs: .init()) == theirs)
    }
    private func fints(links: [String: UUID?]) -> AccessShare { fints("erika", links) }

    @Test func changesOfBothSidesStay() {
        let base = fints(links: ["A": giro]), mine = fints(links: ["A": giro, "B": savings]), theirs = fints(links: ["A": nil])
        #expect(AccessShare.merge(base: base, mine: mine, theirs: theirs) == fints(links: ["A": nil, "B": savings]))
    }

    @Test func removingReachesTheOthers() {
        let base = fints(links: ["A": giro])
        #expect(AccessShare.merge(base: base, mine: base, theirs: .init()).isEmpty)
        #expect(AccessShare.merge(base: base, mine: .init(), theirs: base).isEmpty)
        #expect(AccessShare.merge(base: base, mine: .init(), theirs: fints("max")) == fints("max"))
    }

    @Test func anotherAccessBringsItsOwnAccounts() {
        let old = fints("erika", ["A": giro]), new = fints("max", ["B": savings])
        #expect(AccessShare.merge(base: old, mine: old, theirs: new) == new)
        #expect(AccessShare.merge(base: old, mine: new, theirs: old) == new)
        #expect(AccessShare.merge(base: .init(), mine: old, theirs: new) == new)
    }

    @Test func theLaterApprovalCounts() {
        let base = psd2("s1", days: 1), mine = psd2("s2", days: 180), theirs = psd2("s3", days: 170)
        #expect(AccessShare.merge(base: base, mine: mine, theirs: theirs) == mine)
        #expect(AccessShare.merge(base: base, mine: theirs, theirs: mine) == mine)
        #expect(AccessShare.merge(base: base, mine: base, theirs: theirs) == theirs)
    }

    @Test func fileIsSealedAndChecked() throws {
        let vault = try Vault(newPassword: "nur-fuer-tests"), other = try Vault(newPassword: "nur-fuer-tests")
        let file = AccessFile(share: fints("geheimer-name")), data = try file.sealed(with: vault)
        #expect(data.range(of: Data("geheimer-name".utf8)) == nil)
        #expect(try AccessFile.open(data, with: vault) == file)
        #expect(try AccessFile.open(data, with: other) == nil)
        #expect(try AccessFile.open(AccessFile(share: nil).sealed(with: vault), with: vault)?.share == nil)
        // The database has the same key, but is no access.
        #expect(throws: ShareProblem.self) { try AccessFile.open(vault.seal(Data("{\"version\":18}".utf8)), with: vault) }
        #expect(throws: ShareProblem.self) { try AccessFile.open(vault.seal(Data("{\"kind\":\"access\",\"version\":2}".utf8)), with: vault) }
    }

    private func paper(_ address: String, _ token: String = "t", type: Int? = nil, tag: Int? = nil) -> PaperlessShare {
        var share = PaperlessShare()
        (share.server, share.type, share.tag) = (.init(address: address, token: token), type, tag)
        return share
    }

    @Test func paperlessJoinsByServer() {
        let base = paper("a", type: 1)
        #expect(PaperlessShare.merge(base: .init(), mine: .init(), theirs: base) == base)
        #expect(PaperlessShare.merge(base: base, mine: paper("a", type: 2), theirs: paper("a", "neu", type: 1, tag: 3)) == paper("a", "neu", type: 2, tag: 3))
        #expect(PaperlessShare.merge(base: base, mine: base, theirs: paper("b", tag: 9)) == paper("b", tag: 9))
        #expect(PaperlessShare.merge(base: base, mine: base, theirs: .init()).isEmpty)
        #expect(PaperlessShare.merge(base: base, mine: paper("a"), theirs: base) == paper("a"))
    }

    @Test func oneFileIsNeverTakenForTheOther() throws {
        let vault = try Vault(newPassword: "nur-fuer-tests"), data = try ShareFile(share: paper("a")).sealed(with: vault)
        #expect(try ShareFile<PaperlessShare>.open(data, with: vault)?.share == paper("a"))
        #expect(throws: ShareProblem.self) { try AccessFile.open(data, with: vault) }
    }
}

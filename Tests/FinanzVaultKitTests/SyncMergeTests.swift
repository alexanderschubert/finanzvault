@testable import FinanzVaultKit
import Foundation
import Testing

struct SyncMergeTests {
    typealias R = [String: Any]
    func data(_ lists: [String: [R]]) -> Data { 
        var archive: R = lists
        archive["version"] = 7
        return try! JSONSerialization.data(withJSONObject: archive)
    }
    func merged(_ base: [String: [R]]?, _ mine: [String: [R]], _ theirs: [String: [R]]) throws -> (String) -> [String: R] {
        let out = try SyncMerge.merge(base: base.map(data), mine: data(mine), theirs: data(theirs))
        let archive = try JSONSerialization.jsonObject(with: out) as! R
        return { list in Dictionary(uniqueKeysWithValues: (archive[list] as! [R]).map { ($0["uid"] as! String, $0) }) }
    }
    let giro: R = ["uid": "A", "name": "Giro"]
    func booking(_ id: String, key: String = "", category: String? = nil, more: R = [:]) -> R {
        var r: R = ["uid": id, "accountID": "A", "importKey": key, "note": "", "date": 1.5]
        if let category { r["categoryID"] = category }
        return r.merging(more) { _, b in b }
    }

    @Test func changesToDifferentFieldsBothStay() throws {
        let base = ["accounts": [giro], "bookings": [booking("1")]]
        let get = try merged(base, ["accounts": [giro], "bookings": [booking("1", more: ["note": "hier"])]],
                             ["accounts": [giro], "bookings": [booking("1", more: ["isDone": true])]])
        #expect(get("bookings")["1"]?["note"] as? String == "hier")
        #expect(get("bookings")["1"]?["isDone"] as? Bool == true)
    }

    @Test func anOlderVersionDeletesNoLogos() throws {
        let logo: R = ["uid": "L", "provider": "x"], with = ["accounts": [giro], "logos": [logo]], without = ["accounts": [giro]]
        #expect(try merged(with, with, without)("logos").count == 1 && merged(with, without, with)("logos").count == 1)
        #expect(try merged(with, with, ["accounts": [giro], "logos": []])("logos").isEmpty)
    }

    @Test func mineWinsOnTheSameField() throws {
        let get = try merged(["accounts": [giro]], ["accounts": [["uid": "A", "name": "Meins"]]], ["accounts": [["uid": "A", "name": "Anders"]]])
        #expect(get("accounts")["A"]?["name"] as? String == "Meins")
    }

    @Test func theLaterBalanceOfTheBankCounts() throws {
        func account(_ cents: Int, _ day: Double) -> [String: [R]] { ["accounts": [["uid": "A", "name": "Giro", "bankCents": cents, "bankDay": day]]] }
        // The same amount as before on one side: alone, the fields would mix.
        for (mine, theirs) in [(account(100, 3), account(80, 2)), (account(80, 2), account(100, 3))] {
            let a = try merged(account(100, 1), mine, theirs)("accounts")["A"]
            #expect(a?["bankCents"] as? Int == 100 && a?["bankDay"] as? Double == 3)
        }
        #expect(try merged(account(100, 1), account(100, 1), ["accounts": [giro]])("accounts")["A"]?["bankDay"] == nil)
    }

    @Test func clearedFieldStaysCleared() throws {
        let cat: R = ["uid": "C", "name": "Essen"]
        let base = ["accounts": [giro], "categories": [cat], "bookings": [booking("1", category: "C")]]
        let get = try merged(base, base, ["accounts": [giro], "categories": [cat], "bookings": [booking("1")]])
        #expect(get("bookings")["1"]?["categoryID"] == nil)
    }

    @Test func additionsAndDeletions() throws {
        let base = ["accounts": [giro], "bookings": [booking("1"), booking("2"), booking("3")]]
        let get = try merged(base, ["accounts": [giro], "bookings": [booking("2"), booking("3"), booking("4")]],
                             ["accounts": [giro], "bookings": [booking("1"), booking("3", more: ["note": "x"]), booking("5")]])
        #expect(Set(get("bookings").keys) == ["3", "4", "5"])
        // An edit wins over a deletion.
        let edited = try merged(base, ["accounts": [giro], "bookings": []], ["accounts": [giro], "bookings": [booking("1", more: ["note": "x"])]])
        #expect(Set(edited("bookings").keys) == ["1"])
    }

    @Test func sameImportOnBothSidesCountsOnce() throws {
        let base = ["accounts": [giro]]
        let get = try merged(base, ["accounts": [giro], "bookings": [booking("1", key: "k"), booking("2", key: "k"), booking("3", key: "only")]],
                             ["accounts": [giro], "bookings": [booking("4", key: "k")]])
        #expect(get("bookings").count == 3)
        #expect(get("bookings")["4"] != nil && get("bookings")["3"] != nil)
    }

    @Test func recurringBookedOnBothSidesCountsOnce() throws {
        let plan: R = ["recurringID": "R"]
        let get = try merged(["accounts": [giro]], ["accounts": [giro], "bookings": [booking("1", more: plan)]],
                             ["accounts": [giro], "bookings": [booking("2", more: plan), booking("3", more: ["recurringID": "R", "date": 9.0 * 86400])]])
        #expect(Set(get("bookings").keys) == ["2", "3"])
    }

    @Test func theBanksBookingBeatsTheExpectedOne() throws {
        let real = booking("9", key: "bank", more: ["recurringID": "R", "date": 2.0 * 86400])
        let expected = booking("1", more: ["recurringID": "R"])
        for (mine, theirs) in [(real, expected), (expected, real)] {
            let get = try merged(["accounts": [giro]], ["accounts": [giro], "bookings": [mine]], ["accounts": [giro], "bookings": [theirs]])
            #expect(Set(get("bookings").keys) == ["9"])
        }
    }

    @Test func handmadeBookingsWithoutKeyAllStay() throws {
        let get = try merged(["accounts": [giro]], ["accounts": [giro], "bookings": [booking("1")]], ["accounts": [giro], "bookings": [booking("2")]])
        #expect(get("bookings").count == 2)
    }

    @Test func looseEndsAreRepaired() throws {
        let cat: R = ["uid": "C", "name": "Essen"]
        let base = ["accounts": [giro], "categories": [cat], "loans": [["uid": "L"]]] as [String: [R]]
        // There: account, category, and loan deleted. Here: used once more.
        let get = try merged(base, ["accounts": [giro], "categories": [cat], "loans": [["uid": "L"]], "bookings": [booking("1", category: "C")],
                                    "extras": [["uid": "E", "loanID": "L"]]], ["accounts": [], "categories": [], "loans": []])
        #expect(get("accounts")["A"] != nil)
        #expect(get("bookings")["1"] != nil && get("bookings")["1"]?["categoryID"] == nil)
        #expect(get("extras").isEmpty)
    }

    @Test func withoutACommonStateNothingIsLost() throws {
        let get = try merged(nil, ["accounts": [giro], "bookings": [booking("1")]], ["accounts": [giro], "bookings": [booking("2")]])
        #expect(Set(get("bookings").keys) == ["1", "2"])
    }

    @Test func orderDoesNotMatter() throws {
        let a = data(["bookings": [booking("1"), booking("2")]]), b = data(["bookings": [booking("2"), booking("1")]])
        #expect(try SyncMerge.canonical(a) == SyncMerge.canonical(b))
        #expect(try SyncMerge.merge(base: a, mine: a, theirs: b) == SyncMerge.canonical(a))
    }

    @Test func datesSurviveExactly() throws {
        struct D: Codable, Equatable { var uid: String, date: Date }
        struct F: Codable, Equatable { var bookings: [D] }
        let f = F(bookings: (0..<200).map { D(uid: "\(1000 + $0)", date: Date(timeIntervalSinceReferenceDate: 787_654_321.123456 + Double($0) * 0.1)) })
        #expect(try JSONDecoder().decode(F.self, from: SyncMerge.canonical(JSONEncoder().encode(f))) == f)
    }

    @Test func aVaultOpensOnlyFilesWithItsKey() throws {
        let vault = try Vault(newPassword: "nur-fuer-tests"), other = try Vault(newPassword: "nur-fuer-tests")
        #expect(try vault.openSibling(vault.seal(Data("a".utf8))) == Data("a".utf8))
        #expect(try vault.openSibling(other.seal(Data("a".utf8))) == nil)
        #expect(throws: VaultError.damaged) { try vault.openSibling(Data("x".utf8)) }
    }
}

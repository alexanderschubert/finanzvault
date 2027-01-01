import Foundation

/// Joins the changes of two devices. All three inputs are archives as JSON:
/// lists of records with a "uid".
///
/// A record or field that only one side changed takes that change. When both
/// changed the same field, `mine` wins. An edit wins over a deletion.
public enum SyncMerge {
    typealias Record = [String: Any]
    private static let lists = ["accounts", "bookings", "categories", "posts", "loans", "extras", "recurring", "rules", "pending", "contracts", "logos", "pointEntries"]
    /// Newer than some versions that may still run on another device.
    private static let late: Set = ["logos", "pointEntries"]

    /// `base` is the state both sides last had in common, nil when there is none.
    public static func merge(base: Data?, mine: Data, theirs: Data) throws -> Data {
        let old = try base.map(read) ?? [:], left = try read(mine), right = try read(theirs)
        var out = left
        for list in lists {
            // A version from before these lists leaves them out. That is no wish to delete them.
            func side(_ archive: Record) -> [String: Record] { records(late.contains(list) && archive[list] == nil ? old : archive, list) }
            out[list] = join(records(old, list), side(left), side(right))
        }
        repair(&out, old: old, left: left, right: right)
        return try write(out)
    }

    /// The same content always gives the same bytes, whatever the order of the records.
    public static func canonical(_ data: Data) throws -> Data { try write(read(data)) }

    private static func join(_ old: [String: Record], _ left: [String: Record], _ right: [String: Record]) -> [Record] {
        Set(left.keys).union(right.keys).compactMap { id in
            switch (left[id], right[id]) {
            case (let l?, let r?):
                let b = old[id] ?? [:]
                var new = l
                for key in Set(l.keys).union(r.keys) where same(l[key], b[key]) { new[key] = r[key] }
                return new
            // One side has it not: added here, or deleted there.
            case (let l?, nil): return old[id].map { same(l, $0) } == true ? nil : l
            case (nil, let r?): return old[id].map { same(r, $0) } == true ? nil : r
            case (nil, nil): return nil
            }
        }
    }

    /// Joining two valid archives can leave loose ends: a booking added here
    /// to an account deleted there, or the same bank file imported on both sides.
    private static func repair(_ out: inout Record, old: Record, left: Record, right: Record) {
        var accounts = records(out, "accounts")
        var bookings = records(out, "bookings")

        let known = records(old, "bookings"), mine = records(left, "bookings"), theirs = records(right, "bookings")
        func added(_ side: [String: Record], without other: [String: Record]) -> [String] {
            side.keys.filter { known[$0] == nil && other[$0] == nil }.sorted()
        }
        var there = added(theirs, without: mine)
        for id in added(mine, without: theirs) {
            let ours = mine[id]!
            // Two equal bookings in one file stay two, so each one pairs only once.
            guard let index = there.firstIndex(where: { twins(ours, theirs[$0]!) }) else { continue }
            let other = there.remove(at: index)
            // The bank's own booking is worth more than one the app expected.
            let keepOurs = !(text(ours["importKey"]) ?? "").isEmpty && (text(theirs[other]!["importKey"]) ?? "").isEmpty
            bookings[keepOurs ? other : id] = nil
        }

        // The balance of the bank and its day belong together: the later one counts.
        for (id, l) in records(left, "accounts") {
            guard let r = records(right, "accounts")[id], let a = l["bankDay"] as? Double, let b = r["bankDay"] as? Double, a != b, accounts[id] != nil else { continue }
            let before = records(old, "accounts")[id]?["bankDay"] as? Double
            guard before != a, before != b else { continue }
            let newer = a > b ? l : r
            for key in ["bankDay", "bankCents", "openingCents"] { accounts[id]![key] = newer[key] }
        }

        // No booking gets lost: its account comes back.
        for booking in bookings.values {
            guard let id = text(booking["accountID"]), accounts[id] == nil else { continue }
            accounts[id] = records(left, "accounts")[id] ?? records(right, "accounts")[id] ?? records(old, "accounts")[id]
        }
        let categories = records(out, "categories")
        func clean(_ list: [String: Record], _ field: String, _ targets: [String: Record]) -> [String: Record] {
            list.mapValues { record in
                guard let id = text(record[field]), targets[id] == nil else { return record }
                var new = record
                new[field] = nil
                return new
            }
        }
        out["accounts"] = Array(clean(accounts, "payFrom", accounts).values)
        out["bookings"] = Array(clean(bookings, "categoryID", categories).values)
        out["categories"] = Array(clean(categories, "parentID", categories).values)
        out["posts"] = Array(clean(records(out, "posts"), "categoryID", categories).values)
        out["recurring"] = Array(clean(records(out, "recurring"), "categoryID", categories).values.filter { accounts[text($0["accountID"]) ?? ""] != nil })
        out["rules"] = Array(clean(records(out, "rules"), "categoryID", categories).values)
        out["pending"] = Array(records(out, "pending").values.filter { accounts[text($0["accountID"]) ?? ""] != nil })
        out["pointEntries"] = Array(records(out, "pointEntries").values.filter { accounts[text($0["accountID"]) ?? ""] != nil })
        let loans = clean(clean(records(out, "loans"), "categoryID", categories), "accountID", accounts)
        out["loans"] = Array(loans.values)
        out["contracts"] = Array(clean(clean(records(out, "contracts"), "categoryID", categories), "accountID", accounts).values)
        out["extras"] = Array(records(out, "extras").values.filter { loans[text($0["loanID"]) ?? ""] != nil })
    }

    /// The same payment, entered on both devices: from the same bank file, or
    /// booked by the app on its day, which the bank may have moved a little.
    private static func twins(_ a: Record, _ b: Record) -> Bool {
        guard text(a["accountID"]) == text(b["accountID"]) else { return false }
        if let key = text(a["importKey"]), !key.isEmpty, key == text(b["importKey"]) { return true }
        guard let plan = text(a["recurringID"]), plan == text(b["recurringID"]),
              let first = a["date"] as? Double, let second = b["date"] as? Double else { return false }
        return abs(first - second) <= 3 * 86_400
    }

    private static func text(_ value: Any?) -> String? { value as? String }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): (a as AnyObject).isEqual(b)
        default: false
        }
    }

    private static func records(_ archive: Record, _ list: String) -> [String: Record] {
        Dictionary((archive[list] as? [Record] ?? []).compactMap { r in text(r["uid"]).map { ($0, r) } }, uniquingKeysWith: { a, _ in a })
    }

    private static func read(_ data: Data) throws -> Record {
        guard let archive = try JSONSerialization.jsonObject(with: data) as? Record else { throw VaultError.damaged }
        return archive
    }

    private static func write(_ archive: Record) throws -> Data {
        var sorted = archive
        for list in lists {
            sorted[list] = (archive[list] as? [Record] ?? []).sorted { (text($0["uid"]) ?? "") < (text($1["uid"]) ?? "") }
        }
        return try JSONSerialization.data(withJSONObject: sorted, options: [.sortedKeys])
    }
}

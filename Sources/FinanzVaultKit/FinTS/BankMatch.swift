import Foundation

/// Finds out which transactions from the bank are already there.
public enum BankMatch {
    public struct Known: Sendable {
        let key: String, day: Date, cents: Int
        public init(key: String, date: Date, cents: Int) { self.key = key; self.day = Day.calendar.startOfDay(for: date); self.cents = cents }
    }

    /// Every known booking stands for one transaction, so two equal coffees on
    /// one day stay two. The same text wins, then the same day and amount
    /// (from a CSV file, FinanzView, or typed in). Bookings typed in by hand
    /// may be up to three days off. With `fromTwoSources` that is so for all: FinTS and
    /// PSD2 may write another day and other words for the same transaction.
    public static func fresh(_ list: [ImportedBooking], known: [Known], fromTwoSources: Bool = false) -> [ImportedBooking] {
        struct Slot: Hashable { let day: Date, cents: Int }
        var used = [Bool](repeating: false, count: known.count), open = list
        /// Lists of known bookings, the first one last, so taking is fast even for years of bookings.
        func pool<K: Hashable>(_ key: (Known) -> K?) -> [K: [Int]] {
            var out: [K: [Int]] = [:]
            for i in known.indices.reversed() where !used[i] { if let key = key(known[i]) { out[key, default: []].append(i) } }
            return out
        }
        func take<K: Hashable>(_ mine: (ImportedBooking) -> K, _ theirs: (Known) -> K) {
            var pool = pool(theirs)
            open.removeAll { item in
                guard let i = pool[mine(item)]?.popLast() else { return false }
                used[i] = true
                return true
            }
        }
        take(\.key, \.key)
        take({ Slot(day: Day.calendar.startOfDay(for: $0.date), cents: $0.cents) }, { Slot(day: $0.day, cents: $0.cents) })
        var typed = pool { $0.key.isEmpty ? $0.cents : nil }
        open.removeAll { item in
            guard let place = typed[item.cents]?.lastIndex(where: { abs(item.date.timeIntervalSince(known[$0].day)) <= 3.5 * 86_400 }) else { return false }
            typed[item.cents]?.remove(at: place)
            return true
        }
        guard fromTwoSources, let first = list.map(\.date).min().map(Day.calendar.startOfDay) else { return open }
        // Only what the other source must have listed as well, or an older equal purchase would hide a new one.
        var rest = pool { $0.day >= first ? $0.cents : nil }
        open.removeAll { item in
            guard let place = rest[item.cents]?.lastIndex(where: { abs(item.date.timeIntervalSince(known[$0].day)) <= 3.5 * 86_400 }) else { return false }
            rest[item.cents]?.remove(at: place)
            return true
        }
        return open
    }
}

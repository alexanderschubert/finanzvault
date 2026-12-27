import Foundation

/// Finds bookings that may be the reason why a balance differs from the bank.
public enum DoubtfulBookings {
    public struct Stored: Equatable, Sendable {
        public let id: UUID, date: Date, cents: Int, name: String, key: String
        public init(id: UUID, date: Date, cents: Int, name: String, key: String) { (self.id, self.date, self.cents, self.name, self.key) = (id, date, cents, name, key) }
    }

    public struct Doubt: Identifiable, Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            /// In the days the bank has sent, but not in its list.
            case notAtBank
            /// The same amount and name on a day close by.
            case twin(Date)
        }
        public let booking: Stored, reason: Reason
        /// Without it the balances agree.
        public let solves: Bool
        public var id: UUID { booking.id }
        public init(booking: Stored, reason: Reason, solves: Bool) { (self.booking, self.reason, self.solves) = (booking, reason, solves) }
    }

    /// `difference` is our balance minus that of the bank, `bank` what the bank has sent now.
    /// The best guess comes first. Nothing here is certain, so the person decides.
    public static func find(_ stored: [Stored], bank: [ImportedBooking], difference: Int, now: Date = .now, limit: Int = 6) -> [Doubt] {
        let past = stored.filter { $0.date <= now }.sorted { $0.date > $1.date }
        // The other way round than usual: what does the bank not know of ours? It sends whole days.
        let first = bank.map(\.date).min().map { Day.calendar.startOfDay(for: $0) }
        let within = past.filter { item in first.map { Day.calendar.startOfDay(for: item.date) >= $0 } ?? false }
        var known = bank.map { (day: Day.calendar.startOfDay(for: $0.date), cents: $0.cents, key: $0.key) }
        func take(_ fits: ((day: Date, cents: Int, key: String)) -> Bool) -> Bool {
            guard let i = known.firstIndex(where: fits) else { return false }
            known.remove(at: i)
            return true
        }
        var open = within.filter { item in !take { $0.key == item.key } }
        open.removeAll { item in take { $0.day == Day.calendar.startOfDay(for: item.date) && $0.cents == item.cents } }
        // Typed in by hand, the day may be a little off.
        open.removeAll { item in item.key.isEmpty && take { $0.cents == item.cents && abs($0.day.timeIntervalSince(item.date)) <= 3.5 * 86_400 } }
        let missing = Set(open.map(\.id))
        var doubts = open.map { Doubt(booking: $0, reason: .notAtBank, solves: $0.cents == difference) }

        // Outside these days only twins give a hint: a file and the bank may disagree about the day.
        // Two on one day are two purchases, as everywhere here.
        var used = missing
        for (_, list) in Dictionary(grouping: past, by: \.cents) where list.count > 1 {
            for (i, item) in list.enumerated() where !used.contains(item.id) {
                for other in list[(i + 1)...] where !used.contains(other.id) {
                    let days = Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: other.date), to: Day.calendar.startOfDay(for: item.date)).day ?? .max
                    if days > 5 { break }
                    guard days > 0, isAlike(item.name, other.name) else { continue }
                    // What the bank has just sent must stay, or the next fetch brings it back.
                    let isKnown = first.map { Day.calendar.startOfDay(for: item.date) >= $0 } ?? false
                    let (extra, stays) = isKnown ? (other, item) : (item, other)
                    if first.map({ Day.calendar.startOfDay(for: extra.date) >= $0 }) == true { continue }
                    doubts.append(Doubt(booking: extra, reason: .twin(stays.date), solves: extra.cents == difference))
                    used.formUnion([item.id, other.id])
                    break
                }
            }
        }
        func rank(_ d: Doubt) -> Int { (d.solves ? 0 : 2) + (d.reason == .notAtBank ? 0 : 1) }
        return Array(doubts.sorted { (rank($0), $1.booking.date) < (rank($1), $0.booking.date) }.prefix(limit))
    }

    /// One word of the shorter name stands in the other.
    private static func isAlike(_ a: String, _ b: String) -> Bool {
        func words(_ text: String) -> Set<String> { Set(CategoryRule.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && $0 != "gmbh" }) }
        let x = words(a), y = words(b)
        return x.isEmpty && y.isEmpty ? CategoryRule.fold(a) == CategoryRule.fold(b) : !x.isDisjoint(with: y)
    }
}

import Foundation

/// Finds out which posts of a month are already paid.
public enum PlanMatch {
    public struct Post: Sendable {
        public let id: UUID, name: String
        /// Negative for expenses.
        public let cents: Int
        /// The planned day, or nil.
        public let date: Date?
        public init(id: UUID, name: String, cents: Int, date: Date?) { self.id = id; self.name = name; self.cents = cents; self.date = date }
    }

    public struct Payment: Sendable {
        public let id: UUID, text: String, cents: Int, date: Date
        public init(id: UUID, text: String, cents: Int, date: Date) { self.id = id; self.text = text; self.cents = cents; self.date = date }
    }

    /// The planned day in a month: 31 means the last day of a short month.
    public static func date(day: Int, in month: Date) -> Date? {
        guard day > 0 else { return nil }
        let start = Analysis.startOfMonth(month), length = Day.calendar.range(of: .day, in: .month, for: start)!.count
        return Day.calendar.date(byAdding: .day, value: min(day, length) - 1, to: start)
    }

    /// The payment that belongs to each post. Every payment counts once.
    /// 1. same amount and name, 2. same amount near the day (or the only one
    /// in the month), 3. same name with up to 20 % difference.
    public static func find(_ posts: [Post], _ payments: [Payment], month: Date) -> [UUID: UUID] {
        let start = Analysis.startOfMonth(month), end = Day.calendar.date(byAdding: .month, value: 1, to: start)!
        let texts = Dictionary(payments.map { ($0.id, CategoryRule.fold($0.text)) }, uniquingKeysWith: { a, _ in a })
        var used: Set<UUID> = [], result: [UUID: UUID] = [:]

        func distance(_ post: Post, _ payment: Payment) -> Int {
            guard let date = post.date else { return payment.date >= start && payment.date < end ? 0 : .max }
            return abs(Day.calendar.dateComponents([.day], from: date, to: Day.calendar.startOfDay(for: payment.date)).day ?? .max)
        }
        func isNamed(_ post: Post, _ payment: Payment) -> Bool {
            let name = CategoryRule.fold(post.name), text = texts[payment.id] ?? ""
            let words = name.split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 4 }
            return !name.isEmpty && (text.contains(name) || words.contains { text.contains($0) })
        }
        func pass(_ days: Int, _ fits: (Post, Payment) -> Bool, onlyOne: Bool = false) {
            for post in posts where result[post.id] == nil {
                let found = payments.filter { !used.contains($0.id) && ($0.cents < 0) == (post.cents < 0) && distance(post, $0) <= days && fits(post, $0) }
                if onlyOne, post.date == nil, found.count != 1 { continue }
                guard let best = found.min(by: { distance(post, $0) < distance(post, $1) }) else { continue }
                used.insert(best.id)
                result[post.id] = best.id
            }
        }
        pass(10, { $0.cents == $1.cents && isNamed($0, $1) })
        pass(5, { $0.cents == $1.cents }, onlyOne: true)
        pass(10, { abs($0.cents - $1.cents) * 5 <= abs($0.cents) && isNamed($0, $1) })
        return result
    }
}

/// What the user ticked by hand: "2026-12" paid, "-2027-01" not paid.
public struct PlanMarks: Equatable, Sendable {
    public private(set) var text: String
    public init(_ text: String) { self.text = text }

    private static func key(_ month: Date) -> String {
        let c = Day.calendar.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    private var list: [String] { text.split(separator: ",").map(String.init) }

    /// Nil when nothing was ticked and the bookings decide.
    public func isPaid(in month: Date) -> Bool? {
        let key = Self.key(month)
        return list.contains(key) ? true : list.contains("-" + key) ? false : nil
    }

    public mutating func set(_ paid: Bool?, in month: Date) {
        let key = Self.key(month)
        var kept = list.filter { $0 != key && $0 != "-" + key }
        if let paid { kept.append(paid ? key : "-" + key) }
        text = kept.joined(separator: ",")
    }
}

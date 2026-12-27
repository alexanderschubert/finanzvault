import Foundation

public struct CategoryRule: Sendable {
    public let id: UUID
    public let keywords: [String]

    /// `keywords` is a comma-separated list.
    public init(id: UUID, keywords: String) {
        self.id = id
        self.keywords = keywords.split(separator: ",").map { Self.fold(String($0)) }.filter { !$0.isEmpty }
    }

    static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
    }

    /// The longest matching keyword wins, so "amazon prime" beats "amazon".
    public static func match(_ text: String, rules: [CategoryRule]) -> UUID? {
        let text = fold(text)
        var best: (UUID, Int)?
        for rule in rules {
            for word in rule.keywords where word.count > (best?.1 ?? 0) && text.contains(word) {
                best = (rule.id, word.count)
            }
        }
        return best?.0
    }
}

public struct Entry: Sendable {
    public let date: Date, cents: Int, category: UUID?
    public init(date: Date, cents: Int, category: UUID? = nil) {
        self.date = date; self.cents = cents; self.category = category
    }
}

public struct MonthTotal: Identifiable, Equatable, Sendable {
    public let month: Date
    public var income = 0
    /// Positive cents.
    public var expense = 0
    public var id: Date { month }

    public init(month: Date, income: Int = 0, expense: Int = 0) {
        self.month = month; self.income = income; self.expense = expense
    }
}

public struct BalancePoint: Identifiable, Equatable, Sendable {
    public let day: Date
    public let cents: Int
    public var id: Date { day }
}

public enum Analysis {
    /// For long lists: asks the calendar only when a date lies outside the stretch of the one before.
    struct Stretch {
        let unit: Calendar.Component
        private var last: DateInterval?
        init(_ unit: Calendar.Component) { self.unit = unit }
        mutating func start(of date: Date) -> Date {
            if let last, last.start <= date, date < last.end { return last.start }
            let new = Day.calendar.dateInterval(of: unit, for: date)!
            last = new
            return new.start
        }
    }

    public static func startOfMonth(_ date: Date) -> Date {
        Day.calendar.dateInterval(of: .month, for: date)!.start
    }

    /// The last `count` months, oldest first, including months without bookings.
    public static func months(_ entries: [Entry], count: Int, now: Date = .now) -> [MonthTotal] {
        let current = startOfMonth(now)
        var totals = (0..<count).reversed().map {
            MonthTotal(month: Day.calendar.date(byAdding: .month, value: -$0, to: current)!)
        }
        let index = Dictionary(uniqueKeysWithValues: totals.enumerated().map { ($1.month, $0) })
        var months = Stretch(.month)
        for entry in entries {
            guard let i = index[months.start(of: entry.date)] else { continue }
            if entry.cents >= 0 { totals[i].income += entry.cents } else { totals[i].expense -= entry.cents }
        }
        return totals
    }

    /// Net spending per category in positive cents. Refunds lower it.
    public static func spending(_ entries: [Entry], from: Date, to: Date) -> [UUID?: Int] {
        var result: [UUID?: Int] = [:]
        for entry in entries where entry.date >= from && entry.date < to {
            // Income without a category is not a refund.
            if entry.category == nil && entry.cents > 0 { continue }
            result[entry.category, default: 0] -= entry.cents
        }
        return result.filter { $0.value > 0 }
    }

    /// What was paid in these categories altogether, from a day on or from the
    /// beginning, up to today. Refunds lower it, but never below zero.
    public static func paid(_ entries: [Entry], in family: Set<UUID>, since: Date?, now: Date = .now) -> Int {
        max(0, -entries.reduce(0) { sum, entry in
            guard let category = entry.category, family.contains(category), entry.date <= now, since.map({ entry.date >= $0 }) ?? true else { return sum }
            return sum + entry.cents
        })
    }

    /// The balance at the end of each of the last `days` days, today included.
    public static func balances(_ entries: [Entry], opening: Int, days: Int, now: Date = .now) -> [BalancePoint] {
        let today = Day.calendar.startOfDay(for: now)
        let first = Day.calendar.date(byAdding: .day, value: 1 - days, to: today)!
        var perDay: [Date: Int] = [:]
        var balance = opening
        var stretch = Stretch(.day)
        for entry in entries {
            if entry.date < first { balance += entry.cents; continue }
            let day = stretch.start(of: entry.date)
            perDay[day, default: 0] += entry.cents
        }
        return (0..<days).map { offset in
            let day = Day.calendar.date(byAdding: .day, value: offset, to: first)!
            balance += perDay[day] ?? 0
            return BalancePoint(day: day, cents: balance)
        }
    }
}

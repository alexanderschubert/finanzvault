import Foundation

/// The dates of a booking that comes back.
public struct Recurrence: Equatable, Sendable {
    /// Months between two dates, 0 for weekly.
    public let months: Int
    /// Wanted day of the month: 31 gives 28 Feb and then 31 March.
    public let anchor: Int
    /// The last allowed day.
    public let end: Date?

    public init(months: Int, anchor: Int, end: Date? = nil) {
        self.months = max(0, months)
        self.anchor = min(31, max(1, anchor))
        self.end = end.map { Day.calendar.startOfDay(for: $0) }
    }

    public func next(after date: Date) -> Date {
        let calendar = Day.calendar, day = calendar.startOfDay(for: date)
        if months == 0 { return calendar.date(byAdding: .day, value: 7, to: day)! }
        let month = calendar.date(byAdding: .month, value: months, to: Analysis.startOfMonth(day))!
        let length = calendar.range(of: .day, in: .month, for: month)!.count
        return calendar.date(byAdding: .day, value: min(anchor, length) - 1, to: month)!
    }

    public func isOver(at date: Date) -> Bool { end.map { Day.calendar.startOfDay(for: date) > $0 } ?? false }

    /// Every date from `first` to `today`, and the one after them.
    public func due(from first: Date, today: Date) -> (dates: [Date], next: Date) {
        var date = Day.calendar.startOfDay(for: first), dates: [Date] = []
        while date <= today, !isOver(at: date) {
            dates.append(date)
            date = next(after: date)
        }
        return (dates, date)
    }

    /// How far the bank may be off: weekends and holidays move payments.
    public var tolerance: Int { months == 0 ? 3 : 5 }

    /// What it costs or brings in an average month.
    public func perMonth(_ cents: Int) -> Int {
        Int((Double(cents) * (months == 0 ? 52.0 / 12 : 1 / Double(months))).rounded())
    }

    /// The candidate with the same amount that is closest in time.
    public static func match(_ cents: Int, on date: Date, days: Int, in candidates: [(id: UUID, date: Date, cents: Int)]) -> UUID? {
        func distance(_ other: Date) -> Int {
            abs(Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: date), to: Day.calendar.startOfDay(for: other)).day ?? .max)
        }
        return candidates.filter { $0.cents == cents && distance($0.date) <= days }
            .min { distance($0.date) < distance($1.date) }?.id
    }
}

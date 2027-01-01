import Foundation

/// A stretch of time the booking list can be limited to.
public enum BookingPeriod: Hashable, Sendable {
    case all, lastDays(Int), month(Date), year(Date), day(Date)
    /// From the first to the last day, both included. Nil is open.
    case span(Date?, Date?)

    /// From the first moment to the first moment after it. Nil without a limit.
    public func range(now: Date = .now) -> Range<Date>? {
        let calendar = Day.calendar
        func span(_ unit: Calendar.Component, _ date: Date) -> Range<Date>? {
            calendar.dateInterval(of: unit, for: date).map { $0.start..<$0.end }
        }
        switch self {
        case .all: return nil
        case .lastDays(let days):
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            return calendar.date(byAdding: .day, value: -max(1, days), to: tomorrow)!..<tomorrow
        case .month(let date): return span(.month, date)
        case .year(let date): return span(.year, date)
        case .day(let date): return span(.day, date)
        case .span(nil, nil): return nil
        case .span(let first, let last):
            let start = first.map(calendar.startOfDay) ?? .distantPast
            let end = last.map { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0))! } ?? .distantFuture
            return start..<max(start, end)
        }
    }
}

/// One month: the balance it starts with, and its own result.
public struct MonthCarry: Equatable, Sendable {
    public let before: Int, sum: Int
    public var after: Int { before + sum }
    public init(before: Int, sum: Int) { (self.before, self.sum) = (before, sum) }
}

extension Analysis {
    /// The balance after the last booking of each month, from the first
    /// booking to today. The running month shows the balance of today.
    public static func monthEnds(_ entries: [Entry], opening: Int, now: Date = .now) -> [BalancePoint] {
        var balance = opening
        return monthSums(entries, now: now).map { balance += $0.cents; return BalancePoint(day: $0.day, cents: balance) }
    }

    /// What came in and went out in each month, from the first booking to today.
    public static func monthSums(_ entries: [Entry], now: Date = .now) -> [BalancePoint] {
        let past = entries.filter { $0.date <= now }
        guard let first = past.map(\.date).min() else { return [] }
        var sums: [Date: Int] = [:]
        var months = Stretch(.month)
        for entry in past { sums[months.start(of: entry.date), default: 0] += entry.cents }
        var month = startOfMonth(first), result: [BalancePoint] = []
        while month <= now {
            result.append(BalancePoint(day: month, cents: sums[month] ?? 0))
            month = Day.calendar.date(byAdding: .month, value: 1, to: month)!
        }
        return result
    }

    /// What each month takes over from the one before, and what it hands on. The balance at the end of
    /// a month is the start of the next one, so a debt is paid back by what comes in later.
    /// `month` is there as well when it has no bookings yet.
    public static func carries(_ entries: [Entry], opening: Int, including month: Date? = nil) -> [Date: MonthCarry] {
        var sums: [Date: Int] = [:]
        var months = Stretch(.month)
        for entry in entries { sums[months.start(of: entry.date), default: 0] += entry.cents }
        if let month { sums[startOfMonth(month), default: 0] += 0 }
        var balance = opening
        return Dictionary(uniqueKeysWithValues: sums.sorted { $0.key < $1.key }.map { day, sum in
            defer { balance += sum }
            return (day, MonthCarry(before: balance, sum: sum))
        })
    }

    /// The balance at the end of each day that has bookings.
    public static func dayEnds(_ entries: [Entry], opening: Int) -> [Date: Int] {
        var sums: [Date: Int] = [:]
        var days = Stretch(.day)
        for entry in entries { sums[days.start(of: entry.date), default: 0] += entry.cents }
        var balance = opening
        return Dictionary(uniqueKeysWithValues: sums.sorted { $0.key < $1.key }.map { balance += $0.value; return ($0.key, balance) })
    }
}

public enum IBAN {
    /// "de12 3456" and "DE123456" are the same number.
    public static func clean(_ text: String) -> String { text.uppercased().filter { $0.isLetter || $0.isNumber } }

    /// In groups of four, as on a bank card.
    public static func format(_ text: String) -> String {
        clean(text).enumerated().reduce(into: "") { result, item in
            if item.offset > 0, item.offset % 4 == 0 { result += " " }
            result.append(item.element)
        }
    }
}

import Foundation

/// When a credit card closes its bill and when the money leaves the bank.
public struct CardTerms: Equatable, Sendable {
    public struct Period: Equatable, Sendable {
        /// First and last day, both included.
        public let start: Date, end: Date
        /// The day the bill is paid, nil when unknown.
        public let due: Date?

        public func contains(_ date: Date) -> Bool {
            let day = Day.calendar.startOfDay(for: date)
            return day >= start && day <= end
        }
    }

    public struct Entry: Sendable {
        public let id: UUID, date: Date
        /// Negative for spending on the card.
        public let cents: Int
        public let isTransfer: Bool
        public init(id: UUID, date: Date, cents: Int, isTransfer: Bool) { self.id = id; self.date = date; self.cents = cents; self.isTransfer = isTransfer }
    }

    public struct Statement: Identifiable, Equatable, Sendable {
        public let period: Period
        /// What the bill asks for. Negative when the card owes money.
        public let cents: Int
        public let isClosed: Bool
        /// The day of the payment that settled it.
        public let paidOn: Date?
        public var id: Date { period.end }
        public var isSettled: Bool { isClosed && (cents <= 0 || paidOn != nil) }
    }

    public let billingDay: Int, dueDay: Int

    /// Nil without a billing day. `dueDay` 0 means unknown.
    public init?(billingDay: Int, dueDay: Int) {
        guard (1...31).contains(billingDay) else { return nil }
        self.billingDay = billingDay
        self.dueDay = (1...31).contains(dueDay) ? dueDay : 0
    }

    private func month(_ offset: Int, from date: Date) -> Date {
        Day.calendar.date(byAdding: .month, value: offset, to: Analysis.startOfMonth(date))!
    }

    /// The billing period a day belongs to.
    public func period(for date: Date) -> Period {
        let day = Day.calendar.startOfDay(for: date)
        var end = PlanMatch.date(day: billingDay, in: day)!
        if day > end { end = PlanMatch.date(day: billingDay, in: month(1, from: day))! }
        // One day after the bill before, so short months neither overlap nor leave a gap.
        let start = Day.calendar.date(byAdding: .day, value: 1, to: PlanMatch.date(day: billingDay, in: month(-1, from: end))!)!
        var due = PlanMatch.date(day: dueDay, in: end)
        if let same = due, same <= end { due = PlanMatch.date(day: dueDay, in: month(1, from: end)) }
        return Period(start: start, end: end, due: due)
    }

    /// The running bill and the ones before it, newest first.
    public func statements(_ entries: [Entry], count: Int, now: Date = .now) -> [Statement] {
        var periods = [period(for: now)]
        while periods.count < count { periods.append(period(for: Day.calendar.date(byAdding: .day, value: -1, to: periods.last!.start)!)) }

        // Oldest first: a payment found for one bill is no refund on the next.
        var payments: Set<UUID> = [], result: [Statement] = []
        for (index, period) in periods.enumerated().reversed() {
            let sum = entries.filter { !$0.isTransfer && !payments.contains($0.id) && $0.date <= now && period.contains($0.date) }.reduce(0) { $0 - $1.cents }
            let isClosed = index > 0
            var paidOn: Date?
            if isClosed, sum > 0 {
                let limit = Day.calendar.date(byAdding: .day, value: 45, to: period.end)!
                let match = entries.filter { $0.cents == sum && $0.date > period.end && $0.date <= limit && $0.date <= now && !payments.contains($0.id) }
                    .min { $0.date < $1.date }
                if let match {
                    payments.insert(match.id)
                    paidOn = match.date
                }
            }
            result.append(Statement(period: period, cents: sum, isClosed: isClosed, paidOn: paidOn))
        }
        return result.reversed()
    }

    /// The next bill the bank will collect: the closed one while it is open,
    /// else the running one with what is on it so far.
    public static func next(_ statements: [Statement], now: Date = .now) -> Statement? {
        let today = Day.calendar.startOfDay(for: now)
        if statements.count > 1, !statements[1].isSettled, let due = statements[1].period.due, due >= today { return statements[1] }
        return statements.first.flatMap { $0.cents > 0 ? $0 : nil }
    }
}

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
        /// Marked as a transfer, or the text says that a bill was paid.
        public let isTransfer: Bool
        /// The debit on the giro account that paid the bill, for a card that does not show the payment itself.
        public let isDebit: Bool
        public init(id: UUID, date: Date, cents: Int, isTransfer: Bool, isDebit: Bool = false) { (self.id, self.date, self.cents, self.isTransfer, self.isDebit) = (id, date, cents, isTransfer, isDebit) }
    }

    public struct Statement: Identifiable, Equatable, Sendable {
        public let period: Period
        /// What the bill asks for. Negative when the card owes money.
        public let cents: Int
        public let isClosed: Bool
        /// The day of the payment that settled it.
        public let paidOn: Date?
        /// What was paid then. Differs from `cents` when only a part was paid, or a purchase is missing here.
        public var paid = 0
        /// The booking of that payment.
        public var payment: UUID?
        /// The same when it stands on the giro account.
        public var debit: UUID?
        public var id: Date { period.end }
        public var isSettled: Bool { isClosed && (cents <= 0 || paidOn != nil && paid >= cents) }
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
        var payments: Set<UUID> = [], result: [Statement] = [], start: Date?
        func day(_ days: Int, after date: Date) -> Date { Day.calendar.date(byAdding: .day, value: days, to: date)! }
        func sum(_ period: Period) -> Int {
            entries.reduce(0) { !$1.isTransfer && !payments.contains($1.id) && $1.date <= now && period.contains($1.date) ? $0 - $1.cents : $0 }
        }
        func payment(of cents: Int, after end: Date, marked: Bool) -> Entry? {
            let limit = day(45, after: end)
            return entries.filter { $0.cents == cents && $0.date > end && $0.date <= limit && $0.date <= now && (!marked || $0.isTransfer) && !payments.contains($0.id) }.min { $0.date < $1.date }
        }
        for (index, usual) in periods.enumerated().reversed() {
            // One day after the bill before, also when that one closed a little earlier or later.
            var period = Period(start: start ?? usual.start, end: usual.end, due: usual.due), cents = sum(period)
            let isClosed = index > 0
            var match = isClosed && cents > 0 ? payment(of: cents, after: period.end, marked: false) : nil
            // Around weekends a bill closes on another day: the payment tells which one.
            if isClosed, match == nil {
                for shift in [-1, 1, -2, 2, -3, 3, -4, 4] {
                    let moved = Period(start: period.start, end: day(shift, after: usual.end), due: usual.due)
                    guard moved.end <= now else { continue }
                    let other = sum(moved)
                    guard other > 0, let found = payment(of: other, after: moved.end, marked: true) else { continue }
                    (period, cents, match) = (moved, other, found)
                    break
                }
            }
            // Another amount than the purchases here add up to, but paid before the next bill closed.
            if isClosed, match == nil, cents > 0 {
                let next = periods[index - 1].end
                match = entries.filter { $0.isTransfer && $0.cents > 0 && $0.date > period.end && $0.date <= next && $0.date <= now && !payments.contains($0.id) }.min { $0.date < $1.date }
            }
            if let match { payments.insert(match.id) }
            result.append(Statement(period: period, cents: cents, isClosed: isClosed, paidOn: match?.date, paid: match?.cents ?? 0, payment: match?.id, debit: match?.isDebit == true ? match?.id : nil))
            start = day(1, after: period.end)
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

    /// Reads from the bookings when the card closes its bill: on which day do the purchases
    /// add up to what was paid afterwards? Nil when they do not tell.
    public static func detect(_ entries: [Entry], now: Date = .now) -> CardTerms? {
        let since = Day.calendar.date(byAdding: .month, value: -14, to: now)!
        let list = entries.filter { $0.date <= now && $0.date >= since }.map { (day: Day.calendar.startOfDay(for: $0.date), entry: $0) }.sorted { $0.day < $1.day }
        let payments = list.filter { $0.entry.isTransfer && $0.entry.cents > 0 }, spent = list.filter { !$0.entry.isTransfer }
        guard !payments.isEmpty, !spent.isEmpty else { return nil }
        var best: (hits: Int, days: [Int], paid: [Date]) = (0, [], [])
        for day in 1...31 {
            guard let terms = CardTerms(billingDay: day, dueDay: 0) else { continue }
            var paid: [Date] = [], single = 0
            for payment in payments {
                let running = terms.period(for: payment.day)
                let bill = terms.period(for: Day.calendar.date(byAdding: .day, value: -1, to: running.start)!)
                let own = spent.filter { $0.day >= bill.start && $0.day <= bill.end }
                guard own.reduce(0, { $0 - $1.entry.cents }) == payment.entry.cents else { continue }
                paid.append(payment.day)
                if own.count == 1 { single += 1 }
            }
            // One purchase and one payment of the same amount says nothing about the day.
            guard paid.count > 1 || paid.count == 1 && single == 0 else { continue }
            if paid.count > best.hits { best = (paid.count, [day], paid) } else if paid.count == best.hits { best.days.append(day) }
        }
        guard best.hits > 0 else { return nil }
        let days = best.paid.map { Day.calendar.component(.day, from: $0) }, count = Dictionary(days.map { ($0, 1) }, uniquingKeysWith: +)
        let due = days.reversed().max { count[$0]! < count[$1]! } ?? 0
        // Without purchases on the days between, several fit: the middle is the least wrong.
        return CardTerms(billingDay: best.days[best.days.count / 2], dueDay: due)
    }
}

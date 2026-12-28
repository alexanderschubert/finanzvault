import Foundation

/// A fixed income or expense with a rhythm. It plans only and never books.
public struct PlanRhythm: Sendable {
    public enum State: Equatable, Sendable { case due, off, upcoming, ended }

    public let every: Int
    public let start: Date
    public let end: Date?

    /// `every` is the distance in months, `end` the last month.
    public init(every: Int, start: Date, end: Date? = nil) {
        self.every = max(1, every); self.start = start; self.end = end
    }

    public func state(in month: Date) -> State {
        let now = Self.index(month), first = Self.index(start)
        if now < first { return .upcoming }
        if let end, now > Self.index(end) { return .ended }
        return (now - first) % every == 0 ? .due : .off
    }

    static func index(_ date: Date) -> Int {
        let c = Day.calendar.dateComponents([.year, .month], from: date)
        return (c.year ?? 0) * 12 + (c.month ?? 0)
    }
}

public struct Installment: Identifiable, Equatable, Sendable {
    public let number: Int
    public let date: Date
    public let interest: Int
    /// Repaid by the regular installment.
    public let principal: Int
    /// Extra repayments since the installment before.
    public let extra: Int
    public let remaining: Int
    public var id: Int { number }
    public var amount: Int { interest + principal }
}

/// The installments of one calendar year together.
public struct LoanYear: Identifiable, Equatable, Sendable {
    public let year: Int, rows: [Installment]
    public var id: Int { year }
    public var interest: Int { rows.reduce(0) { $0 + $1.interest } }
    public var principal: Int { rows.reduce(0) { $0 + $1.principal } }
    public var extra: Int { rows.reduce(0) { $0 + $1.extra } }
    /// The debt at the end of the year.
    public var remaining: Int { rows.last?.remaining ?? 0 }

    public static func split(_ schedule: [Installment]) -> [LoanYear] {
        Dictionary(grouping: schedule) { Day.calendar.component(.year, from: $0.date) }
            .map { LoanYear(year: $0.key, rows: $0.value) }.sorted { $0.year < $1.year }
    }
}

/// A loan with a constant monthly installment. Extra repayments shorten it.
public struct LoanTerms: Sendable {
    public struct Extra: Sendable {
        public let date: Date, cents: Int
        public init(date: Date, cents: Int) { self.date = date; self.cents = cents }
    }

    /// A purchase in a fixed number of payments, as PayPal or Klarna offer it.
    public struct Plan: Equatable, Sendable {
        /// Days between two payments, 0 for a month.
        public let count: Int, stepDays: Int
        /// Interest and fees altogether. Nil: what the payments are above the price.
        public let fee: Int?
        public init(count: Int, stepDays: Int = 0, fee: Int? = nil) { self.count = count; self.stepDays = stepDays; self.fee = fee }
    }

    public let principal: Int, yearlyRate: Double, installment: Int, first: Date, extras: [Extra], plan: Plan?

    /// With a plan the yearly rate is only a note, and an installment of 0 splits the sum evenly.
    public init(principal: Int, yearlyRate: Double, installment: Int, first: Date, extras: [Extra] = [], plan: Plan? = nil) {
        self.plan = plan
        self.principal = principal; self.yearlyRate = yearlyRate
        self.installment = installment; self.first = first; self.extras = extras
    }

    /// Nil when the installment does not even cover the interest. `more` raises
    /// every installment after `day`, to try out what paying more would change.
    public func schedule(more: Int = 0, after day: Date = .distantFuture) -> [Installment]? {
        if let plan { return payments(plan) }
        guard principal > 0, installment > 0 else { return nil }
        let monthly = max(0, yearlyRate) / 1200
        guard installment > Int((Double(principal) * monthly).rounded()) else { return nil }
        let start = Day.calendar.startOfDay(for: first)
        var remaining = principal, result: [Installment] = [], previous = Date.distantPast
        while remaining > 0, result.count < 1200 {
            let date = Day.calendar.date(byAdding: .month, value: result.count, to: start)!
            let interest = Int((Double(remaining) * monthly).rounded())
            let paid = min(installment + (date > day ? more : 0) - interest, remaining)
            let extra = min(remaining - paid, extras.reduce(0) { $1.date > previous && $1.date <= date ? $0 + $1.cents : $0 })
            remaining -= paid + extra
            result.append(.init(number: result.count + 1, date: date, interest: interest, principal: paid,
                                extra: extra, remaining: remaining))
            previous = date
        }
        return remaining == 0 ? result : nil
    }

    /// Equal payments, the last one takes the cents that are left. Fees are spread over all of them.
    private func payments(_ plan: Plan) -> [Installment]? {
        guard principal > 0, installment >= 0, (1...600).contains(plan.count), plan.stepDays >= 0, plan.fee ?? 0 >= 0 else { return nil }
        let total = principal + (plan.fee ?? max(0, installment * plan.count - principal))
        let regular = installment > 0 && plan.count > 1 ? installment : total / plan.count, last = total - regular * (plan.count - 1)
        guard regular > 0, last > 0 else { return nil }
        let start = Day.calendar.startOfDay(for: first)
        var remaining = principal, before = 0, result: [Installment] = [], previous = Date.distantPast
        for index in 0..<plan.count where remaining > 0 {
            let date = plan.stepDays > 0 ? Day.calendar.date(byAdding: .day, value: index * plan.stepDays, to: start)! : Day.calendar.date(byAdding: .month, value: index, to: start)!
            let isLast = index == plan.count - 1, amount = isLast ? last : regular
            // The part of the price in everything paid so far.
            let upTo = isLast ? principal : Int((Double((index + 1) * regular) * Double(principal) / Double(total)).rounded())
            let planned = upTo - before, part = min(planned, remaining)
            before = upTo
            let fee = part == planned ? amount - planned : Int((Double(amount - planned) * Double(part) / Double(max(1, planned))).rounded())
            let extra = min(remaining - part, extras.reduce(0) { $1.date > previous && $1.date <= date ? $0 + $1.cents : $0 })
            remaining -= part + extra
            result.append(.init(number: index + 1, date: date, interest: fee, principal: part, extra: extra, remaining: remaining))
            previous = date
        }
        return result
    }

    /// The debt left on a day, assuming every installment was paid on time.
    public func remaining(on day: Date, in schedule: [Installment]) -> Int {
        let last = schedule.last { $0.date <= day }
        let since = extras.filter { $0.date > (last?.date ?? .distantPast) && $0.date <= day }.reduce(0) { $0 + $1.cents }
        return max(0, (last?.remaining ?? principal) - since)
    }
}

/// What was paid on a loan so far and what is left, counted from the same installments.
public struct LoanProgress: Equatable, Sendable {
    /// Paid installments, and what they add up to: `interest` and `principal` together.
    public let count: Int, paid: Int, interest: Int, principal: Int
    /// Extra repayments so far.
    public let extra: Int
    /// The debt without interest that is still to come.
    public let debt: Int
    /// All payments that are still to come, with interest and fees.
    public let toPay: Int
    /// Principal and extra repayments.
    public var repaid: Int { principal + extra }

    public init(_ terms: LoanTerms, _ schedule: [Installment], now: Date = .now, isPaid: (Installment) -> Bool) {
        let done = schedule.filter(isPaid), planned = schedule.reduce(0) { $0 + $1.extra }
        // More than the loan needs is not repaid. A later one is only planned.
        extra = min(planned, terms.extras.filter { $0.date <= now }.reduce(0) { $0 + $1.cents })
        count = done.count
        interest = done.reduce(0) { $0 + $1.interest }
        principal = done.reduce(0) { $0 + $1.principal }
        paid = interest + principal
        debt = max(0, terms.principal - principal - extra)
        toPay = schedule.reduce(0) { $0 + $1.amount } - paid + planned - extra
    }
}

/// An expense and an equal income in two own accounts within a week.
public struct TransferPair: Identifiable, Equatable, Sendable {
    public struct Side: Equatable, Sendable {
        public let id: UUID, account: UUID, date: Date, cents: Int
        public init(id: UUID, account: UUID, date: Date, cents: Int) {
            self.id = id; self.account = account; self.date = date; self.cents = cents
        }
    }

    public let out: Side, into: Side
    public var id: UUID { out.id }

    public static func find(_ sides: [Side], maxDays: Int = 7) -> [TransferPair] {
        let incomes = Dictionary(grouping: sides.filter { $0.cents > 0 }, by: \.cents)
        var used: Set<UUID> = [], pairs: [TransferPair] = []
        func distance(_ a: Side, _ b: Side) -> Int {
            abs(Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: a.date),
                                            to: Day.calendar.startOfDay(for: b.date)).day ?? .max)
        }
        for out in sides.filter({ $0.cents < 0 }).sorted(by: { $0.date < $1.date }) {
            let best = (incomes[-out.cents] ?? [])
                .filter { !used.contains($0.id) && $0.account != out.account && distance(out, $0) <= maxDays }
                .min { distance(out, $0) < distance(out, $1) }
            if let best {
                used.insert(best.id)
                pairs.append(.init(out: out, into: best))
            }
        }
        return pairs.sorted { $0.out.date > $1.out.date }
    }
}

/// One month next to the usual month: the average of up to six earlier
/// months that have bookings. Pass bookings without own transfers.
public struct MonthReport: Sendable {
    public struct Row: Sendable {
        public let entry: Entry, title: String
        public init(entry: Entry, title: String) { self.entry = entry; self.title = title }
    }
    public struct Change: Sendable, Equatable {
        public let category: UUID?, cents: Int, usual: Int
        public var percent: Int { usual > 0 ? Int((Double(cents - usual) / Double(usual) * 100).rounded()) : 0 }
    }

    public let total: MonthTotal
    /// Nil without earlier bookings.
    public let usual: MonthTotal?
    /// At least 25 % and 20 € away from the usual month, biggest first.
    public let notable: [Change]
    public let largest: [Row]
    /// Payees with an expense for the first time in 12 months.
    public let newPayees: [String]
    /// Part of the income that is left, in percent.
    public var savingsRate: Double? {
        total.income > 0 ? Double(total.income - total.expense) / Double(total.income) * 100 : nil
    }

    /// While the month runs, spending less than usual means nothing yet, so only increases count.
    public init(_ rows: [Row], month: Date, now: Date = .now) {
        let calendar = Day.calendar
        let start = Analysis.startOfMonth(month)
        let end = calendar.date(byAdding: .month, value: 1, to: start)!
        let entries = rows.map(\.entry)
        let running = now >= start && now < end
        total = Analysis.months(entries, count: 1, now: start)[0]

        let before = Analysis.months(entries, count: 7, now: start).dropLast().filter { $0.income != 0 || $0.expense != 0 }
        var average: MonthTotal?
        var changes: [Change] = []
        if !before.isEmpty {
            average = MonthTotal(month: start, income: before.reduce(0) { $0 + $1.income } / before.count,
                                 expense: before.reduce(0) { $0 + $1.expense } / before.count)
            var usualSpending: [UUID?: Int] = [:]
            for m in before {
                let next = calendar.date(byAdding: .month, value: 1, to: m.month)!
                for (id, cents) in Analysis.spending(entries, from: m.month, to: next) { usualSpending[id, default: 0] += cents }
            }
            let current = Analysis.spending(entries, from: start, to: end)
            for (id, sum) in usualSpending {
                let change = Change(category: id, cents: current[id] ?? 0, usual: sum / before.count)
                let difference = change.cents - change.usual
                if abs(difference) >= 2000, abs(change.percent) >= 25, difference > 0 || !running { changes.append(change) }
            }
        }
        usual = average
        notable = changes.sorted { abs($0.cents - $0.usual) > abs($1.cents - $1.usual) }

        let spent = rows.filter { $0.entry.cents < 0 }
        let inMonth = spent.filter { $0.entry.date >= start && $0.entry.date < end }
        largest = Array(inMonth.sorted { $0.entry.cents < $1.entry.cents }.prefix(5))
        let yearAgo = calendar.date(byAdding: .month, value: -12, to: start)!
        // "Markt 1234" and "MARKT 99" are the same payee.
        func key(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        var seen = Set(spent.filter { $0.entry.date >= yearAgo && $0.entry.date < start }.map { key($0.title) })
        var fresh: [String] = []
        if !before.isEmpty {
            for row in inMonth where !key(row.title).isEmpty && seen.insert(key(row.title)).inserted { fresh.append(row.title) }
        }
        newPayees = fresh
    }
}

public enum Tags {
    /// "Urlaub, auto,Urlaub" gives ["Urlaub", "auto"].
    public static func split(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The text with one tag more or less. A comma or # typed with it does no harm.
    public static func setting(_ tag: String, _ on: Bool, in text: String) -> String {
        let new = split(tag.replacing("#", with: "")), names = Set(new.map { $0.lowercased() })
        let kept = split(text)
        if on { return split((kept + new).joined(separator: ",")).joined(separator: ", ") }
        return kept.filter { !names.contains($0.lowercased()) }.joined(separator: ", ")
    }

    /// Another name in the same place. A name that is there already stays once.
    public static func renaming(_ old: String, to new: String, in text: String) -> String {
        let new = split(new.replacing("#", with: ""))
        guard !new.isEmpty else { return text }
        return split(split(text).flatMap { $0.lowercased() == old.lowercased() ? new : [$0] }.joined(separator: ",")).joined(separator: ", ")
    }

    public static func has(_ tag: String, in text: String) -> Bool { split(text).contains { $0.lowercased() == tag.lowercased() } }
}

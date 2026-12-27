import Foundation

/// What the person said about single installments, by month: "2026-12=+" paid, "=-" not paid, "=<id>" this booking.
public struct LoanMarks: Equatable, Sendable {
    public enum Mark: Equatable, Sendable { case paid, open, booking(UUID) }

    private var marks: [String: Mark] = [:]
    /// Payments every week or two need the day, monthly ones keep their mark when the day moves.
    private let daily: Bool

    public init(_ text: String, daily: Bool = false) {
        self.daily = daily
        for part in text.split(separator: ",") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            marks[pair[0]] = pair[1] == "+" ? .paid : pair[1] == "-" ? .open : UUID(uuidString: pair[1]).map(Mark.booking)
        }
    }

    public var text: String {
        marks.sorted { $0.key < $1.key }.map { key, mark in
            switch mark { case .paid: "\(key)=+"; case .open: "\(key)=-"; case .booking(let id): "\(key)=\(id.uuidString)" }
        }.joined(separator: ",")
    }

    public var bookings: Set<UUID> { Set(marks.values.compactMap { if case .booking(let id) = $0 { id } else { nil } }) }

    /// Without `daily` there is one installment a month.
    public subscript(_ date: Date) -> Mark? {
        get { marks[key(date)] }
        set {
            // A booking pays one installment only.
            if case .booking(let id) = newValue { free(id) }
            marks[key(date)] = newValue
        }
    }

    /// The booking pays something else now.
    public mutating func free(_ id: UUID) { marks = marks.filter { $0.value != .booking(id) } }

    private func key(_ date: Date) -> String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: date)
        return daily ? String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0) : String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
}

/// Finds the bookings that paid the installments of a loan.
public enum LoanPayments {
    public struct Payment: Equatable, Sendable {
        public let id: UUID, text: String, cents: Int, date: Date, category: UUID?, account: UUID?
        /// `cents` is what was paid, so positive.
        public init(id: UUID, text: String, cents: Int, date: Date, category: UUID?, account: UUID? = nil) {
            (self.id, self.text, self.cents, self.date, self.category, self.account) = (id, text, cents, date, category, account)
        }
    }

    public enum State: Equatable, Sendable {
        case paid(Payment)
        /// Ticked by hand.
        case ticked
        /// Past, but from before the first booking of this loan, or nothing is compared.
        case assumed
        /// The day has just passed, the bank may need a little.
        case due
        case open, upcoming

        public var isSettled: Bool { switch self { case .paid, .ticked, .assumed: true; case .due, .open, .upcoming: false } }
    }

    /// Words that stand in many bookings and say nothing about one loan.
    private static let common: Set<String> = ["kredit", "bank", "sparkasse", "rate", "raten", "darlehen", "finanzierung", "ratenkredit", "ratenzahlung", "gmbh"]

    /// By number of the installment. `payments` is nil when bookings should not be used, `categories` nil when any will do.
    /// A booking belongs to an installment with
    /// 1. the same amount and the name or category, up to 14 days away,
    /// 2. a similar amount and the name or category, up to 14 days away,
    /// 3. the same amount alone, up to 5 days away. Not with a chosen category.
    /// `isExact` leaves out 2 and 3: "PayPal" stands in many bookings, and small amounts repeat.
    /// Only a category the person chose still allows a similar amount.
    public static func find(_ schedule: [Installment], _ payments: [Payment]?, names: [String], categories: Set<UUID>? = nil,
                            marks: LoanMarks = .init(""), taken: Set<UUID> = [], isExact: Bool = false, now: Date = .now) -> [Int: State] {
        var result: [Int: State] = [:], used = taken
        let amounts = Set(schedule.map(\.amount)), top = amounts.max() ?? 0, all = payments ?? []
        for row in schedule {
            switch marks[row.date] {
            case .paid: result[row.number] = .ticked
            case .open: result[row.number] = .open
            case .booking(let id): if let own = all.first(where: { $0.id == id }) { result[row.number] = .paid(own); used.insert(id) }
            case nil: break
            }
        }
        let words = names.flatMap { CategoryRule.fold($0).split { !$0.isLetter && !$0.isNumber }.map(String.init) }.filter { $0.count >= 4 && !common.contains($0) }
        // Only a few bookings come near the amount, so only their texts are read.
        let near = all.filter { p in p.cents <= top * 6 / 5 && !used.contains(p.id) && categories.map { set in p.category.map(set.contains) ?? false } != false }
            .map { p in (payment: p, day: Day.calendar.startOfDay(for: p.date), known: categories != nil || { let text = CategoryRule.fold(p.text); return words.contains(where: text.contains) }()) }

        func pass(_ days: Int, _ fits: (Installment, Int, Bool) -> Bool) {
            var pairs: [(distance: Int, number: Int, payment: Payment)] = []
            for row in schedule where result[row.number] == nil {
                for item in near where !used.contains(item.payment.id) && abs(item.day.timeIntervalSince(row.date)) <= Double(days + 1) * 86_400 {
                    let distance = abs(Day.calendar.dateComponents([.day], from: row.date, to: item.day).day ?? .max)
                    if distance <= days, fits(row, item.payment.cents, item.known) { pairs.append((distance, row.number, item.payment)) }
                }
            }
            for pair in pairs.sorted(by: { ($0.distance, $0.number) < ($1.distance, $1.number) }) where result[pair.number] == nil && !used.contains(pair.payment.id) {
                result[pair.number] = .paid(pair.payment)
                used.insert(pair.payment.id)
            }
        }
        pass(14) { row, cents, known in known && cents == row.amount }
        if !isExact || categories != nil { pass(14) { row, cents, known in known && abs(cents - row.amount) * 5 <= row.amount } }
        if categories == nil, !isExact { pass(5) { row, cents, _ in cents == row.amount } }

        let first = schedule.first { if case .paid = result[$0.number] { true } else { false } }?.number
        for row in schedule where result[row.number] == nil {
            let late = Day.calendar.date(byAdding: .day, value: 7, to: row.date) ?? row.date
            result[row.number] = row.date > now ? .upcoming : first.map { row.number > $0 } != true ? .assumed : late > now ? .due : .open
        }
        return result
    }
}

import Foundation

/// When and how the money goes.
public enum PaymentKind: Codable, Equatable, Sendable {
    case now
    /// Arrives within seconds and cannot be called back.
    case instant
    case on(Date)
    case standing(StandingOrder)
}

/// The bank carries it out again and again, without this app.
public struct StandingOrder: Codable, Equatable, Sendable {
    public enum Rhythm: String, Codable, CaseIterable, Sendable {
        case weekly, twoWeeks, monthly, twoMonths, quarterly, halfYear, yearly
        var unit: String { self == .weekly || self == .twoWeeks ? "W" : "M" }
        var count: Int { switch self { case .weekly, .monthly: 1; case .twoWeeks, .twoMonths: 2; case .quarterly: 3; case .halfYear: 6; case .yearly: 12 } }
        public var title: String {
            switch self {
            case .weekly: loc("Wöchentlich"); case .twoWeeks: loc("Alle 2 Wochen"); case .monthly: loc("Monatlich"); case .twoMonths: loc("Alle 2 Monate")
            case .quarterly: loc("Vierteljährlich"); case .halfYear: loc("Halbjährlich"); case .yearly: loc("Jährlich")
            }
        }
    }
    public var first: Date, rhythm: Rhythm, last: Date?
    public init(first: Date, rhythm: Rhythm, last: Date? = nil) { (self.first, self.rhythm, self.last) = (first, rhythm, last) }

    /// 1 is Monday. In months, 99 is the last day, whatever its number.
    var day: Int {
        if rhythm.unit == "W" { return (Day.calendar.component(.weekday, from: first) + 5) % 7 + 1 }
        let day = Day.calendar.component(.day, from: first), length = Day.calendar.range(of: .day, in: .month, for: first)?.count ?? 31
        return day == length ? 99 : day
    }
}

/// What the bank lets this account do, and its limits. Kept with the access, so
/// the window shows only what works.
public struct PaymentOffer: Codable, Equatable, Sendable {
    /// Days ahead, from the first to the last one possible.
    public struct Days: Codable, Equatable, Sendable { public var from: Int, to: Int }
    public var now = false, instant = false
    public var dated: Days?, standing: Days?
    /// Empty means that the bank names no limits.
    var months: [Int] = [], weeks: [Int] = [], monthDays: [Int] = []

    /// Before the first contact nobody knows, so everything can be tried.
    public static let unknown = PaymentOffer(now: true, instant: true, dated: .init(from: 1, to: 90), standing: .init(from: 1, to: 90))

    public var rhythms: [StandingOrder.Rhythm] {
        StandingOrder.Rhythm.allCases.filter { r in
            let list = r.unit == "W" ? weeks : months
            return list.isEmpty ? r.unit == "M" : list.contains(r.count)
        }
    }

    public static func range(_ days: Days, at now: Date) -> ClosedRange<Date> {
        let today = Day.calendar.startOfDay(for: now)
        func day(_ n: Int) -> Date { Day.calendar.date(byAdding: .day, value: n, to: today) ?? today }
        let first = max(1, days.from)
        return day(first)...day(max(first, days.to))
    }

    /// What the bank would refuse, in words. nil when it fits.
    public func problem(with kind: PaymentKind, at now: Date) -> String? {
        func late(_ date: Date, _ days: Days) -> String? {
            let range = Self.range(days, at: now), day = Day.calendar.startOfDay(for: date)
            return range.contains(day) ? nil : loc("Möglich ist ein Tag vom \(Day.text(range.lowerBound)) bis \(Day.text(range.upperBound)).")
        }
        switch kind {
        case .now: return self.now ? nil : loc("Überweisungen bietet die Bank für dieses Konto nicht an.")
        case .instant: return instant ? nil : loc("Echtzeitüberweisungen bietet die Bank für dieses Konto nicht an.")
        case .on(let date):
            guard let dated else { return loc("Terminüberweisungen bietet die Bank für dieses Konto nicht an.") }
            return late(date, dated)
        case .standing(let order):
            guard let standing else { return loc("Daueraufträge bietet die Bank für dieses Konto nicht an.") }
            if let text = late(order.first, standing) { return text }
            if !rhythms.contains(order.rhythm) { return loc("Diese Wiederholung bietet die Bank nicht an.") }
            if order.rhythm.unit == "M", !monthDays.isEmpty, !monthDays.contains(order.day) { return loc("An diesem Tag im Monat führt die Bank keine Daueraufträge aus. Wähle zum Beispiel den 1. oder 15.") }
            if let last = order.last, last <= order.first { return loc("Das Ende muss nach dem ersten Mal liegen.") }
            return nil
        }
    }
}

extension PaymentKind {
    struct Order { let code: String, parameter: String, versions: [Int] }
    var order: Order {
        switch self {
        case .now: Order(code: "HKCCS", parameter: "HICCSS", versions: [1])
        case .instant: Order(code: "HKIPZ", parameter: "HIIPZS", versions: [2, 1])
        case .on: Order(code: "HKCSE", parameter: "HICSES", versions: [1])
        case .standing: Order(code: "HKCDE", parameter: "HICDES", versions: [1])
        }
    }
    /// What the order needs after the payment itself.
    func extra(_ version: Int) -> [[Segment.Value]] {
        switch self {
        // Never turn it into a normal transfer without asking.
        case .instant: version == 2 ? [[.text("N")]] : []
        case .standing(let s):
            [[BankClient.day(s.first), s.rhythm.unit, "\(s.rhythm.count)", "\(s.day)", s.last.map(BankClient.day) ?? ""].map(Segment.Value.text)]
        default: []
        }
    }
}

extension BankClient {
    /// What this account can do, after `open`.
    public func offer(for account: BankAccount) -> PaymentOffer {
        func can(_ kind: PaymentKind) -> [String]? {
            guard !account.isCard, !account.iban.isEmpty, form(kind) != nil, let version = version(of: kind.order.parameter, in: kind.order.versions),
                  allows(kind.order.code, account) || !listsEverything else { return nil }
            return parameters.first { $0.name == kind.order.parameter && $0.version == version }?.group(4).map(\.text)
        }
        func days(_ from: String, _ to: String) -> PaymentOffer.Days { .init(from: Int(from) ?? 1, to: Int(to).flatMap { $0 > 0 ? $0 : nil } ?? 365) }
        /// "010306" are 1, 3, and 6. "00" stands for all.
        func pairs(_ text: String) -> [Int] {
            let list = stride(from: 0, to: text.count - 1, by: 2).compactMap { Int(text.dropFirst($0).prefix(2)) }
            return list.contains(0) ? [] : list
        }
        var out = PaymentOffer()
        out.now = can(.now) != nil
        out.instant = can(.instant) != nil
        if let p = can(.on(.now)) { out.dated = days(p.first ?? "", p.count > 1 ? p[1] : "") }
        if let p = can(.standing(.init(first: .now, rhythm: .monthly))), p.count >= 5 {
            out.standing = days(p[1], p[2])
            (out.months, out.monthDays) = (pairs(p[3]), pairs(p[4]))
            // No weeks named means no weeks, but "00" means all of them.
            out.weeks = p.count > 5 && !p[5].isEmpty ? (pairs(p[5]).isEmpty ? [1, 2] : pairs(p[5])) : []
        }
        return out
    }

    /// Instant payments may have a list of forms of their own.
    func form(_ kind: PaymentKind) -> Payment.Form? {
        let own = kind == .instant ? parameters.filter { $0.name == "HIIPZS" }.flatMap { $0.group(4).map(\.text) } : []
        return Payment.Form.best(of: own) ?? Payment.Form.best(of: parameters.filter { $0.name == "HISPAS" }.flatMap { $0.group(4).map(\.text) })
    }
}

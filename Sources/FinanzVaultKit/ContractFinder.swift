import Foundation

public enum ContractKind: String, CaseIterable, Sendable {
    case subscription, phone, insurance, energy, home, sport, fees, other

    /// The first kind whose words stand in the text.
    public static func guess(_ text: String) -> ContractKind {
        let text = CategoryRule.fold(text), words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        // Short names count only as whole words.
        func has(_ list: [String]) -> Bool { list.contains { let w = CategoryRule.fold($0); return w.count <= 4 ? words.contains(w) : text.contains(w) } }
        if has(["versicherung", "haftpflicht", "huk", "allianz", "axa", "ergo", "devk", "krankenkasse", "hausrat", "rechtsschutz", "lebensvers"]) { return .insurance }
        if has(["rundfunk", "beitragsservice", "kontoführung", "steuer", "gebühr"]) { return .fees }
        if has(["telekom", "vodafone", "telefonica", "o2", "1&1", "mobilfunk", "internet", "congstar", "drillisch", "klarmobil", "freenet", "kabel"]) { return .phone }
        if has(["stadtwerke", "strom", "gas", "wasser", "energie", "vattenfall", "eon", "enbw", "gasag", "fernwärme"]) { return .energy }
        if has(["miete", "hausverwaltung", "wohnungsbau", "nebenkosten", "garage", "stellplatz", "immobilien"]) { return .home }
        if has(["fitness", "mcfit", "studio", "verein", "sport", "gym"]) { return .sport }
        if has(["netflix", "spotify", "disney", "prime", "apple", "google", "youtube", "adobe", "microsoft", "openai", "anthropic", "dazn", "sky", "wow", "audible", "zeitung", "abo", "icloud", "dropbox", "playstation", "xbox", "videodienst", "streaming"]) { return .subscription }
        return .other
    }
}

/// Finds payments that come back with the same payee: contracts and subscriptions.
public enum ContractFinder {
    public struct Item: Sendable {
        public let id: UUID, date: Date, cents: Int, payee: String, purpose: String, key: String, account: UUID, category: UUID?
        /// `cents` is what was paid, so positive. `key` comes from `key(payee:purpose:)`.
        public init(id: UUID, date: Date, cents: Int, payee: String, purpose: String, key: String, account: UUID, category: UUID?) {
            (self.id, self.date, self.cents, self.payee, self.purpose) = (id, date, cents, payee, purpose)
            (self.key, self.account, self.category) = (key, account, category)
        }
    }

    public struct Found: Identifiable, Sendable {
        public let key: String, name: String, kind: ContractKind
        /// The last amount, and months between two payments.
        public let cents: Int, months: Int
        /// Oldest first.
        public let payments: [Item]
        public var id: String { "\(key)|\(months)|\(cents)" }
        public var first: Date { payments[0].date }
        public var last: Date { payments[payments.count - 1].date }
    }

    /// The payee, whatever the bank adds to the name. A shop paid with PayPal is the shop.
    public static func key(payee: String, purpose: String) -> String {
        let key = PayeeGroup.key(.init(id: UUID(), payee: payee, purpose: purpose, category: nil))
        return key.hasPrefix("paypal ") ? String(key.dropFirst(7)) : key
    }

    public static func name(payee: String, purpose: String) -> String {
        PayeeGroup.shop(.init(id: UUID(), payee: payee, purpose: purpose, category: nil)) ?? (payee.isEmpty ? purpose : payee)
    }

    /// The same payment on the account and at PayPal counts once.
    public static func once(_ items: [Item]) -> [Item] {
        var kept: [Item] = []
        for item in items.sorted(by: { $0.date < $1.date }) {
            let twin = kept.reversed().prefix { days($0.date, item.date) <= 5 }.contains { $0.cents == item.cents && $0.account != item.account }
            if !twin { kept.append(item) }
        }
        return kept
    }

    /// Only what still runs. The most expensive ones come first.
    public static func find(_ items: [Item], now: Date = .now) -> [Found] {
        var out: [Found] = []
        for (key, list) in Dictionary(grouping: items.filter { $0.cents > 0 && !$0.key.isEmpty && $0.date <= now }, by: \.key) where list.count > 1 {
            for (series, months) in split(once(list)) {
                guard let last = series.last, days(last.date, now) <= Int(Double(months) * 30.5) + max(12, months * 5) else { continue }
                let text = series.suffix(3).map { "\($0.payee) \($0.purpose)" }.joined(separator: " ")
                out.append(Found(key: key, name: name(payee: last.payee, purpose: last.purpose), kind: .guess(text), cents: last.cents, months: months, payments: series))
            }
        }
        return out.sorted { ($0.cents * 12 / $0.months, $1.name) > ($1.cents * 12 / $1.months, $0.name) }
    }

    /// One payee can have several contracts. All payments together are tried first, then those of similar amounts.
    static func split(_ list: [Item]) -> [([Item], Int)] {
        if let months = rhythm(list), isSteady(list) { return [(list, months)] }
        var groups: [[Item]] = []
        for item in list.sorted(by: { $0.cents < $1.cents }) {
            if let last = groups.last?.last, Double(item.cents) <= Double(last.cents) * 1.03 { groups[groups.count - 1].append(item) } else { groups.append([item]) }
        }
        var series = groups.map { $0.sorted { $0.date < $1.date } }.compactMap { group in rhythm(group).map { (group, $0) } }.sorted { $0.0[0].date < $1.0[0].date }
        // A new price: one series ends where the next begins.
        var i = 0
        while i < series.count {
            if let j = series.indices.first(where: { j in
                j > i && series[j].1 == series[i].1 && fits(series[i].0.last!.date, series[j].0[0].date, series[i].1)
                    && (0.6...1.7).contains(Double(series[j].0[0].cents) / Double(series[i].0.last!.cents))
            }) {
                series[i].0 += series[j].0
                series.remove(at: j)
            } else { i += 1 }
        }
        // In a shop some amounts always happen to fall into a rhythm. So nearly all payments have to belong
        // to a series, or the amount is the same every month, like a subscription beside purchases.
        let covered = series.reduce(0) { $0 + $1.0.count }
        if covered * 5 >= list.count * 4 { return series }
        return series.filter { items, months in months == 1 && items.count >= 4 && Set(items.suffix(4).map(\.cents)).count == 1 }
    }

    /// Months between the payments, nil when they do not come regularly.
    static func rhythm(_ list: [Item]) -> Int? {
        guard list.count > 1 else { return nil }
        let gaps = zip(list, list.dropFirst()).map { days($0.date, $1.date) }, middle = gaps.sorted()[gaps.count / 2]
        guard let months = [1, 3, 6, 12].first(where: { near(middle, $0) }), list.count >= (months >= 6 ? 2 : 3) else { return nil }
        // One may be missing or late. Two payments alone have to be nearly equal.
        let good = zip(list, list.dropFirst()).count { fits($0.date, $1.date, months) || months == 1 && near(days($0.date, $1.date), 2) }
        guard Double(good) >= Double(gaps.count) * 0.8 else { return nil }
        if list.count == 2, Double(abs(list[0].cents - list[1].cents)) > Double(max(list[0].cents, list[1].cents)) * 0.1 { return nil }
        return months
    }

    /// Shopping once a month is no contract: there the amounts jump. A new price or a yearly settlement may be among them.
    static func isSteady(_ list: [Item]) -> Bool {
        let steps = zip(list, list.dropFirst()).count { abs($0.cents - $1.cents) * 20 <= $0.cents }
        return Double(steps) >= Double(list.count - 1) * 0.6
    }

    private static func fits(_ a: Date, _ b: Date, _ months: Int) -> Bool { near(days(a, b), months) }
    private static func near(_ days: Int, _ months: Int) -> Bool {
        let wanted = Double(months) * 30.44
        return abs(Double(days) - wanted) <= (months == 1 ? 6 : months == 12 ? 20 : 12)
    }
    private static func days(_ a: Date, _ b: Date) -> Int {
        abs(Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: a), to: Day.calendar.startOfDay(for: b)).day ?? .max)
    }
}

/// How long a contract runs and until when it can be cancelled.
public struct ContractTerm: Equatable, Sendable {
    public enum Unit: String, CaseIterable, Sendable { case day, week, month }
    /// What happens after the agreed end.
    public enum After: Equatable, Sendable { case ends, open, extends(Int) }

    public let end: Date?, after: After, notice: Int, unit: Unit, cancelled: Date?

    /// `end` is the last day of the agreed time, `cancelled` the last day after a cancellation.
    public init(end: Date?, after: After = .open, notice: Int = 0, unit: Unit = .month, cancelled: Date? = nil) {
        self.end = end.map(Day.calendar.startOfDay); self.after = after; self.notice = max(0, notice); self.unit = unit
        self.cancelled = cancelled.map(Day.calendar.startOfDay)
    }

    /// The last day that is fixed right now. Nil when it runs on without one.
    public func currentEnd(_ now: Date = .now) -> Date? {
        if let cancelled { return cancelled }
        guard let end else { return nil }
        let today = Day.calendar.startOfDay(for: now)
        if end >= today { return end }
        switch after {
        case .ends: return end
        case .open: return nil
        case .extends(let months): return extended(end, by: months) { $0 >= today }
        }
    }

    public func isOver(_ now: Date = .now) -> Bool {
        let today = Day.calendar.startOfDay(for: now)
        if let cancelled { return cancelled < today }
        return after == .ends && end.map { $0 < today } ?? false
    }

    /// The next chance: cancel until `by`, then it ends on `to`. Nil when it ends by itself or is over.
    public func nextChance(_ now: Date = .now) -> (by: Date, to: Date)? {
        guard cancelled == nil, after != .ends || end == nil else { return nil }
        let today = Day.calendar.startOfDay(for: now)
        // Without a fixed end it can be cancelled any day.
        guard let end else { return notice > 0 ? (today, later(today)) : nil }
        if deadline(end) >= today { return (deadline(end), end) }
        guard case .extends(let months) = after else { return (today, max(end, later(today))) }
        let next = extended(end, by: months) { deadline($0) >= today }
        return (deadline(next), next)
    }

    public func deadline(_ end: Date) -> Date { shift(end, -notice) }
    private func later(_ day: Date) -> Date { shift(day, notice) }

    private func shift(_ day: Date, _ count: Int) -> Date {
        switch unit {
        case .day: Day.calendar.date(byAdding: .day, value: count, to: day)!
        case .week: Day.calendar.date(byAdding: .day, value: 7 * count, to: day)!
        case .month: Self.months(day, count)
        }
    }

    private func extended(_ end: Date, by months: Int, _ fits: (Date) -> Bool) -> Date {
        var count = 0, date = end
        // Always from the first end, so the 31st stays the last day.
        while !fits(date), count < 1200 { count += max(1, months); date = Self.months(end, count) }
        return date
    }

    /// The last day of a month stays the last day.
    private static func months(_ day: Date, _ count: Int) -> Date {
        let moved = Day.calendar.date(byAdding: .month, value: count, to: day)!, next = Day.calendar.date(byAdding: .day, value: 1, to: day)!
        guard Day.calendar.component(.day, from: next) == 1, let month = Day.calendar.dateInterval(of: .month, for: moved) else { return moved }
        return Day.calendar.date(byAdding: .day, value: -1, to: month.end)!
    }
}

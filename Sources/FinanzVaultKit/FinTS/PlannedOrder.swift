import Foundation

/// A transfer or standing order that waits at the bank.
public struct PlannedOrder: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The own account it leaves from.
    public var from: String
    public var payee: String, iban: String, cents: Int, purpose: String
    /// The day of a single transfer, or the first day of a standing order.
    public var first: Date
    /// "M" or "W" with the number of months or weeks. nil: only once.
    public var unit: String?, count = 1
    public var last: Date?
    /// The bank named it. False for one just made here, until the next look.
    public var isConfirmed = true

    public var isStanding: Bool { unit != nil }

    /// The next day it is carried out, nil when it is over.
    public func next(after now: Date) -> Date? {
        let today = Day.calendar.startOfDay(for: now)
        guard let unit else { return first >= today ? first : nil }
        for i in 0..<2_000 {
            // From the first day each time, so the 31st does not slip to the 28th for good.
            guard let day = Day.calendar.date(byAdding: unit == "W" ? .day : .month, value: i * max(1, count) * (unit == "W" ? 7 : 1), to: first) else { return nil }
            if let last, day > last { return nil }
            if day >= today { return day }
        }
        return nil
    }

    public var rhythm: String {
        guard let unit else { return loc("Einmal") }
        if let known = StandingOrder.Rhythm.allCases.first(where: { $0.unit == unit && $0.count == count }) { return known.title }
        return loc("Alle \(count) \(unit == "W" ? loc("Wochen") : loc("Monate"))")
    }

    /// What a standing order costs in an average month, 0 for a single transfer.
    public var perMonth: Int {
        guard let unit else { return 0 }
        return Int((Double(cents) * (unit == "W" ? 52.0 / 12 : 1) / Double(max(1, count))).rounded())
    }

    /// One that was just sent from here.
    public init?(_ payment: Payment, from iban: String) {
        (id, from, payee, self.iban, cents, purpose, isConfirmed) = (payment.id, iban, payment.payee, payment.iban, payment.cents, payment.purpose, false)
        switch payment.kind {
        case .on(let day): first = day
        case .standing(let order): (first, unit, count, last) = (order.first, order.rhythm.unit, order.rhythm.count, order.last)
        default: return nil
        }
    }

    /// From the order as the bank keeps it. `details` belong to a standing order.
    init?(xml: Data, id: String, from: String, details: [Segment.Value]?) {
        let text = String(decoding: xml, as: UTF8.self)
        func tag(_ name: String, in text: Substring) -> Substring? {
            guard let regex = try? Regex("<(?:[A-Za-z0-9]+:)?\(name)(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9]+:)?\(name)>", as: (Substring, Substring).self) else { return nil }
            return text.firstMatch(of: regex)?.output.1
        }
        func plain(_ part: Substring?) -> String {
            var out = String(part ?? "").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
            for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] { out = out.replacingOccurrences(of: a, with: b) }
            return out
        }
        func day(_ text: String) -> Date? {
            let digits = text.filter(\.isNumber).prefix(8)
            return digits.count == 8 ? Day.parse("\(digits.suffix(2)).\(digits.dropFirst(4).prefix(2)).\(digits.prefix(4))") : nil
        }
        guard let part = tag("CdtTrfTxInf", in: text[...]), let amount = Money.parse(plain(tag("InstdAmt", in: part)).replacingOccurrences(of: ".", with: ",")), amount > 0,
              let account = tag("CdtrAcct", in: part).flatMap({ tag("IBAN", in: $0) }) else { return nil }
        (payee, iban, cents, purpose) = (plain(tag("Cdtr", in: part).flatMap { tag("Nm", in: $0) }), IBAN.clean(plain(account)), amount, plain(tag("Ustrd", in: part)))
        if let details {
            guard let start = details.first.flatMap({ day($0.text) }), details.count >= 3 else { return nil }
            (first, unit, count, last) = (start, details[1].text == "W" ? "W" : "M", max(1, Int(details[2].text) ?? 1), details.count > 4 ? day(details[4].text) : nil)
        } else {
            guard let wish = day(plain(tag("ReqdExctnDt", in: text[...]))) else { return nil }
            first = wish
        }
        self.from = from
        self.id = id.isEmpty ? "\(from)-\(iban)-\(cents)-\(BankClient.day(first))" : id
    }
}

extension BankClient {
    /// Standing orders and dated transfers of one account. Only reads.
    public func planned(of account: BankAccount) async throws -> [PlannedOrder] {
        let formats = parameters.filter { $0.name == "HISPAS" }.flatMap { $0.group(4).map(\.text) }.filter { $0.contains("pain.001") }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let place = address(account, international: true), list = formats.map(Wire.escape).joined(separator: ":")
        var out: [PlannedOrder] = [], asked = false
        for (order, answer, parameter, extra) in [("HKCDB", "HICDB", "HICDBS", [""]), ("HKCSB", "HICSB", "HICSBS", ["", ""])] {
            guard !account.isCard, !account.iban.isEmpty, !formats.isEmpty, version(of: parameter, in: [1]) != nil, allows(order, account) || !listsEverything else { continue }
            asked = true
            try await pages(order, 1, [place, list] + extra) { reply in
                for part in reply.all(answer) {
                    guard let xml = part.value(3).data else { continue }
                    if let new = PlannedOrder(xml: xml, id: part.text(4), from: account.iban, details: order == "HKCDB" ? part.group(5) : nil) { out.append(new) }
                }
            }
        }
        guard asked else { throw BankError.unsupported(loc("Geplante Zahlungen")) }
        return out
    }
}

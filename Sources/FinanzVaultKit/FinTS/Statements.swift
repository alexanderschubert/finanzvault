import Foundation

/// Booked transactions of one account as the bank delivers them.
public struct BankStatement: Equatable, Sendable {
    public var bookings: [ImportedBooking] = []
    /// Entries in another currency than euro.
    public var foreign = 0
    /// Entries that could not be read.
    public var unreadable = 0
    /// False when the bookings do not add up to the balances in the same file.
    public var addsUp = true
    /// Only credit cards send their balance along.
    public var balance: Int?
    /// Announced, but not booked yet.
    public var pending: [ImportedBooking] = []

    public init(bookings: [ImportedBooking] = [], foreign: Int = 0, unreadable: Int = 0, addsUp: Bool = true) {
        self.bookings = bookings; self.foreign = foreign; self.unreadable = unreadable; self.addsUp = addsUp
    }

    static func + (a: Self, b: Self) -> Self {
        var sum = Self(bookings: a.bookings + b.bookings, foreign: a.foreign + b.foreign, unreadable: a.unreadable + b.unreadable, addsUp: a.addsUp && b.addsUp)
        sum.balance = a.balance ?? b.balance
        sum.pending = a.pending + b.pending
        return sum
    }

    /// For an answer that only lists what is not booked yet.
    var asPending: BankStatement {
        var out = BankStatement()
        out.pending = bookings + pending
        return out
    }

    static func squeeze(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// "12,", "12,5" and "12.50", never with thousands separators.
    static func cents(_ text: String) -> Int? {
        let parts = text.split(omittingEmptySubsequences: false, whereSeparator: { ",.".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), !parts[0].isEmpty, parts.joined().allSatisfy({ $0.isASCII && $0.isNumber }), parts[0].count < 14 else { return nil }
        var fraction = parts.count == 2 ? parts[1] : ""
        while fraction.count > 2, fraction.last == "0" { fraction.removeLast() }
        guard fraction.count <= 2, let euros = Int(parts[0]) else { return nil }
        return euros * 100 + (Int(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0)
    }
}

/// What a statement file says about one account.
struct StatementPart {
    var account = "", statement = BankStatement(), closing: DayBalance?
}

public struct DayBalance: Equatable, Sendable {
    public let date: Date, cents: Int
    public init(date: Date, cents: Int) { (self.date, self.cents) = (date, cents) }
}

/// The older format (MT 940) that most banks still send.
enum MT940 {
    static func read(_ data: Data) -> BankStatement { accounts(data).reduce(BankStatement()) { $0 + $1.statement } }

    /// One part per message. An account can have several.
    static func accounts(_ data: Data) -> [StatementPart] {
        // The standard says Latin-1, some banks send UTF-8.
        let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let lines = raw.replacingOccurrences(of: "@@", with: "\n").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var fields: [(tag: String, text: String)] = []
        for line in lines {
            if let match = line.prefixMatch(of: /:(\d{2}[A-Z]?|NS):/) {
                fields.append((String(match.1), String(line[match.range.upperBound...])))
            } else if line == "-" {
                fields.append(("-", ""))
            } else if let last = fields.indices.last, fields[last].tag != "-" {
                fields[last].text += line
            }
        }

        var parts: [StatementPart] = [], part = StatementPart()
        var out = BankStatement(), currency = "EUR", opening: Int?, sum = 0, opened: Date?
        func close() {
            part.statement = out
            if part.closing != nil || out != BankStatement() { parts.append(part) }
            (out, part) = (BankStatement(), StatementPart())
        }
        for (i, field) in fields.enumerated() {
            switch field.tag {
            case "25":
                close()
                part.account = field.text.trimmingCharacters(in: .whitespaces)
            // Pending transactions have no opening balance, only a limit in the currency.
            case "34F": currency = String(field.text.prefix(3))
            case "60F", "60M":
                guard let b = balance(field.text) else { out.unreadable += 1; continue }
                (opening, sum, currency, opened) = (b.cents, 0, b.currency, b.date)
            case "62F", "62M":
                if let start = opening, let end = balance(field.text), start + sum != end.cents { out.addsUp = false }
                if currency == "EUR", let end = balance(field.text), let day = end.date { part.closing = .init(date: day, cents: end.cents) }
                opening = nil
            case "61":
                let details = fields.indices.contains(i + 1) && fields[i + 1].tag == "86" ? fields[i + 1].text : ""
                guard let entry = entry(field.text, opened: opened) else { out.unreadable += 1; continue }
                sum += entry.cents
                guard currency == "EUR" else { out.foreign += 1; continue }
                let text = describe(details)
                out.bookings.append(.init(date: entry.date, payee: text.payee, purpose: text.purpose, cents: entry.cents,
                                          details: .init(kind: text.kind, value: entry.value, account: text.account, bic: text.bic)))
            default: break
            }
        }
        close()
        return parts
    }

    /// C261224EUR1234,56
    private static func balance(_ text: String) -> (cents: Int, currency: String, date: Date?)? {
        guard let m = text.firstMatch(of: /^([CD])(\d{6})([A-Z]{3})([\d,]+)/), let cents = BankStatement.cents(String(m.4)) else { return nil }
        return (m.1 == "D" ? -cents : cents, String(m.3), day(String(m.2)))
    }

    /// 2612241224DR12,00N033NONREF: value day, booking day, direction, amount.
    private static func entry(_ text: String, opened: Date?) -> (date: Date, value: Date, cents: Int)? {
        guard let m = text.firstMatch(of: /^(\d{6})(\d{4})?(RC|RD|C|D)([A-Z])?([\d,]+)N/),
              let cents = BankStatement.cents(String(m.5)), let value = day(String(m.1)) else { return nil }
        var date = value
        if let short = m.2 {
            // The booking day has no year: take the one closest to the value day.
            let year = Day.calendar.component(.year, from: value)
            let options = [year - 1, year, year + 1].compactMap { Day.parse("\(short.suffix(2)).\(short.prefix(2)).\($0)") }
            guard let best = options.min(by: { abs($0.timeIntervalSince(value)) < abs($1.timeIntervalSince(value)) }) else { return nil }
            date = best
        } else if let opened { date = opened }
        // RC takes a credit back, RD a debit.
        return (date, value, m.3 == "C" || m.3 == "RD" ? cents : -cents)
    }

    private static func day(_ yymmdd: String) -> Date? {
        Day.parse("\(yymmdd.suffix(2)).\(yymmdd.dropFirst(2).prefix(2)).20\(yymmdd.prefix(2))")
    }

    /// 177?00ONLINE-UEBERWEISUNG?20SVWZ+Text?32Name
    private static func describe(_ text: String) -> (payee: String, purpose: String, kind: String, account: String, bic: String) {
        guard text.dropFirst(3).first == "?" else { return ("", BankStatement.squeeze(text), "", "", "") }
        var fields: [Int: String] = [:], lines: [String] = []
        for part in text.dropFirst(4).split(separator: "?") {
            guard let number = Int(part.prefix(2)) else { continue }
            let value = String(part.dropFirst(2))
            fields[number, default: ""] += value
            if (20...29).contains(number) || (60...63).contains(number) { lines.append(value) }
        }
        let payee = BankStatement.squeeze((fields[32] ?? "") + (fields[33] ?? ""))
        var purpose = BankStatement.squeeze(purpose(lines))
        if purpose.isEmpty { purpose = BankStatement.squeeze(fields[0] ?? "") }
        return (payee, purpose, fields[0] ?? "", fields[31] ?? "", fields[30] ?? "")
    }

    /// Only the text after SVWZ+, when the lines carry SEPA marks.
    private static func purpose(_ lines: [String]) -> String {
        func mark(_ line: String) -> Substring? {
            let head = line.prefix(5)
            return head.count == 5 && head.last == "+" && head.dropLast().allSatisfy { $0.isUppercase || $0.isNumber } ? head.dropLast() : nil
        }
        guard let first = lines.first, mark(first) != nil else { return lines.joined() }
        var texts: [Substring: String] = [:], current: Substring = ""
        for line in lines {
            if let new = mark(line) { current = new; texts[current] = String(line.dropFirst(5)) } else { texts[current, default: ""] += line }
            // Full lines have 27 characters. A shorter one lost a space at its end.
            if line.count < 27 { texts[current, default: ""] += " " }
        }
        return texts["SVWZ"] ?? ""
    }
}

/// The newer format (camt.052, XML).
enum Camt {
    static func read(_ data: Data) throws -> BankStatement {
        guard let root = XMLTree.read(data) else { throw BankError.unreadable }
        return accounts(root).reduce(BankStatement()) { $0 + $1.statement }
    }

    static func accounts(_ root: XMLTree.Node) -> [StatementPart] {
        (root.all("Rpt") + root.all("Stmt")).map { report in
            var out = BankStatement()
            var sum = 0
            for entry in report.children where entry.name == "Ntry" {
                let status = entry.value("Sts/Cd").isEmpty ? entry.value("Sts") : entry.value("Sts/Cd")
                let isPending = status == "PDNG"
                guard status.isEmpty || status == "BOOK" || isPending else { continue }
                let day = ["BookgDt/Dt", "BookgDt/DtTm", "ValDt/Dt", "ValDt/DtTm"].map { entry.value($0) }.first { !$0.isEmpty } ?? ""
                guard let amount = entry.at("Amt"), let cents = BankStatement.cents(entry.value("Amt")), let date = Day.parse(String(day.prefix(10))),
                      ["CRDT", "DBIT"].contains(entry.value("CdtDbtInd")) else { out.unreadable += 1; continue }
                let signed = entry.value("CdtDbtInd") == "DBIT" ? -cents : cents
                if !isPending { sum += signed }
                guard (amount.attributes["Ccy"] ?? "EUR") == "EUR" else { out.foreign += 1; continue }
                let details = entry.all("TxDtls"), one = details.count == 1 ? details[0] : nil
                // On a payment the other side is the creditor, on income the debtor.
                let side = signed < 0 ? "Cdtr" : "Dbtr"
                let party = one?.at("RltdPties/\(side)")
                let payee = party.map { $0.value("Nm").isEmpty ? $0.value("Pty/Nm") : $0.value("Nm") } ?? ""
                var purpose = (one?.at("RmtInf")?.children.filter { $0.name == "Ustrd" }.map(\.text) ?? []).joined()
                if purpose.isEmpty { purpose = entry.value("AddtlNtryInf") }
                let item = ImportedBooking(date: date, payee: BankStatement.squeeze(payee), purpose: BankStatement.squeeze(purpose), cents: signed, details: .init(
                    kind: entry.value("AddtlNtryInf"), value: Day.parse(String((entry.value("ValDt/Dt").isEmpty ? entry.value("ValDt/DtTm") : entry.value("ValDt/Dt")).prefix(10))),
                    account: ["IBAN", "Othr/Id"].compactMap { one?.value("RltdPties/\(side)Acct/Id/\($0)") }.first { !$0.isEmpty } ?? "",
                    bic: ["BICFI", "BIC"].compactMap { one?.value("RltdAgts/\(side)Agt/FinInstnId/\($0)") }.first { !$0.isEmpty } ?? ""))
                if isPending { out.pending.append(item) } else { out.bookings.append(item) }
            }
            func balance(_ codes: [String]) -> Int? {
                report.children.filter { $0.name == "Bal" }.first { codes.contains($0.value("Tp/CdOrPrtry/Cd")) }.flatMap { b in
                    BankStatement.cents(b.value("Amt")).map { b.value("CdtDbtInd") == "DBIT" ? -$0 : $0 }
                }
            }
            if let start = balance(["PRCD", "OPBD"]), let end = balance(["CLBD"]), start + sum != end { out.addsUp = false }
            var part = StatementPart(account: report.value("Acct/Id/IBAN").isEmpty ? report.value("Acct/Id/Othr/Id") : report.value("Acct/Id/IBAN"), statement: out)
            let last = report.children.filter { $0.name == "Bal" && $0.value("Tp/CdOrPrtry/Cd") == "CLBD" }.last
            if let last, (last.at("Amt")?.attributes["Ccy"] ?? "EUR") == "EUR", let cents = balance(["CLBD"]), let day = Day.parse(String(last.value("Dt/Dt").prefix(10))) {
                part.closing = .init(date: day, cents: cents)
            }
            return part
        }
    }
}

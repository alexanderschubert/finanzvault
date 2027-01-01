import CryptoKit
import Foundation

public enum FinanzViewError: LocalizedError {
    case notABackup, version

    public var errorDescription: String? {
        switch self {
        case .notABackup: loc("Das ist kein FinanzView-Backup. Lade es in FinanzView unter Einstellungen > Daten & Export herunter.")
        case .version: loc("Dieses Backup hat ein Format, das FinanzVault noch nicht kennt.")
        }
    }
}

/// A FinanzView JSON backup, translated to what FinanzVault can hold.
/// Every id is derived from the id in FinanzView, so reading the same
/// backup again gives the same ids.
public struct FinanzViewBackup: Sendable {
    public struct Account: Sendable {
        public let id: UUID, name: String, bank: String
        /// "giro", "savings", "card" or "cash".
        public let kind: String
        public let openingCents: Int
        /// Deleted in FinanzView, but still part of the backup.
        public let deleted: Bool
        /// Only for credit cards.
        public let card: CardInfo?
        public let iban: String
    }
    public struct CardInfo: Equatable, Sendable {
        public let limitCents: Int, billingDay: Int, dueDay: Int, payFrom: UUID?
    }
    public struct Category: Sendable {
        public let id: UUID, name: String, parent: UUID?
        /// "#rrggbb" or empty.
        public let color: String
        /// "lucide:name", an emoji, or empty.
        public let icon: String
        public var keywords: [String] = []
        public var budgetCents = 0
    }
    public struct Booking: Sendable {
        public let id: UUID, account: UUID, category: UUID?, isTransfer: Bool
        /// `payee` is the tidy name, `key` holds the text from the bank.
        public let content: ImportedBooking, key: String
        public let tags: String, pending: Bool, notTransfer: Bool
    }
    public struct Post: Sendable {
        public let id: UUID, name: String, group: String, isIncome: Bool, cents: Int, every: Int, start: Date, end: Date?
        /// 0 for none.
        public let day: Int
    }
    public struct Loan: Sendable {
        public let id: UUID, name: String, lender: String, terms: LoanTerms
    }

    public struct Recurring: Sendable {
        public let id: UUID, name: String, cents: Int, account: UUID, category: UUID?
        /// 0 for weekly.
        public let months: Int
        public let next: Date, end: Date?
    }

    public private(set) var accounts: [Account] = []
    public private(set) var categories: [Category] = []
    public private(set) var bookings: [Booking] = []
    public private(set) var posts: [Post] = []
    public private(set) var loans: [Loan] = []
    public private(set) var recurring: [Recurring] = []
    /// What was left out or changed, in German.
    public private(set) var notes: [String] = []

    public func balance(of account: Account) -> Int {
        bookings.reduce(account.openingCents) { $1.account == account.id ? $0 + $1.content.cents : $0 }
    }

    public init(_ data: Data, now: Date = .now) throws {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw FinanzViewError.notABackup }
        let file = Row(root), meta = Row(root["metadata"] as? [String: Any] ?? [:])
        guard meta.text("format") == "finanzview-export", root["accounts"] is [Any], root["transactions"] is [Any] else {
            throw FinanzViewError.notABackup
        }
        guard meta.int("version") == 1 else { throw FinanzViewError.version }
        readAccounts(file)
        let categoryIDs = readCategories(file, now: now)
        readBookings(file, categories: categoryIDs)
        readLoans(file, now: now)
        readPlan(file, now: now)
        readRest(file, categories: categoryIDs)
    }

    // MARK: Parts

    private mutating func readAccounts(_ file: Row) {
        let cards = Dictionary(file.rows("credit_cards").compactMap { row in row.int("card_account_id").map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
        func day(_ row: Row, _ key: String) -> Int { row.int(key).flatMap { (1...31).contains($0) ? $0 : nil } ?? 0 }
        var foreign: [String] = [], outside: [String] = []
        for row in file.rows("accounts") {
            guard let id = row.int("id") else { continue }
            let name = row.text("name").isEmpty ? loc("Konto") : row.text("name")
            guard ["", "EUR"].contains(row.text("currency").uppercased()) else { foreign.append(name); continue }
            let kind = switch row.text("type") {
            case "savings", "investment": "savings"
            case "credit_card": "card"
            case "cash": "cash"
            default: cards[id] != nil ? "card" : "giro"
            }
            let info = kind != "card" ? nil : CardInfo(
                limitCents: max(0, cards[id]?.cents("credit_limit") ?? row.cents("credit_limit") ?? 0),
                billingDay: cards[id].map { day($0, "billing_day") } ?? 0, dueDay: cards[id].map { day($0, "payment_due_day") } ?? 0,
                payFrom: cards[id]?.int("account_id").flatMap { $0 == id ? nil : Self.id("account", $0) })
            let deleted = !row.text("deleted_at").isEmpty
            accounts.append(.init(id: Self.id("account", id), name: name, bank: row.text("institution"), kind: kind,
                                  openingCents: row.cents("opening_balance") ?? 0, deleted: deleted, card: info, iban: IBAN.clean(row.text("iban"))))
            if !deleted, row.has("include_in_total"), !row.bool("include_in_total") { outside.append(name) }
        }
        note(foreign, loc("Konten in anderer Währung fehlen"))
        note(outside, loc("In FinanzView nicht im Gesamtvermögen, hier schon"))
    }

    private mutating func readCategories(_ file: Row, now: Date) -> [Int: UUID] {
        let rows = file.rows("categories")
        let byID = Dictionary(rows.compactMap { row in row.int("id").map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
        var ids: [Int: UUID] = [:], position: [Int: Int] = [:], used: Set<String> = [], families: [Int: Set<Int>] = [:]
        for row in rows {
            guard let id = row.int("id") else { continue }
            var name = row.text("name").isEmpty ? loc("Kategorie") : row.text("name")
            // FinanzView has one level as well.
            var prefix = "", parent: UUID?
            if let top = row.int("parent_id"), top != id, let above = byID[top], above.int("parent_id") == nil {
                prefix = above.text("name") + CategoryTree.separator
                parent = Self.id("category", top)
                families[top, default: []].insert(id)
            }
            // FinanzView allows one name for income and for expenses.
            if used.contains((prefix + name).lowercased()) { name += row.text("type") == "income" ? loc(" (Einnahmen)") : loc(" (Ausgaben)") }
            var number = 2
            let base = name
            while !used.insert((prefix + name).lowercased()).inserted { name = "\(base) \(number)"; number += 1 }
            ids[id] = Self.id("category", id)
            position[id] = categories.count
            categories.append(.init(id: Self.id("category", id), name: name, parent: parent, color: row.text("color"), icon: row.text("icon")))
        }

        var badRules: [String] = []
        for rule in file.rows("category_rules") where !rule.has("is_active") || rule.bool("is_active") {
            let word = rule.text("pattern")
            guard !word.isEmpty, let index = rule.int("category_id").flatMap({ position[$0] }) else { continue }
            // Keywords are separated by commas.
            if word.contains(",") { badRules.append(word) } else { categories[index].keywords.append(word) }
        }
        note(badRules, loc("Regeln mit Komma fehlen"))

        var badBudgets: [String] = []
        for budget in file.rows("budgets") where !budget.has("is_active") || budget.bool("is_active") {
            if let end = budget.day("end_date"), end < Day.calendar.startOfDay(for: now) { continue }
            // A main category includes its own, listed or not.
            let listed = Set(budget.rows("categories").compactMap { $0.int("id") })
            let targets = listed.count == 1 ? Array(listed) : listed.filter { top in families[top].map { listed.subtracting([top]).isSubset(of: $0) } ?? false }
            if budget.text("period") == "monthly", targets.count == 1,
               let index = position[targets[0]], categories[index].budgetCents == 0, let cents = budget.cents("amount"), cents > 0 {
                categories[index].budgetCents = cents
            } else {
                badBudgets.append(budget.text("name"))
            }
        }
        note(badBudgets, loc("Budgets fehlen, weil sie nicht monatlich für genau eine Kategorie gelten"))
        return ids
    }

    private mutating func readBookings(_ file: Row, categories ids: [Int: UUID]) {
        let known = Set(accounts.map(\.id))
        var unreadable = 0
        for row in file.rows("transactions") {
            guard let id = row.int("id"), let source = row.int("account_id"), let date = row.day("transaction_date"),
                  let amount = row.cents("amount"), ["income", "expense", "transfer"].contains(row.text("type")) else {
                unreadable += 1
                continue
            }
            let type = row.text("type"), bank = row.text("merchant")
            let reference = row.text("reference")
            let text = [row.text("notes"), reference.isEmpty ? "" : loc("Referenz: \(reference)")].filter { !$0.isEmpty }
            let tags = row.rows("tags").map { $0.text("name").replacingOccurrences(of: ",", with: " ") }.joined(separator: ", ")
            func add(_ part: String, _ account: UUID, _ cents: Int) {
                guard known.contains(account) else { return }
                let original = ImportedBooking(date: date, payee: bank, purpose: row.text("description"), cents: cents)
                var content = original
                content.payee = row.text("payee").isEmpty ? bank : row.text("payee")
                content.note = text.joined(separator: "\n")
                bookings.append(.init(id: Self.id(part, id), account: account,
                                      category: type == "transfer" ? nil : row.int("category_id").flatMap { ids[$0] },
                                      isTransfer: type == "transfer", content: content, key: original.key, tags: tags,
                                      pending: row.bool("is_pending"), notTransfer: row.bool("transfer_dismissed")))
            }
            add("booking", Self.id("account", source), type == "income" ? amount : -amount)
            // One transfer in FinanzView is one booking in each account here.
            if type == "transfer", let target = row.int("transfer_account_id") {
                add("booking-in", Self.id("account", target), amount)
            }
        }
        if unreadable > 0 { notes.append(loc("Nicht lesbare Buchungen fehlen: \(unreadable)")) }
    }

    private mutating func readLoans(_ file: Row, now: Date) {
        var rebased: [String] = [], skipped: [String] = []
        for row in file.rows("loans") {
            guard let id = row.int("id"), let principal = row.cents("principal_amount"), principal > 0 else { continue }
            let name = row.text("name").isEmpty ? loc("Kredit") : row.text("name")
            let payments = row.rows("payments")
            let regular = payments.filter { $0.text("payment_type") != "extra" }
            guard let rate = row.cents("installment_amount"), rate > 0,
                  let first = row.day("start_date") ?? regular.compactMap({ $0.day("due_date") }).min() else {
                skipped.append(name)
                continue
            }
            let extras: [LoanTerms.Extra] = payments.compactMap {
                guard $0.text("payment_type") == "extra", $0.text("status") == "paid",
                      let date = $0.day("paid_date") ?? $0.day("due_date"), let cents = $0.cents("amount") else { return nil }
                return .init(date: date, cents: cents)
            }
            let yearly = row.number("interest_rate").map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
            var terms = LoanTerms(principal: principal, yearlyRate: yearly, installment: rate, first: first, extras: extras)
            let left = max(0, principal - (row.cents("paid_amount") ?? 0))
            let same = terms.schedule().map { abs(terms.remaining(on: now, in: $0) - left) <= 100 } ?? false
            if !same {
                guard left > 0 else { skipped.append(name); continue }
                // The contract data does not lead to the known debt, so start from the debt.
                var next = regular.filter { $0.text("status") == "planned" }.compactMap { $0.day("due_date") }.filter { $0 > now }.min()
                var months = 0
                while next == nil {
                    let date = Day.calendar.date(byAdding: .month, value: months, to: first)!
                    if date > now { next = date }
                    months += 1
                }
                terms = LoanTerms(principal: left, yearlyRate: yearly, installment: rate, first: next!)
                rebased.append(name)
            }
            loans.append(.init(id: Self.id("loan", id), name: name,
                               lender: row.text("creditor_name"), terms: terms))
        }
        note(rebased, loc("Kredite beginnen mit der heutigen Restschuld statt mit dem ursprünglichen Betrag"))
        note(skipped, loc("Kredite fehlen, weil sie abbezahlt sind oder Angaben fehlen"))
    }

    private mutating func readPlan(_ file: Row, now: Date) {
        let months = file.rows("plan_months").compactMap { row in row.day("month").map { ($0, row) } }.sorted { $0.0 < $1.0 }
        // Each month is a full copy in FinanzView. The one for today counts.
        guard let (month, plan) = months.last(where: { $0.0 <= now }) ?? months.first else { return }
        let loanNames = Set(loans.map { $0.name.lowercased() })
        var seen: [String: Int] = [:], covered: [String] = []
        for group in plan.rows("groups") {
            let income = group.text("kind") == "income", title = group.text("name")
            for item in group.rows("items") {
                let name = item.text("name")
                guard !name.isEmpty, let cents = item.cents("amount"), cents > 0 else { continue }
                // Loan installments show up in the plan on their own.
                if !income, loanNames.contains(name.lowercased()) { covered.append(name); continue }
                let every = switch item.text("interval") { case "quarterly": 3; case "semiannual": 6; case "yearly": 12; default: 1 }
                let key = "\(title)|\(name)".lowercased()
                seen[key, default: 0] += 1
                posts.append(.init(id: Self.id("post|\(key)", seen[key]!), name: name, group: title, isIncome: income, cents: cents,
                                   every: every, start: item.day("starts_on") ?? month, end: item.day("ends_on"),
                                   day: item.int("due_day").flatMap { (1...31).contains($0) ? $0 : nil } ?? 0))
            }
        }
        if months.count > 1 {
            notes.append(loc("Vom Monatsplan kommt nur der Stand \(month.formatted(.dateTime.month(.wide).year().locale(Language.locale))) mit"))
        }
        note(covered, loc("Planposten entfallen, weil die Kreditrate von selbst im Plan steht"))
    }

    private mutating func readRest(_ file: Row, categories ids: [Int: UUID]) {
        let known = Set(accounts.map(\.id))
        var skipped: [String] = []
        for row in file.rows("recurring_transactions") {
            let name = row.text("description").isEmpty ? loc("Wiederkehrend") : row.text("description")
            let steps = ["weekly": 0, "monthly": 1, "quarterly": 3, "yearly": 12]
            guard let id = row.int("id"), let account = row.int("account_id").map({ Self.id("account", $0) }), known.contains(account),
                  !row.has("is_active") || row.bool("is_active"), let months = steps[row.text("frequency")],
                  let amount = row.cents("amount"), let next = row.day("next_date") else {
                skipped.append(name)
                continue
            }
            recurring.append(.init(id: Self.id("recurring", id), name: name, cents: row.text("type") == "income" ? amount : -amount,
                                   account: account, category: row.int("category_id").flatMap { ids[$0] }, months: months,
                                   next: next, end: row.day("end_date")))
        }
        note(skipped, loc("Wiederkehrende Buchungen fehlen, weil sie beendet sind oder Angaben fehlen"))
        note(file.rows("credit_cards").filter { $0.int("card_account_id") == nil }.map { $0.text("name") },
             loc("Kreditkarten ohne eigenes Kartenkonto fehlen"))
    }

    // MARK: Helpers

    private mutating func note(_ names: [String], _ text: String) {
        guard !names.isEmpty else { return }
        let more = names.count > 3 ? loc(" und \(names.count - 3) weitere") : ""
        notes.append("\(text): \(names.prefix(3).joined(separator: ", "))\(more)")
    }

    private static func id(_ kind: String, _ number: Int) -> UUID {
        let h = Array(SHA256.hash(data: Data("finanzview|\(kind)|\(number)".utf8)))
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }
}

/// One JSON object. FinanzView writes amounts as text or as numbers.
private struct Row {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }

    func has(_ key: String) -> Bool { values[key] != nil && !(values[key] is NSNull) }
    func rows(_ key: String) -> [Row] { (values[key] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).map(Row.init) } }
    func bool(_ key: String) -> Bool { (values[key] as? NSNumber)?.boolValue ?? (text(key) == "1") }
    func int(_ key: String) -> Int? { (values[key] as? NSNumber)?.intValue ?? Int(text(key)) }

    func text(_ key: String) -> String {
        if let s = values[key] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (values[key] as? NSNumber)?.stringValue ?? ""
    }

    func number(_ key: String) -> Decimal? {
        let s = text(key)
        guard s.range(of: #"^[+-]?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))
    }

    func cents(_ key: String) -> Int? {
        guard let n = number(key) else { return nil }
        let cents = NSDecimalNumber(decimal: n * 100).rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain, scale: 0, raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false))
        return abs(cents.doubleValue) < 1e15 ? cents.intValue : nil
    }

    /// "2026-12-24", or midnight in FinanzView's time zone written in UTC:
    /// "2026-12-23T23:00:00.000000Z" also means 24 December.
    func day(_ key: String) -> Date? {
        let s = text(key)
        guard s.contains("T") else { return Day.parse(String(s.prefix(10))) }
        guard let instant = try? Date(String(s.prefix(19)) + "Z", strategy: .iso8601) else { return nil }
        // Half a day later it is the right date in UTC, in winter and summer.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let c = utc.dateComponents([.year, .month, .day], from: instant.addingTimeInterval(43_200))
        return Day.calendar.date(from: DateComponents(year: c.year, month: c.month, day: c.day))
    }
}

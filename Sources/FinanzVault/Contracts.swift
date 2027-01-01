import FinanzVaultKit
import SwiftData
import SwiftUI

/// A contract or subscription. The bookings show what was paid, the person adds how long it runs.
@Model
final class Contract {
    var uid: UUID = UUID()
    var name: String = ""
    var provider: String = ""
    var kind: String = ContractKind.other.rawValue
    /// What one payment costs, so positive, and months between two payments.
    var cents: Int = 0
    var months: Int = 1
    /// Finds its bookings, see `ContractFinder.key`. Empty for one that was typed in.
    var key: String = ""
    var accountID: UUID?
    var categoryID: UUID?
    var started: Date?
    /// The last day of the agreed time.
    var ends: Date?
    /// "open", "ends", or the months it extends by. "until": it never had an end and runs until it is cancelled.
    var after: String = "open"
    var notice: Int = 0
    var noticeUnit: String = ContractTerm.Unit.month.rawValue
    /// The last day after a cancellation.
    var cancelled: Date?
    var reference: String = ""
    var customer: String = ""
    var contact: String = ""
    var note: String = ""
    /// The person said this is no contract. It stays, so it is not offered again.
    var isIgnored: Bool = false

    init(name: String, cents: Int, months: Int) { (self.name, self.cents, self.months) = (name, cents, max(1, months)) }

    convenience init(_ r: Archive.ContractRecord) {
        self.init(name: r.name, cents: r.cents, months: r.months)
        (uid, provider, kind, key, accountID, categoryID) = (r.uid, r.provider, r.kind, r.key, r.accountID, r.categoryID)
        (started, ends, after, notice, noticeUnit, cancelled) = (r.started, r.ends, r.after, r.notice, r.noticeUnit, r.cancelled)
        (reference, customer, contact, note, isIgnored) = (r.reference, r.customer, r.contact, r.note, r.isIgnored)
    }

    @MainActor var sort: ContractSort { ContractSort(kind) }
    var perMonth: Int { Int((Double(cents) / Double(max(1, months))).rounded()) }
    var perYear: Int { cents * 12 / max(1, months) }
    var term: ContractTerm { ContractTerm(end: ends, after: Self.after(after), notice: notice, unit: .init(rawValue: noticeUnit) ?? .month, cancelled: cancelled) }

    static func after(_ text: String) -> ContractTerm.After { text == "ends" ? .ends : Int(text).map { .extends(max(1, $0)) } ?? .open }
    static let rhythms = [1, 2, 3, 6, 12, 24]
    static func rhythmName(_ months: Int) -> String { [1: loc("monatlich"), 3: loc("vierteljährlich"), 6: loc("halbjährlich"), 12: loc("jährlich"), 24: loc("alle 2 Jahre")][months] ?? loc("alle \(months) Monate") }
}

extension Archive.ContractRecord {
    init(_ c: Contract) {
        self.init(uid: c.uid, name: c.name, provider: c.provider, kind: c.kind, cents: c.cents, months: c.months, key: c.key, accountID: c.accountID, categoryID: c.categoryID,
                  started: c.started, ends: c.ends, after: c.after, notice: c.notice, noticeUnit: c.noticeUnit, cancelled: c.cancelled,
                  reference: c.reference, customer: c.customer, contact: c.contact, note: c.note, isIgnored: c.isIgnored)
    }
}

extension ContractKind {
    var title: String {
        switch self {
        case .subscription: loc("Abos und Streaming")
        case .phone: loc("Handy und Internet")
        case .insurance: loc("Versicherungen")
        case .energy: loc("Strom, Gas und Wasser")
        case .home: loc("Wohnen")
        case .sport: loc("Sport und Vereine")
        case .fees: loc("Gebühren und Beiträge")
        case .other: loc("Weitere Verträge")
        }
    }
    var symbol: String {
        switch self {
        case .subscription: "play.rectangle"
        case .phone: "wifi"
        case .insurance: "umbrella"
        case .energy: "bolt"
        case .home: "house"
        case .sport: "figure.run"
        case .fees: "building.columns"
        case .other: "signature"
        }
    }
    var color: Color { CategoryColor.color([.subscription: 4, .phone: 0, .insurance: 6, .energy: 3, .home: 1, .sport: 5, .fees: 7, .other: 2][self] ?? 2) }
}

/// One of our kinds, or one the person made up. Stored as "own:Leasing".
struct ContractSort: Hashable {
    let raw: String
    init(_ raw: String) { self.raw = raw }
    init(_ kind: ContractKind) { raw = kind.rawValue }
    init(own name: String) { raw = "own:" + name.trimmingCharacters(in: .whitespaces) }

    var own: String? { raw.hasPrefix("own:") && raw.count > 4 ? String(raw.dropFirst(4)) : nil }
    private var kind: ContractKind { ContractKind(rawValue: raw) ?? .other }
    var title: String { own ?? kind.title }
    var symbol: String { own == nil ? kind.symbol : "doc.badge.gearshape" }
    /// The same name always has the same color.
    var color: Color { own.map { CategoryColor.color($0.unicodeScalars.reduce(0) { $0 + Int($1.value) } % CategoryColor.count) } ?? kind.color }

    /// Ours first, then the person's own by name, "Weitere Verträge" last.
    static func inOrder(_ list: [ContractSort]) -> [ContractSort] {
        let own = Set(list.filter { $0.own != nil }).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return ContractKind.allCases.filter { $0 != .other }.map { ContractSort($0) } + own + [ContractSort(.other)]
    }
}

/// What the bookings say about one contract.
struct ContractPayments {
    /// Oldest first.
    let list: [ContractFinder.Item]
    let next: Date?
    var total: Int { list.reduce(0) { $0 + $1.cents } }
    /// Only lasting changes: the amount before came twice, and the new one again or last.
    var changes: [(date: Date, from: Int, to: Int)] {
        zip(list, list.dropFirst()).compactMap { $0.cents == $1.cents ? nil : ($1.date, $0.cents, $1.cents) }
    }
}

extension AppModel {
    /// Every expense that is no move between own accounts, with its payee.
    func makeContractItems() -> [ContractFinder.Item] {
        let transfers = Set(fetch(SpendCategory.self).filter(\.isTransfer).map(\.uid))
        // Most payees come many times, and finding the key takes long.
        var keys: [String: String] = [:]
        return fetch(Booking.self).compactMap { b in
            guard b.cents < 0, b.categoryID.map({ !transfers.contains($0) }) ?? true else { return nil }
            let text = "\(b.payee)\n\(b.purpose)", key = keys[text] ?? ContractFinder.key(payee: b.payee, purpose: b.purpose)
            keys[text] = key
            return .init(id: b.uid, date: b.date, cents: -b.cents, payee: b.payee, purpose: b.purpose, key: key, account: b.accountID, category: b.categoryID)
        }
    }

    /// Installments have a page of their own.
    func makeFoundContracts() -> [ContractFinder.Found] {
        let states = allLoanStates(fetch(Loan.self), fetch(LoanExtra.self)).values.flatMap(\.values)
        let loans = Set(states.compactMap { if case .paid(let p) = $0 { p.id } else { nil } })
        return ContractFinder.find(contractItems.value.filter { !loans.contains($0.id) })
    }

    /// What the person has not decided about yet.
    func newContracts(_ known: [Contract]) -> [ContractFinder.Found] {
        foundContracts.value.filter { found in !known.contains { $0.key == found.key && Self.isNear(found.cents, $0.cents) } }
    }

    private static func isNear(_ a: Int, _ b: Int) -> Bool { b > 0 && (0.5...2).contains(Double(a) / Double(b)) }

    func payments(of contract: Contract, among all: [Contract]) -> ContractPayments {
        guard !contract.key.isEmpty else { return ContractPayments(list: [], next: nil) }
        let twins = all.filter { $0.key == contract.key && $0.uid != contract.uid }
        let own = contractItems.value.filter { item in
            guard item.key == contract.key, Self.isNear(item.cents, contract.cents) else { return false }
            // Two contracts with one payee: the nearer amount decides.
            let distance = abs(item.cents - contract.cents)
            return !twins.contains { abs(item.cents - $0.cents) < distance }
        }
        let list = ContractFinder.once(own)
        let next = list.last.flatMap { Day.calendar.date(byAdding: .month, value: contract.months, to: $0.date) }
        return ContractPayments(list: list, next: contract.term.isOver() ? nil : next.flatMap { day in contract.term.currentEnd().map { contract.cancelled != nil && day > $0 } == true ? nil : day })
    }

    @discardableResult
    func take(_ found: ContractFinder.Found, ignoring: Bool = false) -> Contract {
        let new = Contract(name: found.name.trimmingCharacters(in: .whitespaces), cents: found.cents, months: found.months), last = found.payments.last
        (new.provider, new.kind, new.key, new.accountID, new.categoryID, new.isIgnored) = (found.name, found.kind.rawValue, found.key, last?.account, last?.category, ignoring)
        // The first payment is the start only when there are older bookings.
        if let oldest = fetch(Booking.self).map(\.date).min(), found.first.timeIntervalSince(oldest) > Double(found.months) * 45 * 86_400 { new.started = found.first }
        context.insert(new)
        save()
        return new
    }

    func deleteContract(_ id: UUID) {
        for item in fetch(Contract.self) where item.uid == id { context.delete(item) }
        save()
    }

    /// The last day to cancel comes within a month.
    func contractsToDecide(now: Date = .now) -> [Contract] {
        fetch(Contract.self).filter { !$0.isIgnored && $0.isUrgent(now) }
    }
}

extension Contract {
    func isUrgent(_ now: Date = .now) -> Bool {
        guard case .extends = term.after, let by = term.nextChance(now)?.by, let soon = Day.calendar.date(byAdding: .day, value: 30, to: now) else { return false }
        return by <= soon
    }

    /// How long it runs, in one line.
    func termText(_ now: Date = .now) -> String {
        let term = term
        if let cancelled { return term.isOver(now) ? loc("gekündigt, endete am \(Day.text(cancelled))") : loc("gekündigt, läuft bis \(Day.text(cancelled)), \(Self.left(cancelled, now))") }
        if term.isOver(now), let ends { return loc("beendet am \(Day.text(ends))") }
        let chance = term.nextChance(now)
        if let end = term.currentEnd(now) {
            return loc("läuft bis \(Day.text(end)), \(Self.left(end, now))") + (chance.map { loc(", kündbar bis \(Day.text($0.by))") + ($0.to == end ? "" : loc(" zum \(Day.text($0.to))")) } ?? "")
        }
        if ends == nil, after == "until" { return loc("läuft, bis du kündigst") + (chance.map { loc(", heute kündbar zum \(Day.text($0.to))") } ?? loc(", jederzeit kündbar")) }
        if let chance { return loc("unbefristet, heute kündbar zum \(Day.text(chance.to))") }
        return ends == nil ? loc("Laufzeit noch nicht eingetragen") : loc("unbefristet, jederzeit kündbar")
    }

    static func left(_ end: Date, _ now: Date = .now) -> String {
        let parts = Day.calendar.dateComponents([.month, .day], from: Day.calendar.startOfDay(for: now), to: end), months = parts.month ?? 0, days = parts.day ?? 0
        if months >= 24 { return loc("noch \(months / 12) Jahre") + (months % 12 > 0 ? loc(" und \(months % 12) \(months % 12 == 1 ? loc("Monat") : loc("Monate"))") : "") }
        if months > 0 { return loc("noch \(months) \(months == 1 ? loc("Monat") : loc("Monate"))") }
        return days == 0 ? loc("endet heute") : loc("noch \(days) \(days == 1 ? loc("Tag") : loc("Tage"))")
    }
}

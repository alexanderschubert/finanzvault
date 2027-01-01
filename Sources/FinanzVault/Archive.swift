import FinanzVaultKit
import Foundation
import SwiftData

/// Everything in the database as plain values. This is what gets encrypted.
nonisolated struct Archive: Codable, Sendable {
    static let current = 18
    var version = Archive.current
    var accounts: [AccountRecord] = []
    var bookings: [BookingRecord] = []
    var categories: [CategoryRecord] = []
    var posts: [PostRecord] = []
    var loans: [LoanRecord] = []
    var extras: [ExtraRecord] = []
    /// Missing in files from version 1, so optional.
    var recurring: [RecurringRecord]? = []
    /// Since version 11.
    var rules: [RuleRecord]? = []
    /// Since version 18.
    var contracts: [ContractRecord]? = []
    /// Bank statements, only in backups. The database and the sync never have them.
    var documents: [StatementFile]?
    /// Pending transactions. Older versions leave them out without harm, so they
    /// need no new version of the file: nil means "written by an older version".
    var pending: [PendingRecord]?
    /// Pictures the person chose for banks. The same: nil means "written by an older version".
    var logos: [LogoRecord]?
    /// Points that came and went, never money. The same.
    var pointEntries: [PointRecord]?

    struct PointRecord: Codable { var uid: UUID, accountID: UUID, date: Date, title: String, detail: String, points: Int }
    struct LogoRecord: Codable { var uid: UUID, provider: String, picture: Data }
    struct AccountRecord: Codable {
        var uid: UUID, name: String, bank: String, kind: String, openingCents: Int, createdAt: Date, provider: String?
        var limitCents: Int?, billingDay: Int?, dueDay: Int?, payFrom: UUID?, iban: String?, group: String?
        /// An older version leaves them out. The next look at the page brings them back.
        var points: Int?, pointsDay: Date?
        /// The same: `openingCents` keeps the balance until the next fetch.
        var bankCents: Int?, bankDay: Date?
        /// nil means FinTS, so it is only there when PSD2 was chosen.
        var route: String?
    }
    struct BookingRecord: Codable {
        var uid: UUID, date: Date, payee: String, purpose: String, cents: Int, note: String, isDone: Bool
        var accountID: UUID, categoryID: UUID?, importKey: String, tags: String, notTransfer: Bool
        var recurringID: UUID?
        /// Since version 14, nil when the bank said nothing.
        var bankKind: String?, valueDay: Date?, otherAccount: String?, otherBIC: String?
    }
    struct CategoryRecord: Codable {
        var uid: UUID, name: String, symbol: String, colorSlot: Int, budgetCents: Int, keywords: String, isTransfer: Bool
        var parentID: UUID?, hidden: Bool?, budgetTotal: Bool?, budgetStart: Date?, rank: Int?
    }
    struct PostRecord: Codable {
        var uid: UUID, name: String, group: String, isIncome: Bool, cents: Int, every: Int, start: Date, end: Date?
        var dueDay: Int?, categoryID: UUID?, marks: String?
    }
    struct LoanRecord: Codable {
        var uid: UUID, name: String, lender: String, principalCents: Int, yearlyRate: Double, installmentCents: Int, first: Date
        /// Since version 16.
        var usesBookings: Bool?, categoryID: UUID?, marks: String?
        /// Since version 17: purchases in payments, and what else the person noted.
        var isSmall: Bool?, count: Int?, stepDays: Int?, fee: Int?, boughtOn: Date?, shop: String?, reference: String?, customer: String?, contact: String?, note: String?, accountID: UUID?
    }
    struct RecurringRecord: Codable {
        var uid: UUID, name: String, cents: Int, accountID: UUID, categoryID: UUID?, months: Int
        var next: Date, anchor: Int, end: Date?, isPaused: Bool
    }
    struct RuleRecord: Codable { var uid: UUID, rank: Int, isActive: Bool, categoryID: UUID?, needsAll: Bool, conditions: String, name: String? }
    struct ContractRecord: Codable {
        var uid: UUID, name: String, provider: String, kind: String, cents: Int, months: Int, key: String, accountID: UUID?, categoryID: UUID?
        var started: Date?, ends: Date?, after: String, notice: Int, noticeUnit: String, cancelled: Date?
        var reference: String, customer: String, contact: String, note: String, isIgnored: Bool
    }
    struct ExtraRecord: Codable { var uid: UUID, loanID: UUID, date: Date, cents: Int }

    static func read(_ data: Data) throws -> Archive {
        guard var archive = try? JSONDecoder().decode(Archive.self, from: data) else { throw VaultError.damaged }
        guard archive.version <= current else { throw StoreError.newer }
        // Before version 3, subcategories only had a long name.
        if archive.version < 3 {
            let split = CategoryTree.split(archive.categories.map { .init(id: $0.uid, name: $0.name, parent: $0.parentID) })
            for (i, node) in split.enumerated() { (archive.categories[i].name, archive.categories[i].parentID) = (node.name, node.parent) }
        }
        // Fields that older files lack get the value the app gives them.
        // Otherwise a sync would take that for a change.
        for i in archive.accounts.indices {
            let a = archive.accounts[i]
            (archive.accounts[i].provider, archive.accounts[i].iban, archive.accounts[i].group) = (a.provider ?? "", a.iban ?? "", a.group ?? "")
            (archive.accounts[i].limitCents, archive.accounts[i].billingDay, archive.accounts[i].dueDay) = (a.limitCents ?? 0, a.billingDay ?? 0, a.dueDay ?? 0)
        }
        for i in archive.categories.indices {
            (archive.categories[i].hidden, archive.categories[i].budgetTotal) = (archive.categories[i].hidden ?? false, archive.categories[i].budgetTotal ?? false)
            archive.categories[i].rank = archive.categories[i].rank ?? 0
        }
        for i in archive.posts.indices { (archive.posts[i].dueDay, archive.posts[i].marks) = (archive.posts[i].dueDay ?? 0, archive.posts[i].marks ?? "") }
        archive.recurring = archive.recurring ?? []
        archive.rules = (archive.rules ?? []).map { old in
            var rule = old
            rule.name = old.name ?? ""
            return rule
        }
        return archive
    }
}

nonisolated enum StoreError: LocalizedError {
    case newer, exists
    var errorDescription: String? {
        switch self {
        case .newer: loc("Diese Datei stammt aus einer neueren Version von FinanzVault.")
        case .exists: loc("Es gibt schon eine Datenbank.")
        }
    }
}

extension Archive {
    init(from context: ModelContext) throws {
        accounts = try context.fetch(FetchDescriptor<Account>()).map {
            .init(uid: $0.uid, name: $0.name, bank: $0.bank, kind: $0.kind, openingCents: $0.openingCents, createdAt: $0.createdAt, provider: $0.provider,
                  limitCents: $0.limitCents, billingDay: $0.billingDay, dueDay: $0.dueDay, payFrom: $0.payFrom, iban: $0.iban, group: $0.group, points: $0.points, pointsDay: $0.pointsDay,
                  bankCents: $0.bankDay == nil ? nil : $0.bankCents, bankDay: $0.bankDay, route: $0.route.isEmpty ? nil : $0.route)
        }
        bookings = try context.fetch(FetchDescriptor<Booking>()).map(BookingRecord.init)
        categories = try context.fetch(FetchDescriptor<SpendCategory>()).map {
            .init(uid: $0.uid, name: $0.name, symbol: $0.symbol, colorSlot: $0.colorSlot, budgetCents: $0.budgetCents,
                  keywords: $0.keywords, isTransfer: $0.isTransfer, parentID: $0.parentID, hidden: $0.isHidden, budgetTotal: $0.isTotalBudget, budgetStart: $0.budgetStart, rank: $0.rank)
        }
        posts = try context.fetch(FetchDescriptor<PlanPost>()).map {
            .init(uid: $0.uid, name: $0.name, group: $0.group, isIncome: $0.isIncome, cents: $0.cents, every: $0.every,
                  start: $0.start, end: $0.end, dueDay: $0.dueDay, categoryID: $0.categoryID, marks: $0.marks)
        }
        loans = try context.fetch(FetchDescriptor<Loan>()).map {
            .init(uid: $0.uid, name: $0.name, lender: $0.lender, principalCents: $0.principalCents, yearlyRate: $0.yearlyRate,
                  installmentCents: $0.installmentCents, first: $0.first, usesBookings: $0.usesBookings, categoryID: $0.categoryID, marks: $0.marks,
                  isSmall: $0.isSmall, count: $0.count, stepDays: $0.stepDays, fee: $0.feeCents, boughtOn: $0.boughtOn, shop: $0.shop, reference: $0.reference,
                  customer: $0.customer, contact: $0.contact, note: $0.note, accountID: $0.accountID)
        }
        extras = try context.fetch(FetchDescriptor<LoanExtra>()).map {
            .init(uid: $0.uid, loanID: $0.loanID, date: $0.date, cents: $0.cents)
        }
        recurring = try context.fetch(FetchDescriptor<Recurring>()).map(RecurringRecord.init)
        contracts = try context.fetch(FetchDescriptor<Contract>()).map(ContractRecord.init)
        pending = try context.fetch(FetchDescriptor<Pending>()).map(PendingRecord.init)
        pointEntries = try context.fetch(FetchDescriptor<PointEntry>()).map { .init(uid: $0.uid, accountID: $0.accountID, date: $0.date, title: $0.title, detail: $0.detail, points: $0.points) }
        logos = try context.fetch(FetchDescriptor<BankLogo>()).map { .init(uid: $0.uid, provider: $0.provider, picture: $0.picture) }
        rules = try context.fetch(FetchDescriptor<Rule>()).map {
            .init(uid: $0.uid, rank: $0.rank, isActive: $0.isActive, categoryID: $0.categoryID, needsAll: $0.needsAll, conditions: $0.conditions, name: $0.name)
        }
    }

    func insert(into context: ModelContext) {
        for r in accounts {
            let a = Account(name: r.name, bank: r.bank, kind: AccountKind(rawValue: r.kind) ?? .giro, openingCents: r.openingCents)
            (a.uid, a.createdAt, a.provider) = (r.uid, r.createdAt, r.provider ?? "")
            (a.limitCents, a.billingDay, a.dueDay, a.payFrom) = (r.limitCents ?? 0, r.billingDay ?? 0, r.dueDay ?? 0, r.payFrom)
            (a.iban, a.group) = (r.iban ?? "", r.group ?? "")
            (a.points, a.pointsDay) = (r.points, r.pointsDay)
            a.route = r.route ?? ""
            if let day = r.bankDay, let cents = r.bankCents { (a.bankCents, a.bankDay) = (cents, day) }
            context.insert(a)
        }
        bookings.forEach { context.insert(Booking($0)) }
        for r in categories {
            let c = SpendCategory(name: r.name, symbol: r.symbol, colorSlot: r.colorSlot, budgetCents: r.budgetCents,
                                  keywords: r.keywords, isTransfer: r.isTransfer)
            (c.uid, c.parentID, c.isHidden) = (r.uid, r.parentID, r.hidden ?? false)
            (c.isTotalBudget, c.budgetStart, c.rank) = (r.budgetTotal ?? false, r.budgetStart, r.rank ?? 0)
            context.insert(c)
        }
        for r in posts {
            let p = PlanPost(name: r.name, group: r.group, isIncome: r.isIncome, cents: r.cents, every: r.every, start: r.start, end: r.end)
            (p.uid, p.dueDay, p.categoryID, p.marks) = (r.uid, r.dueDay ?? 0, r.categoryID, r.marks ?? "")
            context.insert(p)
        }
        for r in loans {
            let l = Loan(name: r.name, lender: r.lender, principalCents: r.principalCents, yearlyRate: r.yearlyRate,
                         installmentCents: r.installmentCents, first: r.first)
            (l.uid, l.usesBookings, l.categoryID, l.marks) = (r.uid, r.usesBookings ?? true, r.categoryID, r.marks ?? "")
            (l.isSmall, l.count, l.stepDays, l.feeCents, l.boughtOn, l.accountID) = (r.isSmall ?? false, r.count ?? 0, r.stepDays ?? 0, r.fee, r.boughtOn, r.accountID)
            (l.shop, l.reference, l.customer, l.contact, l.note) = (r.shop ?? "", r.reference ?? "", r.customer ?? "", r.contact ?? "", r.note ?? "")
            context.insert(l)
        }
        for r in extras {
            let e = LoanExtra(loanID: r.loanID, date: r.date, cents: r.cents)
            e.uid = r.uid
            context.insert(e)
        }
        (recurring ?? []).forEach { context.insert(Recurring($0)) }
        for r in pointEntries ?? [] { context.insert(PointEntry(uid: r.uid, account: r.accountID, line: PointLine(date: r.date, title: r.title, detail: r.detail, points: r.points))) }
        for r in logos ?? [] {
            let logo = BankLogo(provider: r.provider, picture: r.picture)
            logo.uid = r.uid
            context.insert(logo)
        }
        (contracts ?? []).forEach { context.insert(Contract($0)) }
        (pending ?? []).forEach { context.insert(Pending($0)) }
        (rules ?? []).forEach { context.insert(Rule($0)) }
    }
}

extension Archive.BookingRecord {
    init(_ b: Booking) {
        self.init(uid: b.uid, date: b.date, payee: b.payee, purpose: b.purpose, cents: b.cents, note: b.note, isDone: b.isDone,
                  accountID: b.accountID, categoryID: b.categoryID, importKey: b.importKey, tags: b.tags, notTransfer: b.notTransfer, recurringID: b.recurringID,
                  bankKind: b.bankKind.isEmpty ? nil : b.bankKind, valueDay: b.valueDay, otherAccount: b.otherAccount.isEmpty ? nil : b.otherAccount, otherBIC: b.otherBIC.isEmpty ? nil : b.otherBIC)
    }
}

/// Where the encrypted database lives. SwiftData itself only runs in memory.
enum Store {
    /// True when APP_STORE points somewhere else (tests, snapshots, seed data).
    static var isOverridden: Bool { !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return URL.applicationSupportDirectory.appending(path: "\(Variant.folder)/FinanzVault.fvault")
    }

    /// Touch ID and PIN for this Mac. Useless elsewhere, so never part of a backup.
    static var quickURL: URL { url.deletingPathExtension().appendingPathExtension("unlock") }

    static func readQuick() -> QuickUnlock? {
        (try? Data(contentsOf: quickURL)).flatMap { try? PropertyListDecoder().decode(QuickUnlock.self, from: $0) }
    }

    static func writeQuick(_ quick: QuickUnlock?) throws {
        if let quick, !quick.isEmpty {
            try PropertyListEncoder().encode(quick).write(to: quickURL, options: writing)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: quickURL.path)
        } else if FileManager.default.fileExists(atPath: quickURL.path) {
            try FileManager.default.removeItem(at: quickURL)
        }
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    #if os(macOS)
    static let writing: Data.WritingOptions = .atomic
    #else
    /// Unreadable while the iPhone or iPad is locked, on top of the app's own encryption.
    static let writing: Data.WritingOptions = [.atomic, .completeFileProtection]
    #endif

    /// Replaces the file in one step, readable by this user only.
    static func write(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: writing)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Keeps the current file under another name, next to the database.
    static func keepCopy(_ name: String) throws {
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: .current, calendar: Day.calendar))
        let folder = url.deletingLastPathComponent()
        var target = folder.appending(path: "\(name) \(stamp).fvault"), number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(name) \(stamp) \(number).fvault")
            number += 1
        }
        try FileManager.default.copyItem(at: url, to: target)
    }

    static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: Account.self, Booking.self, SpendCategory.self, PlanPost.self, Loan.self, LoanExtra.self,
                                      Recurring.self, Rule.self, Pending.self, Contract.self, BankLogo.self, PointEntry.self,
                                      configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        } catch {
            fatalError("Could not create the in-memory database: \(error)")
        }
    }
}

/// The app for work on FinanzVault is an app of its own beside the published one: another
/// name and id, so also other settings and accesses, and folders of its own. `build.sh`
/// makes it, `tools/release.sh` the published one.
nonisolated enum Variant {
    static let isDevelopment = Bundle.main.object(forInfoDictionaryKey: "FinanzVaultChannel") as? String == "dev"
    /// In "Application Support" and in iCloud Drive.
    static let folder = isDevelopment ? "FinanzVault Dev" : "FinanzVault"
}

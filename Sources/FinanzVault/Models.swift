#if os(macOS)
import AppKit
#endif
import Foundation
import FinanzVaultKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@Model
final class Account {
    var uid: UUID = UUID()
    var name: String = ""
    var bank: String = ""
    var kind: String = AccountKind.giro.rawValue
    var openingCents: Int = 0
    /// What the bank said last, and when. Without a day the balance starts at `openingCents`.
    var bankCents: Int = 0
    var bankDay: Date?
    /// Which bank tile: "" finds it by name, "none" shows none, else a provider id.
    var provider: String = ""
    // Credit cards only. 0 means not set.
    var limitCents: Int = 0
    var billingDay: Int = 0
    var dueDay: Int = 0
    /// The account that pays the bill.
    var payFrom: UUID?
    /// PAYBACK points as the page of the card company showed them, and when.
    var points: Int?
    var pointsDay: Date?
    var iban: String = ""
    /// `FetchRoute`: "" is the bank by FinTS, "psd2" the other way.
    var route: String = ""
    /// The group in the sidebar, "" for none.
    var group: String = ""
    var createdAt: Date = Date.now

    init(name: String, bank: String, kind: AccountKind, openingCents: Int) {
        self.name = name
        self.bank = bank
        self.kind = kind.rawValue
        self.openingCents = openingCents
    }

    var symbol: String { (AccountKind(rawValue: kind) ?? .giro).symbol }
}

nonisolated enum AccountKind: String, CaseIterable, Identifiable {
    /// `wallet` is money at a payment service like PayPal. Versions before 2.8.1 show it as a giro account.
    case giro, savings, card, wallet, cash, payback
    var id: String { rawValue }
    var title: String {
        switch self {
        case .giro: loc("Girokonto")
        case .savings: loc("Sparkonto")
        case .card: loc("Kreditkarte")
        case .wallet: loc("Online-Bezahldienst")
        case .cash: loc("Bargeld")
        case .payback: loc("PAYBACK-Punkte")
        }
    }
    var symbol: String {
        switch self {
        case .giro: "building.columns"
        case .savings: "leaf"
        case .card: "creditcard"
        case .wallet: "wallet.bifold"
        case .cash: "banknote"
        case .payback: "star.circle"
        }
    }
}

@Model
final class Booking {
    var uid: UUID = UUID()
    var date: Date = Date.now
    var payee: String = ""
    var purpose: String = ""
    var cents: Int = 0
    var note: String = ""
    var isDone: Bool = false
    var accountID: UUID = UUID()
    var categoryID: UUID?
    /// The booking as the bank wrote it. Finds duplicates on the next import.
    var importKey: String = ""
    /// Comma-separated, across categories: "Urlaub 2027, Auto".
    var tags: String = ""
    /// The user said this is not a move between own accounts.
    var notTransfer: Bool = false
    /// The recurring booking this one belongs to.
    var recurringID: UUID?
    // What the bank says about it, see `BookingDetails`.
    var bankKind: String = ""
    var valueDay: Date?
    var otherAccount: String = ""
    var otherBIC: String = ""

    var details: BookingDetails {
        get { BookingDetails(kind: bankKind, value: valueDay, account: otherAccount, bic: otherBIC) }
        set { (bankKind, valueDay, otherAccount, otherBIC) = (newValue.kind, newValue.value, newValue.account, newValue.bic) }
    }

    init(_ source: ImportedBooking, account: UUID, category: UUID?) {
        date = source.date
        payee = source.payee
        purpose = source.purpose
        cents = source.cents
        note = source.note
        tags = source.tags
        accountID = account
        categoryID = category
        importKey = source.key
        details = source.details
    }

    convenience init(_ r: Archive.BookingRecord) {
        self.init(ImportedBooking(date: r.date, payee: r.payee, purpose: r.purpose, cents: r.cents, note: r.note),
                  account: r.accountID, category: r.categoryID)
        (uid, isDone, importKey, tags, notTransfer, recurringID) = (r.uid, r.isDone, r.importKey, r.tags, r.notTransfer, r.recurringID)
        (bankKind, valueDay, otherAccount, otherBIC) = (r.bankKind ?? "", r.valueDay, r.otherAccount ?? "", r.otherBIC ?? "")
    }

    var title: String { payee.isEmpty ? (purpose.isEmpty ? loc("Ohne Namen") : purpose) : payee }
}

@Model
final class SpendCategory {
    var uid: UUID = UUID()
    var name: String = ""
    var symbol: String = "tag"
    var colorSlot: Int = 0
    /// The budget, 0 for none. Per month, or one sum for everything.
    var budgetCents: Int = 0
    var isTotalBudget: Bool = false
    /// A total budget counts from this day on, nil from the first booking.
    var budgetStart: Date?
    var keywords: String = ""
    /// Moves between own accounts count as neither income nor expense.
    var isTransfer: Bool = false
    /// The main category this one belongs to. One level only.
    var parentID: UUID?
    /// Taken out of the sidebar. The category itself stays.
    var isHidden: Bool = false
    /// The place among its neighbors, see CategoryTree. 0 means by name.
    var rank: Int = 0

    init(name: String, symbol: String, colorSlot: Int, budgetCents: Int = 0, keywords: String = "", isTransfer: Bool = false) {
        self.name = name
        self.symbol = symbol
        self.colorSlot = colorSlot
        self.budgetCents = budgetCents
        self.keywords = keywords
        self.isTransfer = isTransfer
    }
}

/// A fixed income or expense in the monthly plan. It never books anything.
@Model
final class PlanPost {
    var uid: UUID = UUID()
    var name: String = ""
    var group: String = ""
    var isIncome: Bool = false
    var cents: Int = 0
    /// Distance in months: 1, 3, 6, or 12.
    var every: Int = 1
    var start: Date = Date.now
    var end: Date?
    /// Day of the month, 0 for none.
    var dueDay: Int = 0
    /// A post without a day counts what this category spends in the month.
    var categoryID: UUID?
    /// Months ticked by hand, see PlanMarks.
    var marks: String = ""

    init(name: String, group: String, isIncome: Bool, cents: Int, every: Int, start: Date, end: Date?) {
        self.name = name
        self.group = group
        self.isIncome = isIncome
        self.cents = cents
        self.every = every
        self.start = start
        self.end = end
    }

    var rhythm: PlanRhythm { PlanRhythm(every: every, start: start, end: end) }
}

@Model
final class Loan {
    var uid: UUID = UUID()
    var name: String = ""
    var lender: String = ""
    var principalCents: Int = 0
    var yearlyRate: Double = 0
    var installmentCents: Int = 0
    /// Date of the first installment.
    var first: Date = Date.now
    /// Bookings show which installments are paid, only those of one category if there is one.
    var usesBookings: Bool = true
    var categoryID: UUID?
    /// What the person said about single installments, see `LoanMarks`.
    var marks: String = ""
    /// Paid by one account only, or by any.
    var accountID: UUID?
    var reference: String = ""
    var customer: String = ""
    var contact: String = ""
    var note: String = ""
    // A purchase in payments, such as with PayPal or Klarna. `principalCents` is the price, `yearlyRate` a note,
    // an `installmentCents` of 0 splits evenly, and `stepDays` of 0 means every month.
    var isSmall: Bool = false
    var count: Int = 0
    var stepDays: Int = 0
    var feeCents: Int?
    var boughtOn: Date?
    var shop: String = ""

    init(name: String, lender: String, principalCents: Int, yearlyRate: Double, installmentCents: Int, first: Date) {
        self.name = name
        self.lender = lender
        self.principalCents = principalCents
        self.yearlyRate = yearlyRate
        self.installmentCents = installmentCents
        self.first = first
    }

    func terms(_ extras: [LoanExtra]) -> LoanTerms {
        LoanTerms(principal: principalCents, yearlyRate: yearlyRate, installment: installmentCents, first: first,
                  extras: extras.filter { $0.loanID == uid }.map { .init(date: $0.date, cents: $0.cents) },
                  plan: isSmall ? .init(count: count, stepDays: stepDays, fee: feeCents) : nil)
    }
}

/// An extra repayment.
@Model
final class LoanExtra {
    var uid: UUID = UUID()
    var loanID: UUID = UUID()
    var date: Date = Date.now
    var cents: Int = 0

    init(loanID: UUID, date: Date, cents: Int) {
        self.loanID = loanID
        self.date = date
        self.cents = cents
    }
}

/// The sidebar pages. Snapshot mode walks through every case.
enum SidebarItem: String, CaseIterable, Identifiable {
    case overview, bookings, statements, plan, recurring, reports, loans, cards, categories, rules
    /// What this device sends or has planned. The Mac and each phone have their own.
    case outbox, planned, templates
    case tags, contracts
    // The areas of the sidebar and of "Mehr" on the iPhone, chosen by the user. The menu numbers the cases above, which keeps the shortcuts.
    static let main: [SidebarItem] = [.overview, .bookings]
    static let payments: [SidebarItem] = [.outbox, .planned, .templates]
    static let documents: [SidebarItem] = [.statements]
    static let planning: [SidebarItem] = [.plan, .recurring, .contracts, .reports, .loans, .cards]
    static let managing: [SidebarItem] = [.categories, .tags, .rules]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: loc("Übersicht")
        case .bookings: loc("Umsätze")
        case .recurring: loc("Wiederkehrend")
        case .plan: loc("Monatsplan")
        case .loans: loc("Kredite")
        case .cards: loc("Kreditkarten")
        case .reports: loc("Auswertung")
        case .categories: loc("Kategorien")
        case .rules: loc("Regeln")
        case .statements: loc("Kontoauszüge")
        case .outbox: loc("Ausgangskorb")
        case .planned: loc("Geplant")
        case .templates: loc("Empfänger")
        case .tags: loc("Tags")
        case .contracts: loc("Verträge")
        }
    }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .bookings: "list.bullet"
        case .recurring: "repeat"
        case .plan: "calendar"
        case .loans: "percent"
        case .cards: "creditcard"
        case .reports: "chart.bar"
        case .categories: "tag"
        case .rules: "wand.and.stars"
        case .statements: "doc.text"
        case .outbox: "tray.and.arrow.up"
        case .planned: "clock"
        case .templates: "star"
        case .tags: "number"
        case .contracts: "signature"
        }
    }
}

enum Place: Hashable {
    case page(SidebarItem)
    case account(UUID)
    /// The bookings of a category and everything below it.
    case category(UUID)
    case uncategorized
}

enum ActiveSheet: Identifiable {
    case addAccount, account(UUID?), booking, category(UUID?), subcategory(UUID), importing(ImportDraft), importGuide
    case accountGroup(String?, with: UUID?), rule(UUID?, from: UUID?)
    case post(UUID?), group(UUID?), transfers, finanzView(FinanzViewDraft), recurring(UUID?), assign
    case bank, payment, template(PaymentTemplate), openBanking(OpenBankingWish), tour(TourPage), about, contract(UUID?, from: UUID?)
    case bankSite(BankSite)
    #if os(macOS)
    case statementPlans
    #endif
    var id: String {
        switch self {
        case .addAccount: "addAccount"
        case .account(let id): "account\(id?.uuidString ?? "")"
        case .booking: "booking"
        case .category(let id): "category\(id?.uuidString ?? "")"
        case .subcategory(let id): "sub\(id.uuidString)"
        case .importing(let draft): "import\(draft.name)"
        case .importGuide: "importGuide"
        case .tour: "tour"
        case .about: "about"
        case .contract(let id, let booking): "contract\(id?.uuidString ?? "")\(booking?.uuidString ?? "")"
        case .post(let id): "post\(id?.uuidString ?? "")"
        case .group(let id): "group\(id?.uuidString ?? "")"
        case .accountGroup(let name, let account): "accounts\(name ?? "")\(account?.uuidString ?? "")"
        case .rule(let id, let booking): "rule\(id?.uuidString ?? "")\(booking?.uuidString ?? "")"
        case .transfers: "transfers"
        case .finanzView: "finanzView"
        case .assign: "assign"
        case .bank: "bank"
        case .payment: "payment"
        case .openBanking(let wish): "openBanking\(wish)"
        case .template(let item): "template\(item.id)"
        case .bankSite(let site): "site\(site.id)"
        #if os(macOS)
        case .statementPlans: "statementPlans"
        #endif
        case .recurring(let id): "recurring\(id?.uuidString ?? "")"
        }
    }
}

/// Categories dragged in the sidebar. The type keeps them apart from bookings and stays inside the app.
@Observable
final class CategoryDrag {
    static let type = UTType.json
    @ObservationIgnored var ids: Set<UUID> = []

    func provider(_ ids: Set<UUID>) -> NSItemProvider {
        self.ids = ids
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { @Sendable done in
            done(Data("{}".utf8), nil)
            return nil
        }
        return provider
    }
}

/// An account dragged in the sidebar. A type of its own, so categories and bookings never mix with it.
@Observable
final class AccountDrag {
    static let type = UTType.propertyList
    @ObservationIgnored var id: UUID?
    /// Where it would land.
    var target: AccountGroups.Spot?

    func provider(_ id: UUID) -> NSItemProvider {
        self.id = id
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { @Sendable done in
            done(Data("<plist/>".utf8), nil)
            return nil
        }
        return provider
    }
}

/// What travels along when bookings are dragged: only their ids.
enum BookingDrag {
    private static let prefix = "finanzvault-umsatz:"
    static func text(_ id: UUID) -> String { prefix + id.uuidString }
    static func ids(_ text: String) -> [UUID] {
        text.split(whereSeparator: \.isNewline).compactMap { $0.hasPrefix(prefix) ? UUID(uuidString: String($0.dropFirst(prefix.count))) : nil }
    }
}

enum BookingFilter: Hashable {
    case all, uncategorized, category(UUID), tag(String)
}

enum Phase: Equatable {
    /// No database yet: choose a password.
    case setup
    case locked
    /// A backup was chosen and waits for its password.
    case restoring(Data)
    /// First start: the file from iCloud Drive waits for its password.
    case joining(Data, URL)
    case unlocked
}

/// SwiftUI menus do not follow @Observable models, so the lock state is mirrored here.
final class MenuState: ObservableObject {
    static let shared = MenuState()
    @Published fileprivate(set) var unlocked = false
    /// The open page has something that `printBookings` prints.
    @Published fileprivate(set) var prints = false
}

/// App-wide state that menus, toolbars, and views share.
@Observable
final class AppModel {
    static weak var current: AppModel?
    /// In memory only. Replaced on lock, so locked means empty.
    private(set) var container = Store.makeContainer()
    var phase: Phase { didSet { MenuState.shared.unlocked = phase == .unlocked } }
    @ObservationIgnored private(set) var vault: Vault?
    /// Touch ID and PIN, when set up.
    private(set) var quick = Store.readQuick()
    @ObservationIgnored private weak var undoManager: UndoManager?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored var pendingSync: Task<Void, Never>?
    @ObservationIgnored var pendingWidgets: Task<Void, Never>?
    @ObservationIgnored var isSyncing = false
    var syncState: SyncState = SyncPlace.isOn ? .waiting : .off
    /// iPhone and iPad: the file to pick, and the backup to save.
    var wish: FileWish?
    var backup: VaultFile?
    var showsSettings = false
    /// The fetch after the start, see `fetchAtStart`.
    @ObservationIgnored var didFetchAtStart = false
    @ObservationIgnored var fetchesByItself = false
    /// Connections by PSD2 that are fetched after the window that is open now.
    @ObservationIgnored var fetchQueue: [String] = []
    @ObservationIgnored var queueIsAutomatic = false
    /// The next window comes from the queue, and nobody asked for it.
    @ObservationIgnored var opensAlone = false
    /// From "Konto hinzufügen": what the next form or bank window starts with.
    @ObservationIgnored var accountDraft: AccountDraft?
    enum StartBank: Equatable { case links, code(String) }
    @ObservationIgnored var startBank: StartBank?
    #if os(macOS)
    /// The visit to the postbox of a savings bank.
    var postbox: PostboxRun?
    /// The look at the points of PAYBACK.
    var payback: PaybackRun?
    #endif
    /// Accounts whose bookings are being fetched right now, for `AccountStatusIcon`.
    var fetching: Set<UUID> = []
    let statements = StatementBook()
    @ObservationIgnored var fetchesPlanned = false
    /// The bank was still at work when the app should have locked, see `lockAfterLeaving`.
    @ObservationIgnored var locksLater = false
    /// Fills the next payment window.
    @ObservationIgnored var nextPayment: (draft: PaymentRun.Draft, outbox: UUID?)?
    let desk = PaymentDesk()
    #if os(macOS)
    @ObservationIgnored var fetchesStatements = false
    /// The page opens the Settings window, only views can.
    var wantsSettings = false
    #endif
    /// The loan that is open on the loans page, with what was typed so far.
    var loanDraft: LoanDraft?
    /// Set when the app locked itself: Face ID may ask at once. After "Sperren" it waits for a tap.
    var asksForFace = false
    var place: Place? = .page(.overview) {
        didSet {
            if MenuState.shared.prints != canPrint { MenuState.shared.prints = canPrint }
            guard let oldValue, oldValue != place else { return }
            switch step {
            case .back: ahead.append(oldValue)
            case .forward: trail.append(oldValue)
            case nil: (trail, ahead) = ((trail + [oldValue]).suffix(30), [])
            }
            step = nil
        }
    }
    /// The places before this one, for the back button of the iPad.
    private(set) var trail: [Place] = []
    /// The places that going back left.
    private(set) var ahead: [Place] = []
    private enum Step { case back, forward }
    @ObservationIgnored private var step: Step?
    var selection: Set<UUID> = []
    var filter: BookingFilter = .all
    var limits = BookingLimits()
    /// List, bars, or ring. Stays as chosen, also after a restart.
    var bookingsView: ViewChoice = Store.isOverridden ? .list : ViewChoice(rawValue: UserDefaults.standard.string(forKey: "bookings.view") ?? "") ?? .list {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(bookingsView.rawValue, forKey: "bookings.view") } }
    }
    var isFiltered: Bool { filter != .all || limits != BookingLimits() }
    var search = ""
    var sheet: ActiveSheet?
    #if os(macOS)
    var showInspector = true
    /// Closed only because the window is too narrow, see `fitDetails`.
    @ObservationIgnored var detailsWait = false
    #else
    var showInspector = false
    #endif
    var showsMonthReport = false
    var choosingFile = false
    /// The account that the next file is for, when the person started there.
    @ObservationIgnored var importTarget: UUID?
    var exporting = false
    /// Set by the menu. The bookings page knows its filter and prints.
    var wantsPrint = false
    var message: String?
    /// Asks whether bookings lose their category, see `ClearCategories.swift`.
    var clearing: CategoryClearing?
    /// Settings reopens on the last tab. Test and snapshot runs leave it alone.
    var settingsTab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? "") ?? .general {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab") } }
    }
    /// Sums over all bookings, shared by the sidebar and the pages.
    var ledger: Ledger { books.value }
    @ObservationIgnored private(set) lazy var books = Tracked { [unowned self] in Ledger(newestFirst(), fetch(SpendCategory.self)) }
    @ObservationIgnored private(set) lazy var tagLines = Tracked { [unowned self] in makeTagLines() }
    @ObservationIgnored private(set) lazy var pairs = Tracked { [unowned self] in transferPairs() }
    /// All words of a booking, for the search.
    @ObservationIgnored private(set) lazy var words = Tracked { [unowned self] in
        Dictionary(fetch(Booking.self).map { b in (b.uid, "\(b.payee) \(b.purpose) \(b.note) \(b.tags) \(Money.plain(b.cents)) \(Money.format(b.cents))") }, uniquingKeysWith: { a, _ in a })
    }
    @ObservationIgnored private(set) lazy var tags = Tracked { [unowned self] in
        Tags.split(fetch(Booking.self).map(\.tags).filter { !$0.isEmpty }.joined(separator: ",")).sorted()
    }

    @ObservationIgnored private(set) lazy var counts = Tracked { [unowned self] in makeCounts() }
    @ObservationIgnored private(set) lazy var contractItems = Tracked { [unowned self] in makeContractItems() }
    @ObservationIgnored private(set) lazy var foundContracts = Tracked { [unowned self] in makeFoundContracts() }
    /// What may have paid an installment.
    @ObservationIgnored private(set) lazy var expenses = Tracked { [unowned self] in
        fetch(Booking.self).filter { $0.cents < 0 }.map { LoanPayments.Payment(id: $0.uid, text: $0.purpose.isEmpty || $0.payee.isEmpty ? $0.title : "\($0.payee) · \($0.purpose)", cents: -$0.cents, date: $0.date, category: $0.categoryID, account: $0.accountID) }
    }

    /// After models were added or deleted, and when a new day begins.
    func forgetSums() {
        contractItems.reset(); foundContracts.reset(); counts.reset(); expenses.reset(); books.reset(); pairs.reset(); words.reset(); tags.reset()
        canonical = nil
    }

    private func newestFirst() -> [Booking] {
        (try? context.fetch(FetchDescriptor<Booking>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }
    /// What the sync compares, until something changes.
    @ObservationIgnored var canonical: Data?
    /// The state both sides agreed on last.
    @ObservationIgnored var settled: (mine: Data, base: Data)?

    var sidebar: SidebarItem? {
        get { if case .page(let page) = place { page } else { nil } }
        set { place = newValue.map(Place.page) }
    }
    var accountID: UUID? { if case .account(let id) = place { id } else { nil } }

    var categoryID: UUID? { if case .category(let id) = place { id } else { nil } }

    var context: ModelContext { container.mainContext }

    init() {
        phase = Store.exists ? .locked : .setup
        context.autosaveEnabled = false
        Self.current = self
    }

    // MARK: Lock and file

    func createDatabase(password: String) async throws {
        guard !Store.exists else { throw StoreError.exists }
        let new = try await Task.detached { try Vault(newPassword: password) }.value
        vault = new
        Self.starterCategories().forEach(context.insert)
        do { try persist() } catch { vault = nil; resetContainer(); throw error }
        try? saveQuick(nil)
        phase = .unlocked
        offerTour()
    }

    func unlock(password: String) async throws {
        let data = try Data(contentsOf: Store.url)
        let (vault, archive) = try await Self.open(data, password)
        // Two unlocks at once must not fill the database twice.
        guard phase == .locked else { return }
        use(vault, archive)
    }

    /// Puts a backup in place of the database. The old file stays next to it.
    func restore(_ data: Data, password: String) async throws {
        let (vault, archive) = try await Self.open(data, password)
        guard phase == .restoring(data) else { return }
        if Store.exists {
            try Store.keepCopy("Vor Wiederherstellung")
        }
        try Store.write(data)
        // Touch ID and PIN belong to the replaced file. Syncing would bring
        // back what the backup should undo, so it ends.
        try? saveQuick(nil)
        if SyncPlace.isOn {
            disconnect()
            message = loc("Der Abgleich mit iCloud Drive ist jetzt aus, damit er die Sicherung nicht überschreibt. Du kannst ihn in den Einstellungen wieder einschalten.")
        }
        use(vault, archive)
    }

    func changePassword(old: String, new: String) async throws {
        try persist()
        let data = try Data(contentsOf: Store.url)
        _ = try await Self.open(data, old)
        // Take what others wrote while the old password still opens it.
        await sync()
        let fresh = try await Task.detached { try Vault(newPassword: new) }.value
        guard phase == .unlocked, let before = vault else { return }
        try rekey(from: before, to: fresh)
        syncSoon()
    }

    /// Writes the database with another key. The state of the last sync moves along.
    func rekey(from before: Vault, to fresh: Vault) throws {
        let old = SyncPlace.base, common = try old.flatMap { try before.openSibling($0) }
        // Files with the new key only follow once the database has it, with the next sync.
        statements.sync.forget()
        statements.runsAgain = false
        try StatementBook.shelf.prepareRekey(from: before, to: fresh)
        vault = fresh
        do { try persist() } catch {
            vault = before
            StatementBook.shelf.cancelRekey()
            throw error
        }
        // If this fails, the next opening finishes it.
        try? StatementBook.shelf.finishRekey()
        statements.follow(fresh)
        if let old, let common { try SyncPlace.rekeyBase(fresh.seal(common), was: old) }
        // Touch ID needs no finger to follow the new key. The PIN is unknown here, so it goes.
        let hadTouch = quick?.hasTouch == true
        var next = QuickUnlock()
        if hadTouch { try? next.enableTouch(for: fresh) }
        try saveQuick(next)
    }

    // MARK: Touch ID and PIN

    func saveQuick(_ new: QuickUnlock?) throws {
        try Store.writeQuick(new)
        quick = new
    }

    func setTouch(_ on: Bool) throws {
        guard let vault else { return }
        var next = quick ?? QuickUnlock()
        if on { try next.enableTouch(for: vault) } else { next.removeTouch() }
        try saveQuick(next)
    }

    func setPIN(_ code: String) async throws {
        guard let vault else { return }
        let made = try await Task.detached { var q = QuickUnlock(); try q.setPIN(code, for: vault); return q }.value
        guard phase == .unlocked else { return }
        var next = quick ?? QuickUnlock()
        next.takePIN(from: made)
        try saveQuick(next)
    }

    func removePIN() throws {
        var next = quick ?? QuickUnlock()
        next.removePIN()
        try saveQuick(next)
    }

    func unlockWithTouch() async throws {
        guard let quick else { return }
        let data = try Data(contentsOf: Store.url)
        let (vault, archive) = try await Task.detached {
            let opened = try quick.openWithTouch(data, reason: loc("FinanzVault entsperren"), instead: loc("Passwort verwenden"))
            return (opened.vault, try Archive.read(opened.content))
        }.value
        guard phase == .locked else { return }
        use(vault, archive)
    }

    func unlock(pin: String) async throws {
        guard var next = quick, next.hasPIN else { return }
        let data = try Data(contentsOf: Store.url)
        next.countTry()
        try saveQuick(next)
        let trying = next
        do {
            let (vault, archive) = try await Task.detached {
                let opened = try trying.open(data, pin: pin)
                return (opened.vault, try Archive.read(opened.content))
            }.value
            next.resetTries()
            try? saveQuick(next)
            guard phase == .locked else { return }
            use(vault, archive)
        } catch {
            if next.triesLeft == 0 { next.removePIN(); try? saveQuick(next) }
            throw error
        }
    }

    static func open(_ data: Data, _ password: String) async throws -> (Vault, Archive) {
        try await Task.detached {
            let opened = try Vault.open(data, password: password)
            return (opened.vault, try Archive.read(opened.content))
        }.value
    }

    func use(_ vault: Vault, _ archive: Archive) {
        resetContainer()
        archive.insert(into: context)
        LogoBook.shared.load(context)
        try? context.save()
        forgetSums()
        self.vault = vault
        phase = .unlocked
        statements.close()
        desk.load()
        // A backup brought its statements. Store them, then the database without them.
        if let files = archive.documents { takeStatements(files); save() }
        // Keep the file as it was before the first save in a newer format.
        if archive.version < Archive.current, (try? Store.keepCopy("Vor Aktualisierung")) != nil {
            // Before version 4, imported categories without a color were all blue.
            if archive.version < 4 { spreadBlue() }
            save()
        }
        updateWidgetsSoon()
        // First take what other devices booked, so nothing is booked twice.
        if SyncPlace.isOn { Task { await sync(); bookDue(); if phase == .unlocked, settle() { save() } } } else {
            bookDue()
            if settle() { save() }
        }
    }

    /// What follows from the bookings, after opening. True when something changed.
    private func settle() -> Bool {
        let wallets = settleWallets(), transfers = settleTransfers()
        return wallets || transfers > 0
    }

    /// Takes the joined data of a sync. What is on screen stays.
    func replaceContents(with archive: Archive) throws {
        undoManager?.removeAllActions(withTarget: self)
        resetContainer()
        archive.insert(into: context)
        LogoBook.shared.load(context)
        selection.formIntersection(archive.bookings.map(\.uid))
        if let draft = loanDraft, !draft.isDirty, let id = draft.id { loanDraft = fetch(Loan.self).first { $0.uid == id }.map(LoanDraft.init) }
        switch place {
        case .account(let id) where !archive.accounts.contains { $0.uid == id }: place = .page(.overview)
        case .category(let id) where !archive.categories.contains { $0.uid == id }: place = .page(.categories)
        default: break
        }
        try persist()
        updateWidgetsSoon()
    }

    private func resetContainer() {
        // Closing views and sheets may read their models once more. Without
        // this, SwiftData stops the app when the old database is gone.
        let old = container
        Task {
            try? await Task.sleep(for: .seconds(2))
            _ = old
        }
        container = Store.makeContainer()
        context.autosaveEnabled = false
        LogoBook.shared.clear()
        forgetSums()
        settled = nil
    }

    /// To the place before. One that is gone meanwhile is left out.
    func goBack() {
        while let last = trail.popLast() { if go(to: last, .back) { return } }
    }

    func goForward() {
        while let next = ahead.popLast() { if go(to: next, .forward) { return } }
    }

    private func go(to last: Place, _ direction: Step) -> Bool {
            let exists = switch last {
            case .account(let id): fetch(Account.self).contains { $0.uid == id }
            case .category(let id): fetch(SpendCategory.self).contains { $0.uid == id }
            default: true
            }
            guard exists, last != place else { return false }
            step = direction
            place = last
            return true
    }

    /// Writes everything, then forgets the key and the data.
    func lock() {
        guard phase == .unlocked else { return }
        do { try persist() } catch {
            message = loc("Nicht gesperrt, weil das Speichern fehlgeschlagen ist: \(error.localizedDescription)")
            return
        }
        pendingSync?.cancel()
        pushNow()
        pendingWidgets?.cancel()
        updateWidgets()
        undoManager?.removeAllActions(withTarget: self)
        sheet = nil
        loanDraft = nil
        showsSettings = false
        message = nil
        choosingFile = false
        exporting = false
        selection = []
        clearFilters()
        search = ""
        place = .page(.overview)
        #if os(macOS)
        closePostbox()
        closePayback()
        #endif
        statements.close()
        (trail, ahead, fetching, fetchQueue) = ([], [], [], [])
        desk.clear()
        nextPayment = nil
        (fetchesPlanned, locksLater) = (false, false)
        #if os(macOS)
        fetchesStatements = false
        #endif
        vault = nil
        phase = .locked
        resetContainer()
    }

    /// Encrypts the whole database and replaces the file.
    func persist() throws {
        pendingSave?.cancel()
        pendingSave = nil
        guard let vault else { return }
        try context.save()
        forgetSums()
        try Store.write(vault.seal(JSONEncoder().encode(Archive(from: context))))
    }

    /// For typing: saves shortly after the last change.
    func saveSoon() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { save() }
        }
    }

    func saveBackup() {
        do {
            try persist()
            #if os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "FinanzVault \(Day.text(.now)).fvault"
            panel.message = loc("Die Sicherung ist mit deinem jetzigen Passwort verschlüsselt.")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try backupData().write(to: url, options: .atomic)
            #else
            backup = VaultFile(data: try backupData())
            #endif
        } catch { message = loc("Sicherung fehlgeschlagen: \(error.localizedDescription)") }
    }

    /// The database, with the statements inside.
    func backupData() throws -> Data {
        guard let vault else { throw VaultError.unavailable }
        openStatements()
        var archive = try Archive(from: context)
        archive.documents = statements.files()
        guard archive.documents?.count == statements.list.count else { throw VaultError.damaged }
        return try vault.seal(JSONEncoder().encode(archive))
    }

    func chooseBackup() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.message = loc("Wähle eine Sicherung von FinanzVault.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openBackup(url)
        #else
        wish = .backup
        #endif
    }

    func openBackup(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if phase == .unlocked { lock() }
            guard phase != .unlocked else { return }
            phase = .restoring(data)
        } catch { message = error.localizedDescription }
    }

    func cancelRestore() { phase = Store.exists ? .locked : .setup }

    func fetch<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    func save() {
        settleWallets()
        do { try persist(); syncSoon(); updateWidgetsSoon() } catch { message = loc("Speichern fehlgeschlagen: \(error.localizedDescription)") }
    }

    // MARK: Bookings

    /// The bookings of a place, or the chosen statements.
    var canPrint: Bool {
        switch place {
        case .account(let id): fetch(Account.self).first { $0.uid == id }?.isPoints != true
        case .page(.bookings), .page(.statements), .category, .uncategorized: true
        default: false
        }
    }

    func printBookings() {
        if place == .page(.statements) { printStatements(statements.chosen); return }
        switch place {
        case .page(.bookings), .account, .category, .uncategorized: break
        default: place = .page(.bookings)
        }
        wantsPrint = true
    }

    func newRecurring() { sheet = fetch(Account.self).isEmpty ? .addAccount : .recurring(nil) }

    func newBooking() { sheet = fetch(Account.self).isEmpty ? .addAccount : .booking }

    /// Adds the bookings an account does not have yet and returns how many.
    /// `checked` means the caller already left out what is there.
    @discardableResult
    func add(_ list: [ImportedBooking], to account: UUID, checked: Bool = false) -> Int {
        let keys = fetch(Booking.self).filter { $0.accountID == account }.map(\.importKey)
        let fresh = checked ? list : CSV.new(list, existingKeys: keys)
        let tree = CategoryTree(fetch(SpendCategory.self))
        // The whole path wins over the bare name of a subcategory.
        var byName = Dictionary(tree.ordered.map { (tree.path(of: $0).lowercased(), $0) }
                                + fetch(SpendCategory.self).map { ($0.name.lowercased(), $0.uid) }, uniquingKeysWith: { a, _ in a })
        var mains = Set(tree.roots)
        let sorter = categorizer()
        var expected = expectedBookings()
        for item in fresh {
            var category = sorter.category(name: item.payee, purpose: item.purpose, cents: item.cents, account: account)
            if let known = byName[item.category.lowercased()], !item.category.isEmpty {
                category = known
            } else if item.isTransfer {
                category = transferCategory().uid
            } else if !item.category.isEmpty {
                do {
                    let new = SpendCategory(name: item.category, symbol: "tag", colorSlot: byName.count % CategoryColor.count)
                    if let range = item.category.range(of: CategoryTree.separator) {
                        let name = String(item.category[..<range.lowerBound])
                        var top = byName[name.lowercased()]
                        if top == nil {
                            let main = SpendCategory(name: name, symbol: "folder", colorSlot: new.colorSlot)
                            context.insert(main)
                            (byName[name.lowercased()], top) = (main.uid, main.uid)
                            mains.insert(main.uid)
                        }
                        if let top, mains.contains(top) { (new.name, new.parentID) = (String(item.category[range.upperBound...]), top) }
                    }
                    context.insert(new)
                    if new.parentID == nil { mains.insert(new.uid) }
                    byName[item.category.lowercased()] = new.uid
                    category = new.uid
                }
            }
            if let known = replaceExpected(item, key: item.key, account: account, in: &expected) {
                if known.categoryID == nil { known.categoryID = category }
            } else {
                context.insert(Booking(item, account: account, category: category))
            }
        }
        settleTransfers()
        save()
        return fresh.count
    }

    func delete(_ ids: Set<UUID>, undo: UndoManager?) {
        let doomed = fetch(Booking.self).filter { ids.contains($0.uid) }
        guard !doomed.isEmpty else { return }
        let copies = doomed.map(Archive.BookingRecord.init)
        undoManager = undo
        doomed.forEach(context.delete)
        selection.subtract(ids)
        save()
        undo?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                copies.forEach { model.context.insert(Booking($0)) }
                model.save()
            }
        }
        undo?.setActionName(copies.count == 1 ? loc("Umsatz löschen") : loc("Umsätze löschen"))
    }

    func setDone(_ ids: Set<UUID>, _ done: Bool) {
        for booking in fetch(Booking.self) where ids.contains(booking.uid) { booking.isDone = done }
        save()
    }

    func setCategory(_ ids: Set<UUID>, _ category: UUID?, undo: UndoManager? = nil) {
        // Taken out of the transfers by hand: then it must not come back by itself.
        let transfers = Set(fetch(SpendCategory.self).filter(\.isTransfer).map(\.uid)), stays = category.map(transfers.contains) ?? false
        for booking in fetch(Booking.self) where ids.contains(booking.uid) {
            if stays { if booking.notTransfer { booking.notTransfer = false } } else if booking.categoryID.map(transfers.contains) == true { booking.notTransfer = true }
        }
        setCategories(Dictionary(ids.map { ($0, category) }, uniquingKeysWith: { a, _ in a }), undo: undo)
    }

    func setCategories(_ new: [UUID: UUID?], undo: UndoManager?) {
        var old: [UUID: UUID?] = [:]
        for booking in fetch(Booking.self) {
            guard let category = new[booking.uid], booking.categoryID != category else { continue }
            old.updateValue(booking.categoryID, forKey: booking.uid)
            booking.categoryID = category
        }
        guard !old.isEmpty else { return }
        save()
        guard let undo else { return }
        undoManager = undo
        // Registering while undoing gives redo.
        undo.registerUndo(withTarget: self) { [weak undo] model in
            MainActor.assumeIsolated { model.setCategories(old, undo: undo) }
        }
        undo.setActionName("Kategorie zuweisen")
    }

    /// Adds or removes one tag on all of them.
    func setTag(_ tag: String, _ on: Bool, for ids: Set<UUID>, undo: UndoManager? = nil) {
        setTags(Dictionary(fetch(Booking.self).filter { ids.contains($0.uid) }.map { ($0.uid, Tags.setting(tag, on, in: $0.tags)) }, uniquingKeysWith: { a, _ in a }), undo: undo)
    }

    func setTags(_ new: [UUID: String], undo: UndoManager?) {
        var old: [UUID: String] = [:]
        for booking in fetch(Booking.self) {
            guard let tags = new[booking.uid], booking.tags != tags else { continue }
            old[booking.uid] = booking.tags
            booking.tags = tags
        }
        guard !old.isEmpty else { return }
        save()
        guard let undo else { return }
        undoManager = undo
        undo.registerUndo(withTarget: self) { [weak undo] model in
            MainActor.assumeIsolated { model.setTags(old, undo: undo) }
        }
        undo.setActionName("Tags ändern")
    }

    /// Bookings dragged onto a category. Other text is ignored.
    func drop(_ items: [String], on category: UUID?, undo: UndoManager?) -> Bool {
        let ids = Set(items.flatMap(BookingDrag.ids))
        guard !ids.isEmpty else { return false }
        setCategory(ids, category, undo: undo)
        return true
    }

    func clearFilters() { (filter, limits) = (.all, BookingLimits()) }

    func show(_ filter: BookingFilter) {
        limits = BookingLimits()
        self.filter = filter
        search = ""
        place = .page(.bookings)
    }

    /// Pairs that look like moves between own accounts.
    func transferPairs() -> [TransferPair] {
        let transfers = Set(fetch(SpendCategory.self).filter(\.isTransfer).map(\.uid))
        let funding = fundingPairs(), taken = Set(funding.map(\.out.id))
        return (funding + TransferPair.find(fetch(Booking.self)
            .filter { b in !b.notTransfer && !taken.contains(b.uid) && !b.isFunding && !(b.categoryID.map(transfers.contains) ?? false) }
            .map { .init(id: $0.uid, account: $0.accountID, date: $0.date, cents: $0.cents) })).sorted { $0.out.date > $1.out.date }
    }

    /// The category for moves between own accounts. Made when missing.
    func transferCategory() -> SpendCategory {
        if let known = fetch(SpendCategory.self).first(where: \.isTransfer) { return known }
        let new = SpendCategory(name: loc("Umbuchung"), symbol: "arrow.left.arrow.right", colorSlot: 3, isTransfer: true)
        context.insert(new)
        return new
    }

    func confirm(_ pair: TransferPair) {
        let category = transferCategory(), all = fetch(Booking.self)
        var new: [UUID: UUID?] = [pair.out.id: category.uid, pair.into.id: category.uid]
        // The payment with PayPal takes over what the debit was sorted into, so it still counts there.
        if let key = all.first(where: { $0.uid == pair.into.id })?.importKey, let payment = WalletFunding.payment(in: key),
           let old = all.first(where: { $0.uid == pair.out.id })?.categoryID, all.first(where: { $0.uid == payment })?.categoryID == nil { new[payment] = old }
        setCategories(new, undo: nil)
    }

    func dismiss(_ pair: TransferPair) {
        for b in fetch(Booking.self) where b.uid == pair.out.id || b.uid == pair.into.id && !b.isFunding { b.notTransfer = true }
        save()
    }

    // MARK: Colors

    /// Gives these main categories different colors. Their subcategories follow.
    func spreadColors(_ ids: Set<UUID>) {
        let all = fetch(SpendCategory.self), tree = CategoryTree(all)
        var spent: [UUID: Int] = [:]
        for booking in fetch(Booking.self) where booking.cents < 0 {
            if let id = booking.categoryID { spent[tree.root(of: id), default: 0] -= booking.cents }
        }
        let roots = all.filter { tree.root(of: $0.uid) == $0.uid }
        let slots = ColorSpread.assign(roots.filter { ids.contains($0.uid) }.map { ($0.uid, spent[$0.uid] ?? 0) },
                                       // Unused categories do not block a color.
                                       taken: roots.filter { !ids.contains($0.uid) && (spent[$0.uid] ?? 0) > 0 }.map(\.colorSlot),
                                       slots: CategoryColor.count)
        for category in all {
            if let slot = slots[tree.root(of: category.uid)] { category.colorSlot = slot }
        }
    }

    private func spreadBlue() {
        let blue = fetch(SpendCategory.self).filter { $0.parentID == nil && $0.colorSlot == 0 && !$0.isTransfer }
        if blue.count >= 3 { spreadColors(Set(blue.map(\.uid))) }
    }

    // MARK: Plan and loans

    func deletePost(_ id: UUID) {
        for post in fetch(PlanPost.self) where post.uid == id { context.delete(post) }
        save()
    }

    func deleteLoan(_ id: UUID) {
        if loanDraft?.id == id { loanDraft = nil }
        for extra in fetch(LoanExtra.self) where extra.loanID == id { context.delete(extra) }
        for loan in fetch(Loan.self) where loan.uid == id { context.delete(loan) }
        save()
    }

    // MARK: Accounts and categories

    func deleteAccount(_ id: UUID) {
        if accountID == id { place = .page(.overview) }
        for booking in fetch(Booking.self) where booking.accountID == id { context.delete(booking) }
        for item in fetch(Recurring.self) where item.accountID == id { context.delete(item) }
        for item in fetch(Pending.self) where item.accountID == id { context.delete(item) }
        for item in fetch(PointEntry.self) where item.accountID == id { context.delete(item) }
        for account in fetch(Account.self) where account.payFrom == id { account.payFrom = nil }
        for loan in fetch(Loan.self) where loan.accountID == id { loan.accountID = nil }
        for item in fetch(Contract.self) where item.accountID == id { item.accountID = nil }
        for account in fetch(Account.self) where account.uid == id { context.delete(account) }
        selection = []
        save()
    }

    /// Only the bookings, for a clean start: account, categories, rules, plan, and recurring bookings stay.
    /// A copy of the file is kept first; without it nothing is deleted.
    @discardableResult
    func deleteBookings(of accounts: Set<UUID>, resetsBalance: Bool = false) throws -> Int {
        guard phase == .unlocked, !accounts.isEmpty else { return 0 }
        try persist()
        try Store.keepCopy("Vor dem Löschen")
        let doomed = fetch(Booking.self).filter { accounts.contains($0.accountID) }
        doomed.forEach(context.delete)
        if resetsBalance { for account in fetch(Account.self) where accounts.contains(account.uid) { (account.openingCents, account.bankCents, account.bankDay) = (0, 0, nil) } }
        // Announced by the bank, they come back with the next fetch.
        for item in fetch(Pending.self) where accounts.contains(item.accountID) { context.delete(item) }
        selection = []
        save()
        return doomed.count
    }

    // MARK: Account groups

    var accountGroups: AccountGroups {
        AccountGroups(fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.map { ($0.uid, $0.group) })
    }

    /// The date of an account decides its place, so the same dates are given out anew.
    private func orderAccounts(_ ids: [UUID]) {
        let accounts = fetch(Account.self)
        var dates = accounts.map(\.createdAt).sorted()
        for i in dates.indices.dropFirst() where dates[i] <= dates[i - 1] { dates[i] = dates[i - 1].addingTimeInterval(0.001) }
        for (id, date) in zip(ids, dates) { if let account = accounts.first(where: { $0.uid == id }), account.createdAt != date { account.createdAt = date } }
        save()
    }

    /// Rows dragged within one list: a group, or the accounts without one.
    func moveAccounts(in list: [UUID], from: IndexSet, to: Int) {
        var new = list
        new.move(fromOffsets: from, toOffset: to)
        orderAccounts(accountGroups.replacing(list, with: new))
    }

    /// The accounts as the sidebar sorts them: by bank, or only in groups.
    private var members: [AccountGroups.Member] {
        fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.map { .init(id: $0.uid, group: $0.group, bank: $0.sidebarBank) }
    }
    private func take(_ new: [AccountGroups.Member]) {
        let accounts = fetch(Account.self)
        for one in new { if let account = accounts.first(where: { $0.uid == one.id }), account.group != one.group { account.group = one.group } }
        orderAccounts(new.map(\.id))
    }
    /// An account dropped anywhere between the others, also in another part.
    @discardableResult
    func dropAccount(_ id: UUID, at spot: AccountGroups.Spot, byBank: Bool) -> Bool {
        guard let new = AccountGroups.dropping(id, at: spot, members, byBank: byBank, rest: loc("Weitere")) else { return false }
        take(new)
        return true
    }
    func movePart(_ name: String, by step: Int) {
        if let new = AccountGroups.moving(part: name, by: step, members, byBank: true, rest: loc("Weitere")) { take(new) }
    }

    /// One step up (-1) or down (1).
    func moveAccount(_ id: UUID, by step: Int) { if let new = accountGroups.moving(id, by: step) { orderAccounts(new) } }

    func moveGroup(_ name: String, by step: Int) { if let new = accountGroups.moving(group: name, by: step) { orderAccounts(new) } }

    func setGroup(_ name: String, of id: UUID) {
        guard let account = fetch(Account.self).first(where: { $0.uid == id }), account.group != name else { return }
        account.group = name
        save()
    }

    /// Creates or changes a group. Accounts that are no longer members stand alone again.
    func saveAccountGroup(_ old: String?, name: String, members: Set<UUID>) {
        for account in fetch(Account.self) {
            if members.contains(account.uid) { account.group = name } else if let old, account.group == old { account.group = "" }
        }
        save()
    }

    /// Removes the category for good. Its subcategories move up, or go with it.
    func deleteCategory(_ id: UUID, withChildren: Bool) {
        if withChildren {
            for child in fetch(SpendCategory.self).filter({ $0.parentID == id }).map(\.uid) { deleteCategory(child) }
        }
        deleteCategory(id)
    }

    /// Where the categories would stand. A move never changes what counts as a
    /// transfer, because that would quietly change every report.
    func categoryMoves(_ ids: Set<UUID>, to spot: CategoryTree.Spot, in all: [SpendCategory]) -> [CategoryTree.Move]? {
        guard let moves = CategoryTree(all).moving(ids, to: spot) else { return nil }
        if let parent = moves.first?.parent, let top = all.first(where: { $0.uid == parent }) {
            guard !moves.contains(where: { move in all.contains { $0.uid == move.id && $0.isTransfer != top.isTransfer } }) else { return nil }
        }
        return moves.contains { move in all.contains { $0.uid == move.id && ($0.parentID != move.parent || $0.rank != move.rank) } } ? moves : nil
    }

    @discardableResult
    func moveCategories(_ ids: Set<UUID>, to spot: CategoryTree.Spot, undo: UndoManager? = nil) -> Bool {
        guard let moves = categoryMoves(ids, to: spot, in: fetch(SpendCategory.self)) else { return false }
        place(moves, name: ids.count == 1 ? loc("Kategorie verschieben") : loc("Kategorien verschieben"), undo: undo)
        return true
    }

    private func place(_ moves: [CategoryTree.Move], name: String, undo: UndoManager?) {
        let new = Dictionary(uniqueKeysWithValues: moves.map { ($0.id, $0) })
        var old: [CategoryTree.Move] = []
        for category in fetch(SpendCategory.self) {
            guard let move = new[category.uid] else { continue }
            old.append(.init(id: category.uid, parent: category.parentID, rank: category.rank))
            (category.parentID, category.rank) = (move.parent, move.rank)
        }
        save()
        guard let undo else { return }
        undoManager = undo
        undo.registerUndo(withTarget: self) { [weak undo] model in
            MainActor.assumeIsolated { model.place(old, name: name, undo: undo) }
        }
        undo.setActionName(name)
    }

    /// Only the sidebar changes. Bookings, budgets, and reports stay as they are.
    func setHidden(_ ids: Set<UUID>, _ hidden: Bool, undo: UndoManager? = nil) {
        let all = fetch(SpendCategory.self)
        var changed = all.filter { ids.contains($0.uid) && $0.isHidden != hidden }
        // A subcategory cannot be seen while its group is hidden.
        if !hidden {
            let groups = Set(all.filter { ids.contains($0.uid) }.compactMap(\.parentID))
            changed += all.filter { groups.contains($0.uid) && !ids.contains($0.uid) && $0.isHidden }
        }
        guard !changed.isEmpty else { return }
        changed.forEach { $0.isHidden = hidden }
        if hidden, let open = categoryID, ids.contains(open) || all.contains(where: { $0.uid == open && $0.parentID.map(ids.contains) ?? false }) {
            place = .page(.categories)
        }
        save()
        guard let undo else { return }
        undoManager = undo
        let back = Set(changed.map(\.uid))
        undo.registerUndo(withTarget: self) { [weak undo] model in
            MainActor.assumeIsolated { model.setHidden(back, !hidden, undo: undo) }
        }
        undo.setActionName(hidden ? loc("Aus Leiste entfernen") : loc("In Leiste zeigen"))
    }

    /// A group is a main category with others below it. Returns its id.
    @discardableResult
    func saveGroup(_ id: UUID?, name: String, symbol: String, slot: Int, members: Set<UUID>) -> UUID {
        let all = fetch(SpendCategory.self)
        let group = all.first { $0.uid == id } ?? {
            let new = SpendCategory(name: name, symbol: symbol, colorSlot: slot)
            context.insert(new)
            return new
        }()
        (group.name, group.symbol, group.colorSlot, group.parentID) = (name, symbol, slot, nil)
        let parents = Set(all.compactMap(\.parentID))
        for category in all where category.uid != group.uid {
            // One level only: what has subcategories itself cannot move below another.
            if members.contains(category.uid), !parents.contains(category.uid) || category.parentID == group.uid {
                if category.parentID != group.uid { category.rank = 0 }
                (category.parentID, category.isTransfer) = (group.uid, group.isTransfer)
            } else if category.parentID == group.uid { (category.parentID, category.rank) = (nil, 0) }
        }
        save()
        return group.uid
    }

    func deleteCategory(_ id: UUID) {
        if categoryID == id { place = .page(.categories) }
        if filter == .category(id) { filter = .all }
        for booking in fetch(Booking.self) where booking.categoryID == id { booking.categoryID = nil }
        for item in fetch(Recurring.self) where item.categoryID == id { item.categoryID = nil }
        for post in fetch(PlanPost.self) where post.categoryID == id { post.categoryID = nil }
        for rule in fetch(Rule.self) where rule.categoryID == id { rule.categoryID = nil }
        for loan in fetch(Loan.self) where loan.categoryID == id { loan.categoryID = nil }
        for item in fetch(Contract.self) where item.categoryID == id { item.categoryID = nil }
        for category in fetch(SpendCategory.self) where category.parentID == id { (category.parentID, category.rank) = (nil, 0) }
        for category in fetch(SpendCategory.self) where category.uid == id { context.delete(category) }
        save()
    }

    func deleteEverything() {
        place = .page(.overview)
        selection = []
        filter = .all
        loanDraft = nil
        fetch(Booking.self).forEach(context.delete)
        fetch(Pending.self).forEach(context.delete)
        fetch(Account.self).forEach(context.delete)
        fetch(PlanPost.self).forEach(context.delete)
        fetch(Recurring.self).forEach(context.delete)
        fetch(Contract.self).forEach(context.delete)
        fetch(LoanExtra.self).forEach(context.delete)
        fetch(Loan.self).forEach(context.delete)
        fetch(BankLogo.self).forEach(context.delete)
        fetch(PointEntry.self).forEach(context.delete)
        LogoBook.shared.clear()
        save()
    }

    // MARK: Files

    func exportText() -> String {
        let tree = CategoryTree(fetch(SpendCategory.self))
        let list = fetch(Booking.self)
            .filter { accountID == nil || $0.accountID == accountID }
            .sorted { $0.date > $1.date }
        return CSV.write(list.map {
            ImportedBooking(date: $0.date, payee: $0.payee, purpose: $0.purpose, cents: $0.cents,
                            category: $0.categoryID.map(tree.path) ?? "", note: $0.note)
        })
    }

    private static func starterCategories() -> [SpendCategory] {
        [
            .init(name: loc("Einkommen"), symbol: "briefcase", colorSlot: 5, keywords: "Gehalt, Lohn"),
            .init(name: loc("Wohnen"), symbol: "house", colorSlot: 0, keywords: "Miete, Strom, Hausverwaltung"),
            .init(name: loc("Lebensmittel"), symbol: "cart", colorSlot: 2, budgetCents: 45000, keywords: "Supermarkt, Bäckerei, Wochenmarkt"),
            .init(name: loc("Mobilität"), symbol: "tram", colorSlot: 1, budgetCents: 15000, keywords: "Tankstelle, Bahn, Nahverkehr"),
            .init(name: loc("Freizeit"), symbol: "ticket", colorSlot: 4, budgetCents: 12000, keywords: "Kino, Restaurant, Café"),
            .init(name: loc("Verträge"), symbol: "doc.text", colorSlot: 6, keywords: "Mobilfunk, Internet, Versicherung"),
            .init(name: loc("Gesundheit"), symbol: "cross.case", colorSlot: 7, keywords: "Apotheke, Arztpraxis"),
            .init(name: loc("Umbuchung"), symbol: "arrow.left.arrow.right", colorSlot: 3, keywords: loc("Umbuchung"), isTransfer: true),
        ]
    }
}

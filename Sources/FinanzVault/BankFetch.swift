import FinanzVaultKit
import Security
import SwiftData
import SwiftUI

/// The bank access of this device. It lives in the keychain, not in the database
/// and not in backups. `AccessSync` shares a part of it when the person wants that.
struct BankAccess: Codable, Equatable {
    struct Link: Codable, Equatable {
        /// nil means: do not fetch this account.
        var account: UUID?
        var fetched: Date?
        /// How the bank calls it. nil until the next fetch.
        var name: String?
    }
    var login = BankLogin()
    /// By the bank's id of the account, mostly the IBAN.
    var links: [String: Link] = [:]
    var keepsPIN = false
    /// Fetch once after every start. Optional, because earlier versions saved without it.
    var atStart: Bool?
    /// Which transfers each account can do, by its IBAN. nil until the bank was asked.
    var offers: [String: PaymentOffer]?
    /// Accounts whose statements came although the bank does not list the order for them.
    var asksForStatements: Set<String>?

    static func offers(_ accounts: [BankAccount], _ client: BankClient) async -> [String: PaymentOffer] {
        var new: [String: PaymentOffer] = [:]
        for account in accounts where !account.isCard && !account.iban.isEmpty { new[account.iban] = await client.offer(for: account) }
        return new
    }

    /// Another bank or user: nothing of the old access applies.
    mutating func take(_ new: BankLogin) {
        var new = new
        if (new.address, new.bankCode, new.user) != (login.address, login.bankCode, login.user) {
            new.forget()
            (links, keepsPIN, offers, asksForStatements) = ([:], false, nil, nil)
            BankSafe.pin = nil
        }
        login = new
        BankSafe.access = self
    }
}

enum BankSafe {
    /// Under this name the keychain keeps everything. It comes from the build (`local.env`)
    /// and must never change for an installed app, or the accesses seem to be gone.
    static let home = Bundle.main.object(forInfoDictionaryKey: "FinanzVaultID") as? String ?? "org.example.finanzvault"
    private static let service = home + ".bank"
    /// Tests never touch the real keychain.
    private static var memory: [String: Data] = [:]

    static var access: BankAccess? {
        get { read("access").flatMap { try? JSONDecoder().decode(BankAccess.self, from: $0) } }
        set { write("access", newValue.flatMap { try? JSONEncoder().encode($0) }) }
    }
    static var pin: String? {
        get { read("pin").map { String(decoding: $0, as: UTF8.self) } }
        set { write("pin", newValue.map { Data($0.utf8) }) }
    }

    static func item<T: Codable>(_ name: String) -> T? { read(name).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    static func list<T: Codable>(_ name: String) -> [T] { item(name) ?? [] }
    /// Nil only when there really is none. Throws when the keychain does not answer or the entry cannot be read.
    static func sure<T: Codable>(_ name: String) throws -> T? {
        if Store.isOverridden { return try memory[name].map { try JSONDecoder().decode(T.self, from: $0) } }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return try JSONDecoder().decode(T.self, from: data)
    }
    /// False when the keychain did not keep it.
    static func keep<T: Codable>(_ name: String, _ value: T) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        write(name, data)
        return read(name) == data
    }

    static func drop(_ name: String) { write(name, nil) }

    static var payments: [PaymentEntry] {
        get { read("payments").flatMap { try? JSONDecoder().decode([PaymentEntry].self, from: $0) } ?? [] }
        set { write("payments", newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)) }
    }

    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecAttrSynchronizable: false]
    }

    private static func read(_ name: String) -> Data? {
        if Store.isOverridden { return memory[name] }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : nil
    }

    private static func write(_ name: String, _ data: Data?) {
        if Store.isOverridden { memory[name] = data; return }
        guard let data else { SecItemDelete(query(name) as CFDictionary); return }
        let status = SecItemUpdate(query(name) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new: [CFString: Any] = [kSecValueData: data, kSecAttrLabel: "FinanzVault Bankzugang"]
            #if os(iOS)
            // Not in a backup of the device, and only while it is unlocked.
            new[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil)
        }
    }
}

/// One account after the bank has answered.
struct BankResult: Identifiable {
    let account: BankAccount
    /// nil makes a new account.
    var target: UUID?
    let name: String
    var fresh: [ImportedBooking] = []
    var pending: [ImportedBooking] = []
    /// Everything the bank sent, to fill in what older bookings lack.
    var all: [ImportedBooking] = []
    var skipped = 0
    var bank: Int?
    /// What FinanzVault would show with its own bookings alone. The balance of the bank counts.
    var ours: Int?
    /// Bookings that may explain a difference, and those the person wants to remove.
    var doubts: [DoubtfulBookings.Doubt] = []
    var removing: Set<UUID> = []
    var notes: [String] = []
    var isFetched = false
    var id: String { account.id }

    var differs: Bool { if target != nil, isFetched, let bank, let ours { ours != bank } else { false } }
}

/// What one account brought when fetching statements.
struct StatementResult: Identifiable {
    let id: String, name: String
    var fresh = 0, known = 0
    var notes: [String] = []
    /// The bank does not list the order for this account, but it can be asked all the same.
    var mayAsk = false
}

/// One fetch, from the PIN to the preview. Nothing is saved before `take`.
@Observable
final class BankRun {
    enum Step {
        case setup, pin, working(String)
        case mode([TanMode]), medium([String]), approve(BankChallenge)
        case link([BankAccount]), preview([BankResult]), statements([StatementResult])
    }
    enum Choice: Hashable { case skip, new, existing(UUID) }

    /// The practice bank in tests and pictures.
    static var testSend: BankClient.Send?
    static weak var current: BankRun?

    var step: Step
    /// Started by the app: closes by itself when there is nothing new.
    @ObservationIgnored var isAutomatic = false
    /// Fetches statements as PDF instead of bookings.
    var wantsStatements = false
    /// Ask for the statements of this account only, although the bank does not list the order for it.
    private(set) var asking: String?
    /// What the other accounts brought before asking.
    @ObservationIgnored private var earlier: [StatementResult] = []
    /// Fetches standing orders and dated transfers.
    var wantsPlanned = false
    private(set) var isOver = false
    var access: BankAccess
    var problem: String?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<String, any Error>?

    init(model: AppModel) {
        self.model = model
        let saved = BankSafe.access
        access = saved ?? BankAccess()
        step = saved?.login.isComplete == true ? .pin : .setup
        Self.current = self
    }

    var isBusy: Bool { task != nil }

    func saveSetup(_ login: BankLogin) {
        access.take(login)
        (problem, step) = (nil, .pin)
    }

    /// Another device brought an access while this window asked for one.
    func reload() {
        guard task == nil, let saved = BankSafe.access, saved.login.isComplete else { return }
        (access, problem, step) = (saved, nil, .pin)
    }

    func removeAccess() {
        (BankSafe.access, BankSafe.pin) = (nil, nil)
        PaymentLog.tidy()
        (access, problem, step) = (BankAccess(), nil, .setup)
    }

    func start(pin: String, keep: Bool) {
        guard task == nil else { return }
        problem = nil
        step = .working(loc("Verbindung zur Bank …"))
        if !wantsStatements, !wantsPlanned { showsFetching(Set(access.links.values.compactMap(\.account))) }
        task = Task { [weak self] in
            await self?.run(pin: pin, keep: keep)
            self?.showsFetching([])
            self?.task = nil
        }
    }

    /// Asks once for the statements of one account. Needs the PIN again when it is not kept.
    func ask(for result: StatementResult) {
        guard task == nil, case .statements(let results) = step else { return }
        (asking, earlier, problem) = (result.id, results, nil)
        if access.keepsPIN, let pin = BankSafe.pin { start(pin: pin, keep: true) } else { step = .pin }
    }

    /// Closing the window or locking the app ends everything.
    func cancel() {
        task?.cancel()
        showsFetching([])
        reply(nil)
    }

    /// The accounts that turn in the sidebar. A run that was closed says nothing about a newer one.
    private func showsFetching(_ accounts: Set<UUID>) {
        if Self.current === self, model?.fetching != accounts { model?.fetching = accounts }
    }

    /// The person's answer to a question.
    func reply(_ text: String?) {
        let waiting = answer
        answer = nil
        if let text { waiting?.resume(returning: text) } else { waiting?.resume(throwing: CancellationError()) }
    }

    private func question(_ step: Step) async throws -> String {
        try Task.checkCancellation()
        self.step = step
        defer { self.step = .working(loc("Verbindung zur Bank …")) }
        return try await withCheckedThrowingContinuation { answer = $0 }
    }

    private func approve(_ challenge: BankChallenge) async throws -> String {
        // The client asks the bank by itself, so only show what to do.
        if challenge.isDecoupled, !challenge.needsClick { step = .approve(challenge); return "" }
        return try await question(.approve(challenge))
    }

    private func run(pin: String, keep: Bool) async {
        let questions = BankQuestions(
            mode: { [weak self] modes in
                let text = try await self?.question(.mode(modes))
                guard let mode = modes.first(where: { "\($0.id)" == text }) else { throw CancellationError() }
                return mode
            },
            medium: { [weak self] names in
                guard let name = try await self?.question(.medium(names)) else { throw CancellationError() }
                return name
            },
            approve: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await approve($0)
            })
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let client = BankClient(login: access.login, pin: pin, version: version, questions: questions, send: BankLine.send)
        do {
            let accounts = try await client.open()
            // The bank accepted the PIN.
            access.login = await client.login
            access.keepsPIN = keep
            access.offers = await BankAccess.offers(accounts, client)
            BankSafe.access = access
            BankSafe.pin = keep ? pin : nil
            if wantsPlanned {
                try await planned(accounts, client)
                await client.close()
                isOver = true
                return
            }
            if wantsStatements {
                let results = try await statements(accounts, client)
                await client.close()
                try Task.checkCancellation()
                step = .statements(asking == nil ? results : earlier.map { old in results.first { $0.id == old.id } ?? old })
                (asking, earlier) = (nil, [])
                return
            }
            step = .working(loc("Konten werden gelesen …"))
            try await link(accounts)
            try Task.checkCancellation()
            var results: [BankResult] = []
            var open = Set(choices.values.compactMap { if case .existing(let id) = $0 { id } else { nil } })
            showsFetching(open)
            var elsewhere: [(BankAccount, Account)] = []
            for account in accounts {
                guard let choice = choices[account.id], choice != .skip else { continue }
                if case .existing(let id) = choice, let own = model?.fetch(Account.self).first(where: { $0.uid == id }), model?.usesPSD2(own) == true { elsewhere.append((account, own)); continue }
                step = .working(loc("\(Self.name(account)) wird abgerufen …"))
                results.append(try await fetch(account, choice, client))
                try Task.checkCancellation()
                if case .existing(let id) = choice { open.remove(id); showsFetching(open) }
            }
            if results.isEmpty { results = elsewhere.map { BankResult(account: $0, target: $1.uid, name: $1.name, notes: [loc("Dieses Konto rufst du über PSD2 ab.")]) } }
            await client.close()
            try Task.checkCancellation()
            // An account the bank has no transactions for does not keep the window open every time.
            if isAutomatic, results.allSatisfy({ $0.fresh.isEmpty && $0.target != nil }), results.contains(where: \.isFetched) {
                take(results)
                isOver = true
                return
            }
            step = .preview(results)
        } catch {
            await client.close()
            guard !(error is CancellationError), !Task.isCancelled else { return }
            // Never send a refused PIN again by itself: three wrong ones lock the access.
            if (error as? BankError)?.concernsAccess == true { BankSafe.pin = nil }
            problem = error.localizedDescription
            step = .pin
        }
    }

    /// The lists of all accounts that are fetched. An account without them does not stop the others.
    private func planned(_ accounts: [BankAccount], _ client: BankClient) async throws {
        var orders: [PlannedOrder] = [], done: Set<String> = [], problem: (any Error)?
        for account in accounts where !account.isCard && access.links[account.id]?.account != nil {
            step = .working(loc("Geplante Zahlungen für \(Self.name(account)) …"))
            do { orders += try await client.planned(of: account); done.insert(account.iban) } catch let error as BankError where error.isAboutOneAccount { problem = error }
        }
        try Task.checkCancellation()
        guard !done.isEmpty else { throw problem ?? BankError.unsupported(loc("Geplante Zahlungen")) }
        try model?.desk.replace(orders, of: done)
    }

    // MARK: Statements

    /// Every PDF is stored for good before the bank hears that it arrived.
    private func statements(_ accounts: [BankAccount], _ client: BankClient) async throws -> [StatementResult] {
        guard let model else { throw CancellationError() }
        model.openStatements()
        let ours = model.fetch(Account.self)
        var results: [StatementResult] = [], new: [UUID] = []
        for account in accounts where !account.isCard && (asking == nil || asking == account.id) {
            // "Nicht abrufen" counts here, too.
            if let link = access.links[account.id], link.account == nil { continue }
            let own = ours.first { $0.uid == access.links[account.id]?.account } ?? ours.first { !$0.iban.isEmpty && IBAN.clean($0.iban) == account.iban }
            let id = own?.uid, name = own?.name ?? Self.name(account)
            var result = StatementResult(id: account.id, name: name)
            step = .working(loc("Kontoauszüge für \(name) …"))
            let asks = asking != nil || access.asksForStatements?.contains(account.id) == true
            do {
                let report = try await client.documents(of: account, asking: asks) { [weak self] document in
                    guard let item = try await self?.keep(document, id, name) else { return }
                    await MainActor.run { new.append(item) }
                }
                result.fresh = new.count - results.map(\.fresh).reduce(0, +)
                result.known = report.received - result.fresh
                if report.unreadable > 0 { result.notes.append(loc("\(report.unreadable) Antworten waren kein PDF und wurden der Bank nicht bestätigt.")) }
                if report.unconfirmed > 0 { result.notes.append(loc("Gespeichert, aber die Bank hat die Empfangsbestätigung nicht angenommen.")) }
                if asking != nil {
                    if report.received > 0 {
                        // It works, so the next fetch asks right away.
                        access.asksForStatements = (access.asksForStatements ?? []).union([account.id])
                        BankSafe.access = access
                        result.notes.append(loc("Es klappt: FinanzVault fragt für dieses Konto ab jetzt immer direkt an."))
                    } else {
                        result.notes.append(loc("Die Bank hat keinen Auszug geschickt.") + (report.answers.isEmpty ? "" : loc(" Ihre Antwort:\n") + report.answers.joined(separator: "\n")))
                    }
                }
                if report.mayHaveMore { result.notes.append(loc("Vielleicht gibt es noch mehr. Rufe noch einmal ab, die Bank will dafür eine neue Freigabe.")) }
            } catch let error as BankError where asks && error.isRefusal {
                // Only one account was asked, so an ended conversation harms nothing. When it worked
                // before, stop asking, or this account would end every later fetch.
                if asking == nil {
                    access.asksForStatements?.remove(account.id)
                    BankSafe.access = access
                    if error.endsDialog { throw error }
                }
                result.fresh = new.count - results.map(\.fresh).reduce(0, +)
                result.notes.append(loc("Die Bank lehnt die Anfrage ab. Ihre Antwort:\n") + error.localizedDescription)
            } catch let error as BankError where error.isAboutOneAccount {
                result.fresh = new.count - results.map(\.fresh).reduce(0, +)
                if case .unsupported = error {
                    result.notes.append(await client.documentAdvice(for: account))
                    result.mayAsk = await client.mayAskForDocuments(of: account)
                } else { result.notes.append(error.localizedDescription) }
            }
            results.append(result)
        }
        if !new.isEmpty {
            model.statements.clearFilters()
            model.statements.selection = Set(new)
            #if os(macOS)
            if let paperless = PaperlessSafe.access, paperless.isReady, paperless.isAutomatic { model.sendStatements(model.statements.chosen) }
            #endif
        }
        return results
    }

    /// The id of the new statement, nil when it was there already.
    private func keep(_ document: BankDocument, _ account: UUID?, _ name: String) throws -> UUID? {
        guard let model, model.phase == .unlocked else { throw CancellationError() }
        var info = StatementInfo()
        (info.account, info.accountName, info.file) = (account, name, document.name)
        (info.from, info.to, info.year, info.number) = (document.from, document.to ?? document.created, document.year, document.number)
        // Version 1 of the answer has no days and no number, but the PDF does.
        if info.to == nil || info.number == nil {
            var read = StatementInfo()
            StatementGuess.fill(&read, name: document.name, text: StatementBook.text(document.pdf), accounts: [])
            (info.from, info.to) = (info.from ?? read.from, info.to ?? read.to)
            if info.number == nil, read.number != nil { (info.year, info.number) = (read.year, read.number) }
        }
        let file = StatementFile(info: info, pdf: document.pdf)
        return try model.statements.add(file) ? file.info.id : nil
    }

    // MARK: Accounts

    var choices: [String: Choice] = [:]
    @ObservationIgnored private var originals: [String: String] = [:]

    static func name(_ a: BankAccount) -> String {
        if a.isCard { return a.product.isEmpty ? loc("Kreditkarte") : a.product }
        return a.product.isEmpty ? (a.iban.isEmpty ? a.number : IBAN.format(a.iban)) : a.product
    }

    /// How new accounts are called: as at the bank, until the person types something else.
    var names: [String: String] = [:]

    /// Two of the same kind get the end of their number, or nobody could tell them apart.
    static func names(_ accounts: [BankAccount]) -> [String: String] {
        let count = Dictionary(accounts.map { (name($0), 1) }, uniquingKeysWith: +)
        return Dictionary(accounts.map { a in
            let end = (a.iban.isEmpty ? a.number : a.iban).suffix(4)
            return (a.id, (count[name(a)] ?? 0) > 1 && !end.isEmpty ? "\(name(a)) \(end)" : name(a))
        }, uniquingKeysWith: { a, _ in a })
    }

    private func link(_ accounts: [BankAccount]) async throws {
        guard let model else { throw CancellationError() }
        let ours = model.fetch(Account.self)
        names = Self.names(accounts)
        originals = names
        // An account made by hand has no IBAN yet and may be meant, so then the person says what is what.
        let taken = Set(access.links.values.compactMap(\.account))
        let isOpen = ours.contains { $0.iban.isEmpty && !$0.isWallet && !$0.isPoints && $0.kind != AccountKind.cash.rawValue && !taken.contains($0.uid) }
        choices = [:]
        var isNew = false
        for account in accounts {
            if let link = access.links[account.id] {
                if let id = link.account, ours.contains(where: { $0.uid == id }) { choices[account.id] = .existing(id); continue }
                if link.account == nil { choices[account.id] = .skip; continue }
            }
            isNew = true
            choices[account.id] = ours.first { !$0.iban.isEmpty && $0.iban == account.iban }.map { .existing($0.uid) } ?? (isOpen ? .skip : .new)
        }
        if isNew || wantsLinks { _ = try await question(.link(accounts)) }
        wantsLinks = false
        for account in accounts where choices[account.id] == .skip { access.links[account.id] = .init(account: nil) }
    }

    /// Ask again which accounts to fetch.
    var wantsLinks = false

    /// Two bank accounts cannot go into the same account.
    var linksAreClear: Bool {
        let ids = choices.values.compactMap { if case .existing(let id) = $0 { id } else { nil } }
        return Set(ids).count == ids.count && choices.values.contains { $0 != .skip }
    }

    private func newName(_ account: BankAccount) -> String {
        let typed = names[account.id]?.trimmingCharacters(in: .whitespaces) ?? ""
        return typed.isEmpty ? originals[account.id] ?? Self.name(account) : typed
    }

    private func fetch(_ account: BankAccount, _ choice: Choice, _ client: BankClient) async throws -> BankResult {
        guard let model else { throw CancellationError() }
        let target: UUID? = if case .existing(let id) = choice { id } else { nil }
        let own = target.flatMap { id in model.fetch(Account.self).first { $0.uid == id } }
        var result = BankResult(account: account, target: target, name: own?.name ?? newName(account))
        // Emptied here or on another device: start again with everything, as with a new account.
        let isBlank = own.map { own in !model.fetch(Booking.self).contains { $0.accountID == own.uid && ($0.recurringID == nil || !$0.importKey.isEmpty) } } ?? true
        // Two weeks overlap: banks sometimes book late.
        // Once again 90 days when an update brought the details of the bank and no booking has them yet.
        let lacksDetails = !account.isCard && own.map { own in !model.fetch(Booking.self).contains { $0.accountID == own.uid && $0.valueDay != nil } } == true
        let last = isBlank || lacksDetails ? nil : access.links[account.id]?.fetched
        let from = Day.calendar.date(byAdding: .day, value: last == nil ? -90 : -14, to: last ?? .now) ?? .now
        do {
            let statement = try await client.statement(of: account, from: from)
            result.fresh = BankMatch.fresh(statement.bookings, known: target.map(model.knownBookings) ?? [], fromTwoSources: own.flatMap(model.psd2Connection) != nil)
            result.all = statement.bookings
            result.skipped = statement.bookings.count - result.fresh.count
            result.pending = statement.pending
            result.isFetched = true
            if statement.foreign > 0 { result.notes.append(loc("\(statement.foreign) in Fremdwährung übersprungen")) }
            if statement.unreadable > 0 { result.notes.append(loc("\(statement.unreadable) nicht lesbar")) }
            result.bank = statement.balance
            if !statement.addsUp { result.notes.append(loc("Umsätze und Salden der Bank passen nicht zusammen. Bitte prüfen.")) }
        } catch let error as BankError where error.isAboutOneAccount || account.isCard && !error.concernsAccess {
            // Cards come last. Whatever goes wrong with them, the accounts before are fine.
            result.notes.append(error.localizedDescription)
        }
        // A card sends its balance with the transactions.
        if !account.isCard { do {
            result.bank = try await client.balance(of: account)?.cents
        } catch let error as BankError where error.isAboutOneAccount {
            result.notes.append(loc("Kein Kontostand: \(error.localizedDescription)"))
        } }
        result.ours = own.map { balance($0, adding: result.fresh, model) } ?? result.bank
        // Without a history there is nothing to compare.
        if own != nil, isBlank, result.isFetched { result.ours = result.bank ?? result.ours }
        if let own, result.differs, let bank = result.bank, let ours = result.ours {
            let stored = model.fetch(Booking.self).filter { $0.accountID == own.uid && !$0.isFunding && ($0.recurringID == nil || !$0.importKey.isEmpty) }
            result.doubts = DoubtfulBookings.find(stored.map { .init(id: $0.uid, date: $0.date, cents: $0.cents, name: $0.title, key: $0.importKey) }, bank: result.all, difference: ours - bank)
        }
        return result
    }

    private func balance(_ account: Account, adding fresh: [ImportedBooking], _ model: AppModel) -> Int {
        let bookings = model.fetch(Booking.self).filter { $0.accountID == account.uid }
        var expected = bookings.filter { $0.recurringID != nil && $0.importKey.isEmpty }.map { (id: $0.uid, date: $0.date, cents: $0.cents) }
        // From the opening balance of the last fetch: what was added or lost since then shows up here.
        var sum = bookings.filter { $0.date <= .now }.reduce(account.openingCents) { $0 + $1.cents }
        for item in fresh where item.date <= .now {
            // The real booking takes the place of the expected one, see `replaceExpected`.
            if let id = Recurrence.match(item.cents, on: item.date, days: 5, in: expected), let i = expected.firstIndex(where: { $0.id == id }) {
                let old = expected.remove(at: i)
                if old.date <= .now { sum -= old.cents }
            }
            sum += item.cents
        }
        return sum
    }

    // MARK: Taking over

    /// Changes one result of the preview.
    func change(_ id: String, _ body: (inout BankResult) -> Void) {
        guard case .preview(var list) = step, let index = list.firstIndex(where: { $0.id == id }) else { return }
        body(&list[index])
        step = .preview(list)
    }

    func take(_ results: [BankResult]) {
        guard let model, model.phase == .unlocked else { return }
        // Bookings only go when there is a copy from before.
        var mayRemove = true
        if results.contains(where: { !$0.removing.isEmpty }) {
            do { try model.persist(); try Store.keepCopy("Vor Angleichen") } catch {
                mayRemove = false
                model.message = loc("Nichts wurde entfernt, weil sich keine Kopie sichern ließ: \(error.localizedDescription)")
            }
        }
        var places: [UUID] = []
        // Some accounts tell only their balance.
        for result in results where !result.isFetched { if let id = result.target, let bank = result.bank { model.setBankBalance(bank, of: id) } }
        for result in results where result.isFetched {
            var id = result.target
            if let known = id, !model.fetch(Account.self).contains(where: { $0.uid == known }) { continue }
            if id == nil {
                let new = Account(name: result.name, bank: BankBook.shared.name(for: access.login, model) ?? "", kind: result.account.isCard ? .card : AppModel.kind(Self.name(result.account), nil), openingCents: (result.bank ?? 0) - result.fresh.map(\.cents).reduce(0, +))
                new.iban = result.account.iban
                model.context.insert(new)
                id = new.uid
            }
            guard let id else { continue }
            if let own = model.fetch(Account.self).first(where: { $0.uid == id }), own.iban.isEmpty { own.iban = result.account.iban }
            if mayRemove, result.target != nil {
                for booking in model.fetch(Booking.self) where booking.accountID == id && result.removing.contains(booking.uid) { model.context.delete(booking) }
                model.selection.subtract(result.removing)
            }
            if !result.fresh.isEmpty { places.append(id) }
            model.add(result.fresh, to: id, checked: true)
            model.fillDetails(of: id, from: result.all)
            model.replacePending(of: id, with: result.pending)
            if let bank = result.bank { model.setBankBalance(bank, of: id) }
            access.links[result.account.id] = .init(account: id, fetched: .now, name: originals[result.account.id])
        }
        // The bank may have told accounts of older bookings now.
        model.settleTransfers()
        model.save()
        BankSafe.access = access
        guard let first = places.first else { return }
        model.clearFilters()
        model.search = ""
        model.place = places.count == 1 ? .account(first) : .page(.bookings)
    }
}

extension AppModel {
    /// From where the open account gets its bookings: PayPal and American Express from their site, all others from the bank.
    func fetchFromBank() {
        if let connection = openConnection {
            if sheet == nil { sheet = .openBanking(.fetch(connection.id)) }
            return
        }
        if case .account(let id) = place {
            #if os(macOS)
            if fetch(Account.self).contains(where: { $0.uid == id && $0.isPoints }) { return refreshPayback() }
            #endif
        } else { return refreshAll() }
        guard let account = openWebAccount else { return openBank() }
        guard sheet == nil else { return }
        openWebSite(account)
    }

    /// Every account on its own way.
    func refreshAll() {
        #if os(macOS)
        // The points come without a window, beside the others.
        if PaybackState.saved.isOn, !PaybackState.saved.needsPerson, !Store.isOverridden || BankSite.testPayback != nil { fetchPayback() }
        fetchEverything()
        #else
        // First what the Mac already fetched: an open window holds back the sync.
        Task { await sync(); if phase == .unlocked { fetchEverything() } }
        #endif
    }

    /// Always the bank, whatever account is open.
    func openBank() {
        #if os(macOS)
        if sheet == nil { sheet = .bank }
        #else
        // First what the Mac already fetched: an open window holds back the sync.
        Task { await sync(); if phase == .unlocked, sheet == nil { sheet = .bank } }
        #endif
    }

    /// Once per start, after the first unlocking, when the person chose so.
    func fetchAtStart() async {
        guard phase == .unlocked, !didFetchAtStart else { return }
        didFetchAtStart = true
        guard !Store.isOverridden || BankRun.testSend != nil, refreshesAtStart, BankSafe.access?.login.isComplete == true || !OpenBankingAccess.banks.isEmpty else { return }
        // First what other devices already fetched.
        await sync()
        try? await Task.sleep(for: .seconds(0.5))
        guard phase == .unlocked, sheet == nil else { return }
        fetchEverything(byItself: true)
        fetchesByItself = sheet?.id == ActiveSheet.bank.id
    }
}

private extension BankError {
    /// The next account may still work.
    var isAboutOneAccount: Bool { !endsDialog }
    /// The bank said no to the order, not to the person.
    var isRefusal: Bool { if case .rejected = self { !concernsAccess && !concernsProduct } else { false } }
}

/// In the toolbar of the overview and the bookings, with its name in full.
struct FetchButton: View {
    @Environment(AppModel.self) private var model
    /// Above a list of bookings one word is enough.
    var isShort = false
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    var body: some View {
        let sites = model.bankSites, connections = OpenBankingAccess.banks
        let account = model.accountID.flatMap { id in model.fetch(Account.self).first { $0.uid == id && !$0.isPoints } }
        // A click fetches, the arrow has the other ways.
        Menu {
            Button("Von der Bank …") { model.openBank() }
            ForEach(sites) { site in Button("\(site.name) …") { if model.sheet == nil { model.sheet = .bankSite(site) } } }
            #if os(macOS)
            if model.fetch(Account.self).contains(where: \.isPoints) { Button("PAYBACK") { model.refreshPayback() } }
            #endif
            ForEach(connections, id: \.id) { one in Button("\(one.bank) …") { if model.sheet == nil { model.sheet = .openBanking(.fetch(one.id)) } } }
            Divider()
            if let account { Button("Datei in „\(account.name)“ importieren …") { model.importFile(into: account.uid) } } else { Button("Datei importieren …") { model.choosingFile = true } }
            #if os(macOS)
            Divider()
            Button("Aktualisierung einstellen …") { model.settingsTab = .refresh; openSettings() }
            #endif
        } label: { Label(isShort ? "Abrufen" : "Umsätze abrufen", systemImage: BankSymbol.fetch).toolLabel() } primaryAction: { model.fetchFromBank() }
            .help(model.openWebAccount.map { "Umsätze von „\($0.name)“ auf der Webseite abrufen (⇧⌘B)" } ?? "Kontoumsätze abrufen (⇧⌘B). Der Pfeil zeigt weitere Wege, auch CSV-Dateien")
    }
}

/// Makes the run once, because that reads the keychain.
struct BankWindow: View {
    @Environment(AppModel.self) private var model
    @State private var run: BankRun?
    var body: some View {
        if let run { BankSheet(run: run) } else { Color.clear.sheetWidth(480).frame(minHeight: 200).onAppear(perform: begin) }
    }

    private func begin() {
        let new = BankRun(model: model)
        new.isAutomatic = model.fetchesByItself
        new.wantsPlanned = model.fetchesPlanned
        (model.fetchesByItself, model.fetchesPlanned) = (false, false)
        #if os(macOS)
        (new.wantsStatements, model.fetchesStatements) = (model.fetchesStatements, false)
        #endif
        let start = model.startBank
        model.startBank = nil
        switch start {
        case .links: new.wantsLinks = true
        case .code(let code):
            new.access.login.bankCode = code
            if let bank = BankBook.shared.list?.bank(code: code) { new.access.login.address = bank.address }
        case nil: break
        }
        run = new
        // Without a kept PIN the window asks for it.
        // With it there is nothing to ask. A refused PIN is forgotten at once, so this never tries a wrong one twice.
        if new.access.keepsPIN, new.access.login.isComplete, let pin = BankSafe.pin { new.start(pin: pin, keep: true) }
    }
}

/// What to approve, for fetching and for transfers.
struct ApprovalSection: View {
    let challenge: BankChallenge
    @Binding var typed: String
    let hint: String
    /// On the phone the approval is in another app, and this one must not be closed meanwhile.
    static var back: String {
        #if os(macOS)
        loc("Danach geht es hier weiter.")
        #else
        loc("Komm danach innerhalb von 5 Minuten hierher zurück, dann geht es weiter. Beende FinanzVault nicht.")
        #endif
    }
    var body: some View {
        Section {
            if !challenge.text.isEmpty { Text(challenge.text).fixedSize(horizontal: false, vertical: true) }
            if !challenge.medium.isEmpty { LabeledContent("Gerät", value: challenge.medium) }
            if let picture = challenge.image.flatMap(PlatformImage.init(data:)) {
                Image(platform: picture).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity, maxHeight: 220)
            }
            if !challenge.isDecoupled { Field("TAN", text: $typed) }
            if challenge.isDecoupled, !challenge.needsClick {
                HStack(spacing: Space.md) { ProgressView().controlSize(.small); Text("Warte auf deine Freigabe …") }
            }
        } footer: {
            if challenge.isDecoupled { Text(hint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct BankSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var run: BankRun
    @State private var login: BankLogin
    @State private var pin = ""
    @State private var keep: Bool
    @State private var typed = ""
    @State private var asksRemoval = false

    init(run: BankRun) {
        _run = State(initialValue: run)
        _login = State(initialValue: run.access.login)
        _pin = State(initialValue: run.access.keepsPIN ? BankSafe.pin ?? "" : "")
        _keep = State(initialValue: run.access.keepsPIN)
    }

    var body: some View {
        page
        .noInitialFocus()
        .interactiveDismissDisabled()
        .onDisappear { run.cancel() }
        .onChange(of: run.isOver) { if run.isOver { dismiss() } }
        .confirmationDialog("Bankzugang entfernen?", isPresented: $asksRemoval) {
            Button("Entfernen", role: .destructive) { run.removeAccess(); (login, pin, keep) = (BankLogin(), "", false) }
        } message: { Text("Deine Konten und Umsätze bleiben erhalten.") }
    }

    #if os(macOS)
    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin)
            Form { content }.formStyle(.grouped).fitsContent(max: 520)
            HStack { buttons }.padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(480))
    }
    #else
    private var page: some View { BankPage(title: title) { content } buttons: { buttons } }
    #endif

    private var title: String {
        switch run.step {
        case .setup: loc("Bankzugang einrichten")
        case .pin, .working: run.wantsStatements ? loc("Kontoauszüge abrufen") : run.wantsPlanned ? loc("Geplante Zahlungen holen") : loc("Kontoumsätze abrufen")
        case .statements: loc("Kontoauszüge")
        case .mode, .medium: loc("Freigabe wählen")
        case .approve: loc("Freigabe nötig")
        case .link: loc("Konten zuordnen")
        case .preview: loc("Umsätze übernehmen")
        }
    }

    @ViewBuilder private var content: some View {
        switch run.step {
        case .setup: setup
        case .pin: pinForm
        case .working(let text):
            Section { HStack(spacing: Space.md) { ProgressView().controlSize(.small); Text(text) } }
        case .mode(let modes):
            Section { ForEach(modes) { mode in Button(mode.name) { run.reply("\(mode.id)") } } } footer: {
                note(loc("Für die Sparkasse passt meist „pushTAN 2.0“. FinanzVault merkt sich die Wahl."))
            }
        case .medium(let names):
            Section { ForEach(names, id: \.self) { name in Button(name) { run.reply(name) } } } footer: { note(loc("Auf welchem Gerät gibst du frei?")) }
        case .approve(let challenge): ApprovalSection(challenge: challenge, typed: $typed, hint: loc("Gib den Zugriff in der App deiner Bank frei. \(ApprovalSection.back)"))
        case .link(let list): links(list)
        case .preview(let results): preview(results)
        case .statements(let results): statements(results)
        }
    }

    private func note(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private var setup: some View {
        if !run.access.login.isComplete { AccessOffer(share: AccessShare.self, inWindow: true) { run.reload(); login = run.access.login } }
        BankFields(login: $login, saved: run.access.login)
    }

    @ViewBuilder private var pinForm: some View {
        if let problem = run.problem {
            Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true) }
        }
        Section {
            LabeledContent("Bank") { BankName(name: BankBook.shared.name(for: run.access.login, model), fallback: loc("BLZ \(run.access.login.bankCode)")) }
            SecureField("PIN", text: $pin, prompt: Text("Online-Banking-PIN"))
            Toggle("PIN im Schlüsselbund \(ThisDevice.owner) merken", isOn: $keep)
        } footer: {
            note(run.wantsStatements ? loc("Manche Banken geben jeden Auszug nur einmal heraus. FinanzVault speichert ihn deshalb zuerst verschlüsselt und bestätigt erst dann den Empfang.")
                 : loc("Die PIN geht nur an deine Bank. Der Abruf liest nur Kontostände und Umsätze.") + (keep ? loc(" Ist sie gemerkt, startet der Abruf beim nächsten Mal sofort.") : ""))
        }
        Section {
            Button("Zugang ändern …") { login = run.access.login; run.step = .setup }
            if !run.access.links.isEmpty { Toggle("Kontenzuordnung noch einmal zeigen", isOn: $run.wantsLinks) }
            Button("Zugang entfernen …", role: .destructive) { asksRemoval = true }.foregroundStyle(Tone.warning)
        }
    }

    @ViewBuilder private func links(_ list: [BankAccount]) -> some View {
        Section {
            ForEach(list) { account in
                Picker(selection: .init(get: { run.choices[account.id] ?? .skip }, set: { run.choices[account.id] = $0 })) {
                    Text("Nicht abrufen").tag(BankRun.Choice.skip)
                    ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(BankRun.Choice.existing($0.uid)) }
                    Text("Neues Konto").tag(BankRun.Choice.new)
                } label: {
                    Text(BankRun.name(account))
                    if account.isCard { Text(account.shortNumber) } else if !account.iban.isEmpty { Text(IBAN.format(account.iban)) }
                }
                if run.choices[account.id] == .new {
                    Field("Name", text: .init(get: { run.names[account.id] ?? "" }, set: { run.names[account.id] = $0 }), prompt: Text(BankRun.name(account)))
                }
            }
        } footer: { note(loc("In welches Konto gehören die Umsätze? Jedes Konto geht nur einmal. Neue Konten heißen wie bei deiner Bank, du kannst den Namen hier oder später ändern.")) }
    }

    @ViewBuilder private func statements(_ results: [StatementResult]) -> some View {
        if results.isEmpty { Section { Text("Für kein Konto ist der Abruf eingeschaltet.").foregroundStyle(.secondary) } }
        ForEach(results) { result in
            Section(result.name) {
                LabeledContent("Neue Auszüge", value: "\(result.fresh)")
                if result.known > 0 { LabeledContent("Schon vorhanden", value: "\(result.known)") }
                ForEach(result.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                if result.mayAsk {
                    Button("Trotzdem bei der Bank anfragen") { run.ask(for: result) }
                        .help("Fragt einmal nach neuen Auszügen, obwohl die Bank sie für dieses Konto nicht anbietet")
                }
            }
        }
    }

    @ViewBuilder private func preview(_ results: [BankResult]) -> some View {
        ForEach(results) { result in
            Section(result.name) {
                if result.isFetched {
                    LabeledContent("Neu", value: "\(result.fresh.count)")
                    if result.skipped > 0 { LabeledContent("Schon vorhanden", value: "\(result.skipped)") }
                }
                if !result.pending.isEmpty { LabeledContent("Vorgemerkt", value: "\(result.pending.count)") }
                ForEach(Array(result.fresh.sorted { $0.date > $1.date }.prefix(4).enumerated()), id: \.offset) { _, item in
                    LabeledContent { Amount(cents: item.cents, signed: true) } label: {
                        Text(item.payee.isEmpty ? item.purpose : item.payee).lineLimit(1)
                        Text(Day.text(item.date))
                    }
                }
                if let bank = result.bank {
                    LabeledContent("Kontostand der Bank") { Amount(cents: bank) }
                    if result.differs { BalanceNote(run: run, result: result, bank: bank) }
                }
                ForEach(result.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Spacer()
        Button("Abbrechen", role: .cancel) { model.fetchQueue = []; dismiss() }.keyboardShortcut(.cancelAction)
        switch run.step {
        case .setup: Button("Weiter") { run.saveSetup(login.clean) }.mainButton().disabled(!login.clean.isComplete)
        case .pin:
            Button("Abrufen") { run.start(pin: pin, keep: keep); if !keep { pin = "" } }.mainButton().disabled(pin.isEmpty)
        case .approve(let challenge) where !challenge.isDecoupled:
            Button("Bestätigen") { run.reply(typed.trimmingCharacters(in: .whitespaces)); typed = "" }.mainButton().disabled(typed.isEmpty)
        case .approve(let challenge) where challenge.needsClick:
            Button("Ich habe freigegeben") { run.reply("") }.mainButton()
        case .link: Button("Weiter") { run.reply("") }.mainButton().disabled(!run.linksAreClear)
        case .statements: Button("Fertig") { dismiss() }.mainButton()
        case .preview(let results):
            let count = results.map(\.fresh.count).reduce(0, +)
            let changes = results.contains { !$0.removing.isEmpty }
            Button(count == 0 ? changes ? "Übernehmen" : "Fertig" : "\(count) übernehmen") { run.take(results); dismiss() }.mainButton()
        default: EmptyView()
        }
    }
}

import FinanzVaultKit
import SwiftData
import SwiftUI

struct ImportDraft {
    let name: String
    let file: ImportFile
    /// Where it most likely belongs, when the file does not say.
    var account: UUID?
    /// Read from a website, not from a file.
    var isPage = false
    /// Fetched by PSD2: which account goes where, and the connection it came from.
    var targets: [Int: UUID] = [:]
    var session: String?
    /// The place of each account in that connection, because accounts of another way are left out.
    var slots: [Int] = []
}

/// What happens with one account from the file.
struct ImportPlan: Identifiable {
    enum Target: Hashable { case skip, new, existing(UUID) }

    let id: Int
    let source: ImportedAccount
    var target = Target.new
    var name = ""
    var kind = AccountKind.giro
    /// The balance after the import, for a new account.
    var balance = ""
    var flipped = false
    var fresh: [ImportedBooking] = []
    /// Bookings already there that get their value day and the like from the file.
    var filled = 0

    var bookings: [ImportedBooking] {
        flipped ? source.result.bookings.map { var b = $0; b.cents = -b.cents; return b } : source.result.bookings
    }
    /// The balance in the file. With the signs turned nobody knows what it means, and a new account may have been given another one.
    var closing: DayBalance? {
        guard !flipped, let closing = source.closing else { return nil }
        return target != .new || Money.parse(balance) == closing.cents ? closing : nil
    }
    var isValid: Bool {
        target != .new || !name.trimmingCharacters(in: .whitespaces).isEmpty && (balance.isEmpty || Money.parse(balance) != nil)
    }
}

extension AppModel {
    /// The bookings of an account that stand for one from a bank. Expected
    /// recurring bookings are replaced on taking over, so they do not count.
    func knownBookings(of account: UUID) -> [BankMatch.Known] {
        fetch(Booking.self).filter { $0.accountID == account && !$0.isFunding && ($0.recurringID == nil || !$0.importKey.isEmpty) }
            .map { .init(key: $0.importKey, date: $0.date, cents: $0.cents) }
    }

    /// A file for this account, as often as the person likes: what is there already is left out.
    func importFile(into account: UUID) {
        importTarget = account
        choosingFile = true
    }

    func open(_ result: Result<[URL], Error>) {
        let target = importTarget
        importTarget = nil
        guard phase == .unlocked else { return }
        do {
            let urls = try result.get()
            guard !urls.isEmpty else { return }
            let files = try urls.map { url in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return (name: url.lastPathComponent, data: try Data(contentsOf: url, options: .mappedIfSafe))
            }
            Task {
                let read = await Self.read(files)
                guard phase == .unlocked else { return }
                if let backup = read.backup { sheet = .finanzView(FinanzViewDraft(name: files[0].name, backup: backup)) }
                else if let file = read.file { sheet = .importing(ImportDraft(name: files.count == 1 ? files[0].name : loc("\(files.count) Dateien"), file: file, account: target, targets: target.map { file.accounts.count == 1 ? [0: $0] : [:] } ?? [:])) }
                else { message = read.problems.joined(separator: "\n") }
            }
        } catch { message = error.localizedDescription }
    }

    /// Years of bookings take a moment, so this runs beside the interface.
    @concurrent
    nonisolated static func read(_ files: [(name: String, data: Data)]) async -> (file: ImportFile?, backup: FinanzViewBackup?, problems: [String]) {
        var read: [ImportFile] = [], problems: [String] = []
        for file in files {
            do {
                var one = try ImportFile.read(file.data)
                let base = (file.name as NSString).deletingPathExtension
                for i in one.accounts.indices where one.accounts[i].name.isEmpty { one.accounts[i].name = one.accounts[i].iban.isEmpty ? base : "" }
                read.append(one)
            } catch {
                if files.count == 1, let backup = try? FinanzViewBackup(file.data) { return (nil, backup, []) }
                problems.append(files.count == 1 ? error.localizedDescription : "\(file.name): \(error.localizedDescription)")
            }
        }
        guard !read.isEmpty else { return (nil, nil, problems) }
        var all = ImportFile.join(read)
        all.notes += problems
        return (all, nil, [])
    }

    /// Finds the account here for each account in the file.
    func plans(for file: ImportFile, likely: UUID? = nil) -> [ImportPlan] {
        let accounts = fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
        var taken: Set<UUID> = []
        var plans = file.accounts.enumerated().map { index, source in
            var plan = ImportPlan(id: index, source: source)
            let provider = Provider.find(in: source.name)?.name
            plan.name = source.name.isEmpty ? (source.iban.isEmpty ? loc("Importiertes Konto") : loc("Konto \(source.iban.suffix(4))")) : source.name
            plan.kind = Self.kind(source.name, provider)
            if let closing = source.closing { plan.balance = Money.plain(closing.cents) }
            let free = accounts.filter { !taken.contains($0.uid) && !$0.isPoints }
            var found = free.first { source.belongs(to: $0.iban) }
            // A file that names another IBAN is not this account.
            let open = free.filter { source.iban.isEmpty || $0.iban.isEmpty }
            found = found ?? open.first { !source.name.isEmpty && $0.name.localizedCaseInsensitiveCompare(source.name) == .orderedSame }
            if found == nil, file.accounts.count == 1, likely == nil { found = open.first { $0.uid == accountID } }
            found = found ?? mostAlike(source.result.bookings, in: open)
            if found == nil, file.accounts.count == 1 { found = open.first { $0.uid == likely } }
            if let found {
                plan.target = .existing(found.uid)
                taken.insert(found.uid)
                // Card companies list what was spent without a minus. Mostly money in on a card can only mean that.
                let list = source.result.bookings
                plan.flipped = found.kind == AccountKind.card.rawValue && list.count(where: { $0.cents > 0 }) * 2 > list.count
            }
            return plan
        }
        refresh(&plans)
        return plans
    }

    func plans(for draft: ImportDraft) -> [ImportPlan] {
        var plans = plans(for: draft.file, likely: draft.account)
        let cards = Set(fetch(Account.self).filter { $0.kind == AccountKind.card.rawValue }.map(\.uid))
        for i in plans.indices {
            guard let id = draft.targets[plans[i].id] else { continue }
            let list = plans[i].source.result.bookings
            (plans[i].target, plans[i].flipped) = (.existing(id), draft.session == nil && cards.contains(id) && list.count(where: { $0.cents > 0 }) * 2 > list.count)
        }
        if !draft.targets.isEmpty { refresh(&plans) }
        return plans
    }

    /// The account that already has a good part of these bookings.
    private func mostAlike(_ list: [ImportedBooking], in accounts: [Account]) -> Account? {
        let best = accounts.map { account in (account, list.count - BankMatch.fresh(list, known: knownBookings(of: account.uid)).count) }.max { $0.1 < $1.1 }
        return best.flatMap { $0.1 >= 3 && $0.1 * 10 >= min(list.count, 50) ? $0.0 : nil }
    }

    /// Services that keep money, but are no bank account.
    static func isWallet(_ texts: String...) -> Bool { texts.contains { ["paypal", "klarna", "amazon-pay"].contains(Provider.find(in: $0)?.id) } }

    static func kind(_ name: String, _ provider: String?) -> AccountKind {
        let words = name.lowercased()
        if ["kredit", "card", "karte", "visa", "amex", "american express"].contains(where: words.contains) { return .card }
        if isWallet(name) { return .wallet }
        if ["spar", "tagesgeld", "festgeld"].contains(where: words.replacingOccurrences(of: "sparkasse", with: "").replacingOccurrences(of: "sparda", with: "").contains) { return .savings }
        return ["bargeld", "portemonnaie"].contains(where: words.contains) ? .cash : .giro
    }

    /// Counts again what is new, after a change of the target or the sign.
    func refresh(_ plans: inout [ImportPlan]) {
        // Two files for one account, such as one per year, may overlap.
        var added: [UUID: [BankMatch.Known]] = [:]
        let both = Set(fetch(Account.self).filter { hasFinTS($0) && psd2Connection(for: $0) != nil }.map(\.uid))
        for i in plans.indices {
            let list = plans[i].bookings
            plans[i].filled = 0
            switch plans[i].target {
            case .skip: plans[i].fresh = []
            case .new: plans[i].fresh = list
            case .existing(let id):
                plans[i].fresh = BankMatch.fresh(list, known: knownBookings(of: id) + (added[id] ?? []), fromTwoSources: both.contains(id))
                plans[i].filled = missingDetails(of: id, in: list).count
                added[id, default: []] += plans[i].fresh.map { .init(key: $0.key, date: $0.date, cents: $0.cents) }
            }
        }
    }

    /// Adds what the plans say and returns the accounts that got something.
    @discardableResult
    func take(_ plans: [ImportPlan], categories: Bool) throws -> [UUID] {
        try persist()
        try Store.keepCopy("Vor Import")
        var touched: [UUID] = []
        for (index, plan) in plans.enumerated() {
            let id: UUID, newest: Date?
            switch plan.target {
            case .skip: continue
            case .existing(let known):
                id = known
                newest = fetch(Booking.self).filter { $0.accountID == known && $0.date <= .now && !$0.importKey.isEmpty }.map(\.date).max()
            case .new:
                let sum = plan.fresh.reduce(0) { $0 + $1.cents }
                let new = Account(name: plan.name.trimmingCharacters(in: .whitespaces), bank: "", kind: plan.kind,
                                  openingCents: Money.parse(plan.balance).map { $0 - sum } ?? 0)
                new.iban = plan.source.iban
                // The sidebar sorts by this date.
                new.createdAt = Date.now.addingTimeInterval(Double(index) / 1000)
                context.insert(new)
                (id, newest) = (new.uid, nil)
            }
            let list = categories ? plan.fresh : plan.fresh.map { var b = $0; (b.category, b.isTransfer) = ("", false); return b }
            if !list.isEmpty || plan.target == .new || plan.filled > 0 { touched.append(id) }
            add(list, to: id, checked: true)
            fillDetails(of: id, from: plan.bookings)
            if let closing = plan.closing { setBankBalance(closing, of: id, newest: newest) }
        }
        try persist()
        return touched
    }
}

/// What the file holds and where it goes, before anything is added.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Query private var known: [SpendCategory]
    let draft: ImportDraft
    @State private var plans: [ImportPlan] = []
    @State private var withCategories = true

    var body: some View {
        let count = plans.reduce(0) { $0 + $1.fresh.count }, filled = plans.reduce(0) { $0 + $1.filled }, isSingle = plans.count == 1
        FormSheet(title: loc("Umsätze importieren"), confirm: count == 0 && filled > 0 ? loc("Angaben ergänzen") : loc("\(count.formatted()) importieren"),
                  valid: count + filled > 0 && plans.allSatisfy(\.isValid), action: save, width: 500) {
            Section {
                LabeledContent(draft.isPage ? "Webseite" : draft.session != nil ? "Bank" : "Datei", value: draft.name)
                LabeledContent("Erkannt als", value: draft.file.app)
                if !isSingle { LabeledContent("Konten", value: "\(plans.count)") }
                ForEach(draft.file.notes, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true) }
            }
            ForEach(plans) { plan in
                ImportAccountSection(plan: $plans.item(plan), accounts: accounts, isSingle: isSingle, showsAll: draft.isPage)
                    .onChange(of: plan.target) { model.refresh(&plans) }
                    .onChange(of: plan.flipped) { model.refresh(&plans) }
            }
            let names = Set(plans.flatMap { $0.fresh.map(\.category) }).subtracting([""])
            if !names.isEmpty {
                Section {
                    Toggle("Kategorien aus der Datei übernehmen", isOn: $withCategories)
                } footer: {
                    Text(withCategories ? categoryText(names) : loc("Deine Regeln und Stichwörter ordnen die Umsätze zu.")).foregroundStyle(.secondary)
                }
            }
            Section {} footer: {
                Text("Umsätze mit gleichem Tag und Betrag gelten als schon vorhanden. Vorher wird eine Kopie deiner Datenbank gesichert.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { if plans.isEmpty { plans = model.plans(for: draft) } }
    }

    private func categoryText(_ names: Set<String>) -> String {
        let tree = CategoryTree(known), here = Set(tree.ordered.map { tree.path(of: $0).lowercased() } + known.map { $0.name.lowercased() })
        let new = names.filter { !here.contains($0.lowercased()) && !ImportCategory.isTransfer($0) }.count
        return loc("\(names.count) in der Datei, \(new == 0 ? loc("alle schon vorhanden") : loc("\(new) davon werden neu angelegt")). Umsätze ohne Kategorie ordnen deine Regeln zu.")
    }

    private func save() {
        do {
            let touched = try model.take(plans, categories: withCategories)
            if let session = draft.session { model.noteOpenBanking(session, plans, slots: draft.slots) }
            model.clearFilters()
            model.search = ""
            if touched.count == 1 { model.place = .account(touched[0]) } else { model.place = .page(.overview) }
        } catch {
            let text = loc("Import fehlgeschlagen: \(error.localizedDescription)")
            Task {
                // An alert cannot open while the sheet still closes.
                try? await Task.sleep(for: .seconds(0.6))
                model.message = text
            }
        }
    }
}

private struct ImportAccountSection: View {
    @Binding var plan: ImportPlan
    let accounts: [Account]
    let isSingle: Bool
    /// What was read from a page has to be checked, so all of it can be seen.
    let showsAll: Bool

    var body: some View {
        let r = plan.source.result
        Section {
            Picker("In Konto", selection: $plan.target) {
                ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(ImportPlan.Target.existing($0.uid)) }
                if !accounts.isEmpty { Divider() }
                Text("Neues Konto").tag(ImportPlan.Target.new)
                if !isSingle { Text("Nicht importieren").tag(ImportPlan.Target.skip) }
            }
            if plan.target == .new {
                Field("Name", text: $plan.name)
                Picker("Art", selection: $plan.kind) { ForEach(AccountKind.allCases.filter { $0 != .payback }) { Text($0.title).tag($0) } }
                Field(loc("Kontostand danach in €"), text: $plan.balance, prompt: Text("Summe der Umsätze"))
                    .help("Der Kontostand nach dem letzten Umsatz in der Datei. Daraus wird der Anfangsbestand berechnet.")
            }
            if plan.target != .skip {
                // Card statements often list what was spent without a minus.
                if plan.flipped || r.bookings.count(where: { $0.cents > 0 }) * 2 > r.bookings.count {
                    Toggle("Vorzeichen umkehren", isOn: $plan.flipped).help("Für Kreditkarten, die Ausgaben als positive Beträge ausgeben")
                }
                LabeledContent("Neu", value: plan.fresh.count.formatted())
                if plan.target != .new, let closing = plan.closing { LabeledContent("Kontostand am \(Day.text(closing.date))") { Amount(cents: closing.cents) } }
                let same = r.bookings.count - plan.fresh.count
                if same > 0 { LabeledContent("Schon vorhanden", value: same.formatted()) }
                if plan.filled > 0 {
                    LabeledContent("Davon ergänzt", value: plan.filled.formatted()).help("Diese Umsätze bekommen Wertstellungsdatum, Umsatzart und Konto aus der Datei")
                }
                if r.pending > 0 { LabeledContent("Vorgemerkt, übersprungen", value: r.pending.formatted()) }
                if r.parts > 0 { LabeledContent("Teilbeträge, im Umsatz enthalten", value: r.parts.formatted()) }
                if r.foreign > 0 { LabeledContent("Fremdwährung, übersprungen", value: r.foreign.formatted()) }
                if r.unreadable > 0 { LabeledContent("Nicht lesbar, übersprungen", value: r.unreadable.formatted()) }
                ForEach(Array(plan.fresh.prefix(showsAll ? 300 : isSingle ? 2 : 1).enumerated()), id: \.offset) { _, item in
                    LabeledContent {
                        Amount(cents: item.cents, signed: true)
                    } label: {
                        Text(item.payee.isEmpty ? item.purpose : item.payee).lineLimit(1)
                        Text(item.category.isEmpty ? Day.text(item.date) : "\(Day.text(item.date)) · \(item.category)").lineLimit(1)
                    }
                }
            }
        } header: {
            if !isSingle { Text(plan.source.name.isEmpty ? plan.source.number : plan.source.name) }
        }
    }
}

/// How to get the file out of the other app.
struct ImportGuide: View {
    @Environment(AppModel.self) private var model
    @State private var app = Source.moneyMoney

    enum Source: String, CaseIterable, Identifiable {
        case moneyMoney = "MoneyMoney", outbank = "Outbank", banking4 = "Banking4", starMoney = "StarMoney", finanzguru = "Finanzguru", other = "Andere App oder Bank"
        var id: String { rawValue }

        var steps: [String] {
            switch self {
            case .moneyMoney: [loc("Wähle in MoneyMoney links ein Konto."), loc("Wähle im Menü „Umsätze exportieren …“ und das Format CSV-Datei."), loc("Wiederhole das für jedes Konto.")]
            case .outbank: [loc("Öffne in Outbank die Konten."), loc("Klicke mit rechts auf ein Konto und wähle „Alle Umsätze exportieren“.")]
            case .banking4: [loc("Exportiere in Banking4 die Umsätze im SUPA-Format, als CSV oder JSON.")]
            case .starMoney: [loc("Öffne in StarMoney die Umsätze eines Kontos und wähle „Exportieren“."), loc("Nimm „Konfigurierbare CSV-Datei (UTF8)“ mit Semikolon als Trennzeichen und allen Spalten.")]
            case .finanzguru: [loc("Exportiere in Finanzguru deine Umsätze als Excel- oder CSV-Datei.")]
            case .other: [loc("Exportiere die Umsätze als CSV, Excel (.xlsx), MT940, camt, OFX oder QIF.")]
            }
        }

        var hint: String {
            switch self {
            case .moneyMoney: loc("Kategorien kommen mit. Der Kontoname steht nicht in der Datei: Benenne sie wie das Konto, dann passt der Name. Du kannst alle Dateien auf einmal auswählen.")
            case .outbank: loc("Kategorien, Tags, Notizen und die IBAN kommen mit.")
            case .banking4: loc("Kategorien, Notizen und die Konten kommen mit.")
            case .starMoney: loc("Kategorien, Kommentare und die Kontonummer kommen mit.")
            case .finanzguru: loc("Alle Konten stehen in einer Datei, mit Kategorien, Tags, Umbuchungen und Kontoständen.")
            case .other: loc("FinanzVault erkennt das Format am Inhalt. Du kannst mehrere Dateien auf einmal auswählen.")
            }
        }
    }

    var body: some View {
        FormSheet(title: loc("Aus anderer App importieren"), confirm: loc("Dateien wählen …"), valid: true, action: choose) {
            Section {
                Picker("App", selection: $app) { ForEach(Source.allCases) { Text(loc(key: $0.rawValue)).tag($0) } }
            }
            Section {
                ForEach(Array(app.steps.enumerated()), id: \.offset) { index, step in
                    Label { Text(step).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "\(index + 1).circle").foregroundStyle(.tint) }
                }
            } footer: {
                Text(app.hint).foregroundStyle(.secondary)
            }
        }
    }

    private func choose() {
        Task {
            // A file picker cannot open while this sheet still closes.
            try? await Task.sleep(for: .seconds(0.6))
            model.choosingFile = true
        }
    }
}

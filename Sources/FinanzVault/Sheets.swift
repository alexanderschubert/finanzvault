import FinanzVaultKit
import SwiftData
import SwiftUI

struct SheetView: View {
    @Environment(\.dismiss) private var dismiss
    let sheet: ActiveSheet
    var body: some View {
        switch sheet {
        case .addAccount: AddAccountSheet()
        case .account(let id): AccountSheet(id: id)
        case .booking: BookingSheet()
        case .category(let id): CategorySheet(id: id)
        case .subcategory(let parent): CategorySheet(id: nil, under: parent)
        case .importing(let draft): ImportSheet(draft: draft)
        case .importGuide: ImportGuide()
        case .tour(let page): TourView(page: page)
        case .about: AboutView { dismiss() }
        case .post(let id): PostSheet(id: id)
        case .group(let id): GroupSheet(id: id)
        case .accountGroup(let name, let account): AccountGroupSheet(old: name, first: account)
        case .rule(let id, let booking): RuleSheet(id: id, from: booking)
        case .transfers: TransferSheet()
        case .assign: AssignSheet()
        case .bank: BankWindow()
        case .payment: PaymentWindow()
        case .openBanking(let wish): OpenBankingSheet(wish: wish)
        case .template(let item): TemplateSheet(old: item)
        case .bankSite(let site): BankSiteSheet(site: site)
        #if os(macOS)
        case .statementPlans: StatementPlansSheet()
        #endif
        case .recurring(let id): RecurringSheet(id: id)
        case .contract(let id, let booking): ContractSheet(id: id, from: booking)
        case .finanzView(let draft): FinanzViewSheet(draft: draft)
        }
    }
}

/// Title, grouped form, and a Cancel and confirm button.
struct FormSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let confirm: String
    let valid: Bool
    let action: () -> Void
    /// Only the Mac needs it.
    var width: CGFloat = 440
    @ViewBuilder var content: Content

    var body: some View {
        #if os(iOS)
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(loc("Abbrechen"), role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button(confirm) { action(); dismiss() }.disabled(!valid) }
                }
        }
        #else
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin)
            Form { content }.formStyle(.grouped).fitsContent(max: 520)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirm) { action(); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
            .padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(width))
        .noInitialFocus()
        #endif
    }
}

private struct AccountSheet: View {
    @Environment(AppModel.self) private var model
    let id: UUID?
    @State private var name = ""
    @State private var bank = ""
    @State private var kind = AccountKind.giro
    /// The person chose the kind, so the name no longer does.
    @State private var hasChosen = false
    @State private var opening = "0,00"
    /// The balance comes from the bank, not from an opening balance.
    @State private var isFromBank = false
    @State private var balance = ""
    /// Read from the bookings, shown while nothing is entered.
    @State private var found: CardTerms?
    @State private var provider = ""
    @State private var iban = ""
    @State private var group = ""
    @State private var limit = ""
    @State private var billingDay = 0
    @State private var dueDay = 0
    @State private var payFrom: UUID?
    /// As the bank calls it.
    @State private var original: String?
    @State private var points = ""
    /// The way the bookings come. The second value is how it was, so only a real choice is saved.
    @State private var route = FetchRoute.bank
    @State private var routeBefore = FetchRoute.bank
    @State private var routeNotes: [FetchRoute: (text: String, isWarning: Bool)] = [:]
    @State private var isFetched = false
    /// Money cannot become points while there are bookings.
    private var kinds: [AccountKind] { AccountKind.allCases.filter { $0 != .payback || id.map { model.ledger.list(of: $0).isEmpty } ?? true } }
    private var pointCount: Int? { points.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : Int(points.filter { $0 != "." && $0 != " " }) }
    @Query(sort: \Account.createdAt) private var accounts: [Account]

    var body: some View {
        FormSheet(title: id == nil ? loc("Neues Konto") : loc("Konto bearbeiten"), confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty && (asksBank ? Money.parse(balance) : Money.parse(opening)) != nil && (kind != .payback || (pointCount ?? -1) >= 0)
                    && (kind != .card || limit.isEmpty || (Money.parse(limit) ?? -1) >= 0), action: save) {
            Field("Name", text: $name, prompt: Text(original ?? loc("z. B. Alltag")))
            if let original, original != name.trimmingCharacters(in: .whitespaces) {
                LabeledContent("Name bei der Bank") { HStack(spacing: Space.sm) { Text(original).lineLimit(1); Button("Übernehmen") { name = original } } }
            }
            Picker("Art", selection: .init(get: { kind }, set: { kind = $0; hasChosen = true })) { ForEach(kinds) { Text($0.title).tag($0) } }
            if kind == .payback {
                Section { Field(loc("Punkte"), text: $points, prompt: Text("0")) } footer: { Text("Punkte zählen nicht zu deinem Vermögen. Am Mac trägt FinanzVault sie beim Abruf von American Express ein, wenn die Seite sie zeigt.").foregroundStyle(.secondary) }
            }
            if kind != .cash && kind != .payback { Field(kind == .wallet ? loc("Anbieter") : loc("Bank"), text: $bank, prompt: Text(kind == .wallet ? "z. B. PayPal" : "Optional")) }
            // What is there stays visible, also after a change of the kind.
            if kind != .payback, kind != .wallet && kind != .cash || !iban.isEmpty { Field("IBAN", text: $iban, prompt: Text("Optional")) }
            let groups = model.accountGroups.groups
            if !groups.isEmpty {
                Picker("Gruppe", selection: $group) {
                    Text("Keine").tag("")
                    ForEach(groups) { Text($0.name).tag($0.name) }
                }
            }
            if kind != .payback { Picker(kind == .wallet ? "Symbol" : "Bank-Symbol", selection: $provider) {
                Text(Provider.find(in: bank, name).map { "Automatisch (\($0.name))" } ?? "Automatisch").tag("")
                Text("Keins").tag("none")
                Divider()
                ForEach(Provider.all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { Text($0.name).tag($0.id) }
            } }
            if kind != .payback, provider != "none", let shown = provider.isEmpty ? Provider.find(in: bank, name) : Provider.with(id: provider) { LogoRow(provider: shown) }
            if kind == .card {
                Section("Karte") {
                    Field(loc("Limit in €"), text: $limit, prompt: Text("Optional"))
                    dayPicker(loc("Abrechnungstag"), $billingDay, found?.billingDay)
                    dayPicker(loc("Abbuchungstag"), $dueDay, found?.dueDay)
                    Picker("Abgebucht von", selection: $payFrom) {
                        Text("Nicht festgelegt").tag(UUID?.none)
                        Divider()
                        ForEach(accounts.filter { $0.uid != id && $0.kind != AccountKind.card.rawValue && !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) }
                    }
                }
            }
            if asksRoute {
                Section {
                    Picker("Umsätze abrufen über", selection: $route) { Text("FinTS").tag(FetchRoute.bank); Text("PSD2").tag(FetchRoute.psd2) }
                } footer: {
                    if let note = routeNotes[route] { Text(note.text).foregroundStyle(note.isWarning ? Tone.warning : .secondary) } else {
                        Text(route == .psd2 ? "Ohne PIN, meist etwa vier Abrufe am Tag. Überweisen läuft weiter über FinTS." : "Zeigt auch vorgemerkte Umsätze. Die Wahl gilt auf allen Geräten.").foregroundStyle(.secondary)
                    }
                }
            }
            if kind != .payback { Section {
                if canAskBank {
                    Picker("Kontostand", selection: $isFromBank) { Text(isWallet ? "Von der Webseite" : "Von der Bank").tag(true); Text("Aus den Umsätzen").tag(false) }
                }
                if asksBank { Field(isWallet ? loc("Guthaben in €") : loc("Kontostand der Bank in €"), text: $balance, prompt: Text(kind == .card ? "Offenes mit Minus" : "0,00")) } else { Field(loc("Anfangssaldo in €"), text: $opening) }
            } footer: {
                Text(asksBank ? (isWallet ? loc("Jeder Abruf trägt hier dein Guthaben ein.") : loc("Jeder Abruf trägt hier den Stand der Bank ein.")) + loc(" Du kannst ihn auch selbst eintragen, zum Beispiel wenn die Seite ihn nicht zeigt.") + (kind == .card ? loc(" Was du der Karte schuldest, steht mit Minus.") : "") : kind == .wallet ? loc("Dein Guthaben vor dem ältesten Umsatz, meist 0. Was das Guthaben nicht deckt, gleicht FinanzVault als Umbuchung von Girokonto oder Karte aus.") : loc("Der Kontostand vor dem ältesten Umsatz, den du importierst.")).foregroundStyle(.secondary)
            } }
        }
        .onChange(of: name + "\n" + bank) { if id == nil, !hasChosen { kind = name.lowercased().contains("payback") ? .payback : AppModel.isWallet(name, bank) ? .wallet : .giro } }
        .onAppear {
            if id == nil, let draft = model.accountDraft {
                model.accountDraft = nil
                (name, bank, kind, iban, provider, hasChosen) = (draft.name, draft.bank, draft.kind, draft.iban, draft.provider, true)
            }
            guard let account = model.fetch(Account.self).first(where: { $0.uid == id }) else { return }
            name = account.name
            original = model.originalName(of: account)
            bank = account.bank
            kind = AccountKind(rawValue: account.kind) ?? .giro
            opening = Money.plain(account.isWallet ? account.openingCents : model.ledger.opening(of: account))
            (isFromBank, balance) = (account.bankDay != nil, account.bankDay == nil ? "" : Money.plain(account.bankCents))
            if kind == .card { found = account.plan(model.ledger).terms }
            provider = account.provider
            iban = IBAN.format(account.iban)
            group = account.group
            points = account.points.map { "\($0)" } ?? ""
            limit = account.limitCents > 0 ? Money.plain(account.limitCents) : ""
            (billingDay, dueDay, payFrom) = (account.billingDay, account.dueDay, account.payFrom)
            route = account.route == FetchRoute.psd2.rawValue || model.usesPSD2(account) ? .psd2 : .bank
            routeBefore = route
            isFetched = model.hasFinTS(account) || model.psd2Connection(for: account) != nil
            for way in [FetchRoute.bank, .psd2] { routeNotes[way] = model.routeNote(way, for: account) }
        }
    }

    private var canAskBank: Bool { kind != .cash && kind != .payback }
    private var isWallet: Bool { kind == .wallet || kind != .card && AppModel.isWallet(name, bank) }
    /// A card without either way comes from the web page or a file.
    private var asksRoute: Bool { id != nil && canAskBank && !isWallet && (kind != .card || isFetched) }
    private var asksBank: Bool { canAskBank && isFromBank }

    private func dayPicker(_ title: String, _ day: Binding<Int>, _ found: Int?) -> some View {
        Picker(title, selection: day) {
            Text(found.map { $0 > 0 ? "Automatisch (\($0).)" : "Automatisch" } ?? "Automatisch").tag(0)
            Divider()
            ForEach(1...31, id: \.self) { Text("\($0).").tag($0) }
        }
    }

    private func setCard(_ account: Account) {
        account.group = group
        if kind == .payback {
            if account.points != pointCount { (account.points, account.pointsDay) = (pointCount, .now) }
            (account.openingCents, account.iban, account.provider) = (0, "", "none")
        }
        guard kind == .card else { return }
        (account.limitCents, account.billingDay, account.dueDay, account.payFrom) = (Money.parse(limit) ?? 0, billingDay, dueDay, payFrom)
    }

    private func save() {
        let cents = Money.parse(opening) ?? 0
        if let account = model.fetch(Account.self).first(where: { $0.uid == id }) {
            account.name = name
            account.bank = bank
            account.kind = kind.rawValue
            if !asksBank { account.openingCents = cents }
            account.provider = provider
            account.iban = IBAN.clean(iban)
            setCard(account)
            setBalance(account)
            if asksRoute, route != routeBefore { model.setRoute(route, of: [account.uid]) }
        } else {
            let account = Account(name: name, bank: bank, kind: kind, openingCents: cents)
            account.provider = provider
            account.iban = IBAN.clean(iban)
            setCard(account)
            model.context.insert(account)
            setBalance(account)
            model.place = .account(account.uid)
        }
        model.save()
    }

    private func setBalance(_ account: Account) {
        guard asksBank, let cents = Money.parse(balance) else { (account.bankCents, account.bankDay) = (0, nil); return }
        if account.bankDay == nil || account.bankCents != cents { model.setBankBalance(cents, of: account.uid) }
    }
}

private struct BookingSheet: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Query(sort: \SpendCategory.name) private var categories: [SpendCategory]
    @State private var isExpense = true
    @State private var amount = ""
    @State private var payee = ""
    @State private var purpose = ""
    @State private var date = Date.now
    @State private var account: UUID?
    @State private var category: UUID?

    var body: some View {
        FormSheet(title: loc("Neuer Umsatz"), confirm: loc("Erfassen"),
                  valid: (Money.parse(amount) ?? 0) > 0 && !payee.isEmpty && account != nil, action: save) {
            Section {
                Picker("Art", selection: $isExpense) { Text("Ausgabe").tag(true); Text("Einnahme").tag(false) }
                    .pickerStyle(.segmented)
                Field(loc("Betrag in €"), text: $amount, prompt: Text("0,00"))
                Field("Name", text: $payee, prompt: Text("Empfänger oder Absender"))
                Field(loc("Zweck"), text: $purpose, prompt: Text("Optional"))
            }
            Section {
                DatePicker("Datum", selection: $date, displayedComponents: .date)
                Picker("Konto", selection: $account) { ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) } }
                Picker("Kategorie", selection: $category) {
                    Text("Automatisch").tag(UUID?.none)
                    CategoryOptions(categories: categories)
                }
            }
        }
        .onAppear { account = accounts.first { $0.uid == model.accountID && !$0.isPoints }?.uid ?? accounts.first { !$0.isPoints }?.uid }
    }

    private func save() {
        guard let cents = Money.parse(amount), let account else { return }
        let item = ImportedBooking(date: Day.calendar.startOfDay(for: date), payee: payee, purpose: purpose,
                                   cents: isExpense ? -cents : cents)
        // Typed on purpose, so an equal booking is not a duplicate.
        let booking = Booking(item, account: account,
                              category: category ?? model.categorizer().category(name: payee, purpose: purpose, cents: item.cents, account: account))
        model.context.insert(booking)
        model.save()
        model.selection = [booking.uid]
    }
}

/// A main category and what belongs to it, on one page.
/// A group of accounts in the sidebar, like "Sparbücher".
private struct AccountGroupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    /// nil makes a new group.
    let old: String?
    /// The account the group was started from.
    let first: UUID?
    @State private var name = ""
    @State private var members: Set<UUID> = []

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = trimmed != old && accounts.contains { $0.group == trimmed && !trimmed.isEmpty }
        FormSheet(title: old == nil ? loc("Neue Kontogruppe") : loc("Kontogruppe bearbeiten"), confirm: old == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !trimmed.isEmpty && !members.isEmpty && !taken) {
            model.saveAccountGroup(old, name: trimmed, members: members)
        } content: {
            Section {
                Field("Name", text: $name, prompt: Text("z. B. Sparbücher"))
                if old == nil, first == nil {
                    let ideas = [(loc("Sparbücher"), AccountKind.savings), (loc("Kreditkarten"), .card)].filter { idea in accounts.contains { $0.kind == idea.1.rawValue && $0.group.isEmpty } }
                    if !ideas.isEmpty {
                        LabeledContent("Vorschläge") {
                            ForEach(ideas, id: \.0) { idea in
                                Button(idea.0) {
                                    name = idea.0
                                    members = Set(accounts.filter { $0.kind == idea.1.rawValue && $0.group.isEmpty }.map(\.uid))
                                }
                            }
                        }
                    }
                }
                if taken { Label("Diese Gruppe gibt es schon.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning) }
            }
            Section {
                ForEach(accounts) { account in
                    Toggle(isOn: .init(get: { members.contains(account.uid) }, set: { on in if on { members.insert(account.uid) } else { members.remove(account.uid) } })) {
                        Label {
                            Text(account.name)
                            if !account.group.isEmpty, account.group != old { Text("Jetzt in \(account.group)") }
                        } icon: { AccountIcon(account: account) }
                    }
                }
            } header: { Text("Konten in dieser Gruppe") } footer: {
                Text("Jedes Konto gehört zu höchstens einer Gruppe.").foregroundStyle(.secondary)
            }
            if let old {
                Section {
                    Button("Gruppe auflösen", systemImage: "folder.badge.minus") {
                        model.saveAccountGroup(old, name: "", members: [])
                        dismiss()
                    }
                } footer: { Text("Die Konten und ihre Umsätze bleiben erhalten.").foregroundStyle(.secondary) }
            }
        }
        .onAppear {
            name = old ?? ""
            members = Set(accounts.filter { old != nil && $0.group == old || $0.uid == first }.map(\.uid))
        }
    }
}

private struct GroupSheet: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SpendCategory.name) private var categories: [SpendCategory]
    let id: UUID?
    @State private var name = ""
    @State private var symbol = "folder"
    @State private var slot = 0
    @State private var members: Set<UUID> = []

    var body: some View {
        let tree = CategoryTree(categories)
        // Groups cannot be nested, and transfers do not count as spending.
        let free = categories.filter { $0.uid != id && !$0.isTransfer && tree.children(of: $0.uid).isEmpty }
        FormSheet(title: id == nil ? loc("Neue Gruppe") : loc("Gruppe bearbeiten"), confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
            model.saveGroup(id, name: name.trimmingCharacters(in: .whitespaces), symbol: symbol, slot: slot, members: members)
        } content: {
            Section {
                Field("Name", text: $name, prompt: Text("z. B. Fixkosten"))
                SymbolField(symbol: $symbol, slot: slot)
                Picker("Farbe", selection: $slot) {
                    ForEach(0..<CategoryColor.count, id: \.self) { Text(CategoryColor.name($0)).tag($0) }
                }
            }
            Section {
                ForEach(free) { category in
                    Toggle(isOn: .init(get: { members.contains(category.uid) }, set: { on in if on { members.insert(category.uid) } else { members.remove(category.uid) } })) {
                        Label {
                            Text(category.name)
                            if let parent = category.parentID, parent != id { Text("Jetzt in \(tree.path(of: parent))") }
                        } icon: { PackIcon(category: category) }
                    }
                }
            } header: {
                Text("Kategorien in dieser Gruppe")
            } footer: {
                Text("Die Gruppe zählt in Auswertung und Budget alles zusammen, was zu ihr gehört. Kategorien, die selbst eine Gruppe sind, stehen hier nicht.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            guard let group = categories.first(where: { $0.uid == id }) else { return }
            (name, symbol, slot) = (group.name, group.symbol, group.colorSlot)
            members = Set(tree.children(of: group.uid))
        }
    }
}

private struct CategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var doomed: SpendCategory?
    @Environment(AppModel.self) private var model
    @Query private var categories: [SpendCategory]
    let id: UUID?
    var under: UUID?
    @State private var parent: UUID?
    @State private var name = ""
    @State private var symbol = "tag"
    @State private var slot = 0
    @State private var budget = ""
    @State private var isTotal = false
    @State private var hasStart = false
    @State private var start = Day.calendar.startOfDay(for: .now)
    @Query private var bookings: [Booking]
    @State private var keywords = ""
    @State private var isTransfer = false

    private var tree: CategoryTree { CategoryTree(categories) }
    private var since: Date? { isTotal && hasStart ? Day.calendar.startOfDay(for: start) : nil }
    private var hasChildren: Bool { id.map { !tree.children(of: $0).isEmpty } ?? false }

    var body: some View {
        FormSheet(title: id == nil ? (under == nil ? loc("Neue Kategorie") : loc("Neue Unterkategorie")) : loc("Kategorie bearbeiten"), confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty && (budget.isEmpty || (Money.parse(budget) ?? -1) >= 0),
                  action: save) {
            Section {
                Field("Name", text: $name)
                if hasChildren {
                    LabeledContent("Gehört zu", value: loc("Hauptkategorie"))
                } else {
                    Picker("Gehört zu", selection: $parent) {
                        Text("Hauptkategorie").tag(UUID?.none)
                        Divider()
                        ForEach(tree.roots.filter { $0 != id }, id: \.self) { Text(tree.path(of: $0)).tag(Optional($0)) }
                    }
                }
                SymbolField(symbol: $symbol, slot: slot)
                Picker("Farbe", selection: $slot) {
                    ForEach(0..<CategoryColor.count, id: \.self) { Text(CategoryColor.name($0)).tag($0) }
                }
            }
            Section {
                Field(loc("Budget in €"), text: $budget, prompt: Text("Keins"))
                Picker("Gilt", selection: $isTotal) {
                    Text("Pro Monat").tag(false)
                    Text("Gesamt").tag(true)
                }
                .pickerStyle(.segmented)
                if isTotal {
                    Toggle("Erst ab einem Datum zählen", isOn: $hasStart)
                    if hasStart { DatePicker("Zählt ab", selection: $start, displayedComponents: .date) }
                    if let id, let total = Money.parse(budget), total > 0 {
                        let paid = Analysis.paid(Ledger(bookings, categories).flow, in: tree.family(of: id), since: since)
                        LabeledContent("Schon bezahlt", value: Money.format(paid))
                        LabeledContent(paid > total ? "Darüber" : "Bleibt", value: Money.format(abs(total - paid)))
                    }
                }
            } footer: {
                Text(isTotal ? "Eine Summe für alles, zum Beispiel für einen Urlaub. Jeder Umsatz dieser Kategorie wird davon abgezogen.\(hasChildren ? loc(" Unterkategorien zählen mit.") : "")"
                     : "Beginnt jeden Monat neu.\(hasChildren ? loc(" Unterkategorien zählen mit.") : "")").foregroundStyle(.secondary)
            }
            Section {
                TextField("Stichwörter", text: $keywords, prompt: Text("Mit Komma getrennt"), axis: .vertical)
            } footer: {
                Text("Neue Umsätze, in denen ein Stichwort vorkommt, landen automatisch hier.").foregroundStyle(.secondary)
            }
            if parent == nil { Toggle("Umbuchung zwischen eigenen Konten", isOn: $isTransfer) }
            if let category = categories.first(where: { $0.uid == id }) {
                Section { Button("Kategorie löschen …", systemImage: "trash", role: .destructive) { doomed = category }.foregroundStyle(Tone.warning) }
            }
        }
        .deletesCategory($doomed) { dismiss() }
        .onAppear {
            guard let c = model.fetch(SpendCategory.self).first(where: { $0.uid == id }) else {
                parent = under
                if let top = categories.first(where: { $0.uid == under }) { (symbol, slot) = (top.symbol, top.colorSlot) }
                return
            }
            parent = c.parentID
            (name, symbol, slot, keywords, isTransfer) = (c.name, c.symbol, c.colorSlot, c.keywords, c.isTransfer)
            budget = c.budgetCents > 0 ? Money.plain(c.budgetCents) : ""
            isTotal = c.isTotalBudget
            if let day = c.budgetStart { (hasStart, start) = (true, day) }
        }
    }

    private func save() {
        let category = model.fetch(SpendCategory.self).first { $0.uid == id } ?? {
            let new = SpendCategory(name: name, symbol: symbol, colorSlot: slot)
            model.context.insert(new)
            return new
        }()
        category.name = name
        category.symbol = symbol
        category.colorSlot = slot
        category.keywords = keywords
        if category.parentID != (hasChildren ? nil : parent) { category.rank = 0 }
        category.parentID = hasChildren ? nil : parent
        // The main category decides for all of its own.
        category.isTransfer = categories.first { $0.uid == category.parentID }?.isTransfer ?? isTransfer
        for child in categories where child.parentID == category.uid { child.isTransfer = category.isTransfer }
        category.budgetCents = Money.parse(budget) ?? 0
        category.isTotalBudget = isTotal && category.budgetCents > 0
        category.budgetStart = category.isTotalBudget ? since : nil
        model.save()
    }
}

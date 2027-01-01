import FinanzVaultKit
#if os(iOS)
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// FinanzVault on iPhone and iPad. The pages, the data, and the rules are the
// same as on the Mac. The iPad shows the sidebar, the iPhone shows tabs.
// Project: ios/project.yml

@main
struct FinanzVaultMobileApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .themed()
                .preferredColorScheme(ThemeStore.shared.mode.scheme)
        }
    }
}

/// The five tabs of the iPhone. They follow `model.place`, so a link on any
/// page can lead to any other.
struct PhoneTabs: View {
    enum Tab: Hashable { case overview, bookings, plan, reports, more }

    @Environment(AppModel.self) private var model
    @State private var tab = Tab.overview
    @State private var path: [Place] = []

    var body: some View {
        TabView(selection: .init(get: { tab }, set: choose)) {
            SwiftUI.Tab(loc("Übersicht"), systemImage: ThemeStore.shared.icons.symbol(for: .overview), value: Tab.overview) { page(.page(.overview)) }
            SwiftUI.Tab(loc("Umsätze"), systemImage: ThemeStore.shared.icons.symbol(for: .bookings), value: Tab.bookings) { page(bookings) }
            SwiftUI.Tab(loc("Plan"), systemImage: ThemeStore.shared.icons.symbol(for: .plan), value: Tab.plan) { page(.page(.plan)) }
            SwiftUI.Tab(loc("Auswertung"), systemImage: ThemeStore.shared.icons.symbol(for: .reports), value: Tab.reports) { page(.page(.reports)) }
            SwiftUI.Tab(loc("Mehr"), systemImage: "ellipsis", value: Tab.more) {
                NavigationStack(path: $path) {
                    PhoneMore().navigationDestination(for: Place.self) { PlaceView(place: $0).navigationBarTitleDisplayMode(.inline) }
                }
            }
        }
        .onChange(of: model.place, initial: true) { _, place in follow(place) }
        .onChange(of: path) { _, new in
            if tab == .more, let last = new.last, model.place != last { model.place = last }
        }
    }

    private func page(_ place: Place) -> some View {
        NavigationStack {
            PlaceView(place: place).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // An account or category is shown inside the bookings tab.
                    if place != .page(.bookings), place == bookings {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(loc("Alle Umsätze"), systemImage: "chevron.left") { model.place = .page(.bookings) }
                        }
                    }
                }
        }
    }

    /// What the bookings tab shows: everything, an account, or a category.
    private var bookings: Place {
        switch model.place {
        case .account, .category, .uncategorized: model.place!
        default: .page(.bookings)
        }
    }

    private func choose(_ new: Tab) {
        // A second tap on "Mehr" or "Umsätze" goes back to the start of the tab.
        if new == .more { path = [] }
        tab = new
        switch new {
        case .overview: model.place = .page(.overview)
        case .bookings: model.place = .page(.bookings)
        case .plan: model.place = .page(.plan)
        case .reports: model.place = .page(.reports)
        case .more: break
        }
    }

    private func follow(_ place: Place?) {
        switch place ?? .page(.overview) {
        case .page(.overview): tab = .overview
        case .page(.bookings), .account, .category, .uncategorized: tab = .bookings
        case .page(.plan): tab = .plan
        case .page(.reports): tab = .reports
        case .page(let other):
            tab = .more
            if path.last != .page(other) { path = [.page(other)] }
        }
    }
}

/// Everything without a tab of its own, and the accounts.
private struct PhoneMore: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @State private var doomed: Account?

    var body: some View {
        let groups = AccountGroups(accounts.map { ($0.uid, $0.group) })
        let ledger = model.ledger
        List {
            Section(loc("Konten")) {
                rows(groups.loose, ledger)
                Button(loc("Konto hinzufügen"), systemImage: "plus") { model.sheet = .addAccount }
                if !accounts.isEmpty { Button(loc("Gruppe hinzufügen"), systemImage: "folder.badge.plus") { model.sheet = .accountGroup(nil, with: nil) } }
            }
            ForEach(groups.groups) { group in
                Section {
                    rows(group.accounts, ledger)
                } header: {
                    HStack {
                        Text(group.name)
                        Spacer()
                        Text(Money.format(accounts.filter { group.accounts.contains($0.uid) }.reduce(0) { $0 + ledger.balance(of: $1) })).monospacedDigit()
                        Button(loc("Gruppe bearbeiten"), systemImage: "pencil") { model.sheet = .accountGroup(group.name, with: nil) }.labelStyle(.iconOnly)
                    }
                }
            }
            Section(loc("Zahlungen")) {
                Button(loc("Überweisen …"), systemImage: BankSymbol.pay) { model.pay() }
                Button(loc("Kontoumsätze abrufen …"), systemImage: BankSymbol.fetch) { model.openBank() }
                links(SidebarItem.payments)
            }
            Section(loc("Dokumente")) { links(SidebarItem.documents) }
            // Plan and reports have tabs of their own.
            Section(loc("Planen")) { links(SidebarItem.planning.filter { $0 != .plan && $0 != .reports }) }
            Section(loc("Verwalten")) { links(SidebarItem.managing) }
            Section { PhoneActions() }
            Section { LogoFooter() }
        }
        .font(.app(.body))
        .scrollContentBackground(.hidden)
        .background { AuroraBackground() }
        .navigationTitle(loc("Mehr"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(loc("„\(doomed?.name ?? "")“ löschen?"), isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), titleVisibility: .visible) {
            Button(loc("Konto und Umsätze löschen"), role: .destructive) { if let doomed { model.deleteAccount(doomed.uid) }; doomed = nil }
        } message: {
            Text(loc("Alle Umsätze und wiederkehrenden Buchungen dieses Kontos werden mit gelöscht. Das lässt sich nicht rückgängig machen."))
        }
    }

    private func links(_ pages: [SidebarItem]) -> some View {
        ForEach(pages) { item in
            NavigationLink(value: Place.page(item)) {
                HStack {
                    Label { Text(item.title) } icon: { PackIcon(page: item, size: 28) }
                    Spacer(minLength: Space.sm)
                    PagePill(page: item)
                }
            }
        }
    }

    private func rows(_ ids: [UUID], _ ledger: Ledger) -> some View {
        ForEach(ids.compactMap { id in accounts.first { $0.uid == id } }) { account in
            Button { model.place = .account(account.uid) } label: {
                HStack {
                    Label { Text(account.name).foregroundStyle(Color.primary) } icon: { AccountStatusIcon(account: account) }
                    Spacer()
                    AccountValue(account: account, cents: ledger.balance(of: account))
                }
            }
            .contextMenu {
                Button(loc("Bearbeiten …"), systemImage: "pencil") { model.sheet = .account(account.uid) }
                if !account.isPoints { Button(loc("Umsätze importieren …"), systemImage: "square.and.arrow.down") { model.importFile(into: account.uid) } }
            }
            .swipeActions {
                Button(loc("Löschen"), systemImage: "trash", role: .destructive) { doomed = account }.tint(.red)
                Button(loc("Bearbeiten"), systemImage: "pencil") { model.sheet = .account(account.uid) }
            }
        }
        .onMove { model.moveAccounts(in: ids, from: $0, to: $1) }
    }
}

/// What the Mac has in its menu bar.
struct PhoneActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(loc("Umsätze importieren …"), systemImage: "square.and.arrow.down") { model.choosingFile = true }
        Button(loc("Aus anderer App importieren …"), systemImage: "arrow.right.arrow.left.square") { model.sheet = .importGuide }
        Button(loc("Als CSV exportieren …"), systemImage: "square.and.arrow.up") { model.exporting = true }
        Button(loc("Umsätze zuordnen …"), systemImage: "tag") { model.sheet = .assign }
        Button(loc("Umbuchungen erkennen …"), systemImage: "arrow.left.arrow.right") { model.sheet = .transfers }
        Button(loc("Einführungstour"), systemImage: "sparkles") { model.sheet = .tour(.welcome) }
        Button(loc("Einstellungen"), systemImage: "gearshape") { model.showsSettings = true }
        Button(loc("Über FinanzVault"), systemImage: "info.circle") { model.sheet = .about }
        Button(loc("Sperren"), systemImage: "lock") { model.lock() }
    }
}

struct PhoneSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink(loc("Aktualisierung")) { Form { RefreshSettings() }.navigationTitle(loc("Aktualisierung")).navigationBarTitleDisplayMode(.inline) }
                } footer: { Text(loc("Alle Konten, ihr Abrufweg und der letzte Abruf.")).foregroundStyle(.secondary) }
                Section {
                    NavigationLink(loc("Bankzugang")) { Form { BankSettings() }.navigationTitle(loc("Bankzugang")).navigationBarTitleDisplayMode(.inline) }
                } footer: { Text(loc("Zum Abrufen und Überweisen. Die PIN bleibt auf jedem Gerät für sich.")).foregroundStyle(.secondary) }
                Section {
                    NavigationLink { Form { OpenBankingSettings() }.navigationTitle("PSD2").navigationBarTitleDisplayMode(.inline) } label: {
                        Label { Text("PSD2") } icon: { PSD2Logo(size: 28) }
                    }
                } footer: { Text(loc("Für weitere Banken ohne FinTS.")).foregroundStyle(.secondary) }
                Section {
                    NavigationLink("Paperless") { Form { PaperlessSettings() }.navigationTitle("Paperless").navigationBarTitleDisplayMode(.inline) }
                }
                AppearanceSettings()
                GeneralSettings()
                Section(loc("Sicherung")) {
                    Button(loc("Sicherung speichern …")) { close { model.saveBackup() } }
                    Button(loc("Sicherung wiederherstellen …")) { close { model.chooseBackup() } }
                }
                SecuritySettings()
            }
            .navigationTitle(loc("Einstellungen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(loc("Fertig")) { dismiss() } } }
        }
        .font(.app(.body))
        .preferredColorScheme(ThemeStore.shared.mode.scheme)
    }

    /// A file picker cannot open while this sheet still closes.
    private func close(_ then: @escaping () -> Void) {
        dismiss()
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            then()
        }
    }
}

/// The file pickers the Mac shows as panels.
struct PhoneFiles: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var current = FileWish.backup

    func body(content: Content) -> some View {
        content
            .onChange(of: model.wish) { _, new in if let new { current = new } }
            .fileImporter(isPresented: .init(get: { model.wish != nil }, set: { if !$0 { model.wish = nil } }),
                          allowedContentTypes: model.wish == .join ? [.folder] : [.item]) { result in
                guard case .success(let url) = result else { return }
                switch current {
                case .backup: model.openBackup(url)
                case .join: Task { await model.beginJoin(url) }
                }
            }
            .background {
                Color.clear.fileExporter(isPresented: .init(get: { model.backup != nil }, set: { if !$0 { model.backup = nil } }), document: model.backup,
                                         contentType: .data, defaultFilename: "FinanzVault \(Day.text(.now)).fvault") { result in
                    if case .failure(let error) = result { model.message = loc("Sicherung fehlgeschlagen: \(error.localizedDescription)") }
                }
            }
    }
}

/// For ios/shots.sh: APP_PAGE=<page, account, booking, lock, setup, or a sheet> opens that at the start.
enum PhoneTest {
    static func openIfRequested(_ model: AppModel) async {
        guard Store.isOverridden, let name = ProcessInfo.processInfo.environment["APP_PAGE"] else { return }
        if let page = SidebarItem(rawValue: name) { model.place = .page(page) }
        let account = model.fetch(Account.self).min { $0.createdAt < $1.createdAt }?.uid
        switch name {
        case "account": if let account { model.place = .account(account) }
        case "booking":
            model.place = .page(.bookings)
            model.selection = Set(model.fetch(Booking.self).max { $0.date < $1.date }.map { [$0.uid] } ?? [])
            model.showInspector = true
        case "month":
            model.showsMonthReport = true
            model.place = .page(.reports)
        case "join":
            guard let url = SyncFile.testURL else { return }
            await model.beginJoin(url)
            if case .joining(let data, _) = model.phase { try? await model.join(data, at: url, password: TestRun.password) }
        // As left behind by version 2.2: connected to a backup instead of the shared file.
        case "backup":
            let file = Store.url.deletingLastPathComponent().appending(path: "FinanzVault 23.12.2026.fvault")
            try? FileManager.default.copyItem(at: Store.url, to: file)
            await model.connect(to: file)
        case "face":
            do { try model.setTouch(true); model.lock() } catch { model.message = "\(error)" }
        case "rule":
            let id = model.fetch(SpendCategory.self).first { $0.name == "Tanken" }?.uid
            if let id { model.saveRule(nil, category: id, needsAll: true, conditions: [.init(field: .name, text: "Tankstelle, Aral"), .init(field: .amount, test: .above, low: 2_000)], sorting: false) }
            model.place = .page(.rules)
            // First the page, then the window, for two pictures from one start.
            if ProcessInfo.processInfo.environment["APP_SHEET"] != nil { model.sheet = .rule(model.sortedRules.first?.uid, from: nil) }
        case "pending":
            if let account = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }) {
                model.replacePending(of: account.uid, with: [.init(date: .now, payee: "Tankstelle Süd", purpose: "Kartenzahlung, Vormerkung", cents: -6_140), .init(date: .now, payee: "Stadtwerke", purpose: "Abschlag Januar", cents: -8_900)])
                model.save()
                model.place = .account(account.uid)
            }
        case "statements":
            model.openStatements()
            for (i, pdf) in SampleStatement.list(14).enumerated() {
                let index = 2026 * 12 + 10 - 13 + i
                var info = StatementInfo()
                let all = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }, own = all[i % 3 == 0 ? all.count - 1 : 0]
                (info.account, info.accountName, info.year, info.number) = (own.uid, own.name, index / 12, index % 12 + 1)
                info.to = Day.calendar.date(from: DateComponents(year: index / 12, month: index % 12 + 2, day: 0))
                _ = try? model.statements.add(StatementFile(info: info, pdf: pdf))
            }
            model.statements.selection = Set(model.statements.list.prefix(1).map(\.id))
        case "outbox", "planned", "templates", "payment", "review", "approve", "paid", "switch", "bank", "banksettings", "accountroute", "accessoffer", "accessask", "accesstaken", "psd2", "more": await bank(model, name)
        case "back": model.place = .page(.loans); model.place = .page(.reports)
        case "clearing": model.place = .page(.categories); model.clearing = .one(model.ledger.tree.roots.first { !model.ledger.tree.children(of: $0).isEmpty } ?? UUID())
        case "clearingall": model.place = .page(.categories); model.clearing = .all
        case "lock": model.lock()
        case "setup": model.phase = .setup
        case "newbooking": model.sheet = .booking
        case "newaccount": model.sheet = .addAccount
        case "manualaccount": model.sheet = .account(nil)
        case "assign": model.sheet = .assign
        case "transfers": model.sheet = .transfers
        case _ where name.hasPrefix("tour"): model.sheet = .tour(TourPage(rawValue: Int(name.dropFirst(4)) ?? 0) ?? .welcome)
        case "small": SeedData.payLoan(model); SeedData.buyInPayments(model); model.place = .page(.loans)
        case "smallplan": SeedData.buyInPayments(model); model.openLoan(model.fetch(Loan.self).first { $0.name == "Notebook" }?.uid)
        case "about": model.sheet = .about
        case "web", "webcheck": await web(model, name)
        case "contractlist":
            for (i, found) in model.newContracts([]).enumerated() where i % 2 == 0 { model.take(found).ends = Day.calendar.date(byAdding: .month, value: 5, to: .now) }
            model.save()
            model.place = .page(.contracts)
        case "providers": SeedData.companies(model); model.place = .page(.contracts)
        case "contractnew": if let first = model.newContracts([]).first { model.sheet = .contract(model.take(first).uid, from: nil) }
        case "smallnew": model.newSmallLoan("o2 My Handy")
        case "schedule", "loanplan", "loanlink": SeedData.payLoan(model); model.openLoan(model.fetch(Loan.self).max { $0.principalCents < $1.principalCents }?.uid)
        case "group": model.sheet = .group(nil)
        case "settings": model.showsSettings = true
        default: break
        }
    }
}

extension PhoneTest {
    /// The pages and windows for payments, with the practice bank.
    static func bank(_ model: AppModel, _ name: String) async {
        guard let own = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }) else { return }
        own.iban = PracticeBank.iban
        var access = BankAccess()
        (access.login.product, access.login.address, access.login.bankCode, access.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika.muster")
        access.links = [PracticeBank.iban: .init(account: own.uid, fetched: .now)]
        BankSafe.access = access
        let practice = PracticeBank(statement: "", balance: 0, openChecks: name == "approve" ? 1_000 : name == "switch" ? 6 : 0)
        BankRun.testSend = await practice.send
        await practice.pay(PracticeBank.Paying())
        let day = { (n: Int) in Day.calendar.date(byAdding: .day, value: n, to: Day.calendar.startOfDay(for: .now))! }
        func pay(_ name: String, _ cents: Int, _ text: String, _ kind: PaymentKind = .now) -> Payment { Payment(payee: name, iban: PracticeBank.savings, cents: cents, purpose: text, kind: kind) }
        if name == "outbox" { try? PaymentLog.begin(pay("Stadtwerke Musterstadt", 8_900, "Abschlag"), from: PracticeBank.iban) }
        if name == "outbox" {
            let sent = pay("Bäckerei Übung", 8_900, "Rechnung 4711")
            try? PaymentLog.begin(sent, from: PracticeBank.iban)
            PaymentLog.set(sent.id, .sent); PaymentLog.setFiled(sent.id)
        }
        try? model.desk.save(OutboxItem(payment: pay("Handwerker Muster", 24_990, "Rechnung 2026-118"), from: PracticeBank.iban))
        try? model.desk.replace([pay("Vermieter Beispiel", 85_000, "Miete", .standing(.init(first: day(8), rhythm: .monthly))), pay("Kfz-Versicherung", 41_230, "Beitrag 2027", .on(day(9)))].compactMap { PlannedOrder($0, from: PracticeBank.iban) }, of: [PracticeBank.iban])
        try? model.desk.save(PaymentTemplate(payee: "Sportverein Übungsstadt", iban: PracticeBank.savings, purpose: "Beitrag", cents: 1_500))
        switch name {
        case "bank": model.sheet = .bank
        case "banksettings": model.showsSettings = true
        case "accessoffer": await model.pretendSharedAccess(); model.sheet = .bank
        // The question on another device. Needs APP_ASKACCESS=1.
        case "accessask": await model.pretendSharedAccess(); print("ACCESS offered \(AccessBook.shared.isOffered) sync \(SyncPlace.isOn) \(AccessBook.shared.problem ?? "-") \(SyncFile.testURL?.path ?? "none")")
        case "accesstaken": await model.pretendSharedAccess(); await model.share(AccessShare.self); model.showsSettings = true
        case "psd2": model.showsSettings = true
        case "accountroute": model.setRoute(.psd2, of: [own.uid]); model.sheet = .account(own.uid)
        case "more": model.place = .page(.loans)
        case "payment", "review", "approve", "paid", "switch":
            model.sheet = .payment
            try? await Task.sleep(for: .seconds(0.8))
            guard let run = PaymentRun.current else { return }
            (run.draft.payee, run.draft.iban, run.draft.amount, run.draft.purpose) = ("Bäckerei Übung", IBAN.format(PracticeBank.savings), "89,00", "Rechnung 4711")
            if name == "payment" { return }
            run.step = .review(run.draft.payment)
            if name == "review" { return }
            run.start(run.draft.payment, from: PracticeBank.iban, pin: PracticeBank.pin)
        default: break
        }
    }
}

extension AppModel {
    /// The app goes to the background: write everything, and give the sync a moment.
    func leave() {
        guard phase == .unlocked else { return }
        save()
        pendingSync?.cancel()
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        Task {
            await sync()
            await finishStatements()
            end()
        }
    }
}

extension PhoneTest {
    /// Kept while the pictures are taken.
    private static var server: PracticeSite?

    /// The website of a card company, made up here. "webcheck" also fetches everything
    /// and writes what came of it beside the test database.
    static func web(_ model: AppModel, _ name: String) async {
        func pdf(_ n: Int) -> Data { SampleStatement.pdf(number: n, year: 2026, month: n, opening: n, lines: []) }
        var files: [String: (type: String, attached: String?, data: Data)] = [
            "/": ("text/html", nil, PracticeSite.page), "/start": ("text/html", nil, PracticeSite.start), "/liste": ("text/html", nil, PracticeSite.list), "/aktuell": ("text/html", nil, PracticeSite.folding),
            "/aktivitaeten": ("text/html", nil, PracticeSite.activity()), "/transaktionen": ("text/html", nil, PracticeSite.cards(bookings: true, statements: false)),
            "/abrechnungen": ("text/html", nil, PracticeSite.cards(bookings: false, statements: true)), "/vergangen": ("text/html", nil, PracticeSite.cards(bookings: false, statements: false, older: true)),
            "/activity.csv": ("text/csv", nil, Data("Datum,Beschreibung,Betrag\n06/12/2026,HOTEL UEBUNG,\"64,40\"\n".utf8)),
            "/umsaetze.csv": ("text/csv", "umsaetze.csv", Data("Datum;Beschreibung;Betrag\n01.12.2026;Hotel Übung;120,50\n03.12.2026;Café Übung;9,80\n05.12.2026;Zahlung erhalten;-50,00\n".utf8))]
        for n in [1, 2, 3, 8, 9, 10, 11, 12, 13, 14] { files["/Konto_1-Auszug_2026_00\(n < 10 ? "0" : "")\(n).PDF"] = ("application/pdf", nil, pdf(n)) }
        server = try? PracticeSite(files)
        guard let server else { return }
        await server.start()
        model.openStatements()
        let card = model.addWebAccount(.amex)
        model.sheet = .bankSite(BankSite(url: name == "web" ? server.url : server.url.appending(path: "start"), name: "Übungsbank", accounts: [card.uid]))
        guard name == "webcheck" else { return }
        var lines: [String] = []
        func note(_ text: String, _ good: Bool, _ more: String = "") { lines.append("\(good ? "PASS" : "FAIL") \(text)\(good ? "" : " | \(more)")") }
        func wait(_ seconds: Double, _ fits: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 20) { if fits() { return true }; try? await Task.sleep(for: .seconds(0.05)) }
            return false
        }
        guard await wait(8, { BankBrowser.current?.isLoading == false && BankBrowser.current?.host == "127.0.0.1" }), let browser = BankBrowser.current else {
            try? Data("FAIL the page opens | \(BankBrowser.current?.problem ?? "")".utf8).write(to: Store.url.deletingLastPathComponent().appending(path: "web.txt"))
            return
        }
        func open(_ path: String) async {
            browser.top?.load(URLRequest(url: server.url.appending(path: path)))
            _ = await wait(8) { browser.top?.url?.path == "/\(path)" && !browser.isLoading }
            try? await Task.sleep(for: .seconds(0.5))
        }
        let before = Set(model.statements.list.map(\.id))
        func numbers() -> Set<Int> { Set(model.statements.list.filter { !before.contains($0.id) }.compactMap(\.number)) }
        note("the app does not lock while the page is open", model.isBanking)
        browser.fetchEverything(bookings: true)
        _ = await wait(100) { browser.loop == nil }
        _ = await wait(3) { !browser.imports.isEmpty }
        note("everything is fetched", numbers() == [11, 12, 13, 14] && browser.imports.count == 1 && browser.top?.title == "Karte", "\(numbers()) \(browser.imports.count) \(browser.top?.title ?? "") \(browser.news) \(browser.trace) \(browser.report ?? "")")
        note("the points are read", card.points == 12_345, "\(card.points ?? -1)")
        if let draft = browser.imports.first { note("the bookings are right", model.plans(for: draft).first?.bookings.map(\.cents) == [-12_050, -980, 5_000]) }
        browser.imports = []
        try? await Task.sleep(for: .seconds(1))
        await open("liste")
        await browser.scan()
        let found = browser.found?.count
        browser.loadAll(browser.found ?? [])
        _ = await wait(40) { browser.loop == nil }
        note("a list of statements is loaded, no other button touched", found == 3 && numbers().isSuperset(of: [1, 2, 3]) && browser.top?.title == "Postfach", "\(found ?? -1) \(numbers()) \(browser.top?.title ?? "") \(browser.news)")
        await open("aktuell")
        await browser.scan(.bookings)
        note("kinds that fold out work", await wait(15) { browser.imports.first?.name == "activity.csv" } && browser.top?.title == "Aktuell", "\(browser.news) \(browser.top?.title ?? "")")
        _ = await wait(20) { browser.loop == nil }
        browser.imports = []
        try? await Task.sleep(for: .seconds(1))
        await open("aktivitaeten")
        browser.readList()
        _ = await wait(60) { browser.loop == nil }
        note("a list on the page is read, also after scrolling", browser.imports.first?.file.accounts.first?.result.bookings.map(\.cents) == [-1_299, -1_299, 2_000, -100_350], "\(browser.imports.first?.file.accounts.first?.result.bookings.map(\.cents) ?? []) \(browser.news)")
        try? Data(lines.joined(separator: "\n").utf8).write(to: Store.url.deletingLastPathComponent().appending(path: "web.txt"))
    }
}
#endif

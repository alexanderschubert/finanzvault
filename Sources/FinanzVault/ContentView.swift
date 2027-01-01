import FinanzVaultKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The lock screen or the app, depending on the phase.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(\.scenePhase) private var scene
    @State private var left: Date?
    #endif
    #if os(iOS)
    // On the Mac the AppDelegate locks, also without a window.
    @AppStorage("lockWithScreen") private var lockWithScreen = true
    #endif

    var body: some View {
        Group {
            if model.phase == .unlocked {
                MainView()
                    .modelContainer(model.container)
                    .id(ObjectIdentifier(model.container))
            } else {
                LockView()
            }
        }
        #if os(macOS)
        .onAppear { MenuBar.shared.reopen = { openWindow(id: "main") } }
        .onChange(of: model.phase == .unlocked, initial: true) { _, open in if open { Task { await model.fetchAtStart() } } }
        // What is due in the postboxes, shortly after unlocking and then every half hour.
        .task(id: model.phase == .unlocked) {
            guard model.phase == .unlocked else { return }
            do {
                try await Task.sleep(for: .seconds(20))
                while true { if model.sheet == nil { model.lookIntoPostboxes(); model.lookAtPayback() }; try await Task.sleep(for: .seconds(1_800)) }
            } catch {}
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in awake() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in Task { await model.sync() } }
        #else
        .modifier(PhoneFiles())
        // Out here, so a sync that replaces the data below leaves it open.
        .sheet(isPresented: .init(get: { model.showsSettings }, set: { model.showsSettings = $0 })) { PhoneSettings().environment(model).themed() }
        // The app switcher shows the logo instead of the balances.
        .overlay { if scene != .active, model.phase == .unlocked { PrivacyCover() } }
        .onChange(of: scene) { _, now in
            switch now {
            case .background:
                left = .now
                model.leave()
            case .active:
                if lockWithScreen, let left, Date.now.timeIntervalSince(left) > 60 { model.lockAfterLeaving(Date.now.timeIntervalSince(left)) }
                // Only after a real absence: the Face ID prompt itself also ends here.
                if left != nil, model.phase == .locked { model.asksForFace = true }
                left = nil
                model.takeIncoming()
                awake()
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            if lockWithScreen { model.lockAfterLeaving(0) }
        }
        .onChange(of: model.sheet == nil) { model.lockIfWaiting() }
        #endif
        // A shared PDF waits until the app is open.
        .onOpenURL { model.receive([$0]) }
        .onChange(of: model.phase == .unlocked) { _, open in if open { model.takeIncoming() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in model.forgetSums(); model.bookDue() }
        .task {
            // A window that opens again must not start the test runs again.
            let isFirst = !TestRun.hasBegun
            TestRun.hasBegun = true
            if isFirst {
                await TestRun.unlockIfRequested(model)
                SeedData.insertIfRequested(into: model)
            }
            #if os(macOS)
            if isFirst {
                SelfTest.runIfRequested(model: model)
                SpeedTest.runIfRequested(model: model)
                Snapshot.runIfRequested(model: model, openSettings: openSettings)
            }
            #else
            model.findIncoming()
            model.takeIncoming()
            await PhoneTest.openIfRequested(model)
            #endif
            // Two test runs with the same APP_SYNC play two devices.
            if let url = SyncFile.testURL, Store.isOverridden, ProcessInfo.processInfo.environment["APP_SEED"] == "1" { await model.connect(to: url) }
            // Changes from other devices arrive while the app is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Store.isOverridden ? 3 : 30))
                await model.sync()
            }
        }
    }

    private func awake() {
        guard model.phase == .unlocked else { return }
        if SyncPlace.isOn { Task { await model.sync(); model.bookDue() } } else { model.bookDue() }
    }
}

/// Test and snapshot runs create their own database in /tmp.
enum TestRun {
    nonisolated static let password = "nur-fuer-tests"
    static var hasBegun = false
    static func unlockIfRequested(_ model: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        #if os(macOS)
        let testing = SelfTest.requested || SpeedTest.requested
        #else
        let testing = false
        #endif
        guard Store.isOverridden, testing || env["APP_SNAPSHOT"] != nil || env["APP_SEED"] == "1" else { return }
        do { try await model.createDatabase(password: password) } catch { print("TESTRUN could not create the database: \(error)") }
    }
}

/// The page for a place in the sidebar.
struct PlaceView: View {
    let place: Place
    var body: some View {
        Group { switch place {
        case .page(.overview): OverviewPage()
        case .account(let id): AccountPlace(id: id)
        case .page(.bookings), .category, .uncategorized: BookingsPage()
        case .page(.recurring): RecurringPage()
        case .page(.plan): PlanPage()
        case .page(.loans): LoansPage()
        case .page(.cards): CardsPage()
        case .page(.reports): ReportsPage()
        case .page(.categories): CategoriesPage()
        case .page(.rules): RulesPage()
        case .page(.tags): TagsPage()
        case .page(.contracts): ContractsPage()
        case .page(.statements): StatementsPage()
        case .page(.outbox): OutboxPage()
        case .page(.planned): PlannedPage()
        case .page(.templates): TemplatesPage()
        } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .modifier(SyncHint())
        #endif
        .background { AuroraBackground() }
    }
}

struct MainView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var size
    #endif
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @Environment(\.undoManager) private var undo
    @State private var dropTarget: DropTarget?
    @State private var drag = CategoryDrag()
    @State private var accountDrag = AccountDrag()
    /// Categories marked with ⌘ or ⇧. They count while the open place is one of them.
    @State private var marked: Set<Place> = []
    @State private var doomed: Account?
    @AppStorage("sidebar.accounts") private var showsAccounts = true
    @State private var isLow = false
    @AppStorage("sidebar.payments") private var showsPayments = true
    @AppStorage("sidebar.documents") private var showsDocuments = true
    @AppStorage("sidebar.planning") private var showsPlanning = true
    @AppStorage("sidebar.managing") private var showsManaging = false
    @AppStorage("sidebar.categories") private var showsCategories = false
    /// The open main categories, as ids separated by commas.
    @AppStorage("sidebar.open") private var openCategories = ""
    /// The closed account groups, one name per line.
    @AppStorage("sidebar.closedGroups") private var closedGroups = ""

    var body: some View {
        @Bindable var model = model
        layout
        .onChange(of: model.place) { old, new in
            if let new, !marked.contains(new) { marked = [] }
            // Opened from the menu or another page: its row shows where one is.
            if case .page(let page) = new, SidebarItem.managing.contains(page) { showsManaging = true }
            // An open loan closes with its page, unless something is not saved yet.
            if new != .page(.loans), model.loanDraft?.isDirty == false { model.loanDraft = nil }
            // Coming from a page, show() may have chosen a filter or a booking.
            switch old {
            case .account, .category, .uncategorized: model.clearFilters()
            default: break
            }
            switch new {
            case .category, .uncategorized:
                model.clearFilters()
                model.selection = []
            case .account: model.selection = []
            default: break
            }
        }
        .modifier(OffersAccess())
        // One way after the other, each in its own window.
        .onChange(of: model.sheet == nil) { _, closed in
            if closed, !model.fetchQueue.isEmpty { Task { try? await Task.sleep(for: .seconds(0.6)); model.nextFetch() } }
        }
        .sheet(item: $model.sheet) {
            SheetView(sheet: $0).environment(model).themed()
                #if os(iOS)
                .environment(\.isNarrow, true)
                #endif
        }
        .fileImporter(isPresented: $model.choosingFile, allowedContentTypes: [.data], allowsMultipleSelection: true) { model.open($0) } onCancellation: { model.importTarget = nil }
        .fileExporter(isPresented: $model.exporting, item: model.exporting ? model.exportText() : nil,
                      contentTypes: [.commaSeparatedText], defaultFilename: loc("FinanzVault-Umsätze.csv")) { result in
            if case .failure(let error) = result { model.message = error.localizedDescription }
        }
        #if os(macOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.fitDetails($0) }
        .onAppear { model.lookForStatements() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.lookForStatements() }
        #endif
        .alert("FinanzVault", isPresented: .init(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
        .clearsCategories()
        .confirmationDialog("„\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("Konto und Umsätze löschen", role: .destructive) { if let doomed { model.deleteAccount(doomed.uid) }; doomed = nil }
        } message: {
            Text("Alle Umsätze und wiederkehrenden Buchungen dieses Kontos werden mit gelöscht. Das lässt sich nicht rückgängig machen.")
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private var layout: some View {
        #if os(iOS)
        if size == .compact { PhoneTabs().environment(\.isNarrow, true) } else { split }
        #else
        split
        #endif
    }

    private var split: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            PlaceView(place: model.place ?? .page(.overview))
                #if os(macOS)
                .toolbar { MainTools(model: model) }
                #else
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(loc("Zurück"), systemImage: "chevron.left") { model.goBack() }.disabled(model.trail.isEmpty)
                    }
                }
                #endif
        }
    }

    /// One place is open. On the Mac, more categories can be marked to move them together.
    private var picked: Binding<Set<Place>> {
        .init(get: { model.place.map { marked.contains($0) ? marked : [$0] } ?? [] }, set: { new in
            let groups = new.filter { if case .category = $0 { true } else { false } }
            let added = new.subtracting(self.picked.wrappedValue)
            if new.count > 1, let other = added.first, added.count == 1, !groups.contains(other) {
                model.place = other
            } else if new.count > 1, let first = groups.first {
                marked = groups
                if let place = model.place, groups.contains(place) { return }
                model.place = added.intersection(groups).first ?? first
            } else if let one = new.first {
                marked = []
                model.place = one
            } else if let place = model.place {
                // Something is always open. The change draws its highlight again.
                marked = marked == [place] ? [] : [place]
            }
        })
    }

    /// The marked categories when this is one of them, else only this one.
    private func together(_ id: UUID) -> Set<UUID> {
        guard let place = model.place, marked.contains(place), marked.contains(.category(id)) else { return [id] }
        return Set(marked.compactMap { if case .category(let id) = $0 { id } else { nil } })
    }

    @ViewBuilder
    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        #if os(macOS)
        List(selection: picked, content: rows)
        #else
        @Bindable var model = model
        List(selection: $model.place, content: rows)
        #endif
    }

    /// The logo stands below the list, not on it: it needs no ground of its own, and no row shines through.
    private var sidebar: some View {
        VStack(spacing: 0) {
            switch SidebarMosaic.shared.style {
            case .mosaic:
                SidebarMosaicView(accounts: accounts, isLow: isLow).padding(.bottom, Space.sm)
                // All accounts in one field, whatever banks they are at.
                VStack(spacing: 0) {
                    accountsBar.padding(.top, Space.sm)
                    places
                }
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .modifier(GlassTile())
                .padding(.horizontal, Space.md).padding(.bottom, Space.sm)
                LogoFooter().padding(.horizontal, Space.md).padding(.vertical, Space.sm).modifier(GlassTile())
                    .padding(.horizontal, Space.md).padding(.bottom, Space.md)
            case .tiles:
                SidebarTileGrid()
                accountsBar
                places
            case .list: places
            }
            if SidebarMosaic.shared.style != .mosaic {
                Divider()
                LogoFooter().padding(.horizontal, Space.lg).padding(.top, Space.sm).padding(.bottom, Space.md)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height < 800 } action: { isLow = $0 }
        #if os(iOS)
        .navigationTitle("FinanzVault")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem { Menu(loc("Mehr"), systemImage: "ellipsis") { PhoneActions() } }
        }
        #endif
        .navigationSplitViewColumnWidth(min: Space.text(216), ideal: Space.text(256))
    }

    private var places: some View {
        let ledger = model.ledger, spent = ledger.spentThisMonth
        return list {
            if SidebarMosaic.shared.style == .list { listPages(ledger) } else { accountSections(ledger) }
            Section(isExpanded: $showsCategories) {
                let loose = ledger.looseCount
                HStack {
                    Label { Text("Ohne Kategorie").font(.app(.body)).lineLimit(1) } icon: {
                        if ThemeStore.shared.icons.isColorful { PackIcon(category: nil) } else { Image(systemName: "questionmark.circle").foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if SidebarCounts.shared.shows(SidebarCounts.loose) { CountPill(count: loose) }
                }
                .modifier(CategoryDrop(place: .uncategorized, target: $dropTarget) { model.drop($0, on: nil, undo: undo) })
                .tag(Place.uncategorized)
                ForEach(ledger.tree.roots.filter { ledger.categories[$0]?.isHidden != true }, id: \.self) { id in
                    let children = ledger.tree.children(of: id).filter { ledger.categories[$0]?.isHidden != true }
                    if children.isEmpty {
                        categoryRow(id, ledger, spent)
                    } else {
                        DisclosureGroup(isExpanded: isOpen(id)) {
                            ForEach(children, id: \.self) { categoryRow($0, ledger, spent) }
                        } label: { categoryRow(id, ledger, spent) }
                    }
                }
                let hidden = ledger.tree.ordered.filter { ledger.categories[$0]?.isHidden == true }
                if !hidden.isEmpty {
                    Menu {
                        ForEach(hidden, id: \.self) { id in Button(ledger.tree.path(of: id)) { model.setHidden([id], false, undo: undo) } }
                        Divider()
                        Button("Alle wieder zeigen") { model.setHidden(Set(hidden), false, undo: undo) }
                    } label: { Label("\(hidden.count) ausgeblendet", systemImage: "eye.slash") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        .font(.app(.body)).foregroundStyle(.secondary)
                        .help("Kategorien wieder in der Leiste zeigen")
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text("Ausgaben nach Kategorie").font(.app(.caption).weight(.semibold))
                    Menu("Kategorie oder Gruppe hinzufügen", systemImage: "plus") {
                        Button("Neue Kategorie …", systemImage: "tag") { model.sheet = .category(nil) }
                        Button("Neue Gruppe …", systemImage: "folder") { model.sheet = .group(nil) }
                    }
                    .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                    .help("Kategorie oder Gruppe hinzufügen")
                }
            }
        }
        .labelStyle(SidebarLabel())
        .scrollContentBackground(.hidden)
    }

    /// All pages one below the other, and the accounts between them.
    @ViewBuilder private func listPages(_ ledger: Ledger) -> some View {
            Section { ForEach(SidebarItem.main) { pageRow($0) } }
            Section(isExpanded: $showsAccounts) {
                let groups = AccountGroups(accounts.map { ($0.uid, $0.group) })
                accountRows(groups.loose, groups, ledger)
                ForEach(groups.groups) { group in
                    DisclosureGroup(isExpanded: isOpen(group: group.name)) {
                        accountRows(group.accounts, groups, ledger)
                    } label: { groupRow(group, groups, ledger) }
                }
            } header: {
                HStack(spacing: Space.xs) {
                    Text("Konten").font(.app(.caption).weight(.semibold))
                    addMenu
                }
            }
            pages(loc("Zahlungen"), SidebarItem.payments, $showsPayments)
            pages(loc("Dokumente"), SidebarItem.documents, $showsDocuments)
            pages(loc("Planen"), SidebarItem.planning, $showsPlanning)
            pages(loc("Verwalten"), SidebarItem.managing, $showsManaging)
    }

    private var addMenu: some View {
        Menu("Konto oder Gruppe hinzufügen", systemImage: "plus") {
            Button("Konto hinzufügen …", systemImage: "building.columns") { model.sheet = .addAccount }
            Button("Neue Gruppe …", systemImage: "folder") { model.sheet = .accountGroup(nil, with: nil) }.disabled(accounts.isEmpty)
        }
        .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
        .help("Konto oder Gruppe hinzufügen")
    }

    /// Between the tiles and the accounts: what all of them hold together.
    private var accountsBar: some View {
        let ledger = model.ledger
        return HStack(spacing: Space.xs) {
            Text("Konten").font(.app(.callout).weight(.semibold))
            addMenu
            Spacer(minLength: Space.sm)
            // The mosaic already has the sum on its largest tile.
            Text(SidebarMosaic.shared.style == .mosaic ? "\(accounts.count)" : Money.format(accounts.filter { !$0.isPoints }.reduce(0) { $0 + ledger.balance(of: $1) }))
                .font(.app(.callout).weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
        }
        // The list below sets its headers two points further left.
        .padding(.horizontal, SidebarMosaic.shared.style == .mosaic ? Space.lg - 2 : Space.lg).padding(.top, Space.xs).padding(.bottom, Space.sm)
    }

    /// Groups the person made come first, then banks with several accounts, then the others.
    @ViewBuilder private func accountSections(_ ledger: Ledger) -> some View {
        let groups = AccountGroups(accounts.map { ($0.uid, $0.group) }), loose = Set(groups.loose)
        let parts = AccountGroups.byBank(accounts.filter { loose.contains($0.uid) }.map { ($0.uid, $0.sidebarBank) })
        ForEach(groups.groups) { group in
            Section(isExpanded: isOpen(group: group.name)) { accountRows(group.accounts, groups, ledger) } header: {
                sectionTitle(group.name, group.accounts, ledger, isOpen: isOpen(group: group.name).wrappedValue).modifier(AccountDrop(spot: .end(group.name), drag: accountDrag, byBank: true)).contextMenu { groupMenu(group, groups) }
            }
        }
        ForEach(parts.banks) { bank in
            Section(isExpanded: isOpen(group: "bank:\(bank.name)")) { accountRows(bank.accounts, groups, ledger) } header: { sectionTitle(bank.name, bank.accounts, ledger, isOpen: isOpen(group: "bank:\(bank.name)").wrappedValue).modifier(AccountDrop(spot: .end(bank.name), drag: accountDrag, byBank: true)).contextMenu { partMenu(bank.name) } }
        }
        if !parts.rest.isEmpty {
            if groups.groups.isEmpty, parts.banks.isEmpty { Section { accountRows(parts.rest, groups, ledger) } } else {
                Section(isExpanded: isOpen(group: "bank:")) { accountRows(parts.rest, groups, ledger) } header: { sectionTitle(loc("Weitere"), parts.rest, ledger, isOpen: isOpen(group: "bank:").wrappedValue).modifier(AccountDrop(spot: .end(loc("Weitere")), drag: accountDrag, byBank: true)).contextMenu { partMenu(loc("Weitere")) } }
            }
        }
    }

    /// A part that is there because of the bank moves like a group, and becomes one.
    @ViewBuilder private func partMenu(_ name: String) -> some View {
        Button("Nach oben", systemImage: "arrow.up") { model.movePart(name, by: -1) }
        Button("Nach unten", systemImage: "arrow.down") { model.movePart(name, by: 1) }
    }

    private func sectionTitle(_ name: String, _ ids: [UUID], _ ledger: Ledger, isOpen: Bool) -> some View {
        let sum = accounts.filter { ids.contains($0.uid) && !$0.isPoints }.reduce(0) { $0 + ledger.balance(of: $1) }
        return HStack(spacing: Space.xs) {
            Text(name).font(.app(.caption).weight(.semibold)).lineLimit(1)
            // A closed part turns for the accounts in it.
            if !isOpen, !model.fetching.isDisjoint(with: ids) { FetchingMark(accounts: ids) { Color.clear.frame(width: 16, height: 16) } }
            Spacer(minLength: Space.sm)
            Text(Money.format(sum)).font(.app(.caption)).monospacedDigit()
        }
        // The system draws headers too pale for a colored ground.
        .foregroundStyle(.primary.opacity(0.75))
        // In line with the amounts below, and room for the arrow of the system.
        .padding(.trailing, Space.lg)
        .accessibilityElement(children: .combine)
    }


    private func pages(_ title: String, _ list: [SidebarItem], _ isExpanded: Binding<Bool>) -> some View {
        Section(isExpanded: isExpanded) { ForEach(list) { pageRow($0) } } header: { Text(title).font(.app(.caption).weight(.semibold)) }
    }

    private func pageRow(_ page: SidebarItem) -> some View {
        HStack {
            Label { Text(page.title).lineLimit(1) } icon: { PackIcon(page: page) }.font(.app(.body))
            Spacer(minLength: Space.sm)
            PagePill(page: page)
        }
            .tag(Place.page(page)).listItemTint(Palette.accentText)
    }

    private func accountRows(_ ids: [UUID], _ groups: AccountGroups, _ ledger: Ledger) -> some View {
        ForEach(ids.compactMap { id in accounts.first { $0.uid == id } }) { account in
            HStack {
                Label { Text(account.name).font(.app(.body)).lineLimit(1) } icon: { AccountStatusIcon(account: account) }
                Spacer()
                let balance = ledger.balance(of: account)
                if account.isPoints { AccountValue(account: account, cents: 0).font(.app(.callout)) } else { Text(Money.format(balance)).font(.app(.callout)).monospacedDigit()
                    .foregroundStyle(balance == 0 || model.place == .account(account.uid) ? AnyShapeStyle(.secondary) : AnyShapeStyle(balance < 0 ? Tone.minus : Tone.income)) }
            }
            .modifier(AccountDrop(spot: .after(account.uid), drag: accountDrag, byBank: SidebarMosaic.shared.style != .list))
            .tag(Place.account(account.uid))
            .itemProvider { accountDrag.provider(account.uid) }
            .contextMenu {
                Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .account(account.uid) }
                if !account.isPoints { Button("Umsätze importieren …", systemImage: "square.and.arrow.down") { model.importFile(into: account.uid) } }
                Menu("In Gruppe", systemImage: "folder") {
                    ForEach(groups.groups) { group in
                        Button(group.name) { model.setGroup(group.name, of: account.uid) }.disabled(account.group == group.name)
                    }
                    if !groups.groups.isEmpty { Divider() }
                    Button("Neue Gruppe …") { model.sheet = .accountGroup(nil, with: account.uid) }
                    if !account.group.isEmpty { Button("Aus der Gruppe nehmen") { model.setGroup("", of: account.uid) } }
                }
                Button("Nach oben", systemImage: "arrow.up") { if let i = ids.firstIndex(of: account.uid) { model.moveAccounts(in: ids, from: [i], to: i - 1) } }.disabled(account.uid == ids.first)
                Button("Nach unten", systemImage: "arrow.down") { if let i = ids.firstIndex(of: account.uid) { model.moveAccounts(in: ids, from: [i], to: i + 2) } }.disabled(account.uid == ids.last)
                Divider()
                Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = account }
            }
        }
    }

    /// The name and the sum. A click opens or closes the group.
    private func groupRow(_ group: AccountGroups.Group, _ groups: AccountGroups, _ ledger: Ledger) -> some View {
        let sum = accounts.filter { group.accounts.contains($0.uid) }.reduce(0) { $0 + ledger.balance(of: $1) }
        return HStack {
            Label { Text(group.name).font(.app(.body)).lineLimit(1) } icon: {
                // A closed group turns for the accounts in it.
                FetchingMark(accounts: isOpen(group: group.name).wrappedValue ? [] : group.accounts) { Image(systemName: "folder").foregroundStyle(Palette.accentText) }
            }
            Spacer()
            Text(Money.format(sum)).font(.app(.callout)).monospacedDigit()
                .foregroundStyle(sum == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(sum < 0 ? Tone.minus : Tone.income))
        }
        .contentShape(.rect)
        .modifier(AccountDrop(spot: .end(group.name), drag: accountDrag, byBank: false))
        .onTapGesture { isOpen(group: group.name).wrappedValue.toggle() }
        .contextMenu {
            groupMenu(group, groups)
        }
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func groupMenu(_ group: AccountGroups.Group, _ groups: AccountGroups) -> some View {
            Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .accountGroup(group.name, with: nil) }
            Button("Nach oben", systemImage: "arrow.up") { model.moveGroup(group.name, by: -1) }.disabled(group.name == groups.groups.first?.name)
            Button("Nach unten", systemImage: "arrow.down") { model.moveGroup(group.name, by: 1) }.disabled(group.name == groups.groups.last?.name)
            Divider()
            // Nothing is lost: the accounts stand alone again.
            Button("Gruppe auflösen", systemImage: "folder.badge.minus") { model.saveAccountGroup(group.name, name: "", members: []) }
    }

    private func isOpen(group: String) -> Binding<Bool> {
        .init(get: { !closedGroups.split(separator: "\n").contains(Substring(group)) }, set: { open in
            var names = closedGroups.split(separator: "\n").map(String.init).filter { $0 != group }
            if !open { names.append(group) }
            closedGroups = names.joined(separator: "\n")
        })
    }

    private func isOpen(_ id: UUID) -> Binding<Bool> {
        .init(get: {
            // Snapshots show the whole tree.
            openCategories.contains(id.uuidString) || ProcessInfo.processInfo.environment["APP_SNAPSHOT"] != nil
        }, set: { open in
            var ids = openCategories.split(separator: ",").map(String.init).filter { $0 != id.uuidString }
            if open { ids.append(id.uuidString) }
            openCategories = ids.joined(separator: ",")
        })
    }

    @ViewBuilder
    private func categoryRow(_ id: UUID, _ ledger: Ledger, _ spent: [UUID?: Int]) -> some View {
        if let category = ledger.categories[id] {
            HStack {
                Label { Text(category.name).font(.app(.body)).lineLimit(1) } icon: {
                    PackIcon(category: category)
                }
                Spacer()
                if category.isTotalBudget {
                    Text("\(Money.format(category.budgetCents)) gesamt").font(.app(.callout)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                } else if let cents = spent[id], cents > 0 {
                    Text(Money.format(cents)).font(.app(.callout)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .modifier(TotalLine(category: category, paid: category.isTotalBudget ? ledger.spentOfBudget(category, month: spent) : 0))
            .modifier(CategoryDrop(place: .category(id), target: $dropTarget, spot: { spot(at: $0, on: id, ledger.tree) }, move: { move(drag.ids, to: $0) }) {
                model.drop($0, on: id, undo: undo)
            })
            .tag(Place.category(id))
            .itemProvider { drag.provider(together(id)) }
            .help("\(ledger.tree.path(of: id)): Klicken zeigt die Umsätze, Umsätze hierher ziehen weist sie zu. Zum Verschieben ziehen, mehrere mit ⌘ oder ⇧ markieren. \(category.isTotalBudget ? "" : loc("Der Betrag gilt für diesen Monat."))")
            .contextMenu {
                Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .category(id) }
                if category.parentID == nil {
                    Button("Unterkategorie hinzufügen …", systemImage: "plus") { model.sheet = .subcategory(id) }
                }
                if category.parentID == nil, !category.isTransfer {
                    Button("Als Gruppe bearbeiten …", systemImage: "folder") { model.sheet = .group(id) }
                }
                Divider()
                let ids = together(id)
                Button("Von allen Umsätzen entfernen …", systemImage: "tag.slash") { model.clearing = .one(id) }
                Divider()
                if ids.count > 1 { Text("\(ids.count) Kategorien") }
                MoveButtons(ids: ids, ledger: ledger) { _ = move(ids, to: $0) }
                Divider()
                // The sidebar only hides. Deleting for good is on the page "Kategorien".
                Button("Aus der Leiste entfernen", systemImage: "eye.slash") { model.setHidden(ids, true, undo: undo) }
            }
        }
    }

    /// Opens the group, so the moved categories stay in view.
    private func move(_ ids: Set<UUID>, to spot: CategoryTree.Spot) -> Bool {
        guard model.moveCategories(ids, to: spot, undo: undo) else { return false }
        if case .into(let group) = spot { isOpen(group).wrappedValue = true }
        return true
    }

    /// The upper and the lower part of a row mean before and after it, the middle means into it.
    private func spot(at part: Double, on id: UUID, _ tree: CategoryTree) -> CategoryTree.Spot? {
        func fits(_ spot: CategoryTree.Spot) -> Bool { model.categoryMoves(drag.ids, to: spot, in: categories) != nil }
        let edge: CategoryTree.Spot = part < 0.5 ? .before(id) : .after(id)
        // Below an open group comes its first subcategory, not the next group.
        let isOpenGroup = !tree.children(of: id).isEmpty && isOpen(id).wrappedValue
        if (0.3...0.7).contains(part) || isOpenGroup && part > 0.5, fits(.into(id)) { return .into(id) }
        if isOpenGroup, part > 0.5 { return nil }
        return fits(edge) ? edge : nil
    }
}

/// The choices to move categories. SwiftUI makes the menus of all rows with every
/// click in the sidebar, so this has to stay cheap.
private struct MoveButtons: View {
    let ids: Set<UUID>
    let ledger: Ledger
    let move: (CategoryTree.Spot) -> Void

    var body: some View {
        let up = ledger.tree.step(ids, by: -1) { ledger.categories[$0]?.isHidden != true }
        let down = ledger.tree.step(ids, by: 1) { ledger.categories[$0]?.isHidden != true }
        Button("Nach oben", systemImage: "arrow.up") { if let up { move(up) } }.disabled(up == nil)
        Button("Nach unten", systemImage: "arrow.down") { if let down { move(down) } }.disabled(down == nil)
        let tops = tops
        Menu("Verschieben in", systemImage: "folder") {
            ForEach(tops, id: \.self) { top in Button(ledger.categories[top]?.name ?? "") { move(.into(top)) } }
        }
        .disabled(tops.isEmpty)
        if ids.contains(where: { ledger.categories[$0]?.parentID != nil }) {
            Button("Zur Hauptkategorie machen", systemImage: "arrow.up.left") { move(.top) }
        }
    }

    /// The same rules as `categoryMoves`, for all main categories at once.
    private var tops: [UUID] {
        let moved = ids.compactMap { ledger.categories[$0] }
        guard let first = moved.first, moved.allSatisfy({ $0.isTransfer == first.isTransfer && ledger.tree.children(of: $0.uid).isEmpty }) else { return [] }
        return ledger.tree.roots.filter { top in
            !ids.contains(top) && ledger.categories[top]?.isTransfer == first.isTransfer && !moved.allSatisfy { $0.parentID == top }
        }
    }
}

/// A row or a heading in the sidebar that takes a dragged account: above or below the row, or at the end of the part.
private struct AccountDrop: ViewModifier {
    @Environment(AppModel.self) private var model
    /// `.after` for a row: its upper half means before it.
    let spot: AccountGroups.Spot
    let drag: AccountDrag
    let byBank: Bool
    @State private var height: CGFloat = 1

    func body(content: Content) -> some View {
        content
            // Reaches into the gap between two rows, so the line does not flicker.
            .padding(.vertical, Space.xs)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max(1, $0) }
            .background { if case .end = spot, drag.target == spot { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.accent.opacity(0.3)).padding(.horizontal, -Space.sm) } }
            .overlay(alignment: .top) { if let before, drag.target == before { line } }
            .overlay(alignment: .bottom) { if case .after = spot, drag.target == spot { line } }
            .onDrop(of: [AccountDrag.type], delegate: Drop(row: self, model: model))
            .padding(.vertical, -Space.xs)
    }

    private var line: some View { Capsule().fill(Palette.accent).frame(height: 2) }
    private var before: AccountGroups.Spot? { if case .after(let id) = spot { .before(id) } else { nil } }

    private struct Drop: DropDelegate {
        let row: AccountDrop, model: AppModel
        private func spot(_ info: DropInfo) -> AccountGroups.Spot { info.location.y < row.height / 2 ? row.before ?? row.spot : row.spot }
        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [AccountDrag.type]) }
        func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            let new = spot(info)
            if row.drag.target != new { row.drag.target = new }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { if row.drag.target == row.spot || row.drag.target == row.before { row.drag.target = nil } }
        func performDrop(info: DropInfo) -> Bool {
            row.drag.target = nil
            guard let id = row.drag.id else { return false }
            row.drag.id = nil
            return model.dropAccount(id, at: spot(info), byBank: row.byBank)
        }
    }
}

/// Where a drag would land.
private struct DropTarget: Equatable {
    let place: Place
    /// Nil for bookings, which land on the row.
    var spot: CategoryTree.Spot?
}

/// Sidebar labels ignore a larger font, so the row is built by hand.
private struct SidebarLabel: LabelStyle {
    @Environment(\.backgroundProminence) private var prominence

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.sm) {
            configuration.icon
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.accentText))
                .frame(width: Space.text(20))
            configuration.title
        }
        .font(.app(.body))
    }
}

/// Below a category with a total budget: what is paid and what is left.
private struct TotalLine: ViewModifier {
    let category: SpendCategory
    let paid: Int

    func body(content: Content) -> some View {
        if category.isTotalBudget {
            let left = category.budgetCents - paid
            VStack(alignment: .leading, spacing: Space.xs) {
                content
                VStack(spacing: Space.xs) {
                    BudgetBar(spent: paid, budget: category.budgetCents, color: CategoryColor.color(category.colorSlot))
                    HStack(spacing: Space.xs) {
                        Text("\(Money.format(paid)) bezahlt")
                        Spacer(minLength: Space.xs)
                        Text(left < 0 ? "\(Money.format(-left)) darüber" : "noch \(Money.format(left))")
                            .foregroundStyle(left < 0 ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary))
                    }
                    .font(.app(.caption)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                // Under the name, not under the symbol.
                .padding(.leading, Space.text(20) + Space.sm)
            }
            .padding(.vertical, Space.xs)
        } else { content }
    }
}

/// A sidebar row that takes dragged bookings and lights up under them. Dragged
/// categories land before, after, or in it.
private struct CategoryDrop: ViewModifier {
    let place: Place
    @Binding var target: DropTarget?
    /// The spot for a place in the row, from 0 at the top to 1.
    var spot: (Double) -> CategoryTree.Spot? = { _ in nil }
    var move: (CategoryTree.Spot) -> Bool = { _ in false }
    let action: ([String]) -> Bool
    @State private var height: CGFloat = 1

    func body(content: Content) -> some View {
        content
            // Reaches into the gap between two rows, so the line does not flicker.
            .padding(.vertical, Space.xs)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max(1, $0) }
            .background {
                if isLit { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.accent.opacity(0.3)).padding(.horizontal, -Space.sm) }
            }
            .overlay(alignment: isBefore ? .top : .bottom) {
                if isBefore || isAfter { Capsule().fill(Palette.accent).frame(height: 2) }
            }
            .onDrop(of: [.utf8PlainText, CategoryDrag.type], delegate: Drop(row: self))
            .padding(.vertical, -Space.xs)
    }

    private var isLit: Bool {
        guard let target, target.place == place else { return false }
        return switch target.spot { case nil, .into: true; default: false }
    }
    private var isBefore: Bool { if target?.place == place, case .before = target?.spot { true } else { false } }
    private var isAfter: Bool { if target?.place == place, case .after = target?.spot { true } else { false } }

    private struct Drop: DropDelegate {
        let row: CategoryDrop

        private func isCategory(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [CategoryDrag.type]) }
        private func spot(_ info: DropInfo) -> CategoryTree.Spot? { row.spot(info.location.y / row.height) }

        private func show(_ new: DropTarget?) { if row.target != new { row.target = new } }

        func validateDrop(info: DropInfo) -> Bool { isCategory(info) || info.hasItemsConforming(to: [.utf8PlainText]) }

        func dropEntered(info: DropInfo) { _ = dropUpdated(info: info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard isCategory(info) else {
                show(DropTarget(place: row.place))
                return DropProposal(operation: .copy)
            }
            let spot = spot(info)
            show(spot.map { DropTarget(place: row.place, spot: $0) })
            return DropProposal(operation: spot == nil ? .forbidden : .move)
        }

        func dropExited(info: DropInfo) { if row.target?.place == row.place { row.target = nil } }

        func performDrop(info: DropInfo) -> Bool {
            row.target = nil
            if isCategory(info) { return spot(info).map(row.move) ?? false }
            let providers = info.itemProviders(for: [.utf8PlainText]), action = row.action
            Task { @MainActor in
                var texts: [String] = []
                for provider in providers {
                    if let text = await withCheckedContinuation({ (done: CheckedContinuation<String?, Never>) in
                        _ = provider.loadTransferable(type: String.self) { @Sendable in done.resume(returning: try? $0.get()) }
                    }) { texts.append(text) }
                }
                _ = action(texts)
            }
            return !providers.isEmpty
        }
    }
}

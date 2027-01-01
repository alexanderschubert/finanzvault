import FinanzVaultKit
import SwiftData
import SwiftUI

struct BookingsPage: View {
    @Environment(\.isNarrow) private var narrow
    #if os(iOS)
    @State private var editing = EditMode.inactive
    #endif
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    private var bookings: [Booking] { model.ledger.bookings }
    private var isCategory: Bool { switch model.place { case .category, .uncategorized: true; default: false } }
    @Query private var accounts: [Account]
    @Query(sort: \Pending.date, order: .reverse) private var announced: [Pending]
    @Query(sort: \SpendCategory.name) private var categories: [SpendCategory]
    @State private var width: CGFloat = 900
    @AppStorage("bookings.dayBalance") private var dayBalance = false
    @AppStorage(BookingParts.categories) private var showsCategories = true
    @AppStorage(BookingParts.tags) private var showsTags = true
    @AppStorage(BookingParts.bank) private var showsBank = false
    @AppStorage(BookingParts.valueDay) private var showsValueDay = true
    @AppStorage(BookingParts.carry) private var showsCarry = true
    /// The bookings that get a new tag, while its name is typed.
    @State private var tagging: Set<UUID> = []
    @State private var newTag = ""
    @State private var memo = Memo<Shown.Key, Shown>()
    @State private var scopes = Memo<Shown.Key, Scope>()
    @State private var carried = Memo<CarryKey, [Date: MonthCarry]>()
    private struct CarryKey: Equatable { let books: Int, place: Place?, opening: Int, month: Date }

    /// All bookings of the place, before any filter.
    private struct Scope { let bookings: [Booking], entries: [Entry] }

    /// The list after all filters, by month. Selecting a row does not change it.
    private struct Shown {
        struct Key: Equatable {
            var books = 0, words = 0, tags = 0, place: Place?, filter = BookingFilter.all, limits = BookingLimits(), search = "", done = 0, days = false
        }
        /// A booking, or the bar above the bookings of one day.
        struct Line: Identifiable { let id: UUID, booking: Booking?, day: Date }
        struct Month: Identifiable { let id: Date, lines: [Line], sum: Int }
        let bookings: [Booking], entries: [Entry], months: [Month], sum: Int
    }

    var body: some View {
        @Bindable var model = model
        let ledger = model.ledger
        let columns = BookingColumns(width: width)
        let account = accounts.first { $0.uid == model.accountID }
        // Which account is only a question when more than one is shown.
        let owners = model.accountID == nil ? Dictionary(accounts.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a }) : [:]

        let scope = scope
        let isBalance = model.categoryID == nil && model.place != .uncategorized
        let all = scope.entries
        let opening = isBalance ? (account.map { [$0] } ?? accounts).reduce(0) { $0 + ledger.opening(of: $1) } : 0
        let showsDays = isBalance && dayBalance
        let shown = shown(days: showsDays), visible = shown.bookings
        let dayEnds = showsDays ? Analysis.dayEnds(all, opening: opening) : [:]

        // Only the whole list of an account has balances. A filter shows a part of it, and that part has just a sum.
        let carries = showsCarry && isBalance && isWhole && !all.isEmpty 
            ? carried(.init(books: model.books.version, place: model.place, opening: opening, month: Analysis.startOfMonth(.now))) { Analysis.carries(all, opening: opening, including: .now) } : [:]
        let months = months(shown, carries)

        // Announced by the bank, in no sum of the list.
        let pending = isBalance ? announced.filter { model.accountID == nil || $0.accountID == model.accountID } : []

        VStack(spacing: 0) {
          BookingsHeader(title: title(account, ledger), account: account, entries: all, opening: opening, isBalance: isBalance,
                         pending: pending.isEmpty ? nil : pending.reduce(0) { $0 + $1.cents }, period: $model.limits.period)
          BookingsFilterBar(tree: ledger.tree, tags: model.tags.value, showsCategories: isBalance, showsDayBalance: isBalance)
          Divider()
          if model.bookingsView != .list, !visible.isEmpty { BookingsCharts(entries: shown.entries, ledger: ledger) } else {
          List(selection: $model.selection) {
            if !pending.isEmpty, !model.isFiltered {
                let query = model.search.trimmingCharacters(in: .whitespaces)
                let found = query.isEmpty ? pending : pending.filter { "\($0.payee) \($0.purpose) \(Money.format($0.cents))".localizedStandardContains(query) }
                if !found.isEmpty {
                    Section {
                        ForEach(found, id: \.uid) { item in
                            PendingLine(item: item, account: owners[item.accountID], columns: columns).selectionDisabled()
                                #if os(iOS)
                                .listRowBackground(Color.clear)
                                .listRowInsets(narrow ? EdgeInsets(top: 0, leading: Space.sm, bottom: 0, trailing: Space.lg) : nil)
                                #endif
                        }
                    } header: {
                        HStack(spacing: Space.sm) {
                            Text("Vorgemerkt")
                            Text("Stand \(Day.text(found.map(\.fetched).min() ?? .now))").font(.app(.callout).weight(.regular)).foregroundStyle(.secondary)
                            Spacer()
                            Text(Money.format(found.reduce(0) { $0 + $1.cents }, sign: true)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.app(.body).weight(.semibold))
                    }
                }
            }
            ForEach(months) { month in
                Section {
                    ForEach(month.lines) { line in
                        // One view per line, whatever it shows: the list then need not build all of them to count its rows.
                        VStack(spacing: 0) {
                            if let booking = line.booking {
                                BookingLine(booking: booking, category: booking.categoryID.flatMap { ledger.categories[$0] }, account: owners[booking.accountID],
                                            columns: columns, showsCategory: showsCategories, showsTags: showsTags, showsBank: showsBank, showsValueDay: showsValueDay)
                            } else {
                                DayBar(day: line.day, balance: dayEnds[line.day])
                            }
                        }
                            .selectionDisabled(line.booking == nil)
                            .listRowSeparator(line.booking == nil ? .hidden : .automatic)
                            #if os(iOS)
                            .listRowBackground(Color.clear)
                            .listRowInsets(narrow ? EdgeInsets(top: 0, leading: Space.sm, bottom: 0, trailing: Space.lg) : nil)
                            .modifier(PhoneRow(booking: line.booking, editing: editing.isEditing))
                            #endif
                            .itemProvider { line.booking.map { NSItemProvider(object: BookingDrag.text($0.uid) as NSString) } }
                    }
                } header: {
                    MonthHeader(month: month.id, sum: month.sum, carry: carries[month.id].flatMap { $0.sum == month.sum ? $0 : nil }, account: account)
                }
            }
        }
        // A new list for each place: comparing thousands of rows with the old ones takes seconds.
        .id(model.place)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .scrollContentBackground(.hidden)
        #if os(iOS)
        .listStyle(.plain)
        .environment(\.editMode, $editing)
        #endif
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty { actions(ids) }
        }
        .onDelete { model.delete(model.selection, undo: undo) }
        .alert("Neuer Tag", isPresented: .init(get: { !tagging.isEmpty }, set: { if !$0 { tagging = [] } })) {
            TextField("Tag", text: $newTag, prompt: Text("z. B. Urlaub"))
            Button("Setzen") { model.setTag(newTag, true, for: tagging, undo: undo); tagging = [] }
            Button("Abbrechen", role: .cancel) { tagging = [] }
        } message: { Text(tagging.count == 1 ? "Für diesen Umsatz. Mehrere Tags trennst du mit Komma." : "Für \(tagging.count) Umsätze. Mehrere Tags trennst du mit Komma.") }
        .overlay {
            if visible.isEmpty {
                if isCategory, model.search.isEmpty, !model.isFiltered {
                    // Fetching or importing is about accounts, not about a category.
                    if model.place == .uncategorized {
                        ContentUnavailableView("Alles zugeordnet", systemImage: "checkmark.circle", description: Text("Jeder Umsatz hat eine Kategorie."))
                    } else {
                        ContentUnavailableView {
                            Label("Noch nichts in dieser Kategorie", systemImage: "tag")
                        } description: {
                            Text("Ordne Umsätze zu oder lege eine Regel an, dann landen sie von selbst hier.")
                        } actions: {
                            Button("Umsätze zuordnen …") { model.sheet = .assign }
                        }
                    }
                } else if model.search.isEmpty && !model.isFiltered {
                    ContentUnavailableView {
                        Label("Keine Umsätze", systemImage: "tray")
                    } description: {
                        Text("Importiere eine Datei oder erfasse einen Umsatz von Hand.")
                    } actions: {
                        Button("Kontoumsätze abrufen …") { model.fetchFromBank() }
                        Button("Umsätze importieren …") { if let id = model.accountID { model.importFile(into: id) } else { model.choosingFile = true } }
                    }
                } else {
                    ContentUnavailableView("Nichts gefunden", systemImage: "magnifyingglass",
                                           description: Text("Ändere die Suche oder den Filter."))
                }
            }
          }
          }
        }
        #if os(iOS)
        .background { AuroraBackground() }
        #endif
        .navigationTitle(model.place == .page(.bookings) ? loc("Umsätze") : title(account, ledger))
        .navigationSubtitle(subtitle(shown, account, ledger))
        .onChange(of: model.wantsPrint) { printIfAsked(visible) }
        .onAppear { printIfAsked(visible) }
        .searchable(text: $model.search, prompt: "Name, Zweck, Notiz, Betrag")
        .toolbar {
            #if os(iOS)
            ToolbarItem {
                Button(editing.isEditing ? loc("Fertig") : loc("Auswählen"), systemImage: editing.isEditing ? "checkmark" : "checklist") {
                    editing = editing.isEditing ? .inactive : .active
                    model.selection = []
                }
            }
            if !narrow {
                ToolbarItem { Button(loc("Details"), systemImage: "sidebar.trailing") { model.showInspector.toggle() } }
            }
            if editing.isEditing, !model.selection.isEmpty {
                ToolbarItem { Menu(loc("Auswahl bearbeiten"), systemImage: "ellipsis") { actions(model.selection) } }
            }
            ToolbarItem { Button(loc("Drucken"), systemImage: "printer") { printOut(visible) }.disabled(visible.isEmpty) }
            #else
            ToolbarItem { ViewPicker() }
            ToolbarItem { ShareBookings() }
            ToolbarSpacer(.fixed)
            if !isCategory {
                ToolbarItem { FetchButton(isShort: true) }
                if model.canPayHere { ToolbarItem { PayButton() } }
                ToolbarSpacer(.fixed)
            }
            #endif
            ToolbarItem {
                Button("Neuer Umsatz", systemImage: "plus") { model.newBooking() }
                    .help("Umsatz erfassen (⌘N)")
            }
        }
        .inspector(isPresented: $model.showInspector) {
            BookingInspector(booking: model.selection.count == 1 ? bookings.first { model.selection.contains($0.uid) } : nil,
                             count: model.selection.count, categories: categories, accounts: accounts)
                .inspectorColumnWidth(min: 240, ideal: 280, max: 360)
                #if os(macOS)
                .toolbar {
                    ToolbarItem {
                        Button("Details", systemImage: "sidebar.trailing") { model.toggleDetails() }
                            .help("Details ein- oder ausblenden")
                    }
                }
                #else
                .presentationDetents([.medium, .large])
                #endif
        }
    }

    private func title(_ account: Account?, _ ledger: Ledger) -> String {
        account?.name ?? model.categoryID.map(ledger.tree.path) ?? (model.place == .uncategorized ? loc("Ohne Kategorie") : loc("Alle Konten"))
    }

    /// Nothing is left out, except whole months.
    private var isWhole: Bool {
        var limits = model.limits
        limits.period = .all
        return model.filter == .all && limits == BookingLimits() && model.search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A new month begins with what the last one left, also before its first booking.
    private func months(_ shown: Shown, _ carries: [Date: MonthCarry]) -> [Shown.Month] {
        let now = Analysis.startOfMonth(.now)
        guard model.limits.period == .all, carries[now] != nil, let first = shown.months.first, first.id < now else { return shown.months }
        return [Shown.Month(id: now, lines: [], sum: 0)] + shown.months
    }

    /// What the place in the sidebar holds, before any filter.
    private var scope: Scope {
        let ledger = model.ledger
        return scopes(.init(books: model.books.version, place: model.place)) {
            if let id = model.accountID {
                let list = ledger.list(of: id)
                return Scope(bookings: list.map(\.booking), entries: list.map(\.entry))
            }
            guard let family = model.place == .uncategorized ? [nil] : model.categoryID.map({ Set(ledger.tree.family(of: $0).map(Optional.some)) }) else {
                return Scope(bookings: ledger.bookings, entries: ledger.all)
            }
            let list = zip(ledger.bookings, ledger.all).filter { family.contains($1.category) }
            return Scope(bookings: list.map(\.0), entries: list.map(\.1))
        }
    }

    private func shown(days: Bool) -> Shown {
        let scope = scope, query = model.search.trimmingCharacters(in: .whitespaces)
        let words = query.isEmpty ? [:] : model.words.value
        var key = Shown.Key(books: model.books.version, place: model.place, filter: model.filter, limits: model.limits, search: query, days: days)
        // Only what the filters read may ask for a new list.
        if !query.isEmpty { key.words = model.words.version }
        if case .tag = model.filter { _ = model.tags.value; key.tags = model.tags.version }
        if model.limits.status != .all {
            var hasher = Hasher()
            for b in scope.bookings { hasher.combine(b.isDone) }
            key.done = hasher.finalize()
        }
        return memo(key) { filtered(scope, query, words, days: days) }
    }

    private func filtered(_ scope: Scope, _ query: String, _ words: [UUID: String], days: Bool) -> Shown {
        let family = if case .category(let id) = model.filter { model.ledger.tree.family(of: id) } else { Set<UUID>() }
        let range = model.limits.period.range(), isLimited = model.limits != BookingLimits()
        let list = zip(scope.bookings, scope.entries).filter { b, _ in
            if isLimited, !model.limits.allows(b, in: range) { return false }
            switch model.filter {
            case .all: break
            case .uncategorized: if b.categoryID != nil { return false }
            case .category: if !(b.categoryID.map(family.contains) ?? false) { return false }
            case .tag(let tag): if !Tags.split(b.tags).contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return false }
            }
            return query.isEmpty || (words[b.uid] ?? "").localizedStandardContains(query)
        }
        // The list is sorted by date, so each month and each day is one run.
        var months: [Shown.Month] = [], run: [Shown.Line] = [], sum = 0, total = 0
        var month: DateInterval?, day: DateInterval?
        func close() {
            if let month, !run.isEmpty { months.append(.init(id: month.start, lines: run, sum: sum)) }
            (run, sum) = ([], 0)
        }
        for (b, entry) in list {
            if !(month.map { $0.start <= entry.date && entry.date < $0.end } ?? false) {
                close()
                (month, day) = (Day.calendar.dateInterval(of: .month, for: entry.date), nil)
            }
            if !(day.map { $0.start <= entry.date && entry.date < $0.end } ?? false) {
                day = Day.calendar.dateInterval(of: .day, for: entry.date)
                if days, let day { run.append(.init(id: Self.barID(day.start), booking: nil, day: day.start)) }
            }
            run.append(.init(id: b.uid, booking: b, day: day?.start ?? entry.date))
            sum += entry.cents
            total += entry.cents
        }
        close()
        return Shown(bookings: list.map(\.0), entries: list.map(\.1), months: months, sum: total)
    }

    /// The same id for a day each time, so the list keeps its place.
    private static func barID(_ day: Date) -> UUID {
        let n = UInt64(bitPattern: Int64(day.timeIntervalSinceReferenceDate)), b = { (i: UInt64) in UInt8(truncatingIfNeeded: n >> (8 * i)) }
        return UUID(uuid: (0xDA, 0x1B, 0xA2, 0, 0, 0, 0, 0, b(7), b(6), b(5), b(4), b(3), b(2), b(1), b(0)))
    }

    private func subtitle(_ shown: Shown, _ account: Account?, _ ledger: Ledger) -> String {
        let count = shown.bookings.count == 1 ? loc("1 Umsatz") : loc("\(shown.bookings.count) Umsätze")
        if let account {
            let balance = ledger.balance(of: account)
            let free = account.kind == AccountKind.card.rawValue && account.limitCents > 0 ? loc(" · \(Money.format(account.limitCents + min(0, balance))) verfügbar") : ""
            return "\(Money.format(balance))\(free) · \(count)"
        }
        return loc("\(count) · Summe \(Money.format(shown.sum))")
    }

    /// Prints what the list shows, with the same filter and search.
    private func printOut(_ list: [Booking], note: String? = nil) {
        let ledger = model.ledger, names = Dictionary(accounts.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let account = accounts.first { $0.uid == model.accountID }
        BookingPrint(title: loc("Umsätze: \(title(account, ledger))"), note: note ?? printNote(ledger), rows: list.map {
            .init(date: $0.date, name: $0.title, purpose: $0.payee.isEmpty ? "" : $0.purpose, category: $0.categoryID.map(ledger.tree.path) ?? loc("Ohne Kategorie"),
                  account: names[$0.accountID] ?? "", cents: $0.cents)
        }).run()
    }

    /// Says on paper that something was left out.
    private func printNote(_ ledger: Ledger) -> String {
        var parts: [String] = []
        switch model.filter {
        case .all: break
        case .uncategorized: parts.append(loc("ohne Kategorie"))
        case .category(let id): parts.append(ledger.tree.path(of: id))
        case .tag(let tag): parts.append("#\(tag)")
        }
        if model.limits != BookingLimits() { parts.append(loc("eingeschränkt nach Zeitraum, Status oder Betrag")) }
        let query = model.search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { parts.append(loc("Suche „\(query)“")) }
        return parts.isEmpty ? "" : loc("Gefiltert: ") + parts.joined(separator: ", ")
    }

    private func printIfAsked(_ visible: [Booking]) {
        guard model.wantsPrint else { return }
        model.wantsPrint = false
        if !visible.isEmpty { printOut(visible) }
    }

    @ViewBuilder
    private func actions(_ ids: Set<UUID>) -> some View {
        let open = bookings.contains { ids.contains($0.uid) && !$0.isDone }
        Button(open ? "Als erledigt markieren" : "Als unerledigt markieren", systemImage: open ? "checkmark.circle" : "circle") {
            model.setDone(ids, open)
        }
        Menu("Kategorie", systemImage: "tag") {
            CategoryChoices(categories: categories, tree: CategoryTree(categories)) { model.setCategory(ids, $0, undo: undo) }
            Divider()
            let own = Set(bookings.filter { ids.contains($0.uid) }.compactMap(\.categoryID))
            if own.count == 1, let one = categories.first(where: { own.contains($0.uid) }) {
                Button("„\(one.name)“ von allen Umsätzen entfernen …") { model.clearing = .one(one.uid) }
            }
            Button("Alle Kategorien von allen Umsätzen entfernen …") { model.clearing = .all }
        }
        Menu("Tags", systemImage: "number") {
            let texts = bookings.filter { ids.contains($0.uid) }.map(\.tags)
            ForEach(model.tags.value, id: \.self) { tag in
                // On when all of them have it. A click then takes it away.
                Toggle(tag, isOn: .init(get: { texts.allSatisfy { Tags.has(tag, in: $0) } }, set: { model.setTag(tag, $0, for: ids, undo: undo) }))
            }
            if !model.tags.value.isEmpty { Divider() }
            Button("Neuer Tag …") { newTag = ""; tagging = ids }
            if texts.contains(where: { !$0.isEmpty }) {
                Button("Alle Tags entfernen") { model.setTags(Dictionary(ids.map { ($0, "") }, uniquingKeysWith: { a, _ in a }), undo: undo) }
            }
        }
        Button(ids.count == 1 ? "Umsatz drucken …" : "Auswahl drucken …", systemImage: "printer") { printOut(bookings.filter { ids.contains($0.uid) }, note: loc("Auswahl")) }
        if ids.count == 1, bookings.contains(where: { ids.contains($0.uid) && $0.cents < 0 }) { Button("Als Vertrag anlegen …", systemImage: "signature") { model.sheet = .contract(nil, from: ids.first) } }
        if ids.count == 1 { Button("Regel erstellen …", systemImage: "wand.and.stars") { model.sheet = .rule(nil, from: ids.first) } }
        if ids.count == 1, let one = bookings.first(where: { ids.contains($0.uid) }), let iban = one.payeeIBAN {
            Button("Empfänger speichern", systemImage: "star") { model.attempt { try model.desk.savePayee(one.title, iban) } }.disabled(model.desk.savedPayee(iban) != nil)
            Button("Überweisen …", systemImage: BankSymbol.pay) { model.pay(.init(PaymentTemplate(payee: one.title, iban: iban))) }
        }
        Divider()
        Button("Löschen", systemImage: "trash", role: .destructive) { model.delete(ids, undo: undo) }
    }
}

/// The categories as menu items, subcategories one level deeper.
struct CategoryChoices: View {
    let categories: [SpendCategory]
    let tree: CategoryTree
    let choose: (UUID?) -> Void

    var body: some View {
        let byID = Dictionary(categories.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        Button("Ohne Kategorie") { choose(nil) }
        Divider()
        ForEach(tree.roots, id: \.self) { id in
            let children = tree.children(of: id), name = byID[id]?.name ?? "", symbol = byID[id]?.symbol ?? "tag"
            if children.isEmpty {
                Button(name, systemImage: symbol) { choose(id) }
            } else {
                Menu(name, systemImage: symbol) {
                    Button("Nur \(name)") { choose(id) }
                    Divider()
                    ForEach(children, id: \.self) { child in Button(byID[child]?.name ?? "") { choose(child) } }
                }
            }
        }
    }
}

/// The day and the ribbon of the category on the left, the amount on the right. The name takes what is left.
struct BookingColumns {
    let day: CGFloat, amount: CGFloat
    /// A phone: the amount takes only the room it needs.
    let isTight: Bool

    init(width: CGFloat) {
        isTight = width < Space.text(400)
        (day, amount) = (Space.text(isTight ? 80 : 108), Space.text(120))
    }
}

extension AppModel {
    /// Gives stored bookings what the bank says beside name and amount. The caller saves.
    func fillDetails(of account: UUID, from list: [ImportedBooking]) {
        for (booking, new) in missingDetails(of: account, in: list) { booking.details = new }
    }

    func missingDetails(of account: UUID, in list: [ImportedBooking]) -> [(Booking, BookingDetails)] {
        guard list.contains(where: { !$0.details.isEmpty }) else { return [] }
        let stored = ((try? context.fetch(FetchDescriptor<Booking>(predicate: #Predicate { $0.accountID == account }))) ?? []).filter { !$0.isFunding }
        let found = BookingDetails.matches(list, stored.map { ($0.uid, $0.importKey, $0.date, $0.cents) })
        return stored.compactMap { booking in booking.details.isEmpty ? found[booking.uid].map { (booking, $0) } : nil }
    }
}

/// Kind, account, and bank of the other side, as pairs of name and text. The value day stands next to the booking day.
enum BankWords {
    static func pairs(_ booking: Booking) -> [(name: String, text: String)] {
        let account = booking.otherAccount, bic = booking.otherBIC
        let name = BankList.code(iban: account).flatMap { code in BankBook.shared.names[code] } ?? ""
        return [(loc("Umsatzart"), booking.bankKind == booking.purpose ? "" : booking.bankKind),
                (loc("Konto"), IBAN.isValid(account) ? IBAN.format(account) : account), (loc("Bank"), [bic, name].filter { !$0.isEmpty }.joined(separator: " / "))].filter { !$0.1.isEmpty }
    }
}

extension Booking {
    /// Where money for the other side could go.
    var payeeIBAN: String? { !payee.isEmpty && IBAN.isValid(otherAccount) ? otherAccount : nil }
}

/// These words under a booking in the list.
private struct BankLines: View {
    let booking: Booking
    var body: some View {
        let pairs = BankWords.pairs(booking)
        if !pairs.isEmpty {
            pairs.reduce(Text("")) { line, pair in Text("\(line)\(Text("\(pair.name):").fontWeight(.semibold)) \(pair.text)    ") }
                .font(.app(.callout)).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The name of a month and where the money stands at its end. Below: what came from the month before, and the month's own result.
private struct MonthHeader: View {
    @Environment(\.isNarrow) private var narrow
    let month: Date, sum: Int
    /// nil while something is filtered: then there is only the sum.
    let carry: MonthCarry?
    let account: Account?

    var body: some View {
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                Text(month.formatted(.dateTime.month(.wide).year().locale(german)))
                Spacer(minLength: Space.sm)
                if let carry {
                    Text("Stand").font(.app(.callout)).foregroundStyle(.secondary)
                    Amount(cents: carry.after)
                } else { Amount(cents: sum, signed: true) }
            }
            .font(.app(.body).weight(.semibold))
            if let carry {
                HStack(spacing: Space.sm) {
                    Text(source(carry.before)).foregroundStyle(.secondary)
                    Amount(cents: carry.before)
                    Spacer(minLength: Space.sm)
                    Text(narrow ? "Monat" : "In diesem Monat").foregroundStyle(.secondary)
                    Amount(cents: carry.sum, signed: true)
                }
                .font(.app(.callout)).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .help(carry == nil ? "Summe der gezeigten Umsätze" : "Stand am Ende des Monats: Übertrag aus dem Monat davor plus Eingänge, minus Ausgänge")
    }

    /// "Dispo" only where a bank lends money on the account itself.
    private func source(_ cents: Int) -> String {
        let before = Day.calendar.date(byAdding: .month, value: -1, to: month) ?? month
        let name = before.formatted(.dateTime.month(narrow ? .abbreviated : .wide).locale(german))
        let word = cents < 0 && account?.kind == AccountKind.giro.rawValue ? loc("Dispo") : cents < 0 && account?.kind == AccountKind.card.rawValue ? loc("Offen") : loc("Übertrag")
        return loc("\(word) aus \(name)")
    }
}

/// Divides the days while the balance of each day is shown: the day on the left, the balance at its end on the right.
private struct DayBar: View {
    let day: Date
    let balance: Int?

    var body: some View {
        HStack(spacing: Space.sm) {
            Text(name).fontWeight(.semibold)
            Spacer(minLength: Space.sm)
            if let balance {
                Text("Tagessaldo").foregroundStyle(.secondary)
                Amount(cents: balance).fontWeight(.semibold)
            }
        }
        .font(.app(.callout)).lineLimit(1)
        .padding(.horizontal, Space.sm)
        .frame(maxWidth: .infinity, minHeight: 24)
        .background(Palette.accent.opacity(0.12), in: .rect(cornerRadius: 8, style: .continuous))
        .padding(.top, Space.sm)
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        let date = day.formatted(.dateTime.day().month(.wide).locale(german)), calendar = Day.calendar
        let word = calendar.isDateInToday(day) ? loc("Heute") : calendar.isDateInYesterday(day) ? loc("Gestern") : day.formatted(.dateTime.weekday(.wide).locale(german))
        return "\(word), \(date)"
    }
}

/// The category as a ribbon with a cut end, after a picture of the user.
struct CategoryRibbon: View {
    let category: SpendCategory
    let width: CGFloat

    var body: some View {
        Text(category.name.uppercased()).font(.app(.caption).weight(.bold)).lineLimit(1).truncationMode(.tail)
            // White on every color, so the color is a little deeper than elsewhere.
            .foregroundStyle(.white)
            .padding(.leading, Space.xs).padding(.trailing, Space.md)
            .frame(width: width, height: 16, alignment: .leading)
            .background(CategoryColor.color(category.colorSlot).mix(with: .black, by: 0.28), in: RibbonShape())
            .help(category.name)
            .accessibilityLabel("Kategorie: \(category.name)")
    }
}

private struct RibbonShape: Shape {
    nonisolated func path(in box: CGRect) -> Path {
        Path { p in
            p.addLines([CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX - box.height / 2, y: box.midY),
                        CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)])
            p.closeSubpath()
        }
    }
}

/// Stands under the selected booking, or under all of them when the person wants that. Reads the selection
/// here, so a click draws only these lines again and not the whole list.
private struct BankPart: View {
    @Environment(AppModel.self) private var model
    let booking: Booking
    let always: Bool
    var body: some View { if always || model.selection.contains(booking.uid) { BankLines(booking: booking) } }
}

/// One booking in the list, in the look the user chose: day and ribbon, name above purpose, amount, and a box to tick.
private struct BookingLine: View {
    @Environment(AppModel.self) private var model
    let booking: Booking
    let category: SpendCategory?
    let account: Account?
    let columns: BookingColumns
    let showsCategory: Bool
    let showsTags: Bool
    let showsBank: Bool
    let showsValueDay: Bool

    var body: some View {
        HStack(alignment: .top, spacing: columns.isTight ? Space.sm : Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(Day.text(booking.date)).font(.app(columns.isTight ? .callout : .body)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: columns.isTight ? .leading : .center)
                if showsValueDay, let day = booking.valueDay {
                    Text("Wert \(Day.text(day))").font(.app(columns.isTight ? .caption : .callout)).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: columns.isTight ? .leading : .center)
                        .help("Wertstellungsdatum \(Day.text(day)): Ab diesem Tag zählt der Betrag bei der Bank")
                        .accessibilityLabel("Wertstellungsdatum \(Day.text(day))")
                }
                if showsCategory, let category { CategoryRibbon(category: category, width: columns.day) }
            }
            .frame(width: columns.day)
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    PayeeLogo(booking.payee, booking.purpose, size: 20) { if let provider = account?.bankProvider { BankTile(provider: provider).help(account?.name ?? "") } }
                    Text(booking.title).font(.app(.body).weight(.bold)).lineLimit(1)
                }
                if !below.isEmpty { Text(below).font(.app(columns.isTight ? .callout : .body)).foregroundStyle(.secondary).lineLimit(1).help(below) }
                if columns.isTight, showsTags, !tagNames.isEmpty { tagLabels }
                if !columns.isTight { BankPart(booking: booking, always: showsBank) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.md) {
                if showsTags, !columns.isTight, !tagNames.isEmpty { tagLabels }
                Amount(cents: booking.cents, isBare: true).font(.app(columns.isTight ? .title3 : .title2))
                    .frame(width: columns.isTight ? nil : columns.amount, alignment: .trailing)
                    .fixedSize(horizontal: columns.isTight, vertical: false)
                box
            }
            .frame(minHeight: 36)
        }
        .padding(.vertical, Space.sm)
        .contentShape(.rect)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// Filled while there is something to do, with a tick when it is done.
    private var box: some View {
        Button { model.setDone([booking.uid], !booking.isDone) } label: {
            Image(systemName: booking.isDone ? "checkmark.square" : "square.fill").font(.app(.body))
                .foregroundStyle(booking.isDone ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .contentShape(.rect.inset(by: -Space.sm))
        }
        .buttonStyle(.plain)
        .help(booking.isDone ? "Erledigt. Ein Klick macht den Umsatz wieder offen" : "Offen. Ein Klick hakt den Umsatz ab")
        .accessibilityLabel(booking.isDone ? "Erledigt" : "Offen")
    }

    private var tagNames: [String] { Tags.split(booking.tags).map { "#\($0)" } }

    /// The first ones, and how many more.
    private var tagLabels: some View {
        HStack(spacing: Space.xs) {
            ForEach(tagNames.prefix(columns.isTight ? 1 : 2), id: \.self) { tag in
                Text(tag).lineLimit(1).foregroundStyle(Color.primary).padding(.horizontal, Space.sm).padding(.vertical, columns.isTight ? 0 : Space.xs).background(Palette.accent.opacity(0.32), in: .capsule)
            }
            let more = tagNames.count - (columns.isTight ? 1 : 2)
            if more > 0 { Text("+\(more)").foregroundStyle(.secondary) }
        }
        .font(.app(.callout)).fixedSize()
        .help(tagNames.joined(separator: " "))
        .accessibilityElement(children: .ignore).accessibilityLabel("Tags: \(tagNames.joined(separator: ", "))")
    }

    /// The purpose, after the account when several are shown.
    private var below: String {
        [account?.name ?? "", booking.payee.isEmpty ? "" : booking.purpose].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct BookingRow: View {
    let booking: Booking
    let category: SpendCategory?
    var showsDate = false

    var body: some View {
        HStack(spacing: Space.md) {
            PayeeLogo(booking.payee, booking.purpose) { CategoryTile(category: category) }
            VStack(alignment: .leading, spacing: 0) {
                Text(booking.title).fontWeight(.medium).lineLimit(1)
                Text(detail).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Space.sm)
            if !booking.isDone && !showsDate {
                Image(systemName: "circle.fill").font(.app(.caption)).foregroundStyle(.tint)
                    .imageScale(.small)
                    .help("Unerledigt")
                    .accessibilityLabel("Unerledigt")
            }
            Amount(cents: booking.cents, signed: true).fontWeight(.medium)
        }
        .padding(.vertical, Space.xs)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let parts = [showsDate ? Day.text(booking.date) : "", category?.name ?? loc("Ohne Kategorie"), Tags.split(booking.tags).map { "#\($0)" }.joined(separator: " "), showsDate ? "" : booking.purpose]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct BookingInspector: View {
    @Environment(AppModel.self) private var model
    let booking: Booking?
    let count: Int
    let categories: [SpendCategory]
    let accounts: [Account]

    var body: some View {
        if let booking {
            @Bindable var booking = booking
            Form {
                Section {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Amount(cents: booking.cents, signed: true).font(.app(.title).weight(.semibold))
                        HStack(spacing: Space.sm) { PayeeLogo(booking.payee, booking.purpose, size: 24) { EmptyView() }; Text(booking.title).font(.app(.headline)) }
                        if !booking.purpose.isEmpty {
                            Text(booking.purpose).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                Section {
                    LabeledContent("Buchungstag", value: Day.text(booking.date))
                    if let day = booking.valueDay { LabeledContent("Wertstellungsdatum", value: Day.text(day)) }
                    LabeledContent("Konto", value: accounts.first { $0.uid == booking.accountID }?.name ?? "–")
                    Picker("Kategorie", selection: $booking.categoryID) {
                        Text("Keine").tag(UUID?.none)
                        CategoryOptions(categories: categories)
                    }
                    Toggle("Erledigt", isOn: $booking.isDone)
                }
                let pairs = BankWords.pairs(booking)
                if !pairs.isEmpty {
                    Section("Angaben der Bank") {
                        ForEach(pairs, id: \.name) { pair in LabeledContent(pair.name) { Text(pair.text).textSelection(.enabled).multilineTextAlignment(.trailing) } }
                        if let iban = booking.payeeIBAN {
                            let isSaved = model.desk.savedPayee(iban) != nil
                            Button(isSaved ? "Empfänger ist gespeichert" : "Empfänger speichern", systemImage: isSaved ? "star.fill" : "star") { model.attempt { try model.desk.savePayee(booking.title, iban) } }.disabled(isSaved)
                        }
                    }
                }
                Section {
                    Field(loc("Tags"), text: $booking.tags, prompt: Text("z. B. Urlaub, Auto"))
                }
                Section("Notiz") {
                    TextField("Notiz", text: $booking.note, prompt: Text("Notiz hinzufügen"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(3...8)
                }
            }
            .formStyle(.grouped)
            .onChange(of: booking.categoryID) { model.saveSoon() }
            .onChange(of: booking.isDone) { model.saveSoon() }
            .onChange(of: booking.tags) { model.saveSoon() }
            .onChange(of: booking.note) { model.saveSoon() }
        } else {
            ContentUnavailableView(count > 1 ? "\(count) Umsätze ausgewählt" : "Kein Umsatz ausgewählt", systemImage: "text.page",
                                   description: Text(count > 1 ? "Mit einem Rechtsklick bearbeitest du alle zusammen." : "Wähle links einen Umsatz aus."))
        }
    }
}

#if os(iOS)
/// A tap opens the details. Swiping ticks a booking or deletes it.
private struct PhoneRow: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    /// nil for the bar above a day, which does nothing.
    let booking: Booking?
    let editing: Bool

    func body(content: Content) -> some View {
        content
            .onTapGesture {
                guard !editing, let booking else { return }
                model.selection = [booking.uid]
                model.showInspector = true
            }
            .allowsHitTesting(!editing)
            .swipeActions(edge: .leading) {
                if let booking {
                    Button(booking.isDone ? loc("Unerledigt") : loc("Erledigt"), systemImage: booking.isDone ? "circle" : "checkmark") { model.setDone([booking.uid], !booking.isDone) }
                        .tint(Palette.accent)
                }
            }
            .swipeActions(edge: .trailing) {
                if let booking { Button(loc("Löschen"), systemImage: "trash", role: .destructive) { model.delete([booking.uid], undo: undo) }.tint(.red) }
            }
    }
}
#endif

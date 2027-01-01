import FinanzVaultKit
import SwiftData
import SwiftUI

/// "When a booking looks like this, it belongs to that category."
@Model
final class Rule {
    var uid: UUID = UUID()
    /// Empty when the user gave none. Views show `title`.
    var name: String = ""
    /// The place in the list, smallest first. The first rule that fits decides.
    var rank: Int = 0
    var isActive: Bool = true
    /// nil after its category was deleted. The rule then rests.
    var categoryID: UUID?
    var needsAll: Bool = true
    /// `BookingRule.write`
    var conditions: String = "[]"

    init(rank: Int, category: UUID?, needsAll: Bool = true, conditions: [BookingRule.Condition]) {
        (self.rank, categoryID, self.needsAll, self.conditions) = (rank, category, needsAll, BookingRule.write(conditions))
    }

    convenience init(_ r: Archive.RuleRecord) {
        self.init(rank: r.rank, category: r.categoryID, needsAll: r.needsAll, conditions: [])
        (uid, name, isActive, conditions) = (r.uid, r.name ?? "", r.isActive, r.conditions)
    }

    /// The name, or one made from the conditions or the category.
    func title(_ categories: [SpendCategory]) -> String {
        name.isEmpty ? Self.suggestion(BookingRule.read(conditions), category: categories.first { $0.uid == categoryID }?.name) : name
    }

    static func suggestion(_ conditions: [BookingRule.Condition], category: String?) -> String {
        let words = conditions.first { [.text, .name, .purpose].contains($0.field) && $0.test != .lacks && $0.isComplete }?.text
        return words ?? category ?? loc("Regel")
    }

    /// Ready to use, nil when it rests.
    var logic: BookingRule? {
        guard isActive, let categoryID else { return nil }
        return BookingRule(category: categoryID, needsAll: needsAll, conditions: BookingRule.read(conditions))
    }
}

/// Decides the category of new bookings: first the rules, then the keywords of the categories.
struct Categorizer {
    let rules: [BookingRule], keywords: [CategoryRule]

    func ruled(_ booking: BookingRule.Subject) -> UUID? { BookingRule.category(for: booking, rules: rules) }

    func category(name: String, purpose: String, cents: Int, account: UUID) -> UUID? {
        ruled(.init(name: name, purpose: purpose, cents: cents, account: account)) ?? CategoryRule.match("\(name) \(purpose)", rules: keywords)
    }
}

extension Booking {
    var subject: BookingRule.Subject { .init(name: payee, purpose: purpose, cents: cents, account: accountID) }
}

extension AppModel {
    var sortedRules: [Rule] { fetch(Rule.self).sorted { ($0.rank, $0.uid.uuidString) < ($1.rank, $1.uid.uuidString) } }

    func categorizer() -> Categorizer {
        let known = Set(fetch(SpendCategory.self).map(\.uid))
        return Categorizer(rules: sortedRules.compactMap(\.logic).filter { known.contains($0.category) },
                           keywords: fetch(SpendCategory.self).map { CategoryRule(id: $0.uid, keywords: $0.keywords) })
    }

    /// Gives bookings their category and returns how many changed. `everything`
    /// also changes bookings that have one, but only where a rule fits.
    @discardableResult
    func applyRules(everything: Bool = false, undo: UndoManager? = nil) -> Int {
        let sorter = categorizer()
        var new: [UUID: UUID?] = [:]
        for b in fetch(Booking.self) where everything || b.categoryID == nil {
            let found = b.categoryID == nil ? sorter.category(name: b.payee, purpose: b.purpose, cents: b.cents, account: b.accountID) : sorter.ruled(b.subject)
            if let found, found != b.categoryID { new.updateValue(found, forKey: b.uid) }
        }
        setCategories(new, undo: undo)
        return new.count
    }

    /// Creates or changes a rule. `sorting` also gives bookings without a category this one.
    @discardableResult
    func saveRule(_ id: UUID?, name: String = "", category: UUID, needsAll: Bool, conditions: [BookingRule.Condition], sorting: Bool) -> Int {
        let rule = fetch(Rule.self).first { $0.uid == id } ?? {
            let new = Rule(rank: (fetch(Rule.self).map(\.rank).max() ?? -1) + 1, category: category, conditions: [])
            context.insert(new)
            return new
        }()
        (rule.name, rule.categoryID, rule.needsAll, rule.conditions) = (name, category, needsAll, BookingRule.write(conditions))
        save()
        guard sorting, let logic = rule.logic else { return 0 }
        let sorter = categorizer()
        // A rule further up may want the booking for itself.
        let ids = fetch(Booking.self).filter { b in b.categoryID == nil && logic.fits(b.subject) && sorter.ruled(b.subject) == category }.map(\.uid)
        setCategory(Set(ids), category)
        return ids.count
    }

    func setActive(_ rule: Rule, _ active: Bool) {
        rule.isActive = active
        save()
    }

    /// The same rule once more, right below, to change only what differs.
    @discardableResult
    func duplicateRule(_ id: UUID) -> UUID? {
        var list = sortedRules
        guard let i = list.firstIndex(where: { $0.uid == id }) else { return nil }
        let old = list[i], new = Rule(rank: 0, category: old.categoryID, needsAll: old.needsAll, conditions: [])
        (new.name, new.conditions, new.isActive) = (loc("\(old.title(fetch(SpendCategory.self))) Kopie"), old.conditions, old.isActive)
        context.insert(new)
        list.insert(new, at: i + 1)
        for (rank, rule) in list.enumerated() where rule.rank != rank { rule.rank = rank }
        save()
        return new.uid
    }

    func deleteRule(_ id: UUID) {
        for rule in fetch(Rule.self) where rule.uid == id { context.delete(rule) }
        save()
    }

    func moveRules(from: IndexSet, to: Int) {
        var list = sortedRules
        list.move(fromOffsets: from, toOffset: to)
        for (i, rule) in list.enumerated() where rule.rank != i { rule.rank = i }
        save()
    }

    /// One step up (-1) or down (1).
    func moveRule(_ id: UUID, by step: Int) {
        let list = sortedRules
        guard let i = list.firstIndex(where: { $0.uid == id }), list.indices.contains(i + step) else { return }
        moveRules(from: [i], to: step > 0 ? i + 2 : i - 1)
    }
}

// MARK: Words

extension BookingRule.Condition.Field {
    var title: String {
        switch self {
        case .text: loc("Name oder Zweck")
        case .name: "Name"
        case .purpose: loc("Verwendungszweck")
        case .amount: loc("Betrag")
        case .direction: loc("Art")
        case .account: loc("Konto")
        }
    }
}

extension BookingRule.Condition.Test {
    var title: String {
        switch self {
        case .contains: loc("enthält")
        case .lacks: loc("enthält nicht")
        case .equals: loc("ist genau")
        case .begins: loc("beginnt mit")
        case .ends: loc("endet mit")
        case .above: loc("über")
        case .below: loc("unter")
        case .exactly: loc("genau")
        case .between: loc("zwischen")
        case .expense: loc("Ausgabe")
        case .income: loc("Einnahme")
        case .is: loc("ist")
        case .isNot: loc("ist nicht")
        }
    }
}

extension BookingRule.Condition {
    /// "Name enthält „Rewe, Edeka“"
    func sentence(_ accounts: [Account]) -> String {
        switch field {
        case .text, .name, .purpose: "\(field.title) \(test.title) „\(text)“"
        case .amount: test == .between ? loc("Betrag zwischen \(Money.format(low)) und \(Money.format(high))") : loc("Betrag \(test.title) \(Money.format(low))")
        case .direction: test.title
        case .account: loc("Konto \(test.title) \(accounts.first { $0.uid == account }.map { "„\($0.name)“" } ?? loc("gelöscht"))")
        }
    }
}

// MARK: The page

struct RulesPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(\.undoManager) private var undo
    @Environment(AppModel.self) private var model
    @Query private var stored: [Rule]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var asks = false
    /// How many bookings each rule decides.
    @State private var hits: [UUID: Int] = [:]

    var body: some View {
        let rules = stored.sorted { ($0.rank, $0.uid.uuidString) < ($1.rank, $1.uid.uuidString) }
        Group {
            if rules.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Regeln", systemImage: "wand.and.stars")
                } description: {
                    Text("Eine Regel ordnet Umsätze von selbst einer Kategorie zu, zum Beispiel: Name enthält „Rewe“ und Betrag unter 50 €. Sie gilt für jeden neuen Umsatz.")
                } actions: {
                    Button("Regel anlegen") { model.sheet = .rule(nil, from: nil) }.buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    Section {
                        ForEach(rules) { row($0, rules) }
                            .onMove { model.moveRules(from: $0, to: $1) }
                    } footer: {
                        Text("Die Regeln werden von oben nach unten geprüft, die erste passende gewinnt. Passt keine, entscheiden die Stichwörter deiner Kategorien. Umsätze, die schon eine Kategorie haben, ändern sich nicht von selbst.")
                            .font(Font.app(.callout).weight(.regular)).foregroundStyle(.secondary).padding(.vertical, Space.sm)
                    }
                }
                .font(.app(.body))
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .background { AuroraBackground() }
                #endif
            }
        }
        .navigationTitle("Regeln")
        .navigationSubtitle("Ordnen neue Umsätze von selbst zu")
        .toolbar {
            ToolbarItem {
                Menu("Anwenden", systemImage: "wand.and.stars") {
                    Button("Auf Umsätze ohne Kategorie") { report(model.applyRules(undo: undo)) }
                    Button("Auf alle Umsätze …") { asks = true }
                }
                .help("Regeln auf vorhandene Umsätze anwenden")
            }
            ToolbarItem {
                Button("Neue Regel", systemImage: "plus") { model.sheet = .rule(nil, from: nil) }.help("Regel anlegen (⌥⌘E)")
            }
        }
        .confirmationDialog("Regeln auf alle Umsätze anwenden?", isPresented: $asks, titleVisibility: .visible) {
            Button("Anwenden") { report(model.applyRules(everything: true, undo: undo)) }
        } message: {
            Text("Das ändert auch Umsätze, denen du von Hand eine andere Kategorie gegeben hast, wenn eine Regel auf sie passt.")
        }
        .task(id: state(rules)) { count(rules) }
    }

    private func report(_ n: Int) {
        model.message = n == 0 ? loc("Es gibt nichts zu ändern.") : n == 1 ? loc("1 Umsatz wurde zugeordnet.") : loc("\(n) Umsätze wurden zugeordnet.")
    }

    private func duplicate(_ id: UUID) {
        if let new = model.duplicateRule(id) { model.sheet = .rule(new, from: nil) }
    }

    /// Changes when the numbers could.
    private func state(_ rules: [Rule]) -> Int {
        var hasher = Hasher()
        hasher.combine(bookings.count)
        for r in rules { hasher.combine(r.uid); hasher.combine(r.isActive); hasher.combine(r.categoryID); hasher.combine(r.needsAll); hasher.combine(r.conditions) }
        return hasher.finalize()
    }

    private func count(_ rules: [Rule]) {
        let ready = rules.compactMap { r in r.logic.map { (r.uid, $0) } }
        var new: [UUID: Int] = [:]
        for booking in bookings {
            let subject = booking.subject
            if let first = ready.first(where: { $0.1.fits(subject) }) { new[first.0, default: 0] += 1 }
        }
        hits = new
    }

    private func row(_ rule: Rule, _ rules: [Rule]) -> some View {
        let conditions = BookingRule.read(rule.conditions), category = categories.first { $0.uid == rule.categoryID }
        let sleeps = !rule.isActive || category == nil
        return HStack(spacing: Space.md) {
            Toggle("Aktiv", isOn: .init(get: { rule.isActive }, set: { model.setActive(rule, $0) }))
                .labelsHidden().controlSize(.small)
                #if os(macOS)
                .toggleStyle(.switch)
                #endif
                .help(rule.isActive ? "Regel ausschalten" : "Regel einschalten")
            Button { model.sheet = .rule(rule.uid, from: nil) } label: {
                Flex(spacing: Space.md, lines: Space.xs) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(rule.title(categories)).font(.app(.headline)).lineLimit(1)
                        Text(conditions.map { $0.sentence(accounts) }.joined(separator: rule.needsAll ? loc(" und ") : loc(" oder ")))
                            .font(.app(.callout)).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: Space.sm) {
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("Kategorie")
                        if let category {
                            Label(narrow ? category.name : CategoryTree(categories).path(of: category.uid), systemImage: category.symbol).labelStyle(.titleAndIcon).lineLimit(1)
                                .foregroundStyle(CategoryColor.color(category.colorSlot))
                        } else {
                            Text("Kategorie fehlt").foregroundStyle(Tone.warning)
                        }
                        if narrow { Spacer(minLength: 0) }
                        Text(sleeps ? "ruht" : hits[rule.uid].map { $0 == 1 ? "1 Umsatz" : "\($0) Umsätze" } ?? "0 Umsätze")
                            .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                            .frame(width: narrow ? nil : Space.text(104), alignment: .trailing)
                    }
                    .fixedSize(horizontal: !narrow, vertical: false)
                }
                .opacity(sleeps ? 0.6 : 1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Regel bearbeiten")
            Button("Regel duplizieren", systemImage: "plus.square.on.square") { duplicate(rule.uid) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help("Regel duplizieren")
        }
        .padding(.vertical, Space.sm)
        .listRowBackground(Color.clear)
        .contextMenu {
            Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .rule(rule.uid, from: nil) }
            Button("Duplizieren", systemImage: "plus.square.on.square") { duplicate(rule.uid) }
            Button("Nach oben", systemImage: "arrow.up") { model.moveRule(rule.uid, by: -1) }.disabled(rule.uid == rules.first?.uid)
            Button("Nach unten", systemImage: "arrow.down") { model.moveRule(rule.uid, by: 1) }.disabled(rule.uid == rules.last?.uid)
            Divider()
            Button("Löschen", systemImage: "trash", role: .destructive) { model.deleteRule(rule.uid) }
        }
    }
}

// MARK: The window

struct RuleSheet: View {
    /// A condition while it is typed.
    private struct Line: Identifiable {
        let id = UUID()
        var condition = BookingRule.Condition()
        var low = "", high = ""

        init(_ c: BookingRule.Condition = .init()) {
            condition = c
            low = c.low > 0 ? Money.plain(c.low) : ""
            high = c.high > 0 ? Money.plain(c.high) : ""
        }

        /// Only what the chosen kind needs, so old entries leave no trace.
        var clean: BookingRule.Condition {
            let c = condition
            return switch c.field {
            case .text, .name, .purpose: .init(field: c.field, test: c.test, text: c.text.trimmingCharacters(in: .whitespaces))
            case .amount: .init(field: .amount, test: c.test, low: max(0, Money.parse(low) ?? 0), high: c.test == .between ? max(0, Money.parse(high) ?? 0) : 0)
            case .direction: .init(field: .direction, test: c.test)
            case .account: .init(field: .account, test: c.test, account: c.account)
            }
        }
    }

    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Query private var categories: [SpendCategory]
    let id: UUID?
    /// The booking the rule was started from.
    let from: UUID?
    @State private var name = ""
    @State private var lines = [Line()]
    @State private var needsAll = true
    @State private var category: UUID?
    @State private var sorting = true
    /// Prepared once, so typing stays quick.
    @State private var all: [(booking: Booking, subject: BookingRule.Subject)] = []

    var body: some View {
        let conditions = lines.map(\.clean), ready = !conditions.isEmpty && conditions.allSatisfy(\.isComplete)
        let logic = BookingRule(category: category ?? UUID(), needsAll: needsAll, conditions: conditions)
        let found = ready ? all.filter { logic.fits($0.subject) }.map(\.booking) : []
        FormSheet(title: id == nil ? loc("Neue Regel") : loc("Regel bearbeiten"), confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: ready && category != nil, action: save, width: 600) {
            Section {
                Field("Name", text: $name, prompt: Text(Rule.suggestion(conditions, category: categories.first { $0.uid == category }?.name)))
            }
            Section {
                Picker("Es gilt", selection: $needsAll) {
                    Text("Alle Bedingungen").tag(true)
                    Text("Eine Bedingung genügt").tag(false)
                }
                ForEach(lines) { editor($lines.item($0)) }
                Button("Bedingung hinzufügen", systemImage: "plus") { lines.append(Line()) }
            } header: { Text("Wenn") } footer: {
                Text("Mehrere Wörter trennst du mit Komma, eines davon genügt. Groß- und Kleinschreibung ist egal, Beträge gibst du ohne Vorzeichen ein.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Dann") {
                Picker("Kategorie", selection: $category) {
                    Text("Kategorie wählen").tag(UUID?.none)
                    Divider()
                    CategoryOptions(categories: categories)
                }
                Toggle("Auch vorhandene Umsätze ohne Kategorie zuordnen", isOn: $sorting)
            }
            Section(!ready ? "Treffer" : found.count == 1 ? "1 Treffer" : "\(found.count) Treffer") {
                if !ready { Text("Fülle alle Bedingungen aus, dann siehst du hier passende Umsätze.").foregroundStyle(.secondary) }
                else if found.isEmpty { Text("Bisher passt kein Umsatz.").foregroundStyle(.secondary) }
                ForEach(found.prefix(4)) { booking in
                    LabeledContent { Amount(cents: booking.cents, signed: true) } label: {
                        Text(booking.title).lineLimit(1)
                        Text(Day.text(booking.date) + " · " + (categories.first { $0.uid == booking.categoryID }?.name ?? loc("Ohne Kategorie"))).lineLimit(1)
                    }
                }
            }
            if let id {
                Section { Button("Regel löschen", systemImage: "trash", role: .destructive) { model.deleteRule(id); dismiss() }.foregroundStyle(Tone.warning) }
            }
        }
        .onAppear(perform: load)
    }

    private func editor(_ line: Binding<Line>) -> some View {
        let field = Binding(get: { line.wrappedValue.condition.field }, set: { new in
            line.wrappedValue.condition.field = new
            let tests = BookingRule.Condition.tests(for: new)
            if !tests.contains(line.wrappedValue.condition.test) { line.wrappedValue.condition.test = tests[0] }
        })
        return HStack(spacing: Space.sm) {
            Flex(spacing: Space.sm, lines: Space.sm) {
                HStack(spacing: Space.sm) {
                    Picker("Feld", selection: field) { ForEach(BookingRule.Condition.Field.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Vergleich", selection: line.condition.test) { ForEach(BookingRule.Condition.tests(for: field.wrappedValue), id: \.self) { Text($0.title).tag($0) } }
                }
                .fixedSize()
                value(line).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Bedingung entfernen", systemImage: "minus.circle") { lines.removeAll { $0.id == line.wrappedValue.id } }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).disabled(lines.count == 1)
        }
        .labelsHidden()
    }

    @ViewBuilder
    private func value(_ line: Binding<Line>) -> some View {
        switch line.wrappedValue.condition.field {
        case .text, .name, .purpose:
            TextField("Text", text: line.condition.text, prompt: Text("z. B. Rewe, Edeka")).textFieldStyle(.roundedBorder)
        case .amount:
            HStack(spacing: Space.sm) {
                TextField("Betrag", text: line.low, prompt: Text("0,00")).textFieldStyle(.roundedBorder)
                if line.wrappedValue.condition.test == .between {
                    Text("und")
                    TextField("Betrag bis", text: line.high, prompt: Text("0,00")).textFieldStyle(.roundedBorder)
                }
                Text("€")
            }
        case .direction: Color.clear.frame(height: 1)
        case .account:
            Picker("Konto", selection: line.condition.account) {
                Text("Konto wählen").tag(UUID?.none)
                Divider()
                ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) }
            }
        }
    }

    private func load() {
        all = model.fetch(Booking.self).sorted { $0.date > $1.date }.map { ($0, $0.subject) }
        if let rule = model.fetch(Rule.self).first(where: { $0.uid == id }) {
            lines = BookingRule.read(rule.conditions).map { Line($0) }
            if lines.isEmpty { lines = [Line()] }
            (name, needsAll, category) = (rule.name, rule.needsAll, rule.categoryID)
        } else if let booking = model.fetch(Booking.self).first(where: { $0.uid == from }) {
            category = booking.categoryID
            lines = [Line(Self.start(booking))]
        }
    }

    /// The part of the name that will be there next time too.
    static func start(_ booking: Booking) -> BookingRule.Condition {
        let group = PayeeGroup.make([.init(id: booking.uid, payee: booking.payee, purpose: booking.purpose, category: nil)]).first
        if let word = group?.keyword { return .init(field: .text, test: .contains, text: word) }
        // A comma would split the name into several words.
        let name = booking.payee.isEmpty ? booking.purpose : booking.payee
        return .init(field: booking.payee.isEmpty ? .purpose : .name, test: name.contains(",") ? .equals : .contains, text: name)
    }

    private func save() {
        guard let category else { return }
        model.saveRule(id, name: name.trimmingCharacters(in: .whitespaces), category: category, needsAll: needsAll, conditions: lines.map(\.clean), sorting: sorting)
    }
}

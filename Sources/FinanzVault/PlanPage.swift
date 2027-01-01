import FinanzVaultKit
import SwiftData
import SwiftUI

struct MonthStepper: View {
    @Binding var month: Date
    var body: some View {
        HStack(spacing: Space.xs) {
            Button("Vorheriger Monat", systemImage: "chevron.left") { step(-1) }
            Text(month.formatted(.dateTime.month(.wide).year().locale(german)))
                .frame(width: Space.text(124))
                .monospacedDigit()
            Button("Nächster Monat", systemImage: "chevron.right") { step(1) }
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, Space.xs)
    }

    private func step(_ by: Int) { month = Day.calendar.date(byAdding: .month, value: by, to: month)! }
}

/// Fixed income and expenses of a month: what is free, what is paid, what
/// still comes. Loans join on their own.
struct PlanPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query(sort: \PlanPost.name) private var posts: [PlanPost]
    @Query(sort: \Loan.name) private var loans: [Loan]
    @Query private var extras: [LoanExtra]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @Query private var accounts: [Account]
    @State private var month = Analysis.startOfMonth(.now)
    @State private var open: Set<String> = []
    @State private var onlyOpen = false

    var body: some View {
        let plan = PlanMonth(month: month, posts: posts, loans: loans, extras: extras, bookings: bookings, ledger: model.ledger, loanStates: model.allLoanStates(loans, extras))
        Group {
            if posts.isEmpty && loans.isEmpty {
                ContentUnavailableView {
                    Label("Noch kein Plan", systemImage: "calendar")
                } description: {
                    Text("Trage feste Einnahmen und Ausgaben ein, um zu sehen, was im Monat übrig bleibt. Der Plan bucht nichts.")
                } actions: {
                    Button("Posten hinzufügen") { model.sheet = .post(nil) }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        summary(plan)
                        list(plan)
                    }
                    .padding(Space.margin)
                    .gridArea("plan")
                }
            }
        }
        .navigationTitle("Monatsplan")
        .navigationSubtitle("Der Plan bucht nichts")
        .toolbar {
            ToolbarItem { MonthStepper(month: $month) }
            ToolbarItem {
                Button("Neuer Posten", systemImage: "plus") { model.sheet = .post(nil) }.help("Planposten hinzufügen (⌥⌘P)")
            }
        }
        .onAppear {
            // Snapshots show a group with its posts.
            if ProcessInfo.processInfo.environment["APP_SNAPSHOT"] != nil { open = Set(plan.expenses.prefix(2).map(\.name)) }
        }
    }

    // MARK: What is free

    private func summary(_ plan: PlanMonth) -> some View {
        let free = plan.income - plan.expense, left = plan.expense - plan.paid
        return Card(title: "", name: "summary", area: "plan") {
            Flex(vertical: .bottom, spacing: Space.xxl) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Frei in diesem Monat").foregroundStyle(.secondary)
                    Amount(cents: free).font(.display(32))
                }
                if !narrow { Spacer(minLength: 0) }
                HStack(alignment: .bottom, spacing: narrow ? Space.lg : Space.xxl) {
                    LegendValue(title: loc("Einkommen"), cents: plan.income)
                    LegendValue(title: loc("Bezahlt"), cents: plan.paid, color: Self.paidColor, flow: .plain)
                    LegendValue(title: loc("Offen"), cents: left, color: Tone.expenseBar, flow: .out)
                }
                .font(narrow ? .app(.callout) : nil)
            }
            GeometryReader { proxy in
                let whole = Double(max(plan.income, plan.expense, 1)), room = max(0, proxy.size.width - 4)
                HStack(spacing: 2) {
                    if plan.paid > 0 { Rectangle().fill(Self.paidColor.gradient).frame(width: room * Double(plan.paid) / whole).help("Bezahlt: \(Money.format(plan.paid))") }
                    if left > 0 { Rectangle().fill(Tone.expenseBar.gradient).frame(width: room * Double(left) / whole).help("Offen: \(Money.format(left))") }
                    if free > 0 { Rectangle().fill(Tone.incomeBar.gradient).help("Frei: \(Money.format(free))") }
                }
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
            }
            .frame(height: 16)
            .accessibilityElement()
            .accessibilityLabel("Verteilung des Einkommens")
            .accessibilityValue("Bezahlt \(Money.format(plan.paid)), offen \(Money.format(left)), frei \(Money.format(free))")
        }
    }

    /// Done and out of the way, so it stays quiet.
    private static let paidColor = Color.secondary

    // MARK: The table

    private func list(_ plan: PlanMonth) -> some View {
        Card(title: "", name: "groups", area: "plan") {
            HStack {
                Text("Ausgaben").font(.app(.headline))
                Spacer()
                Picker("Anzeigen", selection: $onlyOpen) { Text("Alle").tag(false); Text("Noch offen").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            let shown = plan.expenses.filter { !onlyOpen || $0.paid < $0.cents }
            if shown.isEmpty {
                Text(plan.expenses.isEmpty ? "In diesem Monat ist nichts geplant." : "Alles bezahlt.").foregroundStyle(.secondary)
            } else {
                if !narrow {
                    columns { Text("Gruppe") } middle: {
                        // An upright iPad has no room for the bars.
                        ViewThatFits(in: .horizontal) { Text("Fortschritt").fixedSize(); Color.clear.frame(width: 0, height: 1) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } planned: { Text("Geplant") } paid: { Text("Bezahlt") } left: { Text("Offen") }
                        .font(.app(.callout)).foregroundStyle(.secondary)
                        .padding(.leading, Self.indent)
                }
                groups(shown)
                Divider()
                let sum = (cents: shown.reduce(0) { $0 + $1.cents }, paid: shown.reduce(0) { $0 + $1.paid })
                values(sum.cents, sum.paid) { Text(onlyOpen ? "Summe der offenen Gruppen" : "Summe").lineLimit(1) } middle: { Color.clear.frame(height: 1) }
                    .fontWeight(.semibold)
                    .padding(.leading, Self.indent)
                    .accessibilityElement(children: .combine)
            }
            let incomes = plan.incomes.filter { !onlyOpen || $0.paid < $0.cents }
            if !incomes.isEmpty {
                // Most plans have one group with this very name.
                if incomes.map(\.name) == [loc("Einnahmen")] { Color.clear.frame(height: Space.sm) }
                else { Text("Einnahmen").font(.app(.headline)).padding(.top, Space.lg) }
                groups(incomes)
            }
            if !plan.resting.isEmpty, !onlyOpen {
                Divider()
                toggle("rest") {
                    Text("In diesem Monat nicht fällig").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(plan.resting.count)").foregroundStyle(.secondary).monospacedDigit()
                }
                if open.contains("rest") { ForEach(plan.resting) { resting($0) } }
            }
            ForEach(ComingPayment.bills(accounts, model.ledger, categories).filter { Analysis.startOfMonth($0.date) == month }) { bill in
                Label("\(bill.name): \(Money.format(-bill.cents)) am \(Day.text(bill.date)). Zählt nicht extra, die Einkäufe sind schon Ausgaben.", systemImage: "creditcard")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func groups(_ list: [PlanMonth.PlanGroup]) -> some View {
        ForEach(list) { group in
            Divider()
            header(group)
            if open.contains(group.id) || onlyOpen {
                ForEach(group.items.filter { !onlyOpen || !$0.isPaid }) { row($0) }
            }
        }
    }

    /// The width of the arrow before each group, and the gap after it.
    private static let indent: CGFloat = 12 + Space.md

    /// The same columns for the title line, groups, posts, and the sum.
    private func columns(inset: CGFloat = 0, @ViewBuilder _ name: () -> some View, @ViewBuilder middle: () -> some View, @ViewBuilder planned: () -> some View,
                         @ViewBuilder paid: () -> some View, @ViewBuilder left: () -> some View) -> some View {
        HStack(spacing: Space.md) {
            name().frame(minWidth: Space.text(96) - inset, maxWidth: Space.text(200) - inset, alignment: .leading)
            middle()
            Group { planned(); paid(); left() }.frame(width: Space.text(96), alignment: .trailing)
        }
        .monospacedDigit()
    }

    /// One line with its amounts. An iPhone only has room for what is open.
    @ViewBuilder
    private func values(_ cents: Int, _ paid: Int, isIncome: Bool = false, inset: CGFloat = 0, @ViewBuilder _ name: () -> some View, @ViewBuilder middle: () -> some View) -> some View {
        if narrow {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) { name(); middle() }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    leftText(cents - paid, isIncome: isIncome)
                    Text("von \(Money.format(cents))").font(.app(.callout)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
        } else {
            columns(inset: inset, name) { middle() } planned: { Text(Money.format(cents)) } paid: {
                Text(paid == 0 ? "–" : Money.format(paid)).foregroundStyle(paid == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            } left: { leftText(cents - paid, isIncome: isIncome) }
        }
    }

    @ViewBuilder
    private func leftText(_ cents: Int, isIncome: Bool) -> some View {
        if cents <= 0 {
            Text(isIncome ? "da" : "fertig").foregroundStyle(Tone.income)
        } else {
            // Without a column title the word says what it is.
            Text((narrow ? loc("noch ") : "") + Money.format(cents)).foregroundStyle(isIncome ? AnyShapeStyle(.primary) : AnyShapeStyle(Tone.minus))
        }
    }

    private func toggle(_ id: String, @ViewBuilder label: () -> some View) -> some View {
        Button { if open.contains(id) { open.remove(id) } else { open.insert(id) } } label: {
            HStack(spacing: Space.md) {
                Image(systemName: open.contains(id) || (onlyOpen && id != "rest") ? "chevron.down" : "chevron.right")
                    .foregroundStyle(.secondary).frame(width: 12)
                label()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open.contains(id) ? "aufgeklappt" : "zugeklappt")
    }

    private func header(_ group: PlanMonth.PlanGroup) -> some View {
        toggle(group.id) {
            values(group.cents, group.paid, isIncome: group.isIncome) { Text(group.name).lineLimit(1) } middle: {
                BudgetBar(spent: group.paid, budget: group.cents, color: group.paid >= group.cents ? Tone.incomeBar : Palette.accent)
                    .accessibilityLabel(group.isIncome ? "Eingegangen" : "Bezahlt")
            }
            .fontWeight(.medium)
        }
        .help("\(Money.format(group.paid)) von \(Money.format(group.cents)) erledigt")
    }

    private func row(_ item: PlanMonth.Item) -> some View {
        HStack(spacing: Space.md) {
            Button(item.isPaid ? "Als offen markieren" : "Als bezahlt markieren", systemImage: item.symbol) {
                if let post = item.post { model.mark(post, paid: !item.isPaid, in: month) }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .frame(width: 12)
            .foregroundStyle(item.isPaid ? AnyShapeStyle(Tone.income) : AnyShapeStyle(.secondary))
            .disabled(item.post == nil)
            .help(item.post == nil ? "Raten hakst du beim Kredit im Tilgungsplan ab" : item.isPaid ? "Als offen markieren" : "Als bezahlt markieren")
            Button { if let post = item.post { model.sheet = .post(post.uid) } else { model.openLoan(item.id) } } label: {
                values(item.cents, item.paid, isIncome: item.isIncome, inset: Self.indent) { Text(item.name).lineLimit(1) } middle: {
                    Text(item.detail).font(narrow ? .app(.callout) : nil).lineLimit(1)
                        .foregroundStyle(item.isOver ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, Self.indent)
        .contextMenu {
            if let post = item.post {
                Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .post(post.uid) }
                Button(item.isPaid ? "Als offen markieren" : "Als bezahlt markieren", systemImage: item.isPaid ? "circle" : "checkmark.circle") {
                    model.mark(post, paid: !item.isPaid, in: month)
                }
                if item.isMarked { Button("Wieder automatisch erkennen", systemImage: "wand.and.stars") { model.mark(post, paid: nil, in: month) } }
            }
            if let booking = item.booking {
                Button("Umsatz zeigen", systemImage: "list.bullet") {
                    model.show(.all)
                    model.selection = [booking]
                }
            }
            if let post = item.post {
                Divider()
                Button("Löschen", systemImage: "trash", role: .destructive) { model.deletePost(post.uid) }
            }
        }
    }

    private func resting(_ post: PlanPost) -> some View {
        Button { model.sheet = .post(post.uid) } label: {
            HStack {
                Text(post.name).lineLimit(1)
                Text(PlanPost.rhythmName(post.every)).font(.app(.callout))
                Spacer()
                Amount(cents: post.isIncome ? post.cents : -post.cents)
            }
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, Self.indent)
        .contextMenu {
            Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .post(post.uid) }
            Divider()
            Button("Löschen", systemImage: "trash", role: .destructive) { model.deletePost(post.uid) }
        }
    }
}

extension AppModel {
    /// Nil lets the bookings decide again.
    func mark(_ post: PlanPost, paid: Bool?, in month: Date) {
        var marks = PlanMarks(post.marks)
        marks.set(paid, in: month)
        post.marks = marks.text
        save()
    }
}

/// One month of the plan, compared with the bookings.
struct PlanMonth {
    struct Item: Identifiable {
        let id: UUID, name: String, cents: Int, isIncome: Bool
        /// Nil for a loan installment.
        let post: PlanPost?
        let day: Int?, booking: UUID?, isMarked: Bool, isPaid: Bool
        /// How much of it is done. Running posts grow through the month.
        let paid: Int
        let detail: String, isOver: Bool

        var symbol: String { isPaid ? "checkmark.circle.fill" : paid > 0 ? "circle.lefthalf.filled" : "circle" }
    }

    struct PlanGroup: Identifiable {
        let name: String, isIncome: Bool, items: [Item]
        var id: String { name + (isIncome ? "+" : "") }
        var cents: Int { items.reduce(0) { $0 + $1.cents } }
        var paid: Int { items.reduce(0) { $0 + $1.paid } }
    }

    private(set) var incomes: [PlanGroup] = []
    private(set) var expenses: [PlanGroup] = []
    let resting: [PlanPost]

    var income: Int { incomes.reduce(0) { $0 + $1.cents } }
    var expense: Int { expenses.reduce(0) { $0 + $1.cents } }
    var paid: Int { expenses.reduce(0) { $0 + $1.paid } }

    init(month: Date, posts: [PlanPost], loans: [Loan], extras: [LoanExtra], bookings: [Booking], ledger: Ledger, loanStates: [UUID: [Int: LoanPayments.State]] = [:], now: Date = .now) {
        resting = posts.filter { [.off, .upcoming].contains($0.rhythm.state(in: month)) }
        let due = posts.filter { $0.rhythm.state(in: month) == .due }
        // A purchase can have several payments in one month.
        let rates = loans.compactMap { loan -> (loan: Loan, rows: [Installment])? in
            let rows = (loan.terms(extras).schedule() ?? []).filter { Analysis.startOfMonth($0.date) == month }
            return rows.isEmpty ? nil : (loan, rows)
        }
        let end = Day.calendar.date(byAdding: .month, value: 1, to: month)!
        // Running posts count a category, all others look for one payment.
        let running = due.filter { $0.dueDay == 0 && $0.categoryID != nil && !$0.isIncome }
        let spending = running.isEmpty ? [:] : Analysis.spending(ledger.flow, from: month, to: end)
            .merging(Analysis.spending(ledger.mainFlow, from: month, to: end)) { _, main in main }
        let near = Day.calendar.date(byAdding: .day, value: -11, to: month)!...Day.calendar.date(byAdding: .day, value: 11, to: end)!
        let payments = bookings.filter { near.contains($0.date) && $0.date <= now }
            .map { PlanMatch.Payment(id: $0.uid, text: "\($0.payee) \($0.purpose)", cents: $0.cents, date: $0.date) }
        let found = PlanMatch.find(due.filter { post in !running.contains { $0.uid == post.uid } }.map {
            .init(id: $0.uid, name: $0.name, cents: $0.isIncome ? $0.cents : -$0.cents, date: PlanMatch.date(day: $0.dueDay, in: month))
        }, payments, month: month)
        let paidOn = Dictionary(payments.map { ($0.id, $0.date) }, uniquingKeysWith: { a, _ in a })

        func item(_ post: PlanPost) -> Item {
            let mark = PlanMarks(post.marks).isPaid(in: month), booking = found[post.uid]
            let date = PlanMatch.date(day: post.dueDay, in: month)
            if mark == nil, running.contains(where: { $0.uid == post.uid }) {
                let spent = spending[post.categoryID] ?? 0, left = post.cents - spent
                return Item(id: post.uid, name: post.name, cents: post.cents, isIncome: false, post: post, day: nil, booking: nil, isMarked: false,
                            isPaid: left <= 0, paid: min(spent, post.cents),
                            detail: left < 0 ? loc("\(Money.format(-left)) drüber") : loc("noch \(Money.format(left))"), isOver: left < 0)
            }
            let isPaid = mark ?? (booking != nil)
            let text = if mark == true { loc("abgehakt") }
                else if isPaid, let day = booking.flatMap({ paidOn[$0] }) { loc("\(post.isIncome ? loc("eingegangen") : loc("bezahlt")) am \(Self.short(day))") }
                else if let date { date < Day.calendar.startOfDay(for: now) ? loc("offen seit \(Self.short(date))") : loc("fällig am \(Self.short(date))") }
                else { loc("ohne festen Tag") }
            return Item(id: post.uid, name: post.name, cents: post.cents, isIncome: post.isIncome, post: post,
                        day: date.map { Day.calendar.component(.day, from: $0) }, booking: mark == false ? nil : booking, isMarked: mark != nil,
                        isPaid: isPaid, paid: isPaid ? post.cents : 0, detail: text, isOver: false)
        }

        var byName = Dictionary(grouping: due.filter { !$0.isIncome }, by: { Self.title($0.group) }).mapValues { $0.map(item) }
        if !rates.isEmpty {
            byName[loc("Kredite"), default: []] += rates.map { loan, rows in
                func isDone(_ row: Installment) -> Bool { loanStates[loan.uid]?[row.number]?.isSettled ?? (row.date <= now) }
                if rows.count > 1 {
                    let paid = rows.filter(isDone)
                    return Item(id: loan.uid, name: loan.name, cents: rows.reduce(0) { $0 + $1.amount }, isIncome: false, post: nil,
                                day: Day.calendar.component(.day, from: (rows.first { !isDone($0) } ?? rows[0]).date), booking: nil, isMarked: false,
                                isPaid: paid.count == rows.count, paid: paid.reduce(0) { $0 + $1.amount }, detail: loc("\(paid.count) von \(rows.count) Raten bezahlt"), isOver: false)
                }
                let rate = rows[0]
                let state = loanStates[loan.uid]?[rate.number], done = state?.isSettled ?? (rate.date <= now)
                let payment: LoanPayments.Payment? = if case .paid(let p) = state { p } else { nil }
                let text = if let payment { loc("bezahlt am \(Self.short(payment.date))") } else if state == .open || state == .due { loc("offen seit \(Self.short(rate.date))") }
                    else if state == .ticked { loc("abgehakt") } else { "\(done ? loc("Rate vom") : loc("Rate am")) \(Self.short(rate.date))" }
                return Item(id: loan.uid, name: loan.name, cents: rate.amount, isIncome: false, post: nil, day: Day.calendar.component(.day, from: rate.date),
                            booking: payment?.id, isMarked: false, isPaid: done, paid: done ? rate.amount : 0,
                            detail: text, isOver: false)
            }
        }
        // By day, posts without a day last.
        func sorted(_ items: [Item]) -> [Item] { items.sorted { ($0.day ?? 99, $0.name) < ($1.day ?? 99, $1.name) } }
        expenses = byName.map { PlanGroup(name: $0.key, isIncome: false, items: sorted($0.value)) }
            .sorted { ($1.cents, $0.name) < ($0.cents, $1.name) }
        incomes = Dictionary(grouping: due.filter(\.isIncome), by: { Self.title($0.group) })
            .map { PlanGroup(name: $0.key, isIncome: true, items: sorted($0.value.map(item))) }
            .sorted { $0.name < $1.name }
    }

    private static func title(_ group: String) -> String { group.isEmpty ? loc("Ohne Gruppe") : group }
    private static func short(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).locale(german)) }
}

extension PlanPost {
    static func rhythmName(_ every: Int) -> String {
        switch every {
        case 3: loc("vierteljährlich")
        case 6: loc("halbjährlich")
        case 12: loc("jährlich")
        default: loc("monatlich")
        }
    }
}

struct PostSheet: View {
    @Environment(AppModel.self) private var model
    @Query private var posts: [PlanPost]
    @Query private var categories: [SpendCategory]
    let id: UUID?
    @State private var name = ""
    @State private var group = ""
    @State private var isIncome = false
    @State private var amount = ""
    @State private var every = 1
    @State private var start = Analysis.startOfMonth(.now)
    @State private var day = 0
    @State private var category: UUID?
    @State private var ends = false
    @State private var end = Date.now

    var body: some View {
        let groups = Set(posts.map(\.group)).filter { !$0.isEmpty }.sorted()
        FormSheet(title: id == nil ? loc("Neuer Planposten") : loc("Planposten bearbeiten"), confirm: id == nil ? loc("Hinzufügen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty && (Money.parse(amount) ?? 0) > 0 && (!ends || end >= start),
                  action: save) {
            Section {
                Picker("Art", selection: $isIncome) { Text("Ausgabe").tag(false); Text("Einnahme").tag(true) }.pickerStyle(.segmented)
                Field("Name", text: $name, prompt: Text("z. B. Miete"))
                Field(loc("Betrag in €"), text: $amount, prompt: Text("0,00"))
                Field(loc("Gruppe"), text: $group, prompt: Text("z. B. Wohnen"))
                    #if os(macOS)
                    .textInputSuggestions { ForEach(groups, id: \.self) { Text($0).textInputCompletion($0) } }
                    #endif
            }
            Section {
                Picker("Rhythmus", selection: $every) {
                    ForEach([1, 3, 6, 12], id: \.self) { Text(PlanPost.rhythmName($0)).tag($0) }
                }
                Picker("Zahlungstag", selection: $day) {
                    Text("Kein fester Tag").tag(0)
                    Divider()
                    ForEach(1...31, id: \.self) { Text("\($0).").tag($0) }
                }
                DatePicker("Erste Zahlung", selection: $start, displayedComponents: .date)
                Toggle("Endet", isOn: $ends)
                if ends { DatePicker("Letzte Zahlung", selection: $end, displayedComponents: .date) }
            }
            if day == 0, !isIncome {
                Section {
                    Picker("Ausgaben zählen aus", selection: $category) {
                        Text("Keiner Kategorie").tag(UUID?.none)
                        Divider()
                        CategoryOptions(categories: categories)
                    }
                } footer: {
                    Text("Für laufende Ausgaben wie Lebensmittel: Der Plan zeigt dann, wie viel im Monat noch übrig ist.").foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            guard let post = model.fetch(PlanPost.self).first(where: { $0.uid == id }) else { return }
            (name, group, isIncome, every, start) = (post.name, post.group, post.isIncome, post.every, post.start)
            amount = Money.plain(post.cents)
            (day, category) = (post.dueDay, post.categoryID)
            ends = post.end != nil
            end = post.end ?? .now
        }
    }

    private func save() {
        let post = model.fetch(PlanPost.self).first { $0.uid == id } ?? {
            let new = PlanPost(name: name, group: "", isIncome: false, cents: 0, every: 1, start: start, end: nil)
            model.context.insert(new)
            return new
        }()
        post.name = name
        post.group = group.trimmingCharacters(in: .whitespaces)
        post.isIncome = isIncome
        post.cents = Money.parse(amount) ?? 0
        post.every = every
        post.start = start
        post.dueDay = day
        post.categoryID = day == 0 && !isIncome ? category : nil
        post.end = ends ? end : nil
        model.save()
    }
}

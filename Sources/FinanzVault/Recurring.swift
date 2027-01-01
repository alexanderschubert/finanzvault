import FinanzVaultKit
import SwiftData
import SwiftUI

/// A booking that comes back. On its day it becomes a normal booking.
@Model
final class Recurring {
    var uid: UUID = UUID()
    var name: String = ""
    var cents: Int = 0
    var accountID: UUID = UUID()
    var categoryID: UUID?
    /// Months between two dates, 0 for weekly.
    var months: Int = 1
    var next: Date = Date.now
    var anchor: Int = 1
    var end: Date?
    var isPaused: Bool = false

    init(name: String, cents: Int, account: UUID, category: UUID?, months: Int, next: Date, end: Date? = nil) {
        self.name = name
        self.cents = cents
        accountID = account
        categoryID = category
        self.months = months
        self.next = Day.calendar.startOfDay(for: next)
        anchor = Day.calendar.component(.day, from: next)
        self.end = end
    }

    convenience init(_ r: Archive.RecurringRecord) {
        self.init(name: r.name, cents: r.cents, account: r.accountID, category: r.categoryID, months: r.months, next: r.next, end: r.end)
        (uid, anchor, isPaused) = (r.uid, r.anchor, r.isPaused)
    }

    var recurrence: Recurrence { Recurrence(months: months, anchor: anchor, end: end) }
    var isOver: Bool { recurrence.isOver(at: next) }
    var isActive: Bool { !isPaused && !isOver }

    static let rhythms = [0, 1, 3, 6, 12]
    static func rhythmName(_ months: Int) -> String { months == 0 ? loc("wöchentlich") : PlanPost.rhythmName(months) }
}

extension Archive.RecurringRecord {
    init(_ r: Recurring) {
        self.init(uid: r.uid, name: r.name, cents: r.cents, accountID: r.accountID, categoryID: r.categoryID, months: r.months,
                  next: r.next, anchor: r.anchor, end: r.end, isPaused: r.isPaused)
    }
}

extension AppModel {
    /// Books everything that is due and returns how many bookings are new.
    /// When the bank already delivered a payment, that one counts instead.
    @discardableResult
    func bookDue(today: Date = .now) -> Int {
        guard phase == .unlocked else { return 0 }
        let waiting = fetch(Recurring.self).filter { $0.isActive && $0.next <= today }
        guard !waiting.isEmpty else { return 0 }
        var free = fetch(Booking.self).filter { $0.recurringID == nil }
        var count = 0
        for item in waiting {
            let due = item.recurrence.due(from: item.next, today: today)
            for date in due.dates {
                let same = free.filter { $0.accountID == item.accountID }.map { (id: $0.uid, date: $0.date, cents: $0.cents) }
                if let id = Recurrence.match(item.cents, on: date, days: item.recurrence.tolerance, in: same),
                   let index = free.firstIndex(where: { $0.uid == id }) {
                    let known = free.remove(at: index)
                    known.recurringID = item.uid
                    if known.categoryID == nil { known.categoryID = item.categoryID }
                } else {
                    let new = Booking(ImportedBooking(date: date, payee: item.name, purpose: "", cents: item.cents),
                                      account: item.accountID, category: item.categoryID)
                    new.recurringID = item.uid
                    // No text from the bank yet, see `replaceExpected`.
                    new.importKey = ""
                    context.insert(new)
                    count += 1
                }
            }
            item.next = due.next
        }
        save()
        return count
    }

    /// When the bank delivers a payment that was booked from a recurring
    /// booking, the real one takes its place. Returns nil when none fits.
    func replaceExpected(_ item: ImportedBooking, key: String, account: UUID, in expected: inout [Booking]) -> Booking? {
        let same = expected.filter { $0.accountID == account }.map { (id: $0.uid, date: $0.date, cents: $0.cents) }
        guard let id = Recurrence.match(item.cents, on: item.date, days: 5, in: same),
              let index = expected.firstIndex(where: { $0.uid == id }) else { return nil }
        let booking = expected.remove(at: index)
        booking.date = item.date
        if !item.payee.isEmpty || !item.purpose.isEmpty { (booking.payee, booking.purpose) = (item.payee, item.purpose) }
        if booking.note.isEmpty { booking.note = item.note }
        booking.importKey = key
        if !item.details.isEmpty { booking.details = item.details }
        return booking
    }

    /// Booked from a recurring booking and not yet seen at the bank.
    func expectedBookings() -> [Booking] {
        fetch(Booking.self).filter { $0.recurringID != nil && $0.importKey.isEmpty }
    }

    func setPaused(_ item: Recurring, _ paused: Bool) {
        item.isPaused = paused
        // Dates from the break are not booked later.
        let today = Day.calendar.startOfDay(for: .now)
        while !paused, item.next < today, !item.isOver { item.next = item.recurrence.next(after: item.next) }
        save()
        bookDue()
    }

    func skipNext(_ item: Recurring) {
        item.next = item.recurrence.next(after: item.next)
        save()
    }

    func deleteRecurring(_ id: UUID) {
        for item in fetch(Recurring.self) where item.uid == id { context.delete(item) }
        save()
    }
}

struct RecurringPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query(sort: \Recurring.next) private var items: [Recurring]
    @Query private var accounts: [Account]
    @Query private var categories: [SpendCategory]
    @State private var doomed: Recurring?

    var body: some View {
        let active = items.filter(\.isActive), resting = items.filter { !$0.isActive }
        let monthly = active.map { $0.recurrence.perMonth($0.cents) }
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Keine wiederkehrenden Buchungen", systemImage: "repeat")
                } description: {
                    Text("Lege Miete, Gehalt oder Abos einmal an. FinanzVault bucht sie an jedem Termin von selbst.")
                } actions: {
                    Button("Wiederkehrende Buchung anlegen") { model.newRecurring() }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        Flex {
                            StatCard(title: loc("Einnahmen je Monat"), cents: monthly.filter { $0 > 0 }.reduce(0, +), symbol: "arrow.down.left", color: Tone.incomeBar, area: "recurring")
                            StatCard(title: loc("Ausgaben je Monat"), cents: -monthly.filter { $0 < 0 }.reduce(0, +), symbol: "arrow.up.right", color: Tone.expenseBar, area: "recurring", flow: .out)
                            StatCard(title: loc("Bleibt übrig"), cents: monthly.reduce(0, +), symbol: "equal", color: Tone.left, area: "recurring")
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if !active.isEmpty { list(loc("Nächste Termine"), active) }
                        if !resting.isEmpty { list(loc("Pausiert oder beendet"), resting) }
                    }
                    .padding(Space.margin)
                    .gridArea("recurring")
                }
            }
        }
        .navigationTitle("Wiederkehrend")
        .navigationSubtitle("Bucht an jedem Termin von selbst")
        .toolbar {
            ToolbarItem {
                Button("Neue wiederkehrende Buchung", systemImage: "plus") { model.newRecurring() }
                    .help("Wiederkehrende Buchung anlegen (⌥⌘R)")
            }
        }
        .confirmationDialog("„\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("Löschen", role: .destructive) { if let doomed { model.deleteRecurring(doomed.uid) }; doomed = nil }
        } message: {
            Text("Schon gebuchte Umsätze bleiben erhalten.")
        }
    }

    private func list(_ title: String, _ items: [Recurring]) -> some View {
        Card(title: title, name: title, area: "recurring") {
            ForEach(items) { item in
                Button { model.sheet = .recurring(item.uid) } label: { row(item) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .recurring(item.uid) }
                        if item.isActive {
                            Button("Nächsten Termin überspringen", systemImage: "forward.end") { model.skipNext(item) }
                        }
                        if !item.isOver {
                            Button(item.isPaused ? "Fortsetzen" : "Pausieren", systemImage: item.isPaused ? "play" : "pause") {
                                model.setPaused(item, !item.isPaused)
                            }
                        }
                        Divider()
                        Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = item }
                    }
            }
        }
    }

    private func date(_ item: Recurring) -> some View {
        Text(item.isOver ? loc("beendet") : item.isPaused ? loc("pausiert") : Day.text(item.next)).monospacedDigit().foregroundStyle(.secondary)
    }

    private func row(_ item: Recurring) -> some View {
        HStack(spacing: Space.md) {
            PayeeLogo(item.name) { CategoryTile(category: categories.first { $0.uid == item.categoryID }) }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).fontWeight(.medium).lineLimit(1)
                Text([Recurring.rhythmName(item.months), accounts.first { $0.uid == item.accountID }?.name ?? "–"].joined(separator: " · "))
                    .font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Space.sm)
            if narrow {
                VStack(alignment: .trailing, spacing: 0) {
                    Amount(cents: item.cents, signed: true).fontWeight(.medium)
                    date(item).font(.app(.callout))
                }
            } else {
                date(item)
                Amount(cents: item.cents, signed: true).fontWeight(.medium).frame(width: Space.text(104), alignment: .trailing)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct RecurringSheet: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Query(sort: \SpendCategory.name) private var categories: [SpendCategory]
    let id: UUID?
    @State private var isExpense = true
    @State private var name = ""
    @State private var amount = ""
    @State private var account: UUID?
    @State private var category: UUID?
    @State private var months = 1
    @State private var next = Date.now
    @State private var ends = false
    @State private var end = Date.now

    var body: some View {
        FormSheet(title: id == nil ? loc("Neue wiederkehrende Buchung") : loc("Wiederkehrende Buchung bearbeiten"),
                  confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty && (Money.parse(amount) ?? 0) > 0 && account != nil
                    && (!ends || Day.calendar.startOfDay(for: end) >= Day.calendar.startOfDay(for: next)), action: save) {
            Section {
                Picker("Art", selection: $isExpense) { Text("Ausgabe").tag(true); Text("Einnahme").tag(false) }.pickerStyle(.segmented)
                Field("Name", text: $name, prompt: Text("z. B. Miete"))
                Field(loc("Betrag in €"), text: $amount, prompt: Text("0,00"))
                Picker("Konto", selection: $account) { ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) } }
                Picker("Kategorie", selection: $category) {
                    Text("Keine").tag(UUID?.none)
                    CategoryOptions(categories: categories)
                }
            }
            Section {
                Picker("Rhythmus", selection: $months) {
                    ForEach(Recurring.rhythms, id: \.self) { Text(Recurring.rhythmName($0)).tag($0) }
                }
                DatePicker("Nächster Termin", selection: $next, displayedComponents: .date)
                Toggle("Endet", isOn: $ends)
                if ends { DatePicker("Letzter Termin", selection: $end, displayedComponents: .date) }
            } footer: {
                Text(hint).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            account = model.accountID ?? accounts.first?.uid
            guard let item = model.fetch(Recurring.self).first(where: { $0.uid == id }) else { return }
            (isExpense, name, amount) = (item.cents < 0, item.name, Money.plain(abs(item.cents)))
            (account, category, months, next) = (item.accountID, item.categoryID, item.months, item.next)
            ends = item.end != nil
            end = item.end ?? item.next
        }
    }

    private var hint: String {
        let rule = Recurrence(months: months, anchor: Day.calendar.component(.day, from: next), end: ends ? end : nil)
        let count = rule.due(from: next, today: .now).dates.count
        return switch count {
        case 0: loc("Kommt die Zahlung später per CSV von der Bank, ersetzt sie die gebuchte. So entsteht nichts doppelt.")
        case 1: loc("Der Termin ist schon erreicht und wird beim Sichern gebucht.")
        default: loc("\(count) Termine sind schon erreicht und werden beim Sichern gebucht.")
        }
    }

    private func save() {
        guard let cents = Money.parse(amount), let account else { return }
        let item = model.fetch(Recurring.self).first { $0.uid == id } ?? {
            let new = Recurring(name: name, cents: 0, account: account, category: nil, months: 1, next: next)
            model.context.insert(new)
            return new
        }()
        item.name = name.trimmingCharacters(in: .whitespaces)
        item.cents = isExpense ? -cents : cents
        item.accountID = account
        item.categoryID = category
        item.months = months
        // Editing the name on 28 February must not turn the 31st into the 28th.
        if !Day.calendar.isDate(item.next, inSameDayAs: next) || id == nil {
            item.next = Day.calendar.startOfDay(for: next)
            item.anchor = Day.calendar.component(.day, from: next)
        }
        item.end = ends ? Day.calendar.startOfDay(for: end) : nil
        model.save()
        model.bookDue()
    }
}

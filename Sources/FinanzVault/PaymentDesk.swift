import FinanzVaultKit
import SwiftData
import SwiftUI

/// Someone who gets money again and again. With a purpose or an amount it is a template, without both a saved payee.
struct PaymentTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var payee = "", iban = "", purpose = ""
    var cents: Int?
    var isPayee: Bool { purpose.isEmpty && cents == nil }
}

/// Prepared, but not sent.
struct OutboxItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var payment: Payment
    var from: String
    var date = Date.now
}

/// Outbox, planned orders, and templates. They live in the keychain of this device,
/// next to the bank access, and do not sync.
@Observable
final class PaymentDesk {
    private(set) var templates: [PaymentTemplate] = []
    private(set) var outbox: [OutboxItem] = []
    private(set) var planned: [PlannedOrder] = []
    private(set) var unclear: [PaymentEntry] = []
    /// Accepted by the bank, the latest first.
    private(set) var sent: [PaymentEntry] = []
    /// When the bank was last asked for its orders.
    private(set) var asked: Date?

    private struct Bank: Codable { var orders: [PlannedOrder], asked: Date? }

    /// After unlocking, and after every payment.
    func load() {
        (templates, outbox) = (BankSafe.list("templates"), BankSafe.list("outbox"))
        let bank: Bank? = BankSafe.item("planned")
        (planned, asked, unclear) = (bank?.orders ?? [], bank?.asked, PaymentLog.unclear)
        sent = Array(PaymentLog.entries.filter { $0.state == .sent }.prefix(30))
    }

    func clear() { (templates, outbox, planned, unclear, sent, asked) = ([], [], [], [], [], nil) }

    var next: [(order: PlannedOrder, day: Date)] {
        planned.compactMap { o in o.next(after: .now).map { (o, $0) } }.sorted { ($0.day, $0.order.payee) < ($1.day, $1.order.payee) }
    }

    func save(_ new: PaymentTemplate) throws {
        var list = templates
        if let i = list.firstIndex(where: { $0.id == new.id }) { list[i] = new } else { list.append(new) }
        list.sort { $0.payee.localizedStandardCompare($1.payee) == .orderedAscending }
        try keep("templates", list)
    }
    var payees: [PaymentTemplate] { templates.filter(\.isPayee) }
    func savedPayee(_ iban: String) -> PaymentTemplate? { let iban = IBAN.clean(iban); return iban.isEmpty ? nil : payees.first { $0.iban == iban } }
    /// Name and IBAN. The same IBAN again only changes the name.
    func savePayee(_ name: String, _ iban: String) throws {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, IBAN.isValid(iban) else { return }
        try save(PaymentTemplate(id: savedPayee(iban)?.id ?? UUID(), payee: name, iban: IBAN.clean(iban)))
    }
    func remove(template id: UUID) throws { try keep("templates", templates.filter { $0.id != id }) }
    func save(_ new: OutboxItem) throws {
        var list = outbox
        if let i = list.firstIndex(where: { $0.id == new.id }) { list[i] = new } else { list.append(new) }
        try keep("outbox", list)
    }
    func remove(outbox id: UUID) throws { try keep("outbox", outbox.filter { $0.id != id }) }

    /// Made here a moment ago, so it shows before the bank is asked again.
    func add(_ order: PlannedOrder) { try? keep("planned", Bank(orders: planned + [order], asked: asked)) }
    /// What the bank says replaces everything for the accounts that answered.
    func replace(_ orders: [PlannedOrder], of ibans: Set<String>) throws { try keep("planned", Bank(orders: planned.filter { !ibans.contains($0.from) } + orders, asked: .now)) }

    private func keep<T: Codable>(_ name: String, _ value: T) throws {
        guard BankSafe.keep(name, value) else { throw PaymentLog.Problem.notKept }
        load()
    }
}

extension AppModel {
    /// Opens the slip, filled in.
    func pay(_ draft: PaymentRun.Draft, outbox: UUID? = nil) {
        guard sheet == nil else { return }
        nextPayment = (draft, outbox)
        sheet = .payment
    }

    func fetchPlanned() {
        guard sheet == nil else { return }
        fetchesPlanned = true
        sheet = .bank
    }
}

extension PaymentRun.Draft {
    init(_ t: PaymentTemplate) {
        self.init()
        (payee, iban, purpose, amount) = (t.payee, IBAN.format(t.iban), t.purpose, t.cents.map(Money.plain) ?? "")
    }

    init(_ item: OutboxItem) {
        self.init()
        let p = item.payment
        (from, payee, iban, purpose, amount) = (item.from, p.payee, IBAN.format(p.iban), p.purpose, Money.plain(p.cents))
        switch p.kind {
        case .now: break
        case .instant: action = .instant
        case .on(let day): (isLater, date) = (true, day)
        case .standing(let order): (action, date, rhythm, ends) = (.standing, order.first, order.rhythm, order.last != nil); if let end = order.last { last = end }
        }
    }
}

/// One payee in all three lists, in the same look as the recurring bookings.
private struct PaymentLine<Trailing: View>: View {
    let title: String, purpose: String, iban: String, extra: String
    var warns = false
    @ViewBuilder let trailing: Trailing
    @Environment(\.isNarrow) private var narrow

    var body: some View {
        if narrow {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.md) { words }
                HStack(spacing: Space.md) { Spacer(minLength: 0); trailing }.buttonStyle(.bordered)
            }
            .contentShape(.rect)
        } else {
            HStack(spacing: Space.md) { words; trailing }.contentShape(.rect)
        }
    }

    @ViewBuilder private var words: some View {
            if warns { IconTile(symbol: "exclamationmark", color: Tone.unsure) } else { PayeeTile(name: title) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).fontWeight(.medium).lineLimit(1)
                let detail = [purpose, extra].filter { !$0.isEmpty }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(narrow || warns ? nil : 2).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: Space.sm) {
                    Text(IBAN.format(iban)).monospacedDigit().lineLimit(1).textSelection(.enabled)
                    if let bank = BankList.code(iban: iban).flatMap({ code in BankBook.shared.list?.banks.first { $0.code == code }?.name }) { Text(bank).lineLimit(1) }
                }
                .font(.app(.callout)).foregroundStyle(.secondary)
            }
            Spacer(minLength: narrow ? 0 : Space.md)
    }
}

/// The first letters of a payee, always in the same color for the same name.
private struct PayeeTile: View {
    let name: String
    var body: some View {
        let color = CategoryColor.color(name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9_973 } % CategoryColor.count)
        let letters = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2).compactMap(\.first)
        Text(String(letters).uppercased()).font(.app(.callout).weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1)
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32).background(color.opacity(0.24), in: .circle)
            .accessibilityHidden(true)
    }
}

/// A card with one line per item and a thin line between them.
private struct PaymentCard<Items: RandomAccessCollection, Row: View>: View where Items.Element: Identifiable {
    let title: String, items: Items
    @ViewBuilder let row: (Items.Element) -> Row

    var body: some View {
        Card(title: title, name: title, area: "payments") {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.leading, 32 + Space.md) }
                row(item)
            }
        }
    }
}

/// The page around the cards.
private struct PaymentPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) { content }.padding(Space.margin).gridArea("payments")
        }
    }
}

private func accountName(_ iban: String, _ accounts: [Account]) -> String { accounts.first { IBAN.clean($0.iban) == iban }?.name ?? IBAN.format(iban) }

struct OutboxPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query private var accounts: [Account]
    @State private var doomed: OutboxItem?

    var body: some View {
        let desk = model.desk
        Group {
            if desk.outbox.isEmpty, desk.unclear.isEmpty, desk.sent.isEmpty {
                ContentUnavailableView {
                    Label("Der Ausgangskorb ist leer", systemImage: SidebarItem.outbox.symbol)
                } description: { Text("Lege eine Überweisung hier ab, wenn du sie erst später senden willst.") } actions: { Button("Neue Überweisung …") { model.pay() }.buttonStyle(.borderedProminent) }
            } else {
                PaymentPage {
                    if !desk.unclear.isEmpty {
                        PaymentCard(title: loc("Bitte klären"), items: desk.unclear) { entry in
                            PaymentLine(title: entry.payment.payee, purpose: loc("Niemand weiß, ob die Bank diesen Auftrag vom \(Day.text(entry.date)) ausgeführt hat. Sieh im Online-Banking nach."), iban: entry.payment.iban, extra: "", warns: true) {
                                VStack(alignment: .trailing, spacing: Space.xs) {
                                    Amount(cents: -entry.payment.cents, signed: true).fontWeight(.medium)
                                    Menu("Klären") {
                                        Button("Wurde ausgeführt") { PaymentLog.set(entry.id, .sent); desk.load() }
                                        Button("Wurde nicht ausgeführt") { PaymentLog.set(entry.id, .refused); desk.load() }
                                    }
                                    .fixedSize()
                                }
                            }
                        }
                    }
                    if !desk.outbox.isEmpty {
                        PaymentCard(title: loc("Noch nicht gesendet"), items: desk.outbox) { item in
                            PaymentLine(title: item.payment.payee, purpose: item.payment.purpose, iban: item.payment.iban, extra: loc("\(kind(item.payment)) von \(accountName(item.from, accounts))")) {
                                Amount(cents: -item.payment.cents, signed: true).fontWeight(.medium)
                                Button("Senden …") { model.pay(.init(item), outbox: item.id) }
                            }
                            .contextMenu {
                                Button("Senden …", systemImage: BankSymbol.pay) { model.pay(.init(item), outbox: item.id) }
                                Divider()
                                Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = item }
                            }
                        }
                    }
                    if !desk.sent.isEmpty {
                        PaymentCard(title: loc("Gesendet"), items: desk.sent) { entry in
                            PaymentLine(title: entry.payment.payee, purpose: entry.payment.purpose, iban: entry.payment.iban, extra: loc("\(kind(entry.payment)) von \(accountName(entry.from, accounts))")) {
                                // On a phone the buttons get a line of their own.
                                let layout = narrow ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Space.sm)) : AnyLayout(HStackLayout(spacing: Space.md))
                                layout {
                                    HStack(spacing: Space.md) {
                                        if let filed = entry.filed { Image(systemName: "checkmark.circle").foregroundStyle(Tone.income).help("Am \(Day.text(filed)) an Paperless gesendet").accessibilityLabel("In Paperless") }
                                        Text(Day.text(entry.date)).monospacedDigit().foregroundStyle(.secondary)
                                        Amount(cents: -entry.payment.cents, signed: true).fontWeight(.medium)
                                    }
                                    RecordButtons(entry: entry, isCompact: true) { model.message = $0.text }
                                }
                            }
                            .contextMenu { savePayee(entry.payment.payee, entry.payment.iban) }
                        }
                    }
                }
            }
        }
        .navigationTitle(SidebarItem.outbox.title)
        .navigationSubtitle(desk.outbox.isEmpty ? "" : "\(desk.outbox.count) nicht gesendet, \(Money.format(desk.outbox.map(\.payment.cents).reduce(0, +)))")
        .toolbar { ToolbarItem { PayButton() } }
        .confirmationDialog("„\(doomed?.payment.payee ?? "")“ aus dem Ausgangskorb löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("Löschen", role: .destructive) { if let doomed { model.attempt { try desk.remove(outbox: doomed.id) } }; doomed = nil }
        } message: { Text("Es wird nichts überwiesen.") }
    }

    @ViewBuilder private func savePayee(_ name: String, _ iban: String) -> some View {
        Button("Empfänger speichern", systemImage: "star") { model.attempt { try model.desk.savePayee(name, iban) } }.disabled(model.desk.savedPayee(iban) != nil)
    }

    private func kind(_ payment: Payment) -> String {
        switch payment.kind {
        case .now: loc("Überweisung")
        case .instant: loc("Echtzeitüberweisung")
        case .on(let day): loc("Überweisung am \(Day.text(day))")
        case .standing(let order): loc("Dauerauftrag, \(order.rhythm.title.lowercased()) ab \(Day.text(order.first))")
        }
    }
}

struct PlannedPage: View {
    @Environment(AppModel.self) private var model
    @Query private var accounts: [Account]

    var body: some View {
        let desk = model.desk, list = desk.next
        Group {
            if list.isEmpty {
                ContentUnavailableView {
                    Label("Nichts geplant", systemImage: SidebarItem.planned.symbol)
                } description: { Text(desk.asked == nil ? "Hole deine Daueraufträge und Termine von der Bank." : "Bei deiner Bank warten keine Daueraufträge oder Termine.") } actions: { Button("Von der Bank holen") { model.fetchPlanned() }.buttonStyle(.borderedProminent) }
            } else {
                let standing = list.filter(\.order.isStanding), dated = list.filter { !$0.order.isStanding }
                PaymentPage {
                    Flex {
                        StatCard(title: loc("Daueraufträge je Monat"), cents: standing.reduce(0) { $0 + $1.order.perMonth }, symbol: "repeat", color: Tone.expenseBar, area: "payments",
                                 detail: standing.count == 1 ? loc("1 Dauerauftrag") : loc("\(standing.count) Daueraufträge"), flow: .out)
                        StatCard(title: loc("Termine"), cents: dated.reduce(0) { $0 + $1.order.cents }, symbol: "calendar", color: Tone.debt, area: "payments",
                                 detail: dated.count == 1 ? loc("1 Überweisung") : loc("\(dated.count) Überweisungen"), flow: .out)
                        StatCard(title: loc("Nächste Zahlung"), cents: list[0].order.cents, symbol: "clock", color: Tone.left, area: "payments",
                                 detail: "\(Day.text(list[0].day)) · \(list[0].order.payee)", flow: .out)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if !standing.isEmpty { card(loc("Daueraufträge"), standing) }
                    if !dated.isEmpty { card(loc("Termine"), dated) }
                    Text("Ändern oder löschen kannst du sie im Online-Banking.").font(.app(.callout)).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(SidebarItem.planned.title)
        .navigationSubtitle(desk.asked.map { "Stand der Bank vom \(Day.text($0))" } ?? "")
        .toolbar {
            ToolbarItem { Button { model.fetchPlanned() } label: { Label("Von der Bank holen", systemImage: BankSymbol.fetch).toolLabel() }.help("Daueraufträge und Termine abrufen") }
            ToolbarItem { PayButton() }
        }
    }

    private struct Line: Identifiable {
        let order: PlannedOrder, day: Date
        var id: String { order.id }
    }

    private func card(_ title: String, _ list: [(order: PlannedOrder, day: Date)]) -> some View {
        PaymentCard(title: title, items: list.map { Line(order: $0.order, day: $0.day) }) { item in
            let order = item.order
            let rhythm = order.isStanding ? order.rhythm + (order.last.map { loc(" bis \(Day.text($0))") } ?? "") + " · " : ""
            PaymentLine(title: order.payee, purpose: order.purpose, iban: order.iban,
                        extra: rhythm + accountName(order.from, accounts) + (order.isConfirmed ? "" : loc(" · gerade angelegt"))) {
                Text(Day.text(item.day)).monospacedDigit().foregroundStyle(.secondary).help(order.isStanding ? "Nächste Ausführung" : "Ausführung")
                Amount(cents: -order.cents, signed: true).fontWeight(.medium).frame(width: Space.text(104), alignment: .trailing)
            }
            .contextMenu {
                Button("Empfänger speichern", systemImage: "star") { model.attempt { try model.desk.savePayee(order.payee, order.iban) } }.disabled(model.desk.savedPayee(order.iban) != nil)
                Button("Als Vorlage sichern", systemImage: "square.and.arrow.down") { model.attempt { try model.desk.save(PaymentTemplate(payee: order.payee, iban: order.iban, purpose: order.purpose, cents: order.cents)) } }
            }
        }
    }
}

struct TemplatesPage: View {
    @Environment(AppModel.self) private var model
    @State private var doomed: PaymentTemplate?

    var body: some View {
        let desk = model.desk
        Group {
            if desk.templates.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Empfänger", systemImage: SidebarItem.templates.symbol)
                } description: { Text("Speichere, wem du öfter Geld schickst. Beim Überweisen geht das auch mit dem Stern neben dem Namen.") } actions: { Button("Neuer Empfänger …") { model.sheet = .template(PaymentTemplate()) }.buttonStyle(.borderedProminent) }
            } else {
                PaymentPage {
                    let payees = desk.payees, templates = desk.templates.filter { !$0.isPayee }
                    if !payees.isEmpty { card(loc("Gespeicherte Empfänger"), payees) }
                    if !templates.isEmpty { card(loc("Vorlagen mit Zweck oder Betrag"), templates) }
                }
            }
        }
        .navigationTitle(SidebarItem.templates.title)
        .navigationSubtitle(desk.templates.isEmpty ? "" : "\(desk.templates.count) gespeichert")
        .toolbar {
            ToolbarItem { PayButton() }
            ToolbarSpacer(.fixed)
            ToolbarItem { Button("Neuer Empfänger", systemImage: "plus") { model.sheet = .template(PaymentTemplate()) }.help("Neuen Empfänger anlegen") }
        }
        .confirmationDialog("„\(doomed?.payee ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("Löschen", role: .destructive) { if let doomed { model.attempt { try desk.remove(template: doomed.id) } }; doomed = nil }
        }
    }

    private func card(_ title: String, _ items: [PaymentTemplate]) -> some View {
        PaymentCard(title: title, items: items) { item in
            PaymentLine(title: item.payee, purpose: item.purpose, iban: item.iban, extra: "") {
                if let cents = item.cents { Amount(cents: cents, flow: .plain).fontWeight(.medium) }
                Button("Überweisen …") { model.pay(.init(item)) }
            }
            .contextMenu {
                Button("Überweisen …", systemImage: BankSymbol.pay) { model.pay(.init(item)) }
                Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .template(item) }
                Divider()
                Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = item }
            }
        }
    }
}

struct TemplateSheet: View {
    @Environment(AppModel.self) private var model
    let old: PaymentTemplate
    @State private var payee = ""
    @State private var iban = ""
    @State private var purpose = ""
    @State private var amount = ""

    private var cents: Int? { amount.isEmpty ? nil : Money.parse(amount) }
    private var isNew: Bool { old.payee.isEmpty }

    var body: some View {
        FormSheet(title: isNew ? loc("Neuer Empfänger") : loc("Empfänger bearbeiten"), confirm: isNew ? loc("Anlegen") : loc("Sichern"),
                  valid: !payee.trimmingCharacters(in: .whitespaces).isEmpty && IBAN.isValid(iban) && (amount.isEmpty || (cents ?? 0) > 0),
                  action: { model.attempt { try model.desk.save(PaymentTemplate(id: old.id, payee: payee.trimmingCharacters(in: .whitespaces), iban: IBAN.clean(iban), purpose: purpose, cents: cents)) } }) {
            Section {
                Field(loc("Empfänger"), text: $payee)
                Field("IBAN", text: $iban, prompt: Text("DE…"))
                if IBAN.clean(iban).count >= 22, !IBAN.isValid(iban) { Label("Die IBAN stimmt nicht.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning) }
                Field(loc("Verwendungszweck"), text: $purpose, prompt: Text("Freiwillig"))
                Field(loc("Betrag in €"), text: $amount, prompt: Text("Freiwillig"))
            } footer: {
                Text("Mit Zweck oder Betrag wird daraus eine Vorlage, die beides gleich mit einträgt.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { (payee, iban, purpose, amount) = (old.payee, IBAN.format(old.iban), old.purpose, old.cents.map(Money.plain) ?? "") }
    }
}

extension AppModel {
    func attempt(_ work: () throws -> Void) { do { try work() } catch { message = error.localizedDescription } }
}

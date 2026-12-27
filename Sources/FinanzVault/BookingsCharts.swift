import Charts
import FinanzVaultKit
import SwiftUI

/// How the bookings are shown: as a list, as bars per month, or as a ring by category. The three buttons in the toolbar.
enum ViewChoice: String, CaseIterable, Identifiable {
    case list, bars, ring
    var id: String { rawValue }
    var title: String { switch self { case .list: "Liste"; case .bars: "Balken"; case .ring: "Tortendiagramm" } }
    var symbol: String { switch self { case .list: "list.bullet"; case .bars: "chart.bar"; case .ring: "chart.pie" } }
}

extension AppModel {
    var showsBookings: Bool { switch place { case .page(.bookings), .account, .category, .uncategorized: true; default: false } }

    /// From another page this leads to the bookings, back to the account that was open before.
    func open(_ view: ViewChoice) {
        bookingsView = view
        guard !showsBookings else { return }
        let last = trail.last { if case .account = $0 { true } else { $0 == .page(.bookings) } }
        if case .account(let id) = last, fetch(Account.self).contains(where: { $0.uid == id && !$0.isPoints }) { place = last } else { place = .page(.bookings) }
    }
}

/// The same bookings as in the list, with the same filters and search.
struct BookingsCharts: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var narrow
    let entries: [Entry]
    let ledger: Ledger
    @State private var hovered: Date?

    var body: some View {
        // Moves between own accounts are no income and no spending.
        let flow = entries.filter { $0.category.map { !ledger.transfers.contains($0) } ?? true }
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                if model.bookingsView == .bars { bars(flow) } else { ring(flow) }
                if flow.count < entries.count { Text("Ohne Umbuchungen zwischen eigenen Konten.").font(.app(.callout)).foregroundStyle(.secondary) }
            }
            .padding(Space.margin).gridArea("charts")
        }
        .frame(maxHeight: .infinity)
    }

    /// The months that have bookings, two years at most.
    static func months(_ entries: [Entry]) -> [MonthTotal] {
        guard let first = entries.map(\.date).min(), let last = entries.map(\.date).max() else { return [] }
        let start = Analysis.startOfMonth(first), end = Analysis.startOfMonth(last)
        let count = (Day.calendar.dateComponents([.month], from: start, to: end).month ?? 0) + 1
        return Analysis.months(entries, count: min(24, max(1, count)), now: last)
    }

    @ViewBuilder private func bars(_ flow: [Entry]) -> some View {
        let months = Self.months(flow), picked = hovered.flatMap { day in months.last { $0.month <= day } }
        let income = picked?.income ?? months.reduce(0) { $0 + $1.income }, expense = picked?.expense ?? months.reduce(0) { $0 + $1.expense }
        Card(title: picked.map { name($0.month) } ?? (months.count == 1 ? name(months[0].month) : "\(months.count) Monate"), name: "bars", area: "charts") {
            if months.isEmpty { Text("Nichts zu zeigen.").foregroundStyle(.secondary) } else {
                HStack(spacing: narrow ? Space.md : Space.xxl) {
                    LegendValue(title: "Einnahmen", cents: income, color: Tone.incomeBar)
                    LegendValue(title: "Ausgaben", cents: expense, color: Tone.expenseBar, flow: .out)
                    LegendValue(title: "Übrig", cents: income - expense)
                }
                MonthBars(months: months, hovered: $hovered, height: 280)
            }
        }
        if months.count > 1 {
            Card(title: "Monate", name: "months", area: "charts") {
                ForEach(months.reversed()) { month in
                    if month.id != months.last?.id { Divider() }
                    Button { model.limits.period = .month(month.month); model.bookingsView = .list } label: {
                        HStack(spacing: Space.md) {
                            Text(name(month.month)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            if !narrow {
                                Amount(cents: month.income).frame(width: Space.text(112), alignment: .trailing)
                                Amount(cents: -month.expense).frame(width: Space.text(112), alignment: .trailing)
                            }
                            Amount(cents: month.income - month.expense, signed: true).fontWeight(.medium).frame(width: Space.text(112), alignment: .trailing)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).help("Umsätze dieses Monats zeigen")
                }
            }
        }
    }

    @ViewBuilder private func ring(_ flow: [Entry]) -> some View {
        let spending = Self.spending(flow, inside: model.categoryID, ledger.tree), sorted = spending.sorted { ($0.value, $1.key?.uuidString ?? "") > ($1.value, $0.key?.uuidString ?? "") }
        let total = max(1, spending.values.reduce(0, +))
        Card(title: "Ausgaben nach Kategorie", name: "ring", area: "charts") {
            if sorted.isEmpty { Text("In diesen Umsätzen gibt es keine Ausgaben.").foregroundStyle(.secondary) } else {
                Flex(vertical: .top, spacing: Space.xxl, lines: Space.xl) {
                    CategoryRing(spending: spending, categories: ledger.categories, size: 260, showsLegend: false)
                        .fixedSize().frame(maxWidth: narrow ? .infinity : nil)
                    VStack(spacing: Space.md) {
                        ForEach(sorted, id: \.key) { id, cents in
                            let category = id.flatMap { ledger.categories[$0] }
                            Button { open(id) } label: {
                                HStack(spacing: Space.md) {
                                    CategoryTile(category: category)
                                    Text(category?.name ?? "Ohne Kategorie").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    Text((Double(cents) / Double(total)).formatted(.percent.precision(.fractionLength(0)).locale(german))).foregroundStyle(.secondary).monospacedDigit()
                                    Amount(cents: cents, flow: .plain).frame(width: Space.text(104), alignment: .trailing)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain).help("Diese Umsätze zeigen")
                        }
                    }
                }
            }
        }
    }

    /// By main category. Inside a category by its subcategories.
    static func spending(_ entries: [Entry], inside: UUID?, _ tree: CategoryTree) -> [UUID?: Int] {
        var sums: [UUID?: Int] = [:]
        for entry in entries { sums[entry.category.map { inside == nil ? tree.root(of: $0) : $0 }, default: 0] -= entry.cents }
        return sums.filter { $0.value > 0 }
    }

    /// The account stays open, only the list gets shorter.
    private func open(_ id: UUID?) {
        if model.categoryID != nil { if let id { model.place = .category(id) } } else { model.filter = id.map(BookingFilter.category) ?? .uncategorized }
        model.bookingsView = .list
    }

    private func name(_ month: Date) -> String { month.formatted(.dateTime.month(.wide).year().locale(german)) }
}

/// An account that holds points and no money.
struct PointsPage: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                Card(title: account.name, name: "points", area: "points") {
                    Text((account.points ?? 0).formatted(.number.locale(german))).font(.display(32)).monospacedDigit()
                    Text(account.pointsDay.map { "Punkte, Stand \(Day.text($0))" } ?? "Punkte, noch nicht abgelesen").foregroundStyle(.secondary)
                    Button("Punktestand ändern …", systemImage: "pencil") { model.sheet = .account(account.uid) }
                }
                Text(ThisDevice.isMac ? "Holst du American Express mit „Alles holen“ und zeigt die Seite deine PAYBACK-Punkte, trägt FinanzVault sie hier ein. Punkte zählen nicht zu deinem Vermögen."
                     : "Der Mac liest die Punkte beim Abruf von American Express ab, hierher kommen sie über den Abgleich. Punkte zählen nicht zu deinem Vermögen.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.margin).gridArea("points")
        }
        .navigationTitle(account.name)
    }
}

/// The page of an account: its bookings, or its points.
struct AccountPlace: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    var body: some View {
        if let account = model.fetch(Account.self).first(where: { $0.uid == id && $0.isPoints }) { PointsPage(account: account) } else { BookingsPage() }
    }
}

/// Money, or points for an account that holds some.
struct AccountValue: View {
    let account: Account, cents: Int
    var body: some View {
        if account.isPoints { Text("\((account.points ?? 0).formatted(.number.locale(german))) °P").monospacedDigit().foregroundStyle(.secondary).lineLimit(1).accessibilityLabel("\(account.points ?? 0) Punkte") } else { Amount(cents: cents) }
    }
}

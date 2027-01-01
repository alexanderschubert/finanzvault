import Charts
import FinanzVaultKit
import SwiftData
import SwiftUI

/// The account cards on the overview can be closed there, or switched off in Settings.
enum OverviewCards {
    static let shown = "overview.cards", open = "overview.cardsOpen"
    /// On the Mac the sidebar already has the accounts.
    #if os(macOS)
    static let startsOpen = false
    #else
    static let startsOpen = true
    #endif
}

struct OverviewPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @Query(sort: \Recurring.next) private var recurring: [Recurring]
    @AppStorage(OverviewCards.shown) private var showsCards = true
    @AppStorage(OverviewCards.open) private var cardsAreOpen = OverviewCards.startsOpen
    @State private var days = 90
    @State private var width: CGFloat = 1000
    @State private var hovered: Date?

    var body: some View {
        Group {
            if accounts.isEmpty { welcome } else { page }
        }
        .navigationTitle("Übersicht")
        .toolbar {
            ToolbarItem { FetchButton() }
            ToolbarItem { PayButton() }
        }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Willkommen bei FinanzVault", systemImage: "circle.hexagongrid")
        } description: {
            Text("Lege ein Konto an, oder übernimm deine Umsätze aus einer anderen Banking-App wie MoneyMoney.")
        } actions: {
            Button("Konto anlegen") { model.sheet = .addAccount }
                .buttonStyle(.borderedProminent)
            Button("Aus anderer App importieren …") { model.sheet = .importGuide }
            Button("Mit Beispieldaten ansehen") { SeedData.insert(into: model) }
        }
    }

    private var page: some View {
        let ledger = model.ledger
        let month = Analysis.months(ledger.flow, count: 1)[0]
        let coming = ComingPayment.list(recurring, accounts, ledger, categories)
        let pairs = model.pairs.value.count, loose = ledger.looseCount
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                WealthCard(points: Analysis.balances(ledger.all, opening: accounts.reduce(0) { $0 + ledger.opening(of: $1) }, days: days),
                           days: $days)
                if showsCards { cardSection(ledger) }
                Flex {
                    StatCard(title: loc("Einnahmen im Monat"), cents: month.income, symbol: "arrow.down.left", color: Tone.incomeBar, area: "overview")
                    StatCard(title: loc("Ausgaben im Monat"), cents: month.expense, symbol: "arrow.up.right", color: Tone.expenseBar, area: "overview", flow: .out)
                    StatCard(title: loc("Übrig"), cents: month.income - month.expense, symbol: "equal", color: Tone.left, area: "overview")
                }
                .fixedSize(horizontal: false, vertical: true)
                if loose > 0 {
                    Button { model.sheet = .assign } label: {
                        Label(loose == 1 ? "1 Umsatz ohne Kategorie zuordnen" : "\(loose) Umsätze ohne Kategorie zuordnen", systemImage: "tag")
                    }
                }
                if pairs > 0 {
                    Button { model.sheet = .transfers } label: {
                        Label(pairs == 1 ? "1 mögliche Umbuchung zwischen deinen Konten prüfen" : "\(pairs) mögliche Umbuchungen zwischen deinen Konten prüfen",
                              systemImage: "arrow.left.arrow.right")
                    }
                }
                // Two columns, one in a narrow window.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.lg, alignment: .top), count: width < 816 ? 1 : 2), spacing: Space.lg) {
                    course(ledger)
                    ring(ledger)
                    latest(ledger)
                    VStack(spacing: Space.lg) {
                        budgets(ledger)
                        if !coming.isEmpty { upcoming(ledger, coming) }
                    }
                }
            }
            .padding(Space.margin)
            .gridArea("overview")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// The accounts as cards, under a title that opens and closes them.
    private func cardSection(_ ledger: Ledger) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Button { withAnimation(.snappy) { cardsAreOpen.toggle() } } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "chevron.right").font(.app(.callout).weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(cardsAreOpen ? 90 : 0)).frame(width: 12)
                    Text("Konten").font(.app(.headline))
                    if !cardsAreOpen { Text("\(accounts.count)").foregroundStyle(.secondary).monospacedDigit() }
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(cardsAreOpen ? "Konten einklappen" : "Konten ausklappen")
            .accessibilityValue(cardsAreOpen ? "Ausgeklappt" : "Eingeklappt")
            .contextMenu { Button("Aus der Übersicht entfernen", systemImage: "eye.slash") { showsCards = false } }
            if cardsAreOpen {
                if narrow {
                    // One row to swipe through, so the numbers below stay close.
                    ScrollView(.horizontal) {
                        HStack(spacing: Space.md) { cards(ledger).containerRelativeFrame(.horizontal) { width, _ in min(320, width * 0.78) } }
                            .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .contentMargins(.horizontal, Space.margin, for: .scrollContent)
                    .scrollClipDisabled()
                    .padding(.horizontal, -Space.margin)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Space.text(180), maximum: Space.text(280)), spacing: Space.lg)], alignment: .leading, spacing: Space.lg) {
                        cards(ledger)
                    }
                }
            }
        }
    }

    private func cards(_ ledger: Ledger) -> some View {
        ForEach(accounts) { account in
            Button { model.place = .account(account.uid) } label: { AccountTile(account: account, cents: ledger.balance(of: account)) }
                .buttonStyle(.plain)
                .help("Umsätze dieses Kontos zeigen")
                .contextMenu { Button("Konto bearbeiten …", systemImage: "pencil") { model.sheet = .account(account.uid) } }
        }
    }

    private func course(_ ledger: Ledger) -> some View {
        let months = Analysis.months(ledger.flow, count: 6)
        let picked = hovered.flatMap { day in months.last { $0.month <= day } }
        let title = picked.map { $0.month.formatted(.dateTime.month(.wide).year().locale(german)) } ?? loc("Letzte 6 Monate")
        return Card(title: title, name: "course", area: "overview") {
            HStack(spacing: Space.xxl) {
                LegendValue(title: loc("Einnahmen"), cents: picked?.income ?? months.reduce(0) { $0 + $1.income }, color: Tone.incomeBar)
                LegendValue(title: loc("Ausgaben"), cents: picked?.expense ?? months.reduce(0) { $0 + $1.expense }, color: Tone.expenseBar, flow: .out)
            }
            MonthBars(months: months, hovered: $hovered, height: 160)
        }
    }

    private func ring(_ ledger: Ledger) -> some View {
        let spent = ledger.mainSpentThisMonth
        return Card(title: loc("Ausgaben in diesem Monat"), name: "ring", area: "overview") {
            if spent.isEmpty {
                Text("In diesem Monat gibt es noch keine Ausgaben.").foregroundStyle(.secondary)
            } else {
                CategoryRing(spending: spent, categories: ledger.categories)
            }
        }
    }

    private func upcoming(_ ledger: Ledger, _ coming: [ComingPayment]) -> some View {
        Card(title: loc("Nächste Zahlungen"), name: "upcoming", area: "overview") {
            ForEach(coming.prefix(5)) { item in
                Button { model.place = item.place } label: {
                    HStack(spacing: Space.md) {
                        PayeeLogo(item.name) { CategoryTile(category: item.category.flatMap { ledger.categories[$0] }) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.name).fontWeight(.medium).lineLimit(1)
                            Text(Day.text(item.date)).font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: Space.sm)
                        Amount(cents: item.cents, signed: true).fontWeight(.medium)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func latest(_ ledger: Ledger) -> some View {
        Card(title: loc("Zuletzt"), name: "latest", area: "overview") {
            if bookings.isEmpty {
                Text("Noch keine Umsätze.").foregroundStyle(.secondary)
                #if os(macOS)
                Button("Kontoumsätze abrufen …") { model.fetchFromBank() }
                #endif
                Button("Umsätze importieren …") { model.choosingFile = true }
            }
            ForEach(Array(bookings.lazy.filter { !$0.isFunding }.prefix(5))) { booking in
                Button {
                    model.show(.all)
                    model.selection = [booking.uid]
                } label: {
                    BookingRow(booking: booking, category: booking.categoryID.flatMap { ledger.categories[$0] }, showsDate: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func budgets(_ ledger: Ledger) -> some View {
        let month = ledger.spentThisMonth
        let spent = Dictionary(categories.map { ($0.uid, ledger.spentOfBudget($0, month: month)) }, uniquingKeysWith: { a, _ in a })
        let planned = categories.filter { $0.budgetCents > 0 }
            .sorted { Double(spent[$0.uid] ?? 0) / Double($0.budgetCents) > Double(spent[$1.uid] ?? 0) / Double($1.budgetCents) }
        return Card(title: loc("Budgets"), name: "budgets", area: "overview") {
            if planned.isEmpty {
                Text("Lege bei einer Kategorie ein Budget fest, pro Monat oder gesamt.").foregroundStyle(.secondary)
                Button("Kategorien öffnen") { model.sidebar = .categories }
            }
            ForEach(planned.prefix(5)) { category in
                BudgetRow(category: category, spent: spent[category.uid] ?? 0)
            }
        }
    }
}

struct BudgetRow: View {
    let category: SpendCategory
    let spent: Int
    var body: some View {
        let left = category.budgetCents - spent
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Label { Text(category.name) } icon: { PackIcon(category: category) }
                Spacer()
                if left < 0 {
                    Label("\(Money.format(-left)) drüber", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Tone.warning)
                } else {
                    Text(category.isTotalBudget ? "noch \(Money.format(left)) von \(Money.format(category.budgetCents))" : "noch \(Money.format(left))").foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            BudgetBar(spent: spent, budget: category.budgetCents, color: CategoryColor.color(category.colorSlot))
        }
    }
}

private struct WealthCard: View {
    @Environment(\.isNarrow) private var narrow
    let points: [BalancePoint]
    @Binding var days: Int
    @State private var hovered: Date?

    var body: some View {
        let point = hovered.flatMap { day in points.last { $0.day <= day } } ?? points.last
        let low = Double(points.map(\.cents).min() ?? 0) / 100, high = Double(points.map(\.cents).max() ?? 0) / 100
        let room = max(1, (high - low) * 0.12)
        let change = (points.last?.cents ?? 0) - (points.first?.cents ?? 0)
        Card(title: "", name: "wealth", area: "overview") {
            Flex(vertical: .top) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(hovered == nil ? "Gesamtvermögen" : "Stand am \(Day.text(point?.day ?? .now))")
                        .foregroundStyle(.secondary)
                    Amount(cents: point?.cents ?? 0).font(.display(32))
                    Text("\(Money.format(change, sign: true)) in \(days) Tagen").foregroundStyle(.secondary).monospacedDigit()
                }
                if !narrow { Spacer() }
                Picker("Zeitraum", selection: $days) {
                    Text("30 Tage").tag(30)
                    Text("90 Tage").tag(90)
                    Text("1 Jahr").tag(365)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: !narrow, vertical: true)
            }
            Chart {
                ForEach(points) { p in
                    AreaMark(x: .value("Tag", p.day), yStart: .value("Unten", low - room), yEnd: .value("Vermögen", Double(p.cents) / 100))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(LinearGradient(colors: [Palette.accent.opacity(0.35), Palette.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Tag", p.day), y: .value("Vermögen", Double(p.cents) / 100))
                        .interpolationMethod(.stepEnd)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: 0x38BDF8), Palette.accent], startPoint: .leading, endPoint: .trailing))
                }
                if hovered != nil, let point {
                    RuleMark(x: .value("Tag", point.day)).foregroundStyle(.tertiary)
                    PointMark(x: .value("Tag", point.day), y: .value("Vermögen", Double(point.cents) / 100))
                        .symbolSize(64)
                }
            }
            .foregroundStyle(Palette.accent)
            .chartXSelection(value: $hovered)
            .chartYScale(domain: (low - room)...(high + room))
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine(); AxisValueLabel(format: euros).font(.app(.caption)) } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: narrow ? 3 : 5)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(german)).font(.app(.caption)) } }
            .frame(height: 160)
            .accessibilityLabel("Vermögensverlauf")
        }
    }
}

/// For names of months and the like, in the language of the app.
let german = Language.locale
/// For days in digits, which stay as German banks write them.
let germanDays = Locale(identifier: "de_DE")
let euros = FloatingPointFormatStyle<Double>.Currency(code: "EUR", locale: german).precision(.fractionLength(0))

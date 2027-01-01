import Charts
import FinanzVaultKit
import SwiftData
import SwiftUI

/// Side by side in the toolbar, or one menu on the iPhone. On the iPad only one of them has room.
private struct BarPicker: ViewModifier {
    @Environment(\.horizontalSizeClass) private var size
    var isSecond = false
    private var isMenu: Bool {
        #if os(iOS)
        size == .compact || isSecond
        #else
        size == .compact
        #endif
    }
    func body(content: Content) -> some View {
        if isMenu { content.pickerStyle(.menu) } else { content.pickerStyle(.segmented) }
    }
}

struct ReportsPage: View {
    #if os(iOS)
    private static let isTouch = true
    #else
    private static let isTouch = false
    #endif
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]
    @State private var count = 6
    @State private var month = Analysis.startOfMonth(.now)
    @State private var hovered: Date?
    @State private var open: Set<UUID> = []

    var body: some View {
        @Bindable var model = model
        let ledger = model.ledger
        let months = Analysis.months(ledger.flow, count: count)
        let start = months[0].month
        let end = Day.calendar.date(byAdding: .month, value: 1, to: months[months.count - 1].month)!
        let spending = Analysis.spending(ledger.mainFlow, from: start, to: end).sorted { $0.value > $1.value }
        Group {
            if bookings.isEmpty {
                ContentUnavailableView("Noch nichts auszuwerten", systemImage: "chart.bar",
                                       description: Text("Sobald Umsätze da sind, siehst du hier Einnahmen und Ausgaben."))
            } else if model.showsMonthReport {
                MonthReportView(ledger: ledger, month: month)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        monthCard(months)
                        categoryCard(spending, Analysis.spending(ledger.flow, from: start, to: end), ledger)
                    }
                    .padding(Space.margin)
                    .gridArea("reports")
                }
            }
        }
        .navigationTitle("Auswertung")
        .onAppear {
            // Snapshots show the rows below the main categories too.
            if ProcessInfo.processInfo.environment["APP_SNAPSHOT"] != nil { open = Set(ledger.tree.roots) }
        }
        .navigationSubtitle("Ohne Umbuchungen zwischen eigenen Konten")
        .toolbar {
            ToolbarItem {
                Picker("Ansicht", selection: $model.showsMonthReport) {
                    Text("Verlauf").tag(false)
                    Text("Monatsbericht").tag(true)
                }
                .modifier(BarPicker())
            }
            // It has a background of its own. On the shared glass of the iPad, two bars lie over each other.
            .sharedBackgroundVisibility(Self.isTouch && !narrow ? .hidden : .automatic)
            ToolbarSpacer(.fixed)
            if model.showsMonthReport {
                ToolbarItem { MonthStepper(month: $month) }
            } else {
              ToolbarItem {
                Picker("Zeitraum", selection: $count) {
                    Text("3 Monate").tag(3)
                    Text("6 Monate").tag(6)
                    Text("12 Monate").tag(12)
                }
                .modifier(BarPicker(isSecond: true))
              }
            }
        }
    }

    private func monthCard(_ months: [MonthTotal]) -> some View {
        let picked = hovered.flatMap { day in months.last { $0.month <= day } }
        let income = picked?.income ?? months.reduce(0) { $0 + $1.income }
        let expense = picked?.expense ?? months.reduce(0) { $0 + $1.expense }
        let title = picked.map { $0.month.formatted(.dateTime.month(.wide).year().locale(german)) } ?? loc("Letzte \(count) Monate")
        return Card(title: title, name: "months", area: "reports") {
            HStack(spacing: narrow ? Space.md : Space.xxl) {
                LegendValue(title: loc("Einnahmen"), cents: income, color: Tone.incomeBar)
                LegendValue(title: loc("Ausgaben"), cents: expense, color: Tone.expenseBar, flow: .out)
                LegendValue(title: loc("Übrig"), cents: income - expense)
            }
            MonthBars(months: months, hovered: $hovered, height: 220)
        }
    }

    private func categoryCard(_ spending: [(key: UUID?, value: Int)], _ detail: [UUID?: Int], _ ledger: Ledger) -> some View {
        let top = max(1, spending.first?.value ?? 1)
        let total = max(1, spending.reduce(0) { $0 + $1.value })
        return Card(title: loc("Wofür das Geld ausgegeben wurde"), name: "categories", area: "reports") {
            if spending.isEmpty { Text("Keine Ausgaben in diesem Zeitraum.").foregroundStyle(.secondary) }
            Flex(vertical: .top, spacing: Space.xxl, lines: Space.xl) {
              if !spending.isEmpty {
                CategoryRing(spending: Dictionary(uniqueKeysWithValues: spending), categories: ledger.categories, size: 200, showsLegend: false)
                    .fixedSize()
                    .frame(maxWidth: narrow ? .infinity : nil)
              }
              VStack(spacing: Space.md) {
            ForEach(spending, id: \.key) { id, cents in
                let children = id.map { ledger.tree.children(of: $0).filter { (detail[$0] ?? 0) > 0 } } ?? []
                let isOpen = id.map(open.contains) ?? false
                HStack(spacing: Space.xs) {
                    Button("Unterkategorien", systemImage: isOpen ? "chevron.down" : "chevron.right") {
                        if let id { if isOpen { open.remove(id) } else { open.insert(id) } }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .opacity(children.isEmpty ? 0 : 1)
                    .disabled(children.isEmpty)
                    .help(isOpen ? "Unterkategorien ausblenden" : "Unterkategorien zeigen")
                    row(id, cents, top, total, ledger)
                }
                if isOpen {
                    ForEach(children.sorted { (detail[$0] ?? 0) > (detail[$1] ?? 0) }, id: \.self) { child in
                        row(child, detail[child] ?? 0, top, total, ledger, isChild: true).padding(.leading, Space.xl)
                    }
                }
            }
              }
            }
        }
    }

    private func row(_ id: UUID?, _ cents: Int, _ top: Int, _ total: Int, _ ledger: Ledger, isChild: Bool = false) -> some View {
        let category = id.flatMap { ledger.categories[$0] }
        return Button { model.show(id.map(BookingFilter.category) ?? .uncategorized) } label: {
            HStack(spacing: Space.md) {
                if isChild { Color.clear.frame(width: 32, height: 20) } else { CategoryTile(category: category) }
                Text(category?.name ?? loc("Ohne Kategorie")).foregroundStyle(isChild ? .secondary : .primary)
                    .frame(width: narrow ? nil : Space.text(120), alignment: .leading).lineLimit(1)
                    .frame(maxWidth: narrow ? .infinity : nil, alignment: .leading)
                if !narrow { GeometryReader { proxy in
                    Capsule().fill((category.map { CategoryColor.color($0.colorSlot) } ?? .secondary).gradient)
                        .opacity(isChild ? 0.6 : 1)
                        .frame(width: max(8, proxy.size.width * Double(cents) / Double(top)), height: isChild ? 4 : 8)
                        .frame(maxHeight: .infinity, alignment: .center)
                } }
                Text((Double(cents) / Double(total)).formatted(.percent.precision(.fractionLength(0)).locale(german)))
                    .foregroundStyle(.secondary).monospacedDigit().frame(width: Space.text(40), alignment: .trailing)
                Amount(cents: cents, flow: .plain).frame(width: Space.text(96), alignment: .trailing)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Umsätze dieser Kategorie zeigen")
    }
}

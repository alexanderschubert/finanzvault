import Charts
import FinanzVaultKit
import SwiftUI

/// Everything that limits the booking list besides the search.
struct BookingLimits: Equatable {
    enum Status: CaseIterable { case all, open, done
        var title: String { switch self { case .all: loc("Alle anzeigen"); case .open: loc("Unerledigt"); case .done: loc("Erledigt") } }
    }
    enum Size: Hashable, CaseIterable { case all, income, expense, over100, over500
        var title: String {
            switch self {
            case .all: loc("Alle anzeigen")
            case .income: loc("Einnahmen")
            case .expense: loc("Ausgaben")
            case .over100: loc("Ab 100 €")
            case .over500: loc("Ab 500 €")
            }
        }
    }

    var period = BookingPeriod.all, status = Status.all, size = Size.all

    func allows(_ booking: Booking, in range: Range<Date>?) -> Bool {
        if let range, !range.contains(booking.date) { return false }
        switch status {
        case .all: break
        case .open: if booking.isDone { return false }
        case .done: if !booking.isDone { return false }
        }
        return switch size {
        case .all: true
        case .income: booking.cents > 0
        case .expense: booking.cents < 0
        case .over100: abs(booking.cents) >= 10_000
        case .over500: abs(booking.cents) >= 50_000
        }
    }
}

/// Name, balance, and the course over time, above the booking list.
struct BookingsHeader: View {
    @Environment(\.isNarrow) private var narrow
    let title: String
    /// The account when only one is shown.
    let account: Account?
    /// Bookings of this account or category, without any filter.
    let entries: [Entry]
    let opening: Int
    /// A category has no balance, so its monthly sums are drawn.
    let isBalance: Bool
    /// The sum of what the bank has announced, nil without any.
    var pending: Int?
    @Binding var period: BookingPeriod
    @AppStorage("bookings.chart") private var showsChart = true
    @AppStorage("bookings.daily") private var isDaily = false
    @State private var hovered: Date?
    #if os(iOS)
    private let isTouch = true
    #else
    private let isTouch = false
    #endif

    var body: some View {
        let daily = isDaily && isBalance
        let points = !isBalance ? Analysis.monthSums(entries) : daily ? Analysis.balances(entries, opening: opening, days: 90) : Analysis.monthEnds(entries, opening: opening)
        let unit: Calendar.Component = daily ? .day : .month
        let point = hovered.flatMap { date in points.first { Day.calendar.isDate($0.day, equalTo: date, toGranularity: unit) } }
        let now = isBalance ? entries.reduce(opening) { $1.date <= .now ? $0 + $1.cents : $0 } : points.last?.cents ?? 0

        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .top, spacing: Space.md) {
                if let provider = account?.bankProvider { BankTile(provider: provider, size: 32) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.app(.title2).weight(.semibold)).lineLimit(1)
                    if let account {
                        let parts = [account.bank, IBAN.format(account.iban)].filter { !$0.isEmpty }
                        if !parts.isEmpty { Text(parts.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled) }
                        if let points = account.pointsText { Label(points, systemImage: "star.circle").foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                Spacer(minLength: Space.md)
                VStack(alignment: .trailing, spacing: 0) {
                    Amount(cents: point?.cents ?? now).font(.display(22))
                    Text(caption(point, daily)).foregroundStyle(.secondary).lineLimit(1)
                    if let pending, point == nil, !narrow {
                        Text("Mit Vorgemerkten \(Money.format(now + pending))").foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                }
                Button(showsChart ? "Verlauf ausblenden" : "Verlauf einblenden", systemImage: showsChart ? "chevron.up" : "chevron.down") { showsChart.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(showsChart ? "Verlauf ausblenden" : "Verlauf einblenden")
            }
            // The iPhone has no room for this beside the name.
            if let pending, narrow {
                HStack {
                    Text("Mit Vorgemerkten")
                    Spacer()
                    Text(Money.format(now + pending)).monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
            if showsChart, points.count > 1 {
                Flex(vertical: .bottom, spacing: Space.md, lines: Space.sm) {
                    chart(points, unit: unit, point: point)
                    if isBalance {
                        Picker("Schritte", selection: $isDaily) {
                            Text("Tage").tag(true)
                            Text("Monate").tag(false)
                        }
                        .modifier(StepStyle()).frame(maxWidth: narrow ? .infinity : nil)
                        .help("Saldo je Tag (90 Tage) oder je Monat")
                    }
                }
            }
        }
        .padding(.horizontal, Space.lg).padding(.top, Space.md)
    }

    private func caption(_ point: BalancePoint?, _ daily: Bool) -> String {
        if let point {
            return daily ? Day.text(point.day) : point.day.formatted(.dateTime.month(.wide).year().locale(german))
        }
        if !isBalance { return loc("in diesem Monat") }
        let last = entries.filter { $0.date <= .now }.map(\.date).max()
        if let text = account?.bankText, let day = account?.bankDay, last.map({ $0 <= day }) ?? true { return text }
        return last.map { loc("Letzter Umsatz \(Day.text($0))") } ?? loc("Noch keine Umsätze")
    }

    private func chart(_ points: [BalancePoint], unit: Calendar.Component, point: BalancePoint?) -> some View {
        let low = min(0, points.map(\.cents).min() ?? 0), high = max(0, points.map(\.cents).max() ?? 0)
        let marks = Set([low, 0, high]).sorted().map { Double($0) / 100 }
        let chosen = period.range()
        return Chart(points) { p in
            BarMark(x: .value("Zeit", p.day, unit: unit), y: .value("Betrag", Double(p.cents) / 100), width: .ratio(0.86))
                .foregroundStyle(p.cents < 0 ? Tone.expenseBar : Tone.incomeBar)
                // The bars outside the chosen time step back.
                .opacity(point?.day == p.day ? 1 : chosen.map { $0.overlaps(p.day..<Day.calendar.date(byAdding: unit, value: 1, to: p.day)!) } ?? true ? 0.8 : 0.25)
                .cornerRadius(2)
                .accessibilityLabel(unit == .day ? Day.text(p.day) : p.day.formatted(.dateTime.month(.wide).year().locale(german)))
                .accessibilityValue(Money.format(p.cents))
        }
        .chartYScale(domain: Double(low) / 100...max(Double(high) / 100, Double(low) / 100 + 1))
        .chartYAxis { AxisMarks(position: .leading, values: marks) { AxisGridLine(); AxisValueLabel(format: euros).font(.app(.caption)) } }
        .chartXAxis {
            if unit == .day {
                AxisMarks(values: .stride(by: .month)) { AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).locale(german)).font(.app(.caption)) }
            } else if points.count <= 18 {
                AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(isTouch ? .narrow : .abbreviated).locale(german), centered: true).font(.app(.caption)) }
            } else {
                AxisMarks(values: .stride(by: .year)) { AxisGridLine(); AxisValueLabel(format: .dateTime.year()).font(.app(.caption)) }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { area in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let place) = phase { hovered = date(at: place, proxy, area) } else { hovered = nil }
                    }
                    .onTapGesture { place in
                        guard let date = date(at: place, proxy, area) else { return }
                        let new: BookingPeriod = unit == .day ? .day(Day.calendar.startOfDay(for: date)) : .month(Analysis.startOfMonth(date))
                        // A second click shows everything again.
                        period = period == new ? .all : new
                    }
            }
        }
        .frame(height: 120)
        .help("Klicke auf einen Balken, um nur diese Umsätze zu sehen")
        .accessibilityLabel(isBalance ? "Verlauf des Kontostands" : "Summe je Monat")
    }

    private func date(at place: CGPoint, _ proxy: ChartProxy, _ area: GeometryProxy) -> Date? {
        guard let plot = proxy.plotFrame.map({ area[$0] }), plot.contains(place) else { return nil }
        return proxy.value(atX: place.x - plot.minX)
    }
}

/// Two radio buttons beside the chart, or a switch below it on touch devices.
private struct StepStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.pickerStyle(.radioGroup).labelsHidden().fixedSize()
        #else
        content.pickerStyle(.segmented).labelsHidden().fixedSize()
        #endif
    }
}

private struct ChipLabel: View {
    let text: String
    let isOn: Bool
    let opens: Bool
    var body: some View {
        HStack(spacing: Space.xs) {
            Text(text).lineLimit(1)
            if opens { Image(systemName: "chevron.down").imageScale(.small) }
        }
        .font(.app(.callout).weight(.medium))
        .foregroundStyle(isOn ? Palette.onAccent : .primary)
        .padding(.horizontal, Space.md)
        .frame(minHeight: 36)
        .background(isOn ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary.opacity(0.08)), in: .capsule)
        .contentShape(.capsule)
    }
}

/// What the list of bookings shows beside name, purpose, and amount. The category and a tag show once they are set, what the bank says under the selected booking.
enum BookingParts { static let categories = "bookings.ribbons", tags = "bookings.tagBadges", bank = "bookings.bankLines", valueDay = "bookings.valueDay", carry = "bookings.carry" }

/// Time, status, amount, and category, in one line below the header.
struct BookingsFilterBar: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    let tree: CategoryTree
    let tags: [String]
    /// Inside a category there is nothing to choose.
    let showsCategories: Bool
    let showsDayBalance: Bool
    @AppStorage("bookings.dayBalance") private var dayBalance = false
    @AppStorage(BookingParts.categories) private var categoriesInList = true
    @AppStorage(BookingParts.tags) private var tagsInList = true
    @AppStorage(BookingParts.bank) private var bankInList = false
    @AppStorage(BookingParts.valueDay) private var valueDayInList = true
    @AppStorage(BookingParts.carry) private var carryInList = true
    @State private var choosing = false
    /// The last choice in the menu opens a window instead.
    private var period: Binding<BookingPeriod> {
        .init(get: { model.limits.period }, set: { if $0 == .custom { choosing = true } else { model.limits.period = $0 } })
    }

    var body: some View {
        @Bindable var model = model
        Group {
            #if os(iOS)
            chips
            #else
            bar
            #endif
        }
        // For pictures of the window.
        .onAppear { if ProcessInfo.processInfo.environment["APP_PERIOD"] != nil { model.limits.period = BookingPeriod.parse("2026") ?? .all; choosing = true } }
        .sheet(isPresented: $choosing) { PeriodSheet(period: $model.limits.period).themed() }
    }

    /// One line to swipe through. Each chip names what it filters.
    private var chips: some View {
        @Bindable var model = model
        return ScrollView(.horizontal) {
            HStack(spacing: Space.sm) {
                if model.isFiltered {
                    Button("Zurücksetzen", systemImage: "xmark.circle.fill") { model.clearFilters() }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
                chip(loc("Zeitraum"), model.limits.period == .all ? nil : periods.first { $0.0 == model.limits.period }?.1) {
                    Picker("Zeitraum", selection: period) {
                        Text("Alle anzeigen").tag(BookingPeriod.all)
                        ForEach(periods, id: \.0) { Text($0.1).tag($0.0) }
                        Text("Jahr oder Datum eingeben …").tag(BookingPeriod.custom)
                    }
                }
                if showsCategories {
                    chip(loc("Kategorie"), model.filter == .all ? nil : name(model.filter)) {
                        Picker("Kategorie", selection: $model.filter) {
                            Text("Alle anzeigen").tag(BookingFilter.all)
                            Text("Ohne Kategorie").tag(BookingFilter.uncategorized)
                            ForEach(tree.ordered, id: \.self) { Text(tree.path(of: $0)).tag(BookingFilter.category($0)) }
                            ForEach(tags, id: \.self) { Text("#\($0)").tag(BookingFilter.tag($0)) }
                        }
                    }
                }
                chip(loc("Betrag"), model.limits.size == .all ? nil : model.limits.size.title) {
                    Picker("Betrag", selection: $model.limits.size) { ForEach(BookingLimits.Size.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                chip(loc("Status"), model.limits.status == .all ? nil : model.limits.status.title) {
                    Picker("Status", selection: $model.limits.status) { ForEach(BookingLimits.Status.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                chip(loc("Ansicht"), model.bookingsView == .list ? nil : model.bookingsView.title) {
                    Picker("Ansicht", selection: $model.bookingsView) { ForEach(ViewChoice.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) } }
                }
                if showsDayBalance {
                    Button { dayBalance.toggle() } label: { ChipLabel(text: loc("Tagessaldo"), isOn: dayBalance, opens: false) }
                }
                Button { categoriesInList.toggle() } label: { ChipLabel(text: loc("Kategorien zeigen"), isOn: categoriesInList, opens: false) }
                Button { tagsInList.toggle() } label: { ChipLabel(text: loc("Tags zeigen"), isOn: tagsInList, opens: false) }
                Button { valueDayInList.toggle() } label: { ChipLabel(text: loc("Wertstellungsdatum zeigen"), isOn: valueDayInList, opens: false) }
                if showsDayBalance { Button { carryInList.toggle() } label: { ChipLabel(text: loc("Übertrag zeigen"), isOn: carryInList, opens: false) } }
                // On a phone they stand in the details of a booking.
                if !narrow { Button { bankInList.toggle() } label: { ChipLabel(text: loc("Angaben der Bank immer"), isOn: bankInList, opens: false) } }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, _ value: String?, @ViewBuilder content: () -> some View) -> some View {
        Menu { content() } label: { ChipLabel(text: value ?? title, isOn: value != nil, opens: true) }
            .accessibilityLabel(title).accessibilityValue(value ?? loc("Alle"))
    }

    private func name(_ filter: BookingFilter) -> String {
        switch filter {
        case .all: loc("Alle")
        case .uncategorized: loc("Ohne Kategorie")
        case .category(let id): tree.path(of: id)
        case .tag(let tag): "#\(tag)"
        }
    }

    private var bar: some View {
        @Bindable var model = model
        return HStack(alignment: .top, spacing: Space.md) {
            FlowRow(spacing: Space.lg, lines: Space.sm) {
                Picker("Zeitraum:", selection: period) {
                    Text("Alle anzeigen").tag(BookingPeriod.all)
                    Divider()
                    ForEach(periods, id: \.0) { Text($0.1).tag($0.0) }
                    Divider()
                    Text("Jahr oder Datum eingeben …").tag(BookingPeriod.custom)
                }
                .fixedSize()
                Picker("Status:", selection: $model.limits.status) {
                    ForEach(BookingLimits.Status.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Picker("Betrag:", selection: $model.limits.size) {
                    ForEach(BookingLimits.Size.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if showsCategories {
                    Picker("Kategorie:", selection: $model.filter) {
                        Text("Alle anzeigen").tag(BookingFilter.all)
                        Text("Ohne Kategorie").tag(BookingFilter.uncategorized)
                        Divider()
                        ForEach(tree.ordered, id: \.self) { Text(tree.path(of: $0)).tag(BookingFilter.category($0)) }
                        if !tags.isEmpty {
                            Divider()
                            ForEach(tags, id: \.self) { Text("#\($0)").tag(BookingFilter.tag($0)) }
                        }
                    }
                    .fixedSize()
                }
                if model.isFiltered { Button("Zurücksetzen", systemImage: "xmark.circle") { model.clearFilters() } }
            }
            Spacer(minLength: 0)
            Menu("Anzeigen", systemImage: "eye") {
                Toggle("Kategorien", isOn: $categoriesInList)
                Toggle("Tags", isOn: $tagsInList)
                Toggle("Wertstellungsdatum", isOn: $valueDayInList)
                if showsDayBalance { Toggle("Übertrag aus dem Vormonat", isOn: $carryInList) }
                Toggle("Angaben der Bank immer", isOn: $bankInList)
            }
            .fixedSize().help("Kategorien, Tags und Angaben der Bank in der Liste ein- oder ausblenden")
            if showsDayBalance {
                Toggle("Tagessaldo", isOn: $dayBalance).toggleStyle(.switch).controlSize(.small).fixedSize()
                    .help("Zeigt den Kontostand am Ende jedes Tages")
            }
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
    }

    /// The usual ones, and the bar that was clicked in the chart.
    private var periods: [(BookingPeriod, String)] {
        let month = Analysis.startOfMonth(.now), year = Day.calendar.dateInterval(of: .year, for: .now)!.start
        var list: [(BookingPeriod, String)] = [
            (.month(month), loc("Dieser Monat")), (.month(Day.calendar.date(byAdding: .month, value: -1, to: month)!), loc("Letzter Monat")),
            (.lastDays(30), loc("Letzte 30 Tage")), (.lastDays(90), loc("Letzte 90 Tage")),
            (.year(year), loc("Dieses Jahr")), (.year(Day.calendar.date(byAdding: .year, value: -1, to: year)!), loc("Letztes Jahr")),
        ]
        let chosen = model.limits.period
        if chosen != .all, !list.contains(where: { $0.0 == chosen }) { list.append((chosen, chosen.title)) }
        return list
    }
}

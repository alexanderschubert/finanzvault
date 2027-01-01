import Charts
import FinanzVaultKit
import SwiftUI

/// Income and expenses per month, side by side.
struct MonthBars: View {
    let months: [MonthTotal]
    @Binding var hovered: Date?
    var height: CGFloat = 200

    var body: some View {
        Chart(months) { month in
            bar(month.month, month.income, loc("Einnahmen"))
            bar(month.month, month.expense, loc("Ausgaben"))
        }
        .chartForegroundStyleScale([loc("Einnahmen"): Tone.incomeBar, loc("Ausgaben"): Tone.expenseBar])
        .chartLegend(.hidden)
        .chartXSelection(value: $hovered)
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(); AxisValueLabel(format: euros).font(.app(.caption)) } }
        .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(.abbreviated).locale(german), centered: true).font(.app(.caption)) } }
        .frame(height: height)
        .accessibilityLabel("Einnahmen und Ausgaben je Monat")
    }

    private func bar(_ month: Date, _ cents: Int, _ kind: String) -> some ChartContent {
        BarMark(x: .value("Monat", month, unit: .month), y: .value("Betrag", Double(cents) / 100), width: .ratio(0.7))
            .position(by: .value("Art", kind))
            .foregroundStyle(by: .value("Art", kind))
            .cornerRadius(4)
    }
}

struct LegendValue: View {
    let title: String
    let cents: Int
    var color: Color?
    var flow = AmountFlow.auto
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title).foregroundStyle(.secondary)
            }
            Amount(cents: cents, flow: flow).font(.app(.title3).weight(.semibold)).minimumScaleFactor(0.7)
        }
    }
}

/// Spending by category as a ring, with names and amounts beside it.
struct CategoryRing: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var narrow
    let spending: [UUID?: Int]
    let categories: [UUID: SpendCategory]
    var size: CGFloat = 176
    var showsLegend = true

    private struct Slice: Identifiable { let id: String, name: String, cents: Int, color: Color, filter: BookingFilter? }

    /// The five largest, the rest together.
    private var slices: [Slice] {
        let sorted = spending.sorted { $0.value > $1.value }
        // A lone sixth category keeps its own name.
        let keep = sorted.count == 6 ? 6 : 5
        var result = sorted.prefix(keep).map { id, cents in
            let c = id.flatMap { categories[$0] }
            return Slice(id: id?.uuidString ?? "none", name: c?.name ?? loc("Ohne Kategorie"), cents: cents,
                         color: c.map { CategoryColor.color($0.colorSlot) } ?? Color(light: 0x94A0B2, dark: 0x748195),
                         filter: id.map(BookingFilter.category) ?? .uncategorized)
        }
        let rest = sorted.dropFirst(keep).reduce(0) { $0 + $1.value }
        if rest > 0 { result.append(.init(id: "rest", name: loc("Andere"), cents: rest, color: Color(light: 0xCBD3DF, dark: 0x566174), filter: nil)) }
        return result
    }

    var body: some View {
        let slices = slices, total = max(1, slices.reduce(0) { $0 + $1.cents })
        Flex(spacing: Space.lg, lines: Space.lg) {
            Chart(slices) { slice in
                SectorMark(angle: .value("Betrag", slice.cents), innerRadius: .ratio(0.68), angularInset: 1)
                    .cornerRadius(3)
                    .foregroundStyle(slice.color)
                    .accessibilityLabel(slice.name)
                    .accessibilityValue(Money.format(slice.cents))
            }
            .chartLegend(.hidden)
            .overlay {
                VStack(spacing: 0) {
                    Text("Ausgaben").font(.app(.callout)).foregroundStyle(.secondary)
                    Text((Double(total) / 100).formatted(euros)).font(.display(20)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                }
                .frame(width: size * 0.6)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: narrow && showsLegend ? .infinity : nil)
            if showsLegend {
                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(slices) { slice in
                        Button { if let filter = slice.filter { model.show(filter) } } label: {
                            HStack(spacing: Space.sm) {
                                Circle().fill(slice.color).frame(width: 8, height: 8)
                                Text(slice.name).lineLimit(1)
                                Spacer(minLength: 0)
                                Text((Double(slice.cents) / Double(total)).formatted(.percent.precision(.fractionLength(0)).locale(german)))
                                    .foregroundStyle(.secondary).monospacedDigit().fixedSize()
                                Amount(cents: slice.cents, flow: .plain).fixedSize()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Debt over the years until the last installment.
struct DebtChart: View {
    @Environment(\.isNarrow) private var narrow
    struct Point: Identifiable { let date: Date, cents: Int; var id: Date { date } }
    let points: [Point]
    @State private var hovered: Date?

    /// `left` is the debt of today. Where it is not what the plan says, the whole course moves with it.
    static func points(_ schedules: [(terms: LoanTerms, plan: [Installment], left: Int)], now: Date = .now) -> [Point] {
        guard let last = schedules.compactMap({ $0.plan.last?.date }).max(), last > now else { return [] }
        let moved = schedules.map { $0.left - $0.terms.remaining(on: now, in: $0.plan) }
        var result: [Point] = [], date = now
        while result.count < 600 {
            let day = min(date, last)
            result.append(.init(date: day, cents: zip(schedules, moved).reduce(0) { $0 + max(0, $1.0.terms.remaining(on: day, in: $1.0.plan) + $1.1) }))
            if day == last { break }
            date = Day.calendar.date(byAdding: .month, value: 1, to: date)!
        }
        return result
    }

    var body: some View {
        let point = hovered.flatMap { day in points.last { $0.date <= day } }
        VStack(alignment: .leading, spacing: Space.md) {
            LegendValue(title: point.map { loc("Restschuld \($0.date.formatted(.dateTime.month(.wide).year().locale(german)))") } ?? loc("Restschuld heute"),
                        cents: point?.cents ?? points.first?.cents ?? 0, flow: .out)
            Chart(points) { p in
                AreaMark(x: .value("Monat", p.date), y: .value("Restschuld", Double(p.cents) / 100))
                    .foregroundStyle(LinearGradient(colors: [Tone.debt.opacity(0.35), Tone.debt.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Monat", p.date), y: .value("Restschuld", Double(p.cents) / 100))
                    .foregroundStyle(Tone.debt).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                if let point, point.id == p.id {
                    PointMark(x: .value("Monat", p.date), y: .value("Restschuld", Double(p.cents) / 100)).foregroundStyle(Tone.debt).symbolSize(64)
                }
            }
            .chartXSelection(value: $hovered)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine(); AxisValueLabel(format: euros).font(.app(.caption)) } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: narrow ? 3 : 6)) { AxisValueLabel(format: .dateTime.month(.abbreviated).year().locale(german)).font(.app(.caption)) } }
            .frame(height: 160)
            .accessibilityLabel("Verlauf der Restschuld")
        }
    }
}

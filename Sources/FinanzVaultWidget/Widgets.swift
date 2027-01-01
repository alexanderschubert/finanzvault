import FinanzVaultKit
import SwiftUI
import WidgetKit

@main
struct FinanzVaultWidgets: WidgetBundle {
    var body: some Widget {
        BalanceWidget()
        MonthWidget()
        BookingsWidget()
        LoansWidget()
        BudgetsWidget()
    }
}

struct Numbers: TimelineEntry {
    let date: Date
    /// nil while the app does not share anything.
    let data: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Numbers { Numbers(date: .now, data: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Numbers) -> Void) {
        completion(Numbers(date: .now, data: WidgetStore.read() ?? (context.isPreview ? .sample : nil)))
    }

    /// The app asks for a new timeline whenever its numbers change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Numbers>) -> Void) {
        completion(Timeline(entries: [Numbers(date: .now, data: WidgetStore.read())], policy: .never))
    }
}

struct BalanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "balance", provider: Provider()) { entry in Frame(entry: entry) { BalanceView(data: $0) } }
            .configurationDisplayName("Vermögen und Konten")
            .description("Dein Gesamtvermögen und die Kontostände.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct MonthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "month", provider: Provider()) { entry in Frame(entry: entry) { MonthView(data: $0) } }
            .configurationDisplayName("Dieser Monat")
            .description("Einnahmen, Ausgaben und was übrig bleibt.")
            #if os(iOS)
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
            #else
            .supportedFamilies([.systemSmall, .systemMedium])
            #endif
    }
}

struct BookingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "bookings", provider: Provider()) { entry in Frame(entry: entry) { BookingsView(data: $0) } }
            .configurationDisplayName("Letzte Umsätze")
            .description("Die neuesten Umsätze aller Konten.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct LoansWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "loans", provider: Provider()) { entry in Frame(entry: entry) { MetersView(data: $0, isLoans: true) } }
            .configurationDisplayName("Kredite")
            .description("Restschuld und Fortschritt. Welche Kredite, wählst du in den Einstellungen von FinanzVault.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BudgetsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "budgets", provider: Provider()) { entry in Frame(entry: entry) { MetersView(data: $0, isLoans: false) } }
            .configurationDisplayName("Budgets")
            .description("Was von deinen Budgets verbraucht ist. Welche, wählst du in den Einstellungen von FinanzVault.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: Views

/// The background, and a hint while nothing is shared.
struct Frame<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    let entry: Numbers
    @ViewBuilder let content: (WidgetSnapshot) -> Content

    var body: some View {
        Group {
            if let data = entry.data {
                content(data)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("FinanzVault", systemImage: "lock.fill").font(.headline)
                    Text("Schalte Widgets in den Einstellungen der App ein.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color.green.opacity(0.16), Color.blue.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(.background)
        }
    }
}

/// An amount in the colors of the app. Hidden where the system hides private content.
struct Cents: View {
    @Environment(\.colorScheme) private var scheme
    let cents: Int
    var colored = true
    /// Big numbers get smaller before they are cut off. In lists all stay the same size.
    var shrinks = false
    var body: some View {
        Text(Money.format(cents)).monospacedDigit().lineLimit(1).minimumScaleFactor(shrinks ? 0.6 : 1)
            .foregroundStyle(!colored || cents == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(cents < 0 ? red : green))
            .privacySensitive()
    }

    // The system's green and red are too pale on a light background.
    private var green: Color { scheme == .dark ? Color(red: 0.44, green: 0.82, blue: 0.55) : Color(red: 0.10, green: 0.45, blue: 0.24) }
    private var red: Color { scheme == .dark ? Color(red: 1.00, green: 0.54, blue: 0.50) : Color(red: 0.72, green: 0.17, blue: 0.15) }
}

struct Row: View {
    let line: WidgetSnapshot.Line
    var body: some View {
        HStack(spacing: 8) {
            Text(line.name).lineLimit(1)
            Spacer(minLength: 4)
            if let date = line.date { Text(date, format: .dateTime.day(.twoDigits).month(.twoDigits)).foregroundStyle(.secondary).monospacedDigit() }
            Cents(cents: line.cents).fontWeight(.medium).layoutPriority(1)
        }
        .font(.subheadline)
    }
}

struct BalanceView: View {
    @Environment(\.widgetFamily) private var family
    let data: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Gesamtvermögen").font(.caption).foregroundStyle(.secondary)
            Cents(cents: data.total, shrinks: true).font(.system(family == .systemLarge ? .title : .title2, design: .rounded)).fontWeight(.bold)
            Spacer(minLength: 4)
            if family == .systemSmall {
                Text("Stand \(data.updated, format: .dateTime.day().month(.abbreviated).hour().minute())").font(.caption2).foregroundStyle(.secondary)
            } else {
                let room = family == .systemLarge ? 9 : 3
                VStack(spacing: family == .systemLarge ? 8 : 4) {
                    ForEach(Array(data.accounts.prefix(room).enumerated()), id: \.offset) { Row(line: $1) }
                }
                if family == .systemLarge { Spacer(minLength: 0) }
            }
        }
    }
}

struct MonthView: View {
    @Environment(\.widgetFamily) private var family
    let data: WidgetSnapshot

    private var name: String { data.month.formatted(.dateTime.month(.wide)) }
    /// The plan knows what still comes, so it wins over the plain difference.
    private var left: (title: String, cents: Int) { data.planFree.map { (loc("Frei laut Plan"), $0) } ?? (loc("Übrig"), data.income + data.expense) }

    var body: some View {
        switch family {
        case .systemMedium:
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Cents(cents: left.cents, shrinks: true).font(.system(.title, design: .rounded)).fontWeight(.bold)
                Text(left.title).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack {
                    value(loc("Einnahmen"), data.income)
                    Spacer()
                    value(loc("Ausgaben"), data.expense)
                }
            }
        #if os(iOS)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                Text(left.title).font(.headline)
                Cents(cents: left.cents, colored: false).font(.title3.weight(.semibold))
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
        #endif
        default:
            VStack(alignment: .leading, spacing: 0) {
                Text(left.title).font(.caption).foregroundStyle(.secondary)
                Cents(cents: left.cents, shrinks: true).font(.system(.title2, design: .rounded)).fontWeight(.bold)
                Spacer(minLength: 8)
                Text("Ausgaben \(name)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Cents(cents: data.expense, shrinks: true).font(.callout).fontWeight(.medium)
            }
        }
    }

    private func value(_ title: String, _ cents: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Cents(cents: cents).font(.headline)
        }
    }
}

struct BookingsView: View {
    @Environment(\.widgetFamily) private var family
    let data: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Letzte Umsätze").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            VStack(spacing: family == .systemLarge ? 10 : 6) {
                ForEach(Array(data.bookings.prefix(family == .systemLarge ? 10 : 4).enumerated()), id: \.offset) { Row(line: $1) }
            }
            if data.bookings.isEmpty { Text("Noch keine Umsätze.").font(.callout) }
            Spacer(minLength: 0)
        }
    }
}

/// Loans or budgets, each with a bar. A loan fills up as it is paid off, a budget as it is spent.
struct MetersView: View {
    @Environment(\.widgetFamily) private var family
    let data: WidgetSnapshot
    let isLoans: Bool

    private var list: [WidgetSnapshot.Meter] { (isLoans ? data.loans : data.budgets) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isLoans ? "Kredite" : "Budgets \(data.month.formatted(.dateTime.month(.wide)))").lineLimit(1)
                Spacer(minLength: 4)
                // One line says it all when there is only one.
                if isLoans, list.count > 1, family != .systemSmall {
                    Text("Restschuld")
                    Cents(cents: list.reduce(0) { $0 + $1.cents }, colored: false)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if list.isEmpty {
                Spacer(minLength: 4)
                Text(isLoans ? "Keine Kredite gewählt." : "Keine Budgets gewählt.").font(.callout)
                Spacer(minLength: 0)
            } else if family == .systemSmall, list.count == 1 {
                single(list[0])
            } else {
                let room = family == .systemLarge ? 6 : 3
                if family == .systemLarge { Color.clear.frame(height: 12) } else { Spacer(minLength: 4) }
                VStack(spacing: family == .systemLarge ? 12 : 8) {
                    ForEach(Array(list.prefix(room).enumerated()), id: \.offset) { line($1) }
                }
                Spacer(minLength: 0)
                if family == .systemLarge, list.count > room { Text("und \(list.count - room) weitere").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func single(_ item: WidgetSnapshot.Meter) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.name).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            Cents(cents: item.cents, colored: false, shrinks: true).font(.system(.title2, design: .rounded)).fontWeight(.bold)
            Text("von \(Money.format(item.whole))").font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
            Meter(share: share(item), isOver: isOver(item)).padding(.vertical, 8)
            Text(note(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func line(_ item: WidgetSnapshot.Meter) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(item.name).lineLimit(1)
                Spacer(minLength: 2)
                if family == .systemSmall {
                    Text("\(percent(item)) %").foregroundStyle(.secondary).monospacedDigit().privacySensitive()
                } else {
                    Cents(cents: item.cents, colored: false).fontWeight(.medium).layoutPriority(1)
                    if !isLoans { Text("von \(Money.format(item.whole))").foregroundStyle(.secondary).monospacedDigit().lineLimit(1).privacySensitive() }
                }
            }
            .font(family == .systemSmall ? .caption : .subheadline)
            Meter(share: share(item), isOver: isOver(item))
            if family == .systemLarge {
                Text(note(item)).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
            }
        }
    }

    /// Paid off or spent, 1 is all of it. Above 1 only for a budget.
    private func share(_ item: WidgetSnapshot.Meter) -> Double {
        guard item.whole > 0 else { return 0 }
        return max(0, Double(isLoans ? item.whole - item.cents : item.cents) / Double(item.whole))
    }
    /// Rounded down, so a loan is never paid off too early.
    private func percent(_ item: WidgetSnapshot.Meter) -> Int { Int((share(item) * 100).rounded(.down)) }
    private func isOver(_ item: WidgetSnapshot.Meter) -> Bool { !isLoans && item.cents > item.whole }

    private func note(_ item: WidgetSnapshot.Meter) -> String {
        if isLoans {
            if item.cents <= 0 { return loc("abbezahlt") }
            return loc("\(percent(item)) % getilgt") + (item.end.map { loc(", bis \($0.formatted(.dateTime.month(.abbreviated).year()))") } ?? "")
        }
        return isOver(item) ? loc("\(Money.format(item.cents - item.whole)) drüber") : loc("\(Money.format(item.whole - item.cents)) übrig")
    }
}

struct Meter: View {
    let share: Double, isOver: Bool
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.quaternary)
            Capsule().fill(isOver ? Color(red: 0.86, green: 0.27, blue: 0.27) : Color(red: 0.09, green: 0.58, blue: 0.44))
                .frame(width: proxy.size.width * min(1, share))
        }
        .frame(height: 4)
        .privacySensitive()
        .accessibilityElement()
        .accessibilityLabel("Fortschritt")
        .accessibilityValue("\(Int((share * 100).rounded())) Prozent")
    }
}

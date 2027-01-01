import FinanzVaultKit
import SwiftUI

extension BookingPeriod {
    /// Stands for "type it yourself" in the menus.
    static let custom = BookingPeriod.span(nil, nil)

    /// The way `parse` understands it again.
    var title: String {
        switch self {
        case .all, .span(nil, nil): loc("Alle anzeigen")
        case .lastDays(let days): loc("Letzte \(days) Tage")
        case .month(let date): date.formatted(.dateTime.month(.wide).year().locale(german))
        case .year(let date): String(Day.calendar.component(.year, from: date))
        case .day(let date): Day.text(date)
        case .span(let first?, let last?): "\(Day.text(first)) – \(Day.text(last))"
        case .span(let first?, nil): loc("ab \(Day.text(first))")
        case .span(nil, let last?): loc("bis \(Day.text(last))")
        }
    }
}

/// A period of one's own: typed as year, month, day, or stretch, or chosen in two calendars.
struct PeriodSheet: View {
    @Binding var period: BookingPeriod
    @State private var text = ""
    @State private var first = Day.calendar.startOfDay(for: .now)
    @State private var last = Day.calendar.startOfDay(for: .now)

    var body: some View {
        let typed = BookingPeriod.parse(text), isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
        FormSheet(title: loc("Zeitraum"), confirm: loc("Anzeigen"), valid: typed != nil, action: { if let typed { period = typed } }) {
            Section {
                Field(loc("Jahr oder Datum"), text: $text, prompt: Text("z. B. 2024"))
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
            } footer: {
                Text(isEmpty ? loc("Zum Beispiel 2024, 03.2024, 15.03.2024, 2022 – 2024 oder ab 2023.") : typed.map(Self.explain) ?? loc("Das ist kein Jahr oder Datum. Schreibe zum Beispiel 2024, 03.2024 oder 15.03.2024."))
                    .foregroundStyle(typed == nil && !isEmpty ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            Section("Oder im Kalender wählen") {
                DatePicker("Von", selection: .init(get: { first }, set: { first = $0; last = max(last, $0); write() }), displayedComponents: .date)
                DatePicker("Bis", selection: .init(get: { last }, set: { last = $0; first = min(first, $0); write() }), displayedComponents: .date)
            }
        }
        .onAppear {
            if period != .all { text = period.title; follow(period) }
            if BookingPeriod.parse(text) == nil { text = "" }
        }
        .onChange(of: text) { if let typed = BookingPeriod.parse(text) { follow(typed) } }
    }

    private static func explain(_ period: BookingPeriod) -> String {
        guard let range = period.range() else { return "" }
        let end = range.upperBound == .distantFuture ? nil : Day.calendar.date(byAdding: .day, value: -1, to: range.upperBound)
        if range.lowerBound == .distantPast { return loc("Zeigt alles bis \(Day.text(end ?? .now)).") }
        guard let end else { return loc("Zeigt alles ab \(Day.text(range.lowerBound)).") }
        return range.lowerBound == end ? loc("Zeigt nur den \(Day.text(end)).") : loc("Zeigt \(Day.text(range.lowerBound)) bis \(Day.text(end)).")
    }

    /// The calendars show what was typed.
    private func follow(_ period: BookingPeriod) {
        guard let range = period.range() else { return }
        if range.lowerBound != .distantPast { first = range.lowerBound }
        if range.upperBound != .distantFuture { last = Day.calendar.date(byAdding: .day, value: -1, to: range.upperBound)! }
        // An open side has no day of its own.
        if first > last { if range.lowerBound == .distantPast { first = last } else { last = first } }
    }

    private func write() { text = BookingPeriod.span(first, last).title }
}

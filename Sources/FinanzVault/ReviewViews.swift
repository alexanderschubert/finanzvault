import FinanzVaultKit
import SwiftData
import SwiftUI

/// One month next to a usual one, with remarks in words.
struct MonthReportView: View {
    let ledger: Ledger
    let month: Date

    var body: some View {
        let transfers = Set(ledger.categories.values.filter(\.isTransfer).map(\.uid))
        let rows = ledger.bookings.filter { b in !(b.categoryID.map(transfers.contains) ?? false) }
            .map { MonthReport.Row(entry: Entry(date: $0.date, cents: $0.cents, category: $0.categoryID.map(ledger.tree.root)), title: $0.title) }
        let report = MonthReport(rows, month: month)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                Flex {
                    stat(loc("Einnahmen"), report.total.income, report.usual?.income, "arrow.down.left", Tone.incomeBar)
                    stat(loc("Ausgaben"), report.total.expense, report.usual?.expense, "arrow.up.right", Tone.expenseBar)
                    Card(title: "", name: "rate", area: "report") {
                        HStack(spacing: Space.lg) {
                            Ring(ratio: max(0, report.savingsRate ?? 0) / 100) {
                                Text(report.savingsRate.map { "\(Int($0.rounded())) %" } ?? "–").font(.app(.callout).weight(.semibold)).monospacedDigit()
                            }
                            .frame(width: Space.text(68), height: Space.text(68))
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Sparquote").foregroundStyle(.secondary)
                                Text(report.savingsRate == nil ? "Noch keine Einnahmen" : "\(Money.format(report.total.income - report.total.expense)) übrig")
                                    .fontWeight(.medium)
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                let spending = Analysis.spending(rows.map(\.entry), from: Analysis.startOfMonth(month), to: Day.calendar.date(byAdding: .month, value: 1, to: Analysis.startOfMonth(month))!)
                if !spending.isEmpty {
                    Card(title: loc("Ausgaben nach Kategorie"), name: "ring", area: "report") {
                        CategoryRing(spending: spending, categories: ledger.categories)
                    }
                }
                Card(title: loc("Auffällig"), name: "notable", area: "report") {
                    if report.usual == nil {
                        Text("Für einen Vergleich fehlen noch ältere Umsätze.").foregroundStyle(.secondary)
                    } else if report.notable.isEmpty {
                        Text("Alles im üblichen Rahmen.").foregroundStyle(.secondary)
                    }
                    ForEach(report.notable, id: \.category) { change in
                        let category = change.category.flatMap { ledger.categories[$0] }
                        HStack(spacing: Space.md) {
                            CategoryTile(category: category)
                            Text("\(category?.name ?? loc("Ohne Kategorie")): \(abs(change.percent)) % \(change.percent > 0 ? loc("mehr") : loc("weniger")) als üblich")
                            Spacer()
                            Text("\(Money.format(change.cents)) statt \(Money.format(change.usual))").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                HStack(alignment: .top, spacing: Space.lg) {
                    Card(title: loc("Größte Ausgaben"), name: "largest", area: "report") {
                        if report.largest.isEmpty { Text("Keine Ausgaben.").foregroundStyle(.secondary) }
                        ForEach(Array(report.largest.enumerated()), id: \.offset) { _, row in
                            AmountLine(title: row.title, cents: row.entry.cents)
                        }
                    }
                    Card(title: loc("Neue Empfänger"), name: "new", area: "report") {
                        if report.newPayees.isEmpty { Text("Niemand Neues in diesem Monat.").foregroundStyle(.secondary) }
                        ForEach(report.newPayees.prefix(8), id: \.self) { Text($0).lineLimit(1) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.margin)
            .gridArea("report")
        }
    }

    private func stat(_ title: String, _ cents: Int, _ usual: Int?, _ symbol: String, _ color: Color) -> some View {
        StatCard(title: title, cents: cents, symbol: symbol, color: color, area: "report",
                 detail: usual.map { loc("üblich \(Money.format($0))") } ?? loc("Kein Vergleich"), flow: title == loc("Ausgaben") ? .out : .auto)
    }
}

struct TransferSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var bookings: [Booking]
    @Query private var accounts: [Account]

    var body: some View {
        let byID = Dictionary(bookings.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary(accounts.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let pairs = model.transferPairs()
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Umbuchungen erkennen").font(.app(.title2).weight(.semibold))
                Text("Gleicher Betrag, zwei eigene Konten, höchstens sieben Tage Abstand. Umbuchungen zählen nicht als Einnahme oder Ausgabe.")
                    .foregroundStyle(.secondary)
            }
            if pairs.isEmpty {
                ContentUnavailableView("Nichts zu prüfen", systemImage: "checkmark.circle").frame(height: 160)
            } else {
                List(pairs) { pair in
                    Flex {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(names[pair.out.account] ?? "–") → \(names[pair.into.account] ?? "–")").fontWeight(.medium)
                            Text("\(Day.text(pair.out.date)) \(byID[pair.out.id]?.title ?? "") · \(Day.text(pair.into.date)) \(byID[pair.into.id]?.title ?? "")")
                                .font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Amount(cents: pair.into.cents, flow: .plain)
                        HStack {
                            Button("Ignorieren") { model.dismiss(pair) }
                            Button("Umbuchung") { model.confirm(pair) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, Space.xs)
                }
                .sheetList(280)
            }
            HStack {
                Spacer()
                if pairs.count > 1 { Button("Alle übernehmen") { pairs.forEach(model.confirm) } }
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.margin)
        .sheetWidth(620)
        .noInitialFocus()
    }
}

import FinanzVaultKit
import SwiftUI

/// Our balance differs from that of the bank: shows what may be the reason and offers to fix it.
/// Nothing changes before the person takes over.
struct BalanceAligner: View {
    let run: BankRun
    let result: BankResult
    let bank: Int
    @State private var isOpen = false

    var body: some View {
        let counted = result.counted ?? 0, rest = result.rest
        LabeledContent("Danach in FinanzVault") { Amount(cents: result.aligns ? bank : counted) }
        if rest == 0 || result.aligns {
            Label(rest == 0 ? "Jetzt stimmt der Kontostand mit der Bank überein." : "Der Anfangssaldo ändert sich um \(Money.format(rest, sign: true)). Dann stimmt der Kontostand.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Tone.income).fixedSize(horizontal: false, vertical: true)
        } else {
            Label("Unterschied \(Money.format(-rest, sign: true)). Vielleicht fehlt eine ältere Buchung oder eine ist doppelt.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
        }
        if !isOpen, !result.aligns, result.removing.isEmpty {
            Button("Angleichen …") { isOpen = true }.help("Mögliche Gründe zeigen und den Kontostand anpassen")
        } else {
            if !result.doubts.isEmpty {
                Text("Prüfe zuerst diese Buchungen. Angehakte werden entfernt.").font(.app(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(result.doubts) { doubt in
                    Toggle(isOn: .init(get: { result.removing.contains(doubt.id) }, set: { on in run.change(result.id) { if on { $0.removing.insert(doubt.id) } else { $0.removing.remove(doubt.id) } } })) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(doubt.booking.name).lineLimit(1)
                                Text(Self.reason(doubt)).font(.app(.callout)).foregroundStyle(doubt.solves ? AnyShapeStyle(Tone.unsure) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: Space.sm)
                            Amount(cents: doubt.booking.cents)
                        }
                    }
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                }
            }
            if rest != 0 {
                Toggle(isOn: .init(get: { result.aligns }, set: { on in run.change(result.id) { $0.aligns = on } })) {
                    Text("Anfangssaldo um \(Money.format(rest, sign: true)) ändern")
                    Text(result.doubts.isEmpty ? "Keine doppelte Buchung gefunden. Meist fehlt der Stand von vor dem ersten Umsatz." : "Wenn oben nichts doppelt ist. Meist fehlt der Stand von vor dem ersten Umsatz.")
                }
            }
        }
    }

    static func reason(_ doubt: DoubtfulBookings.Doubt) -> String {
        let text = switch doubt.reason {
        case .notAtBank: "\(Day.text(doubt.booking.date)), steht nicht in der Liste der Bank"
        case .twin(let day): "\(Day.text(doubt.booking.date)), gleicher Betrag auch am \(Day.text(day))"
        }
        return text + (doubt.solves ? ". Das erklärt den Unterschied genau." : "")
    }
}

import FinanzVaultKit
import SwiftUI

/// The bookings here add up to something else than the bank says. The balance of the bank counts
/// either way; a doubled booking would still be wrong in the reports, so the person can remove it.
struct BalanceNote: View {
    let run: BankRun
    let result: BankResult
    let bank: Int
    @State private var isOpen = false

    var body: some View {
        Label("Der Stand der Bank gilt. Deine Umsätze ergeben \(Money.format(result.ours ?? 0)), FinanzVault gleicht das aus.", systemImage: "checkmark.circle.fill")
            .foregroundStyle(Tone.income).fixedSize(horizontal: false, vertical: true)
        if !result.doubts.isEmpty {
            if !isOpen, result.removing.isEmpty {
                Button("Mögliche doppelte Umsätze prüfen …") { isOpen = true }
            } else {
                Text("Angehakte werden entfernt.").font(.app(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        }
    }

    static func reason(_ doubt: DoubtfulBookings.Doubt) -> String {
        let text = switch doubt.reason {
        case .notAtBank: loc("\(Day.text(doubt.booking.date)), steht nicht in der Liste der Bank")
        case .twin(let day): loc("\(Day.text(doubt.booking.date)), gleicher Betrag auch am \(Day.text(day))")
        }
        return text + (doubt.solves ? loc(". Das erklärt den Unterschied genau.") : "")
    }
}

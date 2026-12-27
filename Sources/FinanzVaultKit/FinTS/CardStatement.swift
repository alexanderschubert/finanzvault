import Foundation

/// Credit card transactions. There are two forms: DIKKU, which savings banks
/// and others made up, and HIKKU, the later standard. Both answer with the
/// card number, the balance, and one group per transaction from element 6 on.
enum CardStatement {
    static func read(_ segment: Segment) -> BankStatement {
        var out = BankStatement()
        if segment.text(3, 2).isEmpty || segment.text(3, 2) == "EUR", let cents = BankStatement.cents(segment.text(3, 1)) {
            out.balance = segment.text(3, 0) == "D" ? -cents : cents
        }
        let isStandard = segment.name == "HIKKU"
        for group in segment.elements.dropFirst(5) where group.count > 1 {
            var f = group.map(\.text) + Array(repeating: "", count: max(0, 24 - group.count))
            // Without a foreign amount, its three places may shrink to one.
            if isStandard, f[5].isEmpty, !["C", "D"].contains(f[11]), ["C", "D"].contains(f[9]) { f.insert(contentsOf: ["", ""], at: 5) }
            // Where the parts are: day, amount, foreign amount.
            let (when, amount, foreign) = isStandard ? (2, 9, 5) : (1, 8, 4)
            // The mark J or N near the end says whether a payment is on a bill, not whether it is booked.
            // Only a missing booking day, or the word itself, means pending.
            let booked = isStandard ? f[2] : f[2].isEmpty ? "" : f[1]
            guard let date = day(f[when]) ?? day(f[1]), let cents = BankStatement.cents(f[amount]), ["C", "D"].contains(f[amount + 2]) else { out.unreadable += 1; continue }
            guard f[amount + 1] == "EUR" else { out.foreign += 1; continue }
            var texts = isStandard ? [f[21]] + f[12...19] : [f[11], f[12]]
            texts = texts.map(BankStatement.squeeze).filter { !$0.isEmpty }
            let other = f[foreign + 1]
            // Some banks already write the foreign amount into the text.
            if !other.isEmpty, other != "EUR", !f[foreign].isEmpty, !texts.contains(where: { $0.contains(other) }) {
                texts.append("\(BankStatement.cents(f[foreign]).map(Money.plain) ?? f[foreign]) \(other)")
            }
            let item = ImportedBooking(date: date, payee: texts.first ?? "Kartenumsatz", purpose: texts.dropFirst().joined(separator: ", "), cents: f[amount + 2] == "D" ? -cents : cents)
            if booked.isEmpty || texts.contains(where: { $0.localizedCaseInsensitiveContains("vorgemerkt") }) { out.pending.append(item) } else { out.bookings.append(item) }
        }
        return out
    }

    static func day(_ text: String) -> Date? {
        guard text.count == 8, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Day.parse("\(text.suffix(2)).\(text.dropFirst(4).prefix(2)).\(text.prefix(4))")
    }
}

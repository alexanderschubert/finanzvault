import FinanzVaultKit
import SwiftData
import SwiftUI

/// Words for purchases in payments.
enum SmallLoans {
    static let providers = ["PayPal", "Klarna", "Amazon", "o2 My Handy", "Riverty", "Ratepay", "easyCredit", "Consors Finanz", "Santander", "TARGOBANK"]
    /// A phone is paid over years, other purchases in a few payments. Only a start, the person can change it.
    static func count(_ provider: String) -> String { provider == "o2 My Handy" ? "24" : "3" }
    static let steps = [0, 7, 14, 28, 30]

    static func step(_ days: Int) -> String {
        switch days {
        case 0: "jeden Monat"
        case 7: "jede Woche"
        case 14: "alle 2 Wochen"
        case 28: "alle 4 Wochen"
        default: "alle \(days) Tage"
        }
    }
}

/// Everything that was noted about a loan. Can be selected and copied.
struct LoanFacts: View {
    @Query private var accounts: [Account]
    let fields: LoanDraft.Fields

    static func hasMore(_ f: LoanDraft.Fields) -> Bool { f.account != nil || ![f.reference, f.customer, f.contact, f.note].allSatisfy(\.isEmpty) }

    var body: some View {
        Card(title: "Angaben", name: "loan-facts", area: "loan") {
            ForEach(lines, id: \.0) { title, text in
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    Text(title).foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    if title == "Kontakt", let link { Link(text, destination: link).lineLimit(1) } else { Text(text).textSelection(.enabled).multilineTextAlignment(.trailing) }
                }
            }
            if !fields.note.isEmpty { Text(fields.note).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

    private var lines: [(String, String)] {
        let f = fields
        return [("Anbieter", f.lender), ("Händler", f.isSmall ? f.shop : ""), ("Gekauft am", f.isSmall ? f.boughtOn.map(Day.text) ?? "" : ""),
                ("Kaufbetrag", f.isSmall ? Money.parse(f.principal).map { Money.format($0) } ?? "" : ""), ("Effektiver Jahreszins", f.isSmall && !f.rate.isEmpty ? "\(f.rate) %" : ""),
                (f.isSmall ? "Bestellnummer" : "Vertragsnummer", f.reference), ("Kundennummer", f.customer),
                ("Abbuchung von", accounts.first { $0.uid == f.account }?.name ?? ""), ("Kontakt", f.contact)].filter { !$0.1.isEmpty }
    }

    private var link: URL? { ContactLink.url(fields.contact) }
}

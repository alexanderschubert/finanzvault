import Foundation

/// Finds moves between own accounts that are certain, so nobody has to confirm them.
/// Everything else stays a question, see `TransferPair`.
public enum OwnTransfers {
    public struct Place: Sendable {
        let id: UUID, iban: String, isCard: Bool, words: [String], payFrom: UUID?
        /// `words` name the account in the text of a debit, like "american express".
        public init(id: UUID, iban: String, isCard: Bool, words: [String] = [], payFrom: UUID? = nil) {
            (self.id, self.iban, self.isCard, self.payFrom) = (id, IBAN.clean(iban), isCard, payFrom)
            self.words = words.map { $0.lowercased() }.filter { $0.count > 3 }
        }
    }

    public struct Item: Sendable {
        public let id: UUID, isOpen: Bool
        let account: UUID, date: Date, cents: Int, iban: String, text: String
        /// `isOpen` is false for what has a category or where the person said no: it helps to
        /// see that a pair is not unique, but never changes.
        public init(id: UUID, account: UUID, date: Date, cents: Int, iban: String, text: String, isOpen: Bool) {
            (self.id, self.account, self.date, self.cents) = (id, account, date, cents)
            (self.iban, self.text, self.isOpen) = (IBAN.clean(iban), text.lowercased(), isOpen)
        }
    }

    /// Money that reaches a card because its bill was paid. A refund is none.
    public static func isCardPayment(_ text: String) -> Bool {
        let text = text.lowercased()
        guard text.firstMatch(of: /gutschrift|erstattung|refund|rücklast|ruecklast|storno|cashback|bonus/) == nil else { return false }
        return text.firstMatch(of: /zahlung (erhalten|eingegangen)|zahlungseingang|ihre zahlung|besten dank|payment received|payment.*thank you|lastschrift|bankeinzug|einzug|einzahlung|(karten|konto|saldo|salden|rechnungs)ausgleich|kartenabrechnung|übertrag|uebertrag|umbuchung/) != nil
    }

    private static func isMove(_ text: String) -> Bool { text.firstMatch(of: /\b(umbuchung|übertrag|uebertrag|eigenübertrag|eigenuebertrag)\b/) != nil }

    /// The debit that pays the bill of this card, as the text says it.
    public static func names(_ card: Place, _ text: String) -> Bool {
        let text = text.lowercased()
        return card.words.contains(where: text.contains)
    }

    /// The open bookings that are certainly a move.
    public static func find(_ items: [Item], _ places: [Place], maxDays: Int = 7) -> Set<UUID> {
        let known = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // One IBAN may stand at two accounts by mistake: any of them is an own one.
        let own = Dictionary(grouping: places.filter { !$0.iban.isEmpty }, by: \.iban)
        var found: Set<UUID> = []

        // The bank names an own account on the other side.
        for item in items where item.isOpen && !item.iban.isEmpty {
            if own[item.iban]?.contains(where: { $0.id != item.account }) == true, known[item.account]?.iban != item.iban { found.insert(item.id) }
        }
        // A card says itself that its bill was paid.
        for item in items where item.isOpen && item.cents > 0 && known[item.account]?.isCard == true && isCardPayment(item.text) { found.insert(item.id) }

        // Both sides are here.
        let byAmount = Dictionary(grouping: items, by: { abs($0.cents) })
        func fits(_ a: Item, _ b: Item) -> Bool { a.account != b.account && a.cents == -b.cents && days(a.date, b.date) <= maxDays }
        for (cents, list) in byAmount where cents > 0 && list.count > 1 {
            for out in list where out.cents < 0 {
                let into = list.filter { $0.cents > 0 && fits(out, $0) }
                // Two that could be meant: then the person says which one.
                guard let other = into.first, into.count == 1, list.count(where: { $0.cents < 0 && fits($0, other) }) == 1,
                      out.isOpen || other.isOpen, let from = known[out.account], let to = known[other.account] else { continue }
                let isNamed = !to.iban.isEmpty && out.iban == to.iban || !from.iban.isEmpty && other.iban == from.iban
                let isBill = to.isCard && !from.isCard && (isCardPayment(other.text) || names(to, out.text) || to.payFrom == from.id && out.text.contains(/karte|abrechnung/))
                guard isNamed || isBill || isMove(out.text) || isMove(other.text) else { continue }
                for side in [out, other] where side.isOpen { found.insert(side.id) }
            }
        }
        return found
    }

    private static func days(_ a: Date, _ b: Date) -> Int {
        abs(Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: a), to: Day.calendar.startOfDay(for: b)).day ?? .max)
    }
}

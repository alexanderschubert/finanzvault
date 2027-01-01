import Foundation

/// What a bank says beside name, purpose, and amount: the kind of booking, the value day, and the account of the other side.
public struct BookingDetails: Equatable, Sendable {
    public var kind: String, value: Date?, account: String, bic: String
    public var isEmpty: Bool { kind.isEmpty && value == nil && account.isEmpty && bic.isEmpty }

    public init(kind: String = "", value: Date? = nil, account: String = "", bic: String = "") {
        (self.kind, self.value) = (Self.tidy(kind), value)
        // An IBAN is written in many ways, an old account number stays as it is.
        let clean = IBAN.clean(account)
        self.account = clean.contains(where: \.isNumber) ? clean : ""
        self.bic = BankStatement.squeeze(bic)
    }

    /// "ONLINE-UEBERWEISUNG" reads "Online-Überweisung".
    static func tidy(_ text: String) -> String {
        let text = BankStatement.squeeze(text)
        guard text.count > 4, text == text.uppercased() else { return text }
        return text.split(separator: " ").map { word in
            ["SEPA", "EC", "GAA"].contains(word) ? String(word) : word.lowercased().replacing("ueber", with: loc("über")).capitalized
        }.joined(separator: " ")
    }

    /// Which details belong to which stored booking, by its text at the bank. The same day and amount
    /// count only when there is just one on both sides: a wrong account number would be worse than none.
    public static func matches(_ list: [ImportedBooking], _ stored: [(id: UUID, key: String, date: Date, cents: Int)]) -> [UUID: BookingDetails] {
        func slot(_ date: Date, _ cents: Int) -> String { "\(Day.text(date))|\(cents)" }
        var keys = Dictionary(grouping: list, by: \.key), out: [UUID: BookingDetails] = [:]
        // Every entry of the bank stands for one booking.
        let rest = stored.filter { item in
            guard let same = keys[item.key]?.popLast() else { return true }
            out[item.id] = same.details
            return false
        }
        let slots = Dictionary(grouping: keys.values.joined()) { slot($0.date, $0.cents) }
        let twins = Dictionary(rest.map { (slot($0.date, $0.cents), 1) }, uniquingKeysWith: +)
        for item in rest {
            let place = slot(item.date, item.cents)
            if let one = slots[place], one.count == 1, twins[place] == 1 { out[item.id] = one[0].details }
        }
        return out.filter { !$0.value.isEmpty }
    }
}

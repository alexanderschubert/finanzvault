import Foundation

/// PayPal shows only the payment, not the money that it takes for it from the
/// giro account or a card. Without that side the account would fall ever deeper.
/// Its credit never does: a payment is covered by the credit as a whole, or
/// the money comes from outside.
public enum WalletFunding {
    public struct Item: Sendable {
        let id: UUID, day: Date, cents: Int
        public init(id: UUID, date: Date, cents: Int) { (self.id, day, self.cents) = (id, Day.calendar.startOfDay(for: date), cents) }
    }

    /// The payments that the credit did not cover. Money that came in on the same day counts first.
    public static func outside(_ items: [Item], opening: Int) -> Set<UUID> {
        var credit = opening, out: Set<UUID> = []
        for item in items.sorted(by: { ($0.day, -$0.cents.signum(), $0.id.uuidString) < ($1.day, -$1.cents.signum(), $1.id.uuidString) }) {
            if item.cents < 0, credit + item.cents < 0 { out.insert(item.id) } else { credit += item.cents }
        }
        return out
    }

    private static let prefix = "ausgleich|"
    public static func key(for payment: UUID) -> String { prefix + payment.uuidString }
    /// The payment that a counter booking belongs to.
    public static func payment(in key: String) -> UUID? { key.hasPrefix(prefix) ? UUID(uuidString: String(key.dropFirst(prefix.count))) : nil }

    /// The same on every device, so a sync never makes two of them.
    public static func id(for payment: UUID) -> UUID {
        var bytes = payment.uuid
        withUnsafeMutableBytes(of: &bytes) { for i in $0.indices { $0[i] ^= 0xA5 } }
        return UUID(uuid: bytes)
    }
}

import Foundation

/// Bookings of one payee, whatever the bank added to the name.
public struct PayeeGroup: Identifiable, Sendable {
    public struct Item: Sendable {
        public let id: UUID, payee: String, purpose: String, category: UUID?
        public init(id: UUID, payee: String, purpose: String, category: UUID?) {
            self.id = id; self.payee = payee; self.purpose = purpose; self.category = category
        }
        var text: String { CategoryRule.fold("\(payee) \(purpose)") }
    }

    public let id: String, name: String
    /// The bookings without a category.
    public let items: [UUID]
    /// Found in every one of them, so it can become a keyword. Nil when nothing fits.
    public let keyword: String?
    /// What most bookings of this payee already have.
    public let suggestion: UUID?

    /// Legal forms and other words that say nothing about the payee.
    private static let noise: Set<String> = ["gmbh", "mbh", "ag", "kg", "kgaa", "co", "se", "ug", "ohg", "ev", "eg", "gbr", "sarl", "sca", "cie", "et",
                                             "inc", "ltd", "llc", "bv", "sa", "sagt", "danke", "de", "deu", "de0", "com", "www", "und", "the"]

    static func words(_ text: String) -> [String] {
        // "S.a r.l." and "e.V." become one word first.
        var clean = CategoryRule.fold(text)
        for (long, short) in [("s.a r.l.", "sarl"), ("s.a.r.l.", "sarl"), ("s.c.a.", "sca"), ("e.v.", "ev"), ("e. v.", "ev"), ("b.v.", "bv"), ("(europe)", "")] {
            clean = clean.replacingOccurrences(of: long, with: short)
        }
        return clean.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { !noise.contains($0) && $0.count > 1 && !$0.contains(where: \.isNumber) }
    }

    /// PayPal pays for others: "Ihr Einkauf bei Musterladen" names the shop.
    static func shop(_ item: Item) -> String? {
        guard CategoryRule.fold(item.payee).contains("paypal"),
              let range = item.purpose.range(of: "Einkauf bei ", options: .caseInsensitive) else { return nil }
        let rest = item.purpose[range.upperBound...].split(whereSeparator: { ",;/".contains($0) }).first.map(String.init) ?? ""
        let name = rest.split(separator: " ").prefix(3).joined(separator: " ")
        return words(name).isEmpty ? nil : name
    }

    static func key(_ item: Item) -> String {
        if let shop = shop(item) { return "paypal " + words(shop).prefix(2).joined(separator: " ") }
        let name = words(item.payee)
        return (name.isEmpty ? words(item.purpose) : name).prefix(2).joined(separator: " ")
    }

    /// The longest start of the name that every booking contains.
    static func keyword(_ name: String, _ items: [Item]) -> String? {
        let texts = items.map(\.text)
        var parts = name.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
        while !parts.isEmpty {
            let word = parts.joined(separator: " "), folded = CategoryRule.fold(word)
            // "Laden GmbH" would miss "Laden Nord" later.
            if parts.count <= 3, folded.count >= 4, !words(parts.last!).isEmpty, texts.allSatisfy({ $0.contains(folded) }) { return word }
            parts.removeLast()
        }
        return nil
    }

    /// Groups with something to do. `all` also holds bookings that have a category.
    public static func make(_ all: [Item]) -> [PayeeGroup] {
        Dictionary(grouping: all, by: key).compactMap { key, items in
            let open = items.filter { $0.category == nil }
            guard let first = open.first else { return nil }
            var votes: [UUID: Int] = [:]
            for item in items { if let id = item.category { votes[id, default: 0] += 1 } }
            let best = key.isEmpty ? nil : votes.max { ($0.value, $1.key.uuidString) < ($1.value, $0.key.uuidString) }
            // Only a clear majority is worth suggesting.
            let suggestion = best.flatMap { $0.value * 2 > votes.values.reduce(0, +) ? $0.key : nil }
            let shop = shop(first)
            let name = shop ?? (first.payee.isEmpty ? first.purpose : first.payee)
            return PayeeGroup(id: key, name: key.isEmpty ? loc("Ohne Namen") : shop.map { "\($0) (PayPal)" } ?? name, items: open.map(\.id),
                              // "PayPal" alone would catch every shop.
                              keyword: key.isEmpty || key == "paypal" ? nil : keyword(name, open), suggestion: suggestion)
        }
    }
}

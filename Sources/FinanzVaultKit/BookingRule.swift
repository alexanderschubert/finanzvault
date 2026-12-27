import Foundation

/// Conditions that a booking must meet, and the category it then gets.
/// Rules are asked from top to bottom and the first one that fits decides.
public struct BookingRule: Sendable {
    public struct Condition: Codable, Equatable, Sendable {
        public enum Field: String, Codable, CaseIterable, Sendable { case text, name, purpose, amount, direction, account }
        public enum Test: String, Codable, CaseIterable, Sendable {
            // Text
            case contains, lacks, equals, begins, ends
            // Amounts, always without a sign
            case above, below, exactly, between
            // Direction
            case expense, income
            // Account
            case `is`, isNot
        }
        public var field: Field, test: Test
        /// "enthält" and "enthält nicht" take several words, separated by commas.
        public var text: String
        public var low: Int, high: Int
        public var account: UUID?

        public init(field: Field = .text, test: Test = .contains, text: String = "", low: Int = 0, high: Int = 0, account: UUID? = nil) {
            self.field = field; self.test = test; self.text = text; self.low = low; self.high = high; self.account = account
        }

        public static func tests(for field: Field) -> [Test] {
            switch field {
            case .text, .name, .purpose: [.contains, .lacks, .equals, .begins, .ends]
            case .amount: [.above, .below, .exactly, .between]
            case .direction: [.expense, .income]
            case .account: [.is, .isNot]
            }
        }

        /// A condition that is not filled in fits nothing, and its rule neither.
        public var isComplete: Bool {
            guard Self.tests(for: field).contains(test) else { return false }
            return switch field {
            case .text, .name, .purpose: !words.isEmpty
            case .amount: test == .between ? low > 0 && high >= low : low > 0
            case .direction: true
            case .account: account != nil
            }
        }

        private var words: [String] {
            let parts = test == .contains || test == .lacks ? text.split(separator: ",").map(String.init) : [text]
            return parts.map(BookingRule.fold).filter { !$0.isEmpty }
        }

        func fits(_ b: Subject) -> Bool {
            switch field {
            case .text, .name, .purpose:
                let whole = field == .name ? b.name : field == .purpose ? b.purpose : b.name + " " + b.purpose
                return switch test {
                case .contains: words.contains { whole.contains($0) }
                case .lacks: !words.contains { whole.contains($0) }
                // For both texts together, one of them is enough.
                case .equals: field == .text ? b.name == words[0] || b.purpose == words[0] : whole == words[0]
                case .begins: field == .text ? b.name.hasPrefix(words[0]) || b.purpose.hasPrefix(words[0]) : whole.hasPrefix(words[0])
                case .ends: field == .text ? b.name.hasSuffix(words[0]) || b.purpose.hasSuffix(words[0]) : whole.hasSuffix(words[0])
                default: false
                }
            case .amount:
                let size = abs(b.cents)
                return switch test {
                case .above: size > low
                case .below: size < low
                case .exactly: size == low
                case .between: size >= low && size <= high
                default: false
                }
            case .direction: return test == .expense ? b.cents < 0 : b.cents > 0
            case .account: return (b.account == account) == (test == .is)
            }
        }
    }

    /// A booking with its texts prepared once, however many rules there are.
    public struct Subject: Sendable {
        let name: String, purpose: String, cents: Int, account: UUID
        public init(name: String, purpose: String, cents: Int, account: UUID) {
            self.name = BookingRule.fold(name); self.purpose = BookingRule.fold(purpose); self.cents = cents; self.account = account
        }
    }

    public let category: UUID
    public let needsAll: Bool
    public let conditions: [Condition]

    public init(category: UUID, needsAll: Bool, conditions: [Condition]) {
        self.category = category; self.needsAll = needsAll; self.conditions = conditions
    }

    public func fits(_ booking: Subject) -> Bool {
        guard !conditions.isEmpty, conditions.allSatisfy(\.isComplete) else { return false }
        return needsAll ? conditions.allSatisfy { $0.fits(booking) } : conditions.contains { $0.fits(booking) }
    }

    public static func category(for booking: Subject, rules: [BookingRule]) -> UUID? { rules.first { $0.fits(booking) }?.category }

    /// Capitals, accents, and doubled spaces make no difference.
    static func fold(_ text: String) -> String {
        CategoryRule.fold(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    // MARK: As text in the database

    public static func read(_ text: String) -> [Condition] { (try? JSONDecoder().decode([Condition].self, from: Data(text.utf8))) ?? [] }

    public static func write(_ conditions: [Condition]) -> String {
        let coder = JSONEncoder()
        // The same conditions give the same text, or a sync would see a change.
        coder.outputFormatting = .sortedKeys
        return (try? coder.encode(conditions)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

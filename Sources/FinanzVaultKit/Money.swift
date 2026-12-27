import Foundation

/// Amounts are whole cents, so sums are exact.
public enum Money {
    /// Reads "1.234,56", "-1234.56", "12,5 €", "1.234" (thousands) and "50,00-".
    /// Returns nil when the text is not clearly an amount.
    public static func parse(_ text: String) -> Int? {
        var s = text.uppercased().replacingOccurrences(of: "EUR", with: "")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        s.removeAll { $0.isWhitespace || $0 == "€" || $0 == "'" || $0 == "\u{202F}" }
        var negative = false
        if s.hasPrefix("-") { negative = true; s.removeFirst() }
        else if s.hasPrefix("+") { s.removeFirst() }
        else if s.hasSuffix("-") { negative = true; s.removeLast() }
        guard !s.isEmpty, s.allSatisfy({ ("0"..."9").contains($0) || $0 == "," || $0 == "." }) else { return nil }

        let decimal: Character?
        if let comma = s.lastIndex(of: ","), let dot = s.lastIndex(of: ".") {
            decimal = comma > dot ? "," : "."
        } else if s.contains(",") {
            decimal = ","
        } else if let dot = s.lastIndex(of: "."), s.distance(from: dot, to: s.endIndex) <= 3 {
            decimal = "."
        } else {
            decimal = nil
        }

        var whole = s
        var fraction = ""
        if let decimal {
            let parts = s.split(separator: decimal, omittingEmptySubsequences: false)
            guard parts.count == 2, (1...2).contains(parts[1].count) else { return nil }
            whole = String(parts[0])
            fraction = String(parts[1])
        }
        let groups = whole.split(whereSeparator: { $0 == "," || $0 == "." })
        if whole.contains(where: { $0 == "," || $0 == "." }) {
            guard (1...3).contains(groups.first?.count ?? 0), groups.dropFirst().allSatisfy({ $0.count == 3 }),
                  !fraction.contains(where: { !$0.isNumber }) else { return nil }
        }
        let digits = groups.joined()
        guard digits.count <= 13, let euros = Int(digits.isEmpty ? "0" : digits),
              let cents = Int(fraction.isEmpty ? "0" : fraction.padding(toLength: 2, withPad: "0", startingAt: 0))
        else { return nil }
        let total = euros * 100 + cents
        return negative ? -total : total
    }

    public static func format(_ cents: Int, sign: Bool = false) -> String {
        let value = Decimal(cents) / 100
        let style = Decimal.FormatStyle.Currency(code: "EUR", locale: Locale(identifier: "de_DE"))
        return value.formatted(sign ? style.sign(strategy: .always(showZero: false)) : style)
    }

    /// "1234,56" for text fields and CSV files.
    public static func plain(_ cents: Int) -> String {
        let a = cents.magnitude
        return "\(cents < 0 ? "-" : "")\(a / 100),\(a % 100 < 10 ? "0" : "")\(a % 100)"
    }
}

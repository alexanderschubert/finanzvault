import Foundation

/// The day or the number in the row of a statement: "06 Dez. 2026", "Kontoauszug 3/2026".
public enum StatementRow {
    /// Is this statement here already? Only for sites with one account, or another account's would count.
    public static func isHere(_ label: String, in list: [StatementInfo]) -> Bool {
        if let m = label.firstMatch(of: /(?i)auszug\D{0,12}(\d{1,3})\s?\/\s?(20\d{2})/), let number = Int(m.1), let year = Int(m.2) {
            return list.contains { $0.number == number && $0.year == year }
        }
        guard let found = PageList.date(label, today: .now, atStart: false)?.0, found.day != nil, found.year != nil, let day = found.date(notAfter: .distantFuture) else { return false }
        // The page and the paper may differ by a day or two. Statements come a month apart.
        return list.contains { info in info.to.map { abs($0.timeIntervalSince(day)) < 3.5 * 86_400 } ?? false }
    }
}

/// The points of PAYBACK on the page of a card company.
public enum PaybackPoints {
    /// `texts` are pieces of the page that name PAYBACK. The shortest one that says a state wins. Adverts do not count.
    public static func read(_ texts: [String]) -> Int? {
        let number = "(\\d{1,3}(?:[. ]\\d{3})+|\\d+)(?![.,]?\\d)", unit = "(?:PAYBACK\\s*)?(?:°P|Punkte?\\b|Points?\\b)"
        for text in texts.map(BankStatement.squeeze).sorted(by: { $0.count < $1.count }) where text.lowercased().contains("payback") {
            guard text.lowercased().firstMatch(of: /\bpro\b|\bje\b|sammel|sichern|bis zu|extra|willkommen|bonus|gutschein|gutgeschrieben|\+\s?\d/) == nil else { continue }
            var found: Set<Int> = []
            for pattern in ["(?:^|[^\\d.,])\(number)\\s*\(unit)", "(?:Punktestand|\(unit))[^\\d]{0,24}\(number)(?!\\s*(?:€|EUR|%))"] {
                guard let regex = try? Regex(pattern).ignoresCase() else { continue }
                for match in text.matches(of: regex) { if let value = match.output.last?.substring.flatMap({ Int($0.filter(\.isNumber)) }) { found.insert(value) } }
            }
            // Two different numbers: nobody knows which one is the state.
            if found.count == 1, let value = found.first, value < 100_000_000 { return value }
        }
        return nil
    }
}

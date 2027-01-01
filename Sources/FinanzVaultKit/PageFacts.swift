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
    /// For payback.de itself, where every number may be points: only one that is called the state counts,
    /// or the single one in the head of the page. Adverts, blocked, and expiring points do not.
    public static func readOwnPage(_ texts: [String], head: [String] = []) -> Int? {
        let number = "(\\d{1,3}(?:[. ]\\d{3})+|\\d+)(?![.,]?\\d)", unit = "°?\\s*(?:°\\s?P|Punkte?n?\\b)"
        func values(_ text: String, _ pattern: String) -> Set<Int> {
            guard let regex = try? Regex(pattern).ignoresCase() else { return [] }
            return Set(text.matches(of: regex).compactMap { $0.output.last?.substring.flatMap { Int($0.filter(\.isNumber)) } })
        }
        func isAdvert(_ text: String) -> Bool {
            text.lowercased().firstMatch(of: /\bpro\b|\bje\b|sammel|gesammelt|sichern|bis zu|\bab\b|extra|willkommen|bonus|gutschein|gutgeschrieben|gesperrt|vorgemerkt|verfall|verfäll|einlös|eingelöst|fach\b|coupon|prämie|\+\s?\d|€/) != nil
        }
        let clean = texts.map(BankStatement.squeeze).filter { !isAdvert($0) }
        for label in ["(?:°?Punktestand|Kontostand)", "(?:aktuell\\w*|verfügbar\\w*|deine?|gesamt\\w*|du hast)"] {
            var found: Set<Int> = []
            for text in clean {
                let after = values(text, label + "[^\\d]{0,32}" + number + (label.contains("stand") ? "" : "\\s*" + unit)), before = values(text, number + "\\s*" + unit + "[^\\d]{0,24}" + label)
                found.formUnion(after.union(before))
            }
            if found.count == 1, let value = found.first, value < 100_000_000 { return value }
            // Two states: nobody knows which one is meant.
            if found.count > 1 { return nil }
        }
        let top = head.map(BankStatement.squeeze).filter { !isAdvert($0) }.reduce(into: Set<Int>()) { $0.formUnion(values($1, "^" + number + "\\s*" + unit + "$")) }
        return top.count == 1 ? top.first : nil
    }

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

/// What is owed on a card right now, as the page of the card company says it.
public enum PageBalance {
    /// `texts` are pieces of the page that name a balance. The result is the balance of the account:
    /// negative for what is owed. Nil when the page does not say it clearly.
    public static func read(_ texts: [String]) -> Int? {
        let amount = "([+\\-−–]?\\s?(?:€|EUR)?\\s?[+\\-−–]?\\s?\\d{1,3}(?:[. ]?\\d{3})*,\\d{2}\\s?-?)(?!\\d)"
        // The best name first. A bill, a limit, or what is left to spend is not the balance of today.
        let names = ["(?:gesamtsaldo|gesamter saldo|aktueller (?:gesamt)?saldo|aktueller kontostand|aktueller gesamtbetrag|(?:current|total) balance)",
                     "(?:kontostand|offener (?:saldo|betrag|gesamtbetrag)|ausstehender (?:saldo|betrag)|outstanding balance)"]
        let other = /abrechnung|letzt|vorig|vorherig|verfügbar|limit|rahmen|fällig|mindest|punkte|statement|previous|available|\d/
        for name in names {
            guard let regex = try? Regex("(.{0,20})\\b\(name)\\b([^€]{0,40}?)\(amount)").ignoresCase() else { continue }
            var found: Set<Int> = []
            for text in texts.map(BankStatement.squeeze) {
                for match in text.matches(of: regex) {
                    let parts = match.output.dropFirst().map { String($0.substring ?? "") }
                    guard parts.count == 3, parts[0].lowercased().firstMatch(of: /(letzter?|voriger?|vorheriger?|neuer?|last|previous)\s*$/) == nil, parts[1].lowercased().firstMatch(of: other) == nil else { continue }
                    let raw = parts[2], digits = raw.filter(\.isNumber)
                    guard let cents = Int(digits), cents < 100_000_000 else { continue }
                    // The page shows what is owed without a sign. A minus or "Guthaben" means the card owes the person.
                    let isCredit = raw.contains(where: { "-−–".contains($0) }) || parts[1].lowercased().contains("guthaben")
                    found.insert(isCredit ? cents : -cents)
                }
            }
            // Two different amounts under one name: nobody knows which one counts.
            if let one = found.first, found.count == 1 { return one }
            if found.count > 1 { return nil }
        }
        return nil
    }
}

/// The credit at a payment service like PayPal, as its page says it.
public enum PageCredit {
    /// `texts` are pieces of the page that name the credit. Nil when the page does not say it clearly.
    public static func read(_ texts: [String], today: Date = .now) -> Int? {
        let amount = "([+\\-−–]?\\s?(?:€|EUR)?\\s?[+\\-−–]?\\s?\\d{1,3}(?:[. ]?\\d{3})*,\\d{2})(?!\\d)\\s?(?:€|EUR)?", gap = "([^\\d€]{0,40}?)"
        // The best name first. "Verfügbar" stands below the amount.
        let names = ["(.{0,24})\\bpaypal[- ]?(?:guthaben|balance)\\b\(gap)\(amount)", "(.{0,24})\\b(?:guthaben|balance)\\b\(gap)\(amount)", "(.{0,24}?)()\(amount)\\s?(?:verfügbar|available|(?:dein )?(?:paypal[- ]?)?guthaben)\\b"]
        // Paid from the credit, loaded onto it, or money of another kind.
        let other = /\b(aus|mit|vom|von|per|zahlung|bezahlt|kauf|aufladen|aufgeladen|mindest\w*|limit|rahmen|später|raten|cashback|prämien?|geschenk\w*|gutschein\w*|punkte|sparziel|ausstehend\w*|vorgemerkt\w*|gesperrt\w*|from|with|pending|credit)\b/
        let pieces = texts.map(BankStatement.squeeze).filter { PageList.date($0, today: today, atStart: false)?.0.day == nil }
        for name in names {
            guard let regex = try? Regex(name).ignoresCase() else { continue }
            var found: Set<Int> = []
            for text in pieces {
                for match in text.matches(of: regex) {
                    let parts = match.output.dropFirst().map { String($0.substring ?? "") }
                    guard parts.count == 3, "\(parts[0]) \(parts[1])".lowercased().firstMatch(of: other) == nil, let cents = Int(parts[2].filter(\.isNumber)), cents < 100_000_000 else { continue }
                    found.insert(parts[2].contains(where: { "-−–".contains($0) }) ? -cents : cents)
                }
            }
            // Two different amounts under one name: nobody knows which one counts.
            if let one = found.first { return found.count == 1 ? one : nil }
        }
        return nil
    }
}

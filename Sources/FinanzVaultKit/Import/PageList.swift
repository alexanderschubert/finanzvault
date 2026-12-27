import Foundation

/// What a web page shows around an amount, line by line, or a heading between such rows.
public struct PageItem: Equatable, Sendable {
    public var isRow: Bool, lines: [String]
    /// What kind of element it is. Rows of one list look the same.
    public var shape: String
    public init(isRow: Bool, lines: [String], shape: String = "") { self.isRow = isRow; self.lines = lines; self.shape = shape }
}

/// Reads bookings from the visible list of a website, for services without a
/// file, like PayPal. A row counts only with a day and an amount in euros;
/// what stays unclear is counted, never guessed.
public enum PageList {
    public static func read(_ items: [PageItem], today: Date = .now) -> ImportResult {
        struct Row { var day: Found, cents: Int, payee: String, purpose: String }
        var rows: [Row] = [], result = ImportResult(), shapes: Set<String> = [], lost: [String] = []
        var head: Found?, waits = false
        for item in items {
            guard item.isRow else {
                for line in item.lines {
                    if isWaiting(line) { waits = true } else if let found = date(line, today: today) { (head, waits) = (found.0, false) } else if isDone(line) { waits = false }
                }
                continue
            }
            let amounts = item.lines.compactMap(amount)
            var texts = item.lines.filter { amount($0) == nil }
            guard !amounts.isEmpty else { continue }
            // A line that starts with a day is better than a day somewhere in a text.
            var day: Found?
            for atStart in [true, false] where day == nil {
                for (i, line) in texts.enumerated() {
                    guard let (found, rest) = date(line, today: today, atStart: atStart), found.day != nil else { continue }
                    day = found
                    if rest.isEmpty { texts.remove(at: i) } else if atStart { texts[i] = rest }
                    break
                }
            }
            // A month and a year above the rows know the year, a day above them is the day.
            if day == nil, head?.day != nil { day = head } else if day?.year == nil, let head, head.month == day?.month || head.day == nil && head.month == nil { day?.year = head.year }
            guard let day else { lost.append(item.shape); continue }
            shapes.insert(item.shape)
            if waits || texts.contains(where: isWaiting) { result.pending += 1; continue }
            guard let euros = amounts.first(where: \.isEuro) else { result.foreign += 1; continue }
            texts.removeAll { isDone($0) || date($0, today: today).map { $0.1.isEmpty } == true || !$0.contains(where: \.isLetter) }
            // Two letters in a circle stand for the name beside it.
            if texts.count > 1, texts[0].count <= 2 { texts.removeFirst() }
            rows.append(Row(day: day, cents: euros.cents, payee: texts.first ?? "", purpose: texts.dropFirst().reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")))
        }
        // The balance in a corner of the page is no lost row, but one that looks like the others is.
        result.unreadable = lost.count { shapes.contains($0) }

        // Without a year: the latest one that fits. In a list with the newest on top, never later than the row before.
        let latest = Day.calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let plain = rows.compactMap { $0.day.date(notAfter: latest) }
        let falls = zip(plain, plain.dropFirst()).count { $0 > $1 }, climbs = zip(plain, plain.dropFirst()).count { $0 < $1 }
        var limit = latest
        for row in rows {
            guard let date = row.day.date(notAfter: falls >= climbs ? limit : latest) else { result.unreadable += 1; continue }
            // A few days of play: not every list is in perfect order.
            limit = min(latest, Day.calendar.date(byAdding: .day, value: 7, to: date) ?? date)
            result.bookings.append(ImportedBooking(date: date, payee: row.payee, purpose: row.purpose, cents: row.cents))
        }
        return result
    }

    /// Pages that load while scrolling may drop the rows at the top. Two equal rows stay two.
    public static func join(_ old: [ImportedBooking], _ new: [ImportedBooking]) -> [ImportedBooking] {
        var open = Dictionary(old.map { ($0.key, 1) }, uniquingKeysWith: +)
        return old + new.filter { item in
            guard let n = open[item.key], n > 0 else { return true }
            open[item.key] = n - 1
            return false
        }
    }

    /// The same words with nothing of the person in them, to find out why a page cannot be read.
    public static func masked(_ line: String, today: Date = .now) -> String {
        if isWaiting(line) || isDone(line) { return line.replacing(/[0-9]/, with: "#") }
        if amount(line) != nil || date(line, today: today).map({ $0.1.isEmpty }) == true { return line.replacing(/[0-9]/, with: "#") }
        return String(line.prefix(60).map { $0.isLetter ? "x" : $0.isNumber ? "#" : $0 })
    }

    // MARK: Words

    static func isWaiting(_ line: String) -> Bool {
        line.count < 60 && line.lowercased().contains(/\b(ausstehend\w*|vorgemerkt\w*|pending|in bearbeitung|autorisiert|autorisierung|abgelehnt|fehlgeschlagen|storniert|abgebrochen|declined|failed|canceled|cancelled|zahlungsanforderung|geldanforderung)\b/)
    }
    private static func isDone(_ line: String) -> Bool { line.lowercased().wholeMatch(of: /(abgeschlossen|completed|ausgeführt|gebucht)\.?/) != nil }

    static func amount(_ line: String) -> (cents: Int, isEuro: Bool)? {
        let text = line.replacing(/[−–]/, with: "-").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: /([+-]?) ?([^\d\s+-]{0,4}) ?([+-]?) ?(\d{1,3}(?:[.,' ’]?\d{3})*[.,]\d{2}) ?(-?) ?([^\d\s-]{0,3})(?: ?[A-Z]{3})?/) else { return nil }
        let marks = [String(match.2), String(match.6)].filter { !$0.isEmpty }
        // Without a currency only the German way of writing: 12.26 may be a month.
        guard !marks.isEmpty || match.4.dropLast(2).hasSuffix(",") else { return nil }
        guard marks.allSatisfy({ $0.wholeMatch(of: /€|EUR|Eur|[A-Z]{3}|US\$|[$£¥]|Fr\.?|kr|zł/) != nil }), let cents = Money.parse(String(match.4).replacing("’", with: "'")) else { return nil }
        let isMinus = match.1 == "-" || match.3 == "-" || !match.5.isEmpty
        return (isMinus ? -cents : cents, marks.allSatisfy { ["€", "EUR", "Eur"].contains($0) } && text.firstMatch(of: /(?!EUR)[A-Z]{3}$/) == nil)
    }

    /// A day as the page writes it, the year often left out. A heading may have only the month.
    struct Found: Equatable {
        var day: Int?, month: Int?, year: Int?
        func date(notAfter limit: Date) -> Date? {
            guard let day, let month else { return nil }
            func make(_ year: Int) -> Date? {
                let parts = DateComponents(year: year, month: month, day: day)
                guard let date = Day.calendar.date(from: parts), Day.calendar.component(.day, from: date) == day else { return nil }
                return date
            }
            if let year { return make(year) }
            let now = Day.calendar.component(.year, from: limit)
            // The 29th of February exists only every four years.
            return (0...4).lazy.compactMap { make(now - $0) }.first { $0 <= limit }
        }
    }

    private static let months = ["jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez"]
    private static func month(_ word: Substring) -> Int? {
        let word = word.lowercased()
        if let i = months.firstIndex(where: word.hasPrefix) { return i + 1 }
        return ["mar": 3, "mrz": 3, "may": 5, "oct": 10, "dec": 12][String(word.prefix(3))]
    }

    /// The day in a line and the words around it.
    static func date(_ line: String, today: Date, atStart: Bool = true) -> (Found, String)? {
        let line = line.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        func parts(_ date: Date) -> Found { let c = Day.calendar.dateComponents([.year, .month, .day], from: date); return Found(day: c.day, month: c.month, year: c.year) }
        func year(_ text: Substring?) -> Int? { text.flatMap { Int($0) }.map { $0 < 100 ? 2000 + $0 : $0 } }
        func fits(_ f: Found) -> Bool { (f.day.map { (1...31).contains($0) } ?? true) && (f.month.map { (1...12).contains($0) } ?? true) && (f.year.map { (2000...2100).contains($0) } ?? true) }
        let names = "Jan(?:uar|uary)?|Feb(?:ruar|ruary)?|Mär(?:z)?|Mrz|Mar(?:ch)?|Apr(?:il)?|Mai|May|Jun(?:i|e)?|Jul(?:i|y)?|Aug(?:ust)?|Sept?(?:ember)?|O[kc]t(?:ober)?|Nov(?:ember)?|De[zc](?:ember)?"
        // Day of the week and time are left out with the date.
        let before = "(?:(?:Mo|Di|Mi|Do|Fr|Sa|So|Mon|Tue|Wed|Thu|Fri|Sat|Sun)[a-z]*[.,]{0,2} )?(?:den |am )?", after = "(?:,? (?:um )?\\d{1,2}:\\d{2}(?::\\d{2})?(?: Uhr)?)?"
        let kinds: [(String, (Regex<AnyRegexOutput>.Match) -> Found?)] = [
            ("(20\\d{2})-(\\d{2})-(\\d{2})", { m in Found(day: m[3].substring.flatMap { Int($0) }, month: m[2].substring.flatMap { Int($0) }, year: year(m[1].substring)) }),
            ("(\\d{1,2})\\. ?(\\d{1,2})\\.(?: ?(20\\d{2}|\\d{2})(?!\\d))?", { m in Found(day: m[1].substring.flatMap { Int($0) }, month: m[2].substring.flatMap { Int($0) }, year: year(m[3].substring)) }),
            ("(\\d{1,2})\\.? (\(names))\\b\\.?(?:,? (20\\d{2}))?", { m in Found(day: m[1].substring.flatMap { Int($0) }, month: m[2].substring.flatMap(month), year: year(m[3].substring)) }),
            ("(\(names))\\b\\.? (\\d{1,2})\\b(?:,? (20\\d{2}))?", { m in Found(day: m[2].substring.flatMap { Int($0) }, month: m[1].substring.flatMap(month), year: year(m[3].substring)) }),
            ("(\(names))\\b\\.? (20\\d{2})", { m in Found(month: m[1].substring.flatMap(month), year: year(m[2].substring)) }),
            ("(Heute|Today|Gestern|Yesterday)\\b", { m in
                let isToday = ["heute", "today"].contains(m[1].substring?.lowercased() ?? "")
                return parts(isToday ? today : Day.calendar.date(byAdding: .day, value: -1, to: today) ?? today)
            }),
        ]
        for (pattern, make) in kinds {
            guard let regex = try? Regex((atStart ? "^" : "\\b") + before + pattern + after).ignoresCase(),
                  let match = line.firstMatch(of: regex), let found = make(match), fits(found) else { continue }
            let trim = CharacterSet(charactersIn: " ·•|,.-–:")
            let rest = [line[..<match.range.lowerBound], line[match.range.upperBound...]].map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }.joined(separator: " ")
            // "5. Mai Reisen GmbH" would be a name, but a separator or few words after a day are normal.
            return (found, rest)
        }
        return nil
    }
}

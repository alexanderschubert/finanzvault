import Foundation

/// A period the way people type it: "2024", "03.2024", "März 2024", "15.03.2024",
/// "2022 - 2024", "01.03.2024 bis 15.04.2024", "ab 2023", "bis 03.2024".
extension BookingPeriod {
    public static func parse(_ text: String, now: Date = .now) -> BookingPeriod? {
        var text = text.lowercased().trimmingCharacters(in: .whitespaces)
        if let one = single(text, now) { return one }
        for (word, isStart) in [("ab ", true), ("seit ", true), ("bis ", false), ("from ", true), ("since ", true), ("until ", false)] where text.hasPrefix(word) {
            guard let range = single(String(text.dropFirst(word.count)).trimmingCharacters(in: .whitespaces), now)?.range() else { return nil }
            return isStart ? .span(range.lowerBound, nil) : .span(nil, last(range))
        }
        if text.hasPrefix("von ") { text.removeFirst(4) }
        for sign in ["–", "—", " bis ", "-"] {
            let parts = text.components(separatedBy: sign).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let a = single(parts[0], now)?.range(), let b = single(parts[1], now)?.range() else { continue }
            let first = a.lowerBound <= b.lowerBound ? a : b, second = a.lowerBound <= b.lowerBound ? b : a
            return .span(first.lowerBound, max(last(first), last(second)))
        }
        return nil
    }

    private static func last(_ range: Range<Date>) -> Date { Day.calendar.date(byAdding: .day, value: -1, to: range.upperBound)! }

    private static let months = ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]

    /// One day, month, or year.
    private static func single(_ text: String, _ now: Date) -> BookingPeriod? {
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            guard (1900...2199).contains(y) else { return nil }
            let c = DateComponents(calendar: Day.calendar, timeZone: Day.calendar.timeZone, year: y, month: m, day: d)
            return c.isValidDate ? c.date : nil
        }
        func full(_ year: Int) -> Int { year < 100 ? 2000 + year : year }
        let words = text.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        if words.count == 2, words[0].count >= 3, let year = Int(words[1]), let m = months.firstIndex(where: { $0.hasPrefix(words[0]) || $0.replacing("ä", with: "ae").hasPrefix(words[0]) }) {
            return date(full(year), m + 1, 1).map(BookingPeriod.month)
        }
        guard text.allSatisfy({ $0.isASCII && $0.isNumber || ". /-".contains($0) }) else { return nil }
        let isISO = text.contains("-"), parts = text.split(whereSeparator: { !$0.isNumber }).map(String.init), n = parts.compactMap { Int($0) }
        guard n.count == parts.count else { return nil }
        if isISO {
            // "2024-03-15" and "2024-03". Everything else with a dash is a stretch.
            guard parts[safe: 0]?.count == 4, parts.dropFirst().allSatisfy({ $0.count == 2 }), !text.contains(".") else { return nil }
            if n.count == 3 { return date(n[0], n[1], n[2]).map(BookingPeriod.day) }
            return n.count == 2 ? date(n[0], n[1], 1).map(BookingPeriod.month) : nil
        }
        switch n.count {
        case 1: return parts[0].count == 4 ? date(n[0], 1, 1).map(BookingPeriod.year) : nil
        case 2:
            if parts[1].count == 4 { return date(n[1], n[0], 1).map(BookingPeriod.month) }
            // "15.03." is a day of this year.
            return parts[1].count <= 2 ? date(Day.calendar.component(.year, from: now), n[1], n[0]).map(BookingPeriod.day) : nil
        case 3: return [2, 4].contains(parts[2].count) ? date(full(n[2]), n[1], n[0]).map(BookingPeriod.day) : nil
        default: return nil
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

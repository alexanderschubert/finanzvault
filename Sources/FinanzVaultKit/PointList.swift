import CryptoKit
import Foundation

/// Points that came or went on one day.
public struct PointLine: Equatable, Sendable {
    public var date: Date, title: String, detail: String, points: Int
    public init(date: Date, title: String, detail: String = "", points: Int) { (self.date, self.title, self.detail, self.points) = (date, title, detail, points) }
    /// What stays the same. The detail may change, like "gesperrt" that goes away.
    var key: String { "\(Day.text(date))|\(CategoryRule.fold(title))|\(points)" }
    /// One of them names the other, as title or in the line below it.
    public func isSame(title old: String, detail oldDetail: String) -> Bool {
        let a = CategoryRule.fold(old), b = CategoryRule.fold(title)
        return !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a) || CategoryRule.fold(detail).contains(a) || CategoryRule.fold(oldDetail).contains(b))
    }
}

/// The list of points on payback.de. `PointReader` says what belongs together.
public enum PointList {
    /// Every line on the page, and where the last one stands.
    public static func read(_ page: PointNode, today: Date = .now) -> (lines: [PointLine], last: Int?) { PointReader.read(page, today: today) }

    /// How the page is built, for a report. Names and numbers are hidden.
    public static func outline(_ page: PointNode, today: Date = .now) -> [String] { PointReader.outline(page, today: today) }

    /// What several looks at a list show together. A page may replace its rows or take them away while it scrolls.
    /// Two equal lines stay two when one look showed both.
    public static func merged(_ old: [PointLine], _ new: [PointLine]) -> [PointLine] {
        var room: [String: Int] = [:]
        for line in old { room[line.key, default: 0] += 1 }
        return old + new.filter { line in
            guard let left = room[line.key], left > 0 else { return true }
            room[line.key] = left - 1
            return false
        }
    }

    /// Which choices of a page for the time show everything: "Alle", else the longest, else each year or month in turn.
    /// Empty when the choices say nothing about time.
    public static func spans(_ choices: [String]) -> [Int] {
        let texts = choices.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        let days = texts.map { text -> Int? in
            guard let m = text.wholeMatch(of: /(?:(?:die )?letzten? |seit )?(\d{1,3}) (tagen?|wochen?|monaten?|jahren?|jahr)/), let n = Int(m.1) else { return text == "letztes jahr" ? 365 : nil }
            return n * (m.2.hasPrefix("tag") ? 1 : m.2.hasPrefix("woche") ? 7 : m.2.hasPrefix("monat") ? 30 : 365)
        }
        let single = texts.indices.filter { texts[$0].wholeMatch(of: /(?:(?:januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember) )?20\d{2}/) != nil }
        let isTime = days.contains { $0 != nil } || !single.isEmpty
        if let all = texts.firstIndex(where: { $0.wholeMatch(of: /alle zeiträume|alle jahre|alle monate|gesamter zeitraum|gesamte zeit/) != nil || isTime && $0.wholeMatch(of: /alle|alles|gesamt|alle umsätze/) != nil }) { return [all] }
        if single.count > 1 { return single }
        return days.enumerated().compactMap { i, d in d.map { (i, $0) } }.max { $0.1 < $1.1 }.map { [$0.0] } ?? []
    }

    /// "+1.234 °P", "-500 Punkte", or "+25" with a sign.
    static func value(_ line: String) -> (count: Int, isSigned: Bool, hasUnit: Bool)? {
        let text = line.replacing(/[−–]/, with: "-").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard let m = text.wholeMatch(of: /([+-]?) ?(\d{1,3}(?:[. ]\d{3})+|\d{1,7}) ?(° ?P|(?:PAYBACK |Extra-?|Basis-?)?°?[Pp]unkte?n?|Pkt\.?|P)?/), !m.1.isEmpty || m.3 != nil, let count = Int(m.2.filter(\.isNumber)) else { return nil }
        return (m.1 == "-" ? -count : count, !m.1.isEmpty, m.3 != nil)
    }

    /// Every line with an id that is the same on each device and at each look. Two equal lines on one day stay two.
    public static func named(_ lines: [PointLine], account: UUID) -> [(id: UUID, line: PointLine)] {
        var counts: [String: Int] = [:]
        return lines.map { line in
            counts[line.key, default: 0] += 1
            let b = Array(SHA256.hash(data: Data("points|\(account.uuidString)|\(line.key)|\(counts[line.key]!)".utf8)).prefix(16))
            return (UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])), line)
        }
    }
}

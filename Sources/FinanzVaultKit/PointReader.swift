import Foundation

/// What a page shows, piece by piece, in the boxes the page puts it in.
public indirect enum PointNode: Equatable, Sendable {
    /// `place` is the number of the piece on the page. An image stands here with its description.
    case text(String, place: Int, isImage: Bool)
    case box([PointNode])

    /// From the answer of the page: a list is a box, everything else a piece of text.
    public init?(_ raw: Any?) {
        if let list = raw as? [Any] { self = .box(list.compactMap { PointNode($0) }) } else if let piece = raw as? [String: Any], let text = piece["t"] as? String {
            self = .text(text, place: piece["i"] as? Int ?? -1, isImage: piece["p"] as? Bool ?? false)
        } else { return nil }
    }
}

/// Finds every line of points: a day, a number of points, and a name that belong together. Pages put them in
/// very different boxes, so this looks at what stands together and not at the kind of box.
struct PointReader {
    struct Row { var day: PageList.Found, isOwn: Bool, title: String, detail: [String], points: Int, place: Int, follows = false }

    private enum Mark {
        case points(Int, isSigned: Bool), number(Int), day(PageList.Found, rest: String), inner(PageList.Found, String), month(PageList.Found), words(String), image(String)
    }
    private struct Leaf { var mark: Mark, place: Int }
    private struct Item {
        var leaf: Leaf?, kids: [Item] = []
        var days = 0, points = 0, isNamed = false
        var leaves: [Leaf] { leaf.map { [$0] } ?? kids.flatMap(\.leaves) }
    }
    private struct Scope { var day: PageList.Found?, title: String?, month: PageList.Found? }

    let today: Date
    /// Also plain numbers, for a table whose head says that they are points.
    private var takesNumbers = false
    private var marks: [String: Mark] = [:]

    init(today: Date) { self.today = today }

    static func read(_ node: PointNode, today: Date) -> (lines: [PointLine], last: Int?) {
        var reader = PointReader(today: today)
        var rows = reader.rows(node)
        if rows.isEmpty, reader.hasHead(node) {
            reader.takesNumbers = true
            reader.marks = [:]
            rows = reader.rows(node)
        }
        return (reader.dated(rows), rows.last?.place)
    }

    private mutating func rows(_ node: PointNode) -> [Row] {
        let item = item(node)
        return walk(item.leaf == nil ? item.kids : [item], Scope())
    }

    private func hasHead(_ node: PointNode) -> Bool {
        switch node {
        case .text(let text, _, _): text.lowercased().wholeMatch(of: /(payback )?°?punkte|° ?p/) != nil
        case .box(let kids): kids.contains(where: hasHead)
        }
    }

    // MARK: What each piece is

    private mutating func item(_ node: PointNode) -> Item {
        switch node {
        case .text(let text, let place, let isImage):
            return Self.make(Leaf(mark: isImage ? .image(text) : mark(text), place: place))
        case .box(let nodes):
            if let whole = joined(nodes) { return Self.make(whole) }
            var kids: [Item] = []
            for node in nodes {
                let kid = item(node)
                // The same number once to see and once to hear.
                if case .points(let a, _)? = kid.leaf?.mark, case .points(let b, let isSigned)? = kids.last?.leaf?.mark, abs(a) == abs(b) {
                    if !isSigned { kids[kids.count - 1] = kid }
                    continue
                }
                if kid.leaf != nil || !kid.kids.isEmpty { kids.append(kid) }
            }
            if kids.count == 1 { return kids[0] }
            return Item(kids: kids, days: kids.reduce(0) { $0 + $1.days }, points: kids.reduce(0) { $0 + $1.points }, isNamed: kids.contains(where: \.isNamed))
        }
    }

    private static func make(_ leaf: Leaf) -> Item {
        switch leaf.mark {
        case .points: Item(leaf: leaf, points: 1)
        case .day(_, let rest): Item(leaf: leaf, days: 1, isNamed: isName(rest))
        case .inner(_, let text): Item(leaf: leaf, days: 1, isNamed: isName(text))
        case .words(let text), .image(let text): Item(leaf: leaf, isNamed: isName(text))
        case .month, .number: Item(leaf: leaf)
        }
    }

    /// "+", "45", and "°P", or "27" and "Dez", each in a box of its own.
    private mutating func joined(_ nodes: [PointNode]) -> Leaf? {
        guard (2...5).contains(nodes.count) else { return nil }
        var texts: [String] = [], first: Int?
        func collect(_ node: PointNode) -> Bool {
            switch node {
            case .text(let text, let place, let isImage): if isImage { return false }; texts.append(text); first = first ?? place; return texts.count <= 5
            case .box(let kids): return kids.allSatisfy(collect)
            }
        }
        guard nodes.allSatisfy(collect), texts.reduce(0, { $0 + $1.count }) <= 24, let first else { return nil }
        let all = texts.joined(separator: " ")
        if PointList.value(all) != nil, !texts.contains(where: { PointList.value($0).map { $0.hasUnit } == true }) { return Leaf(mark: mark(all), place: first) }
        if case .day(_, "") = mark(all), !texts.contains(where: { if case .day = mark($0) { true } else { false } }) { return Leaf(mark: mark(all), place: first) }
        return nil
    }

    private mutating func mark(_ text: String) -> Mark {
        if let known = marks[text] { return known }
        let new = find(text)
        marks[text] = new
        return new
    }

    private func find(_ text: String) -> Mark {
        if let points = PointList.value(text) { return .points(points.count, isSigned: points.isSigned) }
        if text.wholeMatch(of: /\d{1,3}(\.\d{3})+|\d{1,6}/) != nil, let count = Int(text.filter(\.isNumber)) { return takesNumbers ? .points(count, isSigned: false) : .number(count) }
        let low = text.lowercased()
        guard text.count <= 120, low.contains(/\d|heute|gestern/) else { return .words(text) }
        if let (found, rest) = PageList.date(text, today: today) {
            if found.day != nil { return .day(found, rest: rest) }
            if rest.isEmpty { return .month(found) }
        }
        // "gültig bis 31.12." is no day of a purchase.
        guard low.firstMatch(of: /\b(bis|ab|gültig|verf[aä]ll\w*|endet|läuft|noch|stand)\b/) == nil, let (found, _) = PageList.date(text, today: today, atStart: false), found.day != nil else { return .words(text) }
        return .inner(found, text)
    }

    // MARK: Words

    /// Says nothing about where the points come from.
    private static func isPlain(_ text: String) -> Bool {
        text.lowercased().wholeMatch(of: /°?p(unkte?)?|(payback )?punkte|gesammelte?( punkte)?|punkte gesammelt|details?( anzeigen| ansehen)?|mehr( anzeigen| erfahren| details)?|weniger( anzeigen)?|anzeigen|öffnen|gutschrift|gutgeschrieben|einkauf|datum|partner|vorgang|status|(noch )?gesperrt|verfügbar|vorgemerkt|in bearbeitung|einlösung|eingelöst|gebucht|(heute|gestern)|(punkte|jetzt) einlösen|.*\b(icon|pfeil|arrow|chevron)/) != nil
    }
    private static func isName(_ text: String) -> Bool { text.contains(/\p{L}{2}/) && !isPlain(text) }
    /// A part of the points above it, like "davon Extrapunkte" or "10fach Coupon".
    private static func isPart(_ text: String) -> Bool {
        text.lowercased().firstMatch(of: /^(davon|basis|grund|extra|zusatz|bonus|aktions)|coupon|\d ?-?fach\b/) != nil
    }
    private static func isOffer(_ text: String) -> Bool { text.lowercased().firstMatch(of: /gültig (bis|vom|ab)|aktivieren\b|nicht aktiviert|noch \d+ tag|einlösbar bis|gewinnspiel|bis zu \d/) != nil }
    private static func isState(_ text: String) -> Bool { text.lowercased().firstMatch(of: /punktestand|kontostand|gesamtstand|guthaben|aktueller stand|neuer stand|verfügbare punkte|gesperrte punkte|gesamtpunkte/) != nil }

    // MARK: What belongs together

    private func walk(_ kids: [Item], _ outer: Scope) -> [Row] {
        var out: [Row] = [], scope = outer, loose: [Leaf] = [], followed = false

        /// What was collected becomes a line, or the heading for what comes after it.
        func settle(before next: Item? = nil) {
            defer { loose = [] }
            guard !loose.isEmpty else { return }
            // A day with its sum above the lines of this day.
            let isSum = next?.days == 0 && !loose.contains { switch $0.mark { case .words(let t), .image(let t), .day(_, let t): Self.isName(t); default: false } }
            if !isSum, var row = row(loose, scope) {
                if row.isOwn { (scope.day, scope.title, followed) = (row.day, nil, true) } else { row.follows = followed }
                out.append(row)
                return
            }
            for leaf in loose {
                switch leaf.mark {
                case .month(let found): (scope.month, scope.day, scope.title, followed) = (found, nil, nil, false)
                case .day(let found, let rest): (scope.day, scope.title, followed) = (found, Self.isName(rest) ? rest : nil, false)
                case .words(let text), .image(let text): if scope.day != nil, scope.title == nil, loose.contains(where: { if case .day = $0.mark { true } else { false } }), Self.isName(text) { scope.title = text }
                default: break
                }
            }
        }
        func add(_ leaf: Leaf) {
            func has(_ test: (Mark) -> Bool) -> Bool { loose.contains { test($0.mark) } }
            let hasPoints = has { if case .points = $0 { true } else { false } }
            switch leaf.mark {
            case .day where hasPoints && has({ if case .day = $0 { true } else { false } }), .month: settle()
            case .points where hasPoints:
                // Words after the first number belong to the second one.
                let i = loose.firstIndex { if case .points = $0.mark { true } else { false } }!
                let after = Array(loose[(i + 1)...])
                guard after.contains(where: { if case .words(let t) = $0.mark { t.contains(where: \.isLetter) } else { false } }) else { return }
                loose = Array(loose[...i])
                settle()
                loose = after
            default: break
            }
            loose.append(leaf)
        }

        for kid in kids {
            if let leaf = kid.leaf { add(leaf); continue }
            // A box with a line of its own, or several. Everything else is a piece of a line.
            guard kid.points > 0, kid.isNamed else { kid.leaves.forEach(add); continue }
            settle(before: kid)
            var inner = scope
            inner.title = nil
            var rows = walk(kid.kids, inner)
            if let title = scope.title, !rows.isEmpty, rows.allSatisfy({ !$0.isOwn && Self.isPart($0.title) }) {
                // Only the parts have numbers: together they are the line.
                rows = [Row(day: rows[0].day, isOwn: true, title: title, detail: rows.map(\.title), points: rows.reduce(0) { $0 + $1.points }, place: rows.last!.place)]
                scope.title = nil
                followed = true
            } else if followed { for i in rows.indices where !rows[i].isOwn { rows[i].follows = true } }
            if let last = rows.last(where: \.isOwn), kid.days == 1, kid.points == 1 || rows.count == 1 { (scope.day, scope.title, followed) = (last.day, nil, true) } else if rows.contains(where: \.isOwn) { (scope.day, scope.title, followed) = (outer.day, nil, false) }
            out += rows
        }
        settle()
        return Self.withoutParts(out)
    }

    /// The parts of a line stand below it and say the same points again.
    private static func withoutParts(_ rows: [Row]) -> [Row] {
        var out: [Row] = [], i = 0
        while i < rows.count {
            var end = i + 1
            while end < rows.count, rows[end].follows { end += 1 }
            out.append(rows[i])
            let parts = rows[(i + 1)..<end]
            if !parts.isEmpty, parts.reduce(0, { $0 + $1.points }) != rows[i].points || parts.count == 1 && !isPart(parts.first!.title) {
                out += parts.filter { !isPart($0.title) && !isOffer(([$0.title] + $0.detail).joined(separator: " ")) }.map { var row = $0; row.follows = false; return row }
            }
            i = end
        }
        return out
    }

    private func row(_ leaves: [Leaf], _ scope: Scope) -> Row? {
        var day: PageList.Found?, inner: PageList.Found?, points: (count: Int, isSigned: Bool)?, place = -1, texts: [String] = [], images: [String] = []
        for leaf in leaves {
            switch leaf.mark {
            case .day(let found, let rest): if day == nil { day = found }; if !rest.isEmpty { texts.append(rest) }
            case .inner(let found, let text): inner = inner ?? found; texts.append(text)
            case .points(let count, let isSigned): if points == nil { (points, place) = ((count, isSigned), leaf.place) }
            case .words(let text): texts.append(text)
            case .image(let text): images.append(text.replacing(/(?i)[- ]*\blogo\b[- ]*/, with: " ").trimmingCharacters(in: .whitespaces))
            case .month, .number: break
            }
        }
        guard let points, var when = day ?? inner ?? scope.day else { return nil }
        if when.year == nil, let month = scope.month, month.month == nil || month.month == when.month { when.year = month.year }
        // The price of the purchase is a note here, a time of day is none.
        texts = texts.compactMap { PageList.amount($0) != nil ? "Einkauf \($0)" : $0.contains(/\p{L}{2}/) ? $0 : nil }
        // Two letters in a circle stand for the name beside them.
        let isOwn = day != nil || inner != nil, all = texts.joined(separator: " ")
        guard !Self.isOffer(all), !Self.isState(all) else { return nil }
        let money = texts.filter { $0.hasPrefix("Einkauf ") }, words = texts.filter { !$0.hasPrefix("Einkauf ") }
        let title = words.first(where: Self.isName) ?? images.first(where: Self.isName) ?? scope.title ?? words.first { $0.lowercased().contains(/einlös|gutschrift|gutgeschrieben/) } ?? (isOwn ? "PAYBACK" : "")
        guard !title.isEmpty else { return nil }
        // "Coupon eingelöst" brings points, a redemption costs some.
        let isSpent = texts.contains { line in
            let low = line.lowercased()
            return !low.contains("coupon") && low.wholeMatch(of: /(jetzt |punkte )*einlösen/) == nil && low.contains(/einlös|eingelöst|abbuchung|abzug|storn|verfallen/)
        }
        let detail = (words.filter { money.isEmpty || $0.lowercased() != "einkauf" } + money).reduce(into: [String]()) { if $1 != title, !$0.contains($1), $1.lowercased().wholeMatch(of: /details?.*|mehr.*|weniger.*|anzeigen|öffnen|°?p|°?punkte|(jetzt |punkte )*einlösen/) == nil { $0.append($1) } }
        return Row(day: when, isOwn: isOwn, title: title, detail: detail, points: points.isSigned || !isSpent ? points.count : -points.count, place: place)
    }

    /// Without a year: the latest one that fits. In a list with the newest on top, never later than the line before.
    private func dated(_ rows: [Row]) -> [PointLine] {
        let latest = Day.calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let plain = rows.compactMap { $0.day.date(notAfter: latest) }
        let falls = zip(plain, plain.dropFirst()).count { $0 > $1 }, climbs = zip(plain, plain.dropFirst()).count { $0 < $1 }
        var limit = latest
        return rows.compactMap { row in
            guard let date = row.day.date(notAfter: falls >= climbs ? limit : latest), date <= latest else { return nil }
            limit = min(latest, Day.calendar.date(byAdding: .day, value: 7, to: date) ?? date)
            return PointLine(date: Day.calendar.startOfDay(for: date), title: row.title, detail: row.detail.joined(separator: " · "), points: row.points)
        }
    }

    // MARK: For a report

    /// How the page is built, with nothing of the person in it: digits are hidden, and every word that is not about points.
    static func outline(_ node: PointNode, today: Date, limit: Int = 150) -> [String] {
        let known = /(?i)°?p|(punkte?|basis|extra|coupon|einlös|gesammelt|gesperrt|verfügbar|umsätze?|buchung|gültig|datum|partner|monat|zeitraum|mehr|weitere|alle|anzeigen|laden|einkauf|gutschrift|fach|status|stand|bis|vom|am|heute|gestern|januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember|jan|feb|mär|apr|jun|jul|aug|sep|okt|nov|dez)\w*/
        var out: [String] = []
        func line(_ text: String) -> String {
            text.split(separator: " ").prefix(8).map { word in
                let plain = word.replacing(/[0-9]/, with: "#"), bare = word.trimmingCharacters(in: .punctuationCharacters)
                return !word.contains(where: \.isLetter) || bare.wholeMatch(of: known) != nil ? String(plain) : String(plain.map { $0.isLetter ? "x" : $0 })
            }.joined(separator: " ")
        }
        func add(_ node: PointNode, _ depth: Int) {
            guard out.count < limit else { return }
            let space = String(repeating: " ", count: min(depth, 20))
            switch node {
            case .text(let text, _, let isImage): out.append(space + (isImage ? "Bild: " : "") + line(text))
            case .box(let kids):
                let isFlat = kids.allSatisfy { if case .text = $0 { true } else { false } }
                if isFlat { out.append(space + "[" + kids.map { if case .text(let t, _, let p) = $0 { (p ? "Bild: " : "") + line(t) } else { "" } }.joined(separator: " | ") + "]") } else { out.append(space + "–"); kids.forEach { add($0, depth + 1) } }
            }
        }
        add(node, 0)
        return out
    }
}

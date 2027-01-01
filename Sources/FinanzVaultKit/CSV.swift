import Foundation

public struct ImportedBooking: Equatable, Sendable {
    public var date: Date
    public var payee: String
    public var purpose: String
    public var cents: Int
    public var category: String
    public var note: String
    /// Comma-separated, like the tags of a booking.
    public var tags: String
    /// The other app says this moved money between own accounts.
    public var isTransfer: Bool
    public var details: BookingDetails

    public init(date: Date, payee: String, purpose: String, cents: Int, category: String = "", note: String = "", tags: String = "", isTransfer: Bool = false, details: BookingDetails = .init()) {
        self.details = details
        self.tags = tags; self.isTransfer = isTransfer
        self.date = date; self.payee = payee; self.purpose = purpose
        self.cents = cents; self.category = category; self.note = note
    }

    /// The same booking in two files has the same key.
    public var key: String { "\(Day.text(date))|\(cents)|\(payee)|\(purpose)" }
}

public struct ImportResult: Sendable {
    public var bookings: [ImportedBooking] = []
    /// Rows with an unreadable date or amount.
    public var unreadable = 0
    /// Rows in another currency than euro.
    public var foreign = 0
    /// Rows the bank has not booked yet.
    public var pending = 0
    /// Parts of a divided booking. The whole booking counts instead.
    public var parts = 0

    public init(bookings: [ImportedBooking] = [], unreadable: Int = 0, foreign: Int = 0, pending: Int = 0, parts: Int = 0) {
        self.bookings = bookings; self.unreadable = unreadable; self.foreign = foreign; self.pending = pending; self.parts = parts
    }
}

public enum CSVError: LocalizedError {
    case noHeader, encoding

    public var errorDescription: String? {
        switch self {
        case .noHeader: loc("In der Datei fehlt eine Kopfzeile mit den Spalten Datum und Betrag.")
        case .encoding: loc("Die Textkodierung der Datei ist nicht lesbar.")
        }
    }
}

public enum Day {
    public static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "de_DE")
        c.timeZone = .current
        return c
    }

    public static func text(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%02d.%02d.%04d", c.day ?? 0, c.month ?? 0, c.year ?? 0)
    }

    /// Reads 24.12.2026, 24.12.26, 24/12/2026 and 2026-12-24.
    public static func parse(_ text: String) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { ".-/".contains($0) }).map(String.init)
        guard parts.count == 3, let a = Int(parts[0]), let month = Int(parts[1]), let b = Int(parts[2]) else { return nil }
        let isoOrder = parts[0].count == 4
        var year = isoOrder ? a : b
        let day = isoOrder ? b : a
        if year < 100 { year += 2000 }
        guard (1900...2200).contains(year) else { return nil }
        let wanted = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: wanted) else { return nil }
        // The calendar turns 31.02. into 03.03.; reject that.
        let got = calendar.dateComponents([.month, .day], from: date)
        return got.month == month && got.day == day ? date : nil
    }
}

public enum CSV {
    public static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        throw CSVError.encoding
    }

    public static func rows(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        // Swift treats CRLF as one character, so normalize first.
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"", field.isEmpty {
                quoted = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c == "\n" {
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else { field.append(c) }
            i += 1
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }

    /// Everything in the file as one list, no matter which account it belongs to.
    public static func read(_ raw: String) throws -> ImportResult {
        try table(raw).accounts.reduce(into: ImportResult()) { all, account in
            let r = account.result
            all = ImportResult(bookings: all.bookings + r.bookings, unreadable: all.unreadable + r.unreadable, foreign: all.foreign + r.foreign,
                               pending: all.pending + r.pending, parts: all.parts + r.parts)
        }
    }

    static func table(_ raw: String) throws -> ImportFile {
        let text = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        // Banks often print account details above the header.
        let top = text.split(maxSplits: 60, omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(60).joined(separator: "\n")
        for separator in [";", ",", "\t"] as [Character] where rows(top, separator: separator).prefix(30).contains(where: { BookingTable.Columns($0) != nil }) {
            if let file = BookingTable.read(rows(text, separator: separator)) { return file }
        }
        throw CSVError.noHeader
    }

    public static func write(_ bookings: [ImportedBooking]) -> String {
        func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let lines = bookings.map { b in
            [Day.text(b.date), quote(b.payee), quote(b.purpose), Money.plain(b.cents), "EUR", quote(b.category), quote(b.note)]
                .joined(separator: ";")
        }
        return (["Datum;Name;Verwendungszweck;Betrag;Währung;Kategorie;Notiz"] + lines).joined(separator: "\r\n") + "\r\n"
    }

    /// Leaves out what is already there. Two equal bookings in one file (two
    /// coffees on one day) both count, unless both exist already.
    public static func new(_ bookings: [ImportedBooking], existingKeys: [String]) -> [ImportedBooking] {
        var left = Dictionary(existingKeys.map { ($0, 1) }, uniquingKeysWith: +)
        return bookings.filter { booking in
            guard let n = left[booking.key], n > 0 else { return true }
            left[booking.key] = n - 1
            return false
        }
    }
}

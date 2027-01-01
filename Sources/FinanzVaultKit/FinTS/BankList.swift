import Foundation

/// The list of banks that Deutsche Kreditwirtschaft sends to registered
/// developers ("fints_institute … Master.csv"). It belongs to the person and
/// is never part of the app.
public struct BankEntry: Codable, Equatable, Identifiable, Sendable {
    public let code: String, name: String, address: String
    public var bic: String
    /// One bank can have many branches.
    public var places: [String]
    public var id: String { "\(code)|\(address)" }
}

public struct BankList: Codable, Equatable, Sendable {
    public var banks: [BankEntry]
    public var loaded: Date

    public enum Problem: LocalizedError {
        case notAList
        public var errorDescription: String? {
            loc("Das ist keine FinTS-Bankenliste. Wähle die CSV-Datei „fints_institute … Master.csv“, nicht die Excel-Datei.")
        }
    }

    /// Only banks that can be reached with PIN and TAN count.
    public init(_ data: Data, loaded: Date = .now) throws {
        // An Excel file is a ZIP file.
        guard !data.starts(with: Data("PK".utf8)), let text = try? CSV.decode(data) else { throw Problem.notAList }
        let rows = CSV.rows(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text, separator: ";")
        var columns: [String: Int] = [:], start = 0
        for (index, row) in rows.prefix(5).enumerated() {
            var found: [String: Int] = [:]
            for (i, title) in row.enumerated() {
                let title = title.trimmingCharacters(in: .whitespaces).lowercased()
                switch title {
                case "blz", "bic", "institut", "ort": found[title] = i
                case _ where title.contains("pin/tan") && title.contains("url"): found["url"] = i
                default: break
                }
            }
            if found["blz"] != nil, found["institut"] != nil, found["url"] != nil { (columns, start) = (found, index + 1); break }
        }
        guard start > 0 else { throw Problem.notAList }
        var order: [String] = [], all: [String: BankEntry] = [:]
        for row in rows.dropFirst(start) {
            func value(_ name: String) -> String {
                guard let i = columns[name], i < row.count else { return "" }
                return row[i].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let code = value("blz").filter { !$0.isWhitespace }, address = value("url"), place = value("ort")
            guard code.count == 8, code.allSatisfy({ $0.isASCII && $0.isNumber }), !value("institut").isEmpty,
                  address.lowercased().hasPrefix("https://"), URL(string: address)?.host() != nil else { continue }
            let entry = BankEntry(code: code, name: value("institut"), address: address, bic: value("bic"), places: place.isEmpty ? [] : [place])
            if all[entry.id] == nil { order.append(entry.id); all[entry.id] = entry }
            else if !place.isEmpty, all[entry.id]?.places.contains(place) == false { all[entry.id]?.places.append(place) }
        }
        banks = order.compactMap { all[$0] }
        self.loaded = loaded
        guard !banks.isEmpty else { throw Problem.notAList }
    }

    /// Every word must fit: name, place, BIC, or the start of the bank code.
    public func search(_ text: String, limit: Int = 6) -> [BankEntry] {
        let words = CategoryRule.fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.joined().count >= 2 else { return [] }
        let digits = text.filter { !$0.isWhitespace }
        let whole = CategoryRule.fold(text).trimmingCharacters(in: .whitespaces)
        return banks.compactMap { bank -> (Int, BankEntry)? in
            if digits.allSatisfy(\.isNumber) { return bank.code.hasPrefix(digits) ? (0, bank) : nil }
            let name = CategoryRule.fold(bank.name), rest = CategoryRule.fold((bank.places + [bank.bic]).joined(separator: " "))
            guard words.allSatisfy({ name.contains($0) || rest.contains($0) || bank.code.hasPrefix($0) }) else { return nil }
            return (name.hasPrefix(whole) ? 0 : words.allSatisfy(name.contains) ? 1 : 2, bank)
        }
        .sorted { ($0.0, $0.1.name, $0.1.code) < ($1.0, $1.1.name, $1.1.code) }
        .prefix(limit).map(\.1)
    }

    /// The bank with this code, unless the list has several addresses for it.
    public func bank(code: String) -> BankEntry? {
        let found = banks.filter { $0.code == code }
        return found.count == 1 ? found[0] : nil
    }

    /// The bank code inside a German IBAN.
    public static func code(iban: String) -> String? {
        let clean = IBAN.clean(iban)
        return clean.hasPrefix("DE") && clean.count == 22 ? String(clean.dropFirst(4).prefix(8)) : nil
    }
}

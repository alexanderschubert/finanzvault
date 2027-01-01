import Foundation

/// One account in a file from another app.
public struct ImportedAccount: Sendable {
    /// An IBAN or an account number, "" when the file does not say.
    public var number: String
    public var bankCode: String
    public var name: String
    public var result = ImportResult()
    /// The balance after the last booking, when the file has it.
    public var closing: DayBalance?

    public init(number: String = "", bankCode: String = "", name: String = "", result: ImportResult = ImportResult(), closing: DayBalance? = nil) {
        self.number = number.filter { !$0.isWhitespace }.uppercased()
        self.bankCode = bankCode.filter { !$0.isWhitespace }
        self.name = name; self.result = result; self.closing = closing
    }

    public var iban: String { number.wholeMatch(of: /[A-Z]{2}\d{2}[A-Z0-9]{11,30}/) == nil ? "" : number }

    /// German IBANs contain the bank code and the account number.
    public func belongs(to other: String) -> Bool {
        let other = other.filter { !$0.isWhitespace }.uppercased()
        guard !other.isEmpty, !number.isEmpty else { return false }
        if number == other { return true }
        guard other.hasPrefix("DE"), other.count == 22, bankCode.count == 8, (1...10).contains(number.count), number.allSatisfy(\.isNumber) else { return false }
        return other.dropFirst(4) == bankCode + String(repeating: "0", count: 10 - number.count) + number
    }

    fileprivate func isSame(_ other: Self) -> Bool {
        !number.isEmpty && (number == other.number && bankCode == other.bankCode || belongs(to: other.number) || other.belongs(to: number))
    }

    fileprivate mutating func join(_ other: Self, overlaps: Bool) {
        // Two exports can overlap, two messages in one file do not.
        let known = overlaps ? result.bookings.map { BankMatch.Known(key: $0.key, date: $0.date, cents: $0.cents) } : []
        result.bookings += known.isEmpty ? other.result.bookings : BankMatch.fresh(other.result.bookings, known: known)
        result.unreadable += other.result.unreadable; result.foreign += other.result.foreign
        result.pending += other.result.pending; result.parts += other.result.parts
        if let new = other.closing, new.date >= closing?.date ?? .distantPast { closing = new }
        if name.isEmpty { name = other.name }
    }
}

public enum ImportProblem: LocalizedError, Equatable {
    case empty, tooLarge, unknown, broken, pdf, oldExcel, numbers

    public var errorDescription: String? {
        switch self {
        case .empty: loc("Die Datei enthält keine lesbaren Umsätze in Euro.")
        case .tooLarge: loc("Die Datei ist zu groß.")
        case .unknown: loc("Dieses Format kennt FinanzVault nicht. Exportiere die Umsätze am besten als CSV-Datei.")
        case .broken: loc("Die Datei ist beschädigt oder unvollständig.")
        case .pdf: loc("Aus PDF-Dateien lassen sich keine Umsätze lesen. Exportiere sie als CSV-Datei.")
        case .oldExcel: loc("Dieses alte Excel-Format wird nicht gelesen. Sichere die Datei als .xlsx oder CSV.")
        case .numbers: loc("Numbers-Dateien werden nicht gelesen. Exportiere die Umsätze als CSV-Datei.")
        }
    }
}

/// Bookings from another app or a bank, one list per account.
public struct ImportFile: Sendable {
    /// Which app or format it is, for the person to check.
    public var app: String
    public var accounts: [ImportedAccount]
    public var notes: [String]

    public init(app: String, accounts: [ImportedAccount], notes: [String] = []) {
        self.app = app; self.accounts = accounts; self.notes = notes
    }

    /// Looks at the content, not at the name: many apps use .txt or .xls for anything.
    public static func read(_ data: Data) throws -> ImportFile {
        guard data.count < 200_000_000 else { throw ImportProblem.tooLarge }
        var file = try parse(data)
        var joined: [ImportedAccount] = []
        for account in file.accounts {
            if let i = joined.firstIndex(where: { $0.isSame(account) }) { joined[i].join(account, overlaps: false) } else { joined.append(account) }
        }
        file.accounts = joined.filter { !$0.result.bookings.isEmpty }
        guard !file.accounts.isEmpty else { throw ImportProblem.empty }
        return file
    }

    /// Several files at once, such as one per account or one per year.
    public static func join(_ files: [ImportFile]) -> ImportFile {
        var out = ImportFile(app: Set(files.map(\.app)).sorted().joined(separator: ", "), accounts: [], notes: files.flatMap(\.notes))
        for account in files.flatMap(\.accounts) {
            if let i = out.accounts.firstIndex(where: { $0.isSame(account) }) { out.accounts[i].join(account, overlaps: true) } else { out.accounts.append(account) }
        }
        return out
    }

    private static func parse(_ data: Data) throws -> ImportFile {
        if data.starts(with: Data("PK".utf8)) { return try archive(data) }
        if data.starts(with: Data("%PDF".utf8)) { throw ImportProblem.pdf }
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw ImportProblem.oldExcel }
        let text = try CSV.decode(data)
        let head = text.prefix(4000).drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        if head.hasPrefix("OFXHEADER") || head.contains("<OFX>") { return OFX.read(text) }
        if head.hasPrefix("<") { return try xml(data) }
        if head.hasPrefix("!") { return QIF.read(text) }
        if head.hasPrefix("{") || head.hasPrefix("[") { return try Supa.read(data) }
        if text.firstMatch(of: /(?:^|[\r\n@]):60[FM]:/) != nil {
            return ImportFile(app: "MT940", accounts: MT940.accounts(data).map(account), notes: [])
        }
        return try CSV.table(text)
    }

    private static func xml(_ data: Data) throws -> ImportFile {
        guard let root = XMLTree.read(data) else { throw ImportProblem.broken }
        if root.at("Workbook") != nil {
            guard let file = Workbook.sheets(xml: root).lazy.compactMap(BookingTable.read).first else { throw CSVError.noHeader }
            return file
        }
        guard root.at("Document") != nil else { throw ImportProblem.unknown }
        return ImportFile(app: "camt (SEPA)", accounts: Camt.accounts(root).map(account), notes: [])
    }

    private static func archive(_ data: Data) throws -> ImportFile {
        guard let zip = Zip(data) else { throw ImportProblem.broken }
        if zip.names.contains("xl/workbook.xml") {
            guard let file = try Workbook.sheets(zip).lazy.compactMap(BookingTable.read).first else { throw CSVError.noHeader }
            return file
        }
        if zip.names.contains(where: { $0.hasSuffix(".iwa") || $0.hasSuffix("Index.zip") }) { throw ImportProblem.numbers }
        // macOS adds hidden copies with a leading "._".
        let inside = zip.names.filter { $0.lowercased().hasSuffix(".xml") && !$0.hasPrefix("__MACOSX") }
        guard !inside.isEmpty else { throw ImportProblem.unknown }
        return try join(inside.map { name in
            guard let file = zip.file(name) else { throw ImportProblem.broken }
            return try xml(file)
        })
    }

    private static func account(_ part: StatementPart) -> ImportedAccount {
        // "12345678/1234567890" or an IBAN.
        let halves = part.account.split(separator: "/").map(String.init), s = part.statement
        let number = halves.count == 2 ? String(halves[1].prefix { $0.isNumber }) : part.account
        return ImportedAccount(number: number, bankCode: halves.count == 2 ? halves[0] : "",
                               result: ImportResult(bookings: s.bookings, unreadable: s.unreadable, foreign: s.foreign), closing: part.closing)
    }
}

/// The JSON format of Banking4. Its CSV form is an ordinary table.
enum Supa {
    static func read(_ data: Data) throws -> ImportFile {
        // The example in the specification has a trailing comma.
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) else { throw ImportProblem.broken }
        let list = json as? [[String: Any]] ?? (json as? [String: Any]).map { [$0] } ?? []
        var entries: [[String: Any]] = [], closing: [String: DayBalance] = [:]
        for item in list {
            guard let inside = item["Ntrys"] as? [[String: Any]] else { entries.append(item); continue }
            let account = item["Acct"] as? [String: Any] ?? [:]
            let number = text(account["AcctIBAN"]).isEmpty ? text(account["AcctNo"]) : text(account["AcctIBAN"])
            entries += inside.map { $0.merging(["OwnrAcctIBAN": number, "OwnrAcctBankCode": text(account["AcctBankCode"])]) { _, new in new } }
            for b in item["Bals"] as? [[String: Any]] ?? [] where text(b["BalTpCd"]) == "CLBD" {
                guard let cents = BankStatement.cents(text(b["BalAmt"])), let day = Day.parse(text(b["BalDt"])) else { continue }
                closing[number] = .init(date: day, cents: text(b["BalCdtDbtInd"]) == "DBIT" ? -cents : cents)
            }
        }
        guard entries.contains(where: { $0["Amt"] != nil && $0["CdtDbtInd"] != nil }) else { throw ImportProblem.unknown }
        // Single entries may name the account either way.
        let fields = ["BookgDt", "Amt", "AmtCcy", "CdtDbtInd", "RmtdNm", "RmtInf", "Category", "Notes", "OwnrAcctIBAN", "OwnrAcctBankCode", "BookgSts", "Id", "BtchId"]
        let rows = entries.map { entry in
            fields.map { field in
                switch field {
                case "OwnrAcctIBAN" where text(entry[field]).isEmpty: text(entry["OwnrAcctNo"])
                case "RmtInf" where text(entry[field]).isEmpty: text(entry["BookgTxt"])
                default: text(entry[field])
                }
            }
        }
        guard var file = BookingTable.read([fields] + rows) else { throw ImportProblem.unknown }
        for i in file.accounts.indices { file.accounts[i].closing = closing.first { $0.key.filter { !$0.isWhitespace }.uppercased() == file.accounts[i].number }?.value }
        return file
    }

    private static func text(_ value: Any?) -> String { value.map { $0 is NSNull ? "" : "\($0)" } ?? "" }
}

/// Open Financial Exchange, as text with open tags (1.x) or XML (2.x).
enum OFX {
    static func read(_ text: String) -> ImportFile {
        let text = text.replacingOccurrences(of: "<CCSTMTRS>", with: "<STMTRS>")
        let accounts = text.components(separatedBy: "<STMTRS>").dropFirst().map { part in
            var result = ImportResult()
            let isEuro = ["", "EUR"].contains(value("CURDEF", in: part).uppercased())
            let blocks = part.components(separatedBy: "<STMTTRN>")
            for block in blocks.dropFirst() {
                let entry = block.components(separatedBy: "</STMTTRN>")[0]
                guard isEuro else { result.foreign += 1; continue }
                guard let date = day(value("DTPOSTED", in: entry)), let cents = amount(value("TRNAMT", in: entry)) else { result.unreadable += 1; continue }
                result.bookings.append(.init(date: date, payee: value("NAME", in: entry), purpose: value("MEMO", in: entry), cents: cents))
            }
            var account = ImportedAccount(number: value("ACCTID", in: blocks[0]), bankCode: value("BANKID", in: blocks[0]), result: result)
            let ledger = part.components(separatedBy: "<LEDGERBAL>")
            if isEuro, ledger.count > 1, let cents = amount(value("BALAMT", in: ledger[1])), let date = day(value("DTASOF", in: ledger[1])) {
                account.closing = .init(date: date, cents: cents)
            }
            return account
        }
        return ImportFile(app: "OFX", accounts: accounts)
    }

    private static func value(_ tag: String, in text: String) -> String {
        guard let start = text.range(of: "<\(tag)>") else { return "" }
        var raw = String(text[start.upperBound...].prefix { $0 != "<" && !$0.isNewline })
        for (code, sign) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] { raw = raw.replacingOccurrences(of: code, with: sign) }
        return BankStatement.squeeze(raw)
    }

    /// 20261224120000[+1:CET]
    private static func day(_ text: String) -> Date? {
        let d = text.prefix(8)
        return d.count == 8 ? Day.parse("\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))") : nil
    }

    private static func amount(_ text: String) -> Int? {
        let isNegative = text.hasPrefix("-")
        return BankStatement.cents(isNegative || text.hasPrefix("+") ? String(text.dropFirst()) : text).map { isNegative ? -$0 : $0 }
    }
}

/// The old Quicken format: one letter per line, "^" ends a booking.
enum QIF {
    static func read(_ text: String) -> ImportFile {
        struct Entry { var fields: [Character: String] = [:] }
        var accounts: [(name: String, entries: [Entry])] = [("", [])], entry = Entry(), mode = "bank"
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("!") {
                let head = line.lowercased()
                if head.hasPrefix("!option") || head.hasPrefix("!clear") { continue }
                mode = head.hasPrefix("!account") ? "account" : ["bank", "ccard", "cash", "oth a", "oth l"].contains(String(head.dropFirst(6))) ? "bank" : "other"
                entry = Entry()
            } else if line == "^" {
                if mode == "account" { accounts.append((entry.fields["N"] ?? "", [])) }
                if mode == "bank", !entry.fields.isEmpty { accounts[accounts.count - 1].entries.append(entry) }
                entry = Entry()
            } else if let letter = line.first, entry.fields[letter] == nil {
                entry.fields[letter] = BankStatement.squeeze(String(line.dropFirst()))
            }
        }
        /// 12/24'26 and 12/ 4/26
        func clean(_ date: String?) -> String { (date ?? "").replacingOccurrences(of: "'", with: "/").filter { $0 != " " } }
        let monthFirst = DateOrder.monthFirst(accounts.flatMap(\.entries).map { clean($0.fields["D"]) }, usual: false)
        return ImportFile(app: "QIF", accounts: accounts.map { name, entries in
            var result = ImportResult()
            for e in entries {
                guard let date = DateOrder.day(clean(e.fields["D"]), monthFirst: monthFirst), let cents = Money.parse(e.fields["T"] ?? e.fields["U"] ?? "") else {
                    result.unreadable += 1; continue
                }
                let category = e.fields["L"] ?? "", isMove = category.hasPrefix("[")
                let path = isMove ? "" : ImportCategory.path(category.split(whereSeparator: { $0 == ":" || $0 == "\\" }).map(String.init))
                result.bookings.append(.init(date: date, payee: e.fields["P"] ?? "", purpose: e.fields["M"] ?? "", cents: cents, category: path,
                                             isTransfer: isMove || ImportCategory.isTransfer(path)))
            }
            return ImportedAccount(name: name, result: result)
        })
    }
}

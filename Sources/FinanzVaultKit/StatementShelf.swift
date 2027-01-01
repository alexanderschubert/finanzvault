import CryptoKit
import Foundation

/// What is known about a bank statement (Kontoauszug) in the shelf.
public struct StatementInfo: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    /// The own account. Its name stays, also when the account is deleted.
    public var account: UUID?
    public var accountName = ""
    public var year: Int?, number: Int?
    public var from: Date?, to: Date?
    public var added = Date.now
    /// The name of the file it came from.
    public var file = ""
    public var hash = "", size = 0
    /// When Paperless took it.
    public var sent: Date?
    /// When the person first opened it, on any device.
    public var seen: Date?
    /// Any other letter of the bank. nil in files of earlier versions means: a statement.
    public var notice: Bool?
    /// What the letter is about, as the postbox calls it.
    public var subject: String?
    public var isNotice: Bool { notice == true }
    /// The last edit by the person, so devices know which one counts.
    public var changed: Date?
    var edited: Date { changed ?? added }

    public init() {}

    public var day: Date { to ?? from ?? year.flatMap { Day.calendar.date(from: DateComponents(year: $0, month: 12, day: 31)) } ?? added }
    public var title: String {
        if isNotice {
            if let subject, !subject.isEmpty { return subject }
            return file.isEmpty ? loc("Mitteilung vom \(Day.text(day))") : file.lowercased().hasSuffix(".pdf") ? String(file.dropLast(4)) : file
        }
        if let number, let year { return loc("Kontoauszug \(number)/\(year)") }
        if !file.isEmpty { return file.hasSuffix(".pdf") || file.hasSuffix(".PDF") ? String(file.dropLast(4)) : file }
        return loc("Kontoauszug vom \(Day.text(day))")
    }
    /// A name for the exported file, without signs that file systems refuse.
    public var exportName: String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: day)
        var parts = [String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0), isNotice ? loc("Mitteilung") : loc("Kontoauszug")]
        if isNotice { parts.append(String(title.prefix(80))) } else if let number { parts.append(loc("Nr. \(number)")) }
        if !accountName.isEmpty { parts.append(accountName) }
        return parts.joined(separator: " ").map { "/\\:?*\"<>|\n\r".contains($0) ? "-" : String($0) }.joined() + ".pdf"
    }
}

public struct StatementFile: Codable, Equatable, Sendable {
    public var info: StatementInfo, pdf: Data
    public init(info: StatementInfo, pdf: Data) {
        self.info = info; self.pdf = pdf
        self.info.hash = Self.hash(pdf)
        self.info.size = pdf.count
    }
    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func isPDF(_ data: Data) -> Bool { data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil }
}

/// Bank statements on this Mac: one encrypted file each, with the key of the
/// database. Banks may hand out a statement only once, so nothing here deletes
/// or replaces a file before the new one was read back.
public struct StatementShelf: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    static let ending = ".fvdoc"
    /// A sealed note that a statement was deleted.
    static let goneEnding = ".fvweg"
    public static func name(_ id: UUID) -> String { id.uuidString + ending }

    #if os(macOS)
    private static let writing: Data.WritingOptions = .atomic
    #else
    /// Unreadable while the iPhone or iPad is locked, on top of the app's own encryption.
    private static let writing: Data.WritingOptions = [.atomic, .completeFileProtection]
    #endif
    /// Files with the next key, until the database has it too.
    private var next: URL { folder.deletingLastPathComponent().appending(path: folder.lastPathComponent + ".neu") }

    private func files(in place: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasSuffix(Self.ending) }
    }
    private func url(_ id: UUID, in place: URL) -> URL { place.appending(path: Self.name(id)) }

    /// `foreign` counts files that belong to another password, like that of a replaced database.
    public func open(with vault: Vault) -> (files: [StatementInfo], foreign: Int) {
        settle(with: vault)
        var out: [StatementInfo] = [], foreign = 0
        for url in files(in: folder) {
            if let file = try? read(url, vault) { out.append(file.info) } else { foreign += 1 }
        }
        return (out.sorted { ($0.day, $0.number ?? 0) > ($1.day, $1.number ?? 0) }, foreign)
    }

    public func pdf(_ id: UUID, with vault: Vault) throws -> Data { try file(id, with: vault).pdf }
    public func file(_ id: UUID, with vault: Vault) throws -> StatementFile { try read(url(id, in: folder), vault) }

    /// Returns only after the written file could be opened again.
    public func write(_ file: StatementFile, with vault: Vault) throws { try write(file, vault, in: folder) }

    /// Deletes a statement and leaves a note for the other devices.
    public func remove(_ id: UUID, with vault: Vault) throws {
        try markGone(id, with: vault)
        try drop(id)
    }

    func drop(_ id: UUID) throws { try FileManager.default.removeItem(at: url(id, in: folder)) }

    private func note(_ id: UUID) -> URL { folder.appending(path: id.uuidString + Self.goneEnding) }

    func markGone(_ id: UUID, with vault: Vault) throws {
        try makeFolder(folder)
        try vault.seal(Data(id.uuidString.utf8)).write(to: note(id), options: Self.writing)
    }

    /// Sealed with this key and about this very statement, so nobody else can delete one.
    func isNote(_ url: URL, with vault: Vault) -> Bool {
        guard let id = id(of: url.lastPathComponent), let data = try? Data(contentsOf: url), let text = try? vault.openSibling(data) else { return false }
        return text == Data(id.uuidString.utf8)
    }

    public func isGone(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: note(id).path) }

    /// Statements and notes, by file name.
    public func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(Self.ending) || $0.hasSuffix(Self.goneEnding) } }
    func id(of name: String) -> UUID? { UUID(uuidString: String(name.prefix(36))) }
    func decode(_ data: Data, with vault: Vault) -> StatementFile? {
        (try? vault.openSibling(data)).flatMap { $0 }.flatMap { try? PropertyListDecoder().decode(StatementFile.self, from: $0) }
    }

    // MARK: Another password

    /// Prepares all files for the new key. Call `finishRekey` once the database has it, else `cancelRekey`.
    public func prepareRekey(from old: Vault, to new: Vault) throws {
        cancelRekey()
        let all = files(in: folder)
        guard !all.isEmpty else {
            for name in names() { if let id = id(of: name), isNote(folder.appending(path: name), with: old) { try markGone(id, with: new) } }
            return
        }
        for name in names() where name.hasSuffix(Self.goneEnding) {
            guard let id = id(of: name), isNote(folder.appending(path: name), with: old) else { continue }
            try makeFolder(next)
            try new.seal(Data(id.uuidString.utf8)).write(to: next.appending(path: name), options: Self.writing)
        }
        for url in all {
            if let file = try? read(url, old) { try write(file, new, in: next) } else {
                // Belongs to another database. Keep it as it is.
                try makeFolder(next)
                try FileManager.default.copyItem(at: url, to: next.appending(path: url.lastPathComponent))
            }
        }
    }

    public func finishRekey() throws {
        guard FileManager.default.fileExists(atPath: next.path) else { return }
        if FileManager.default.fileExists(atPath: folder.path) { _ = try FileManager.default.replaceItemAt(folder, withItemAt: next) } else { try FileManager.default.moveItem(at: next, to: folder) }
    }

    public func cancelRekey() { try? FileManager.default.removeItem(at: next) }

    /// After a crash in the middle: the key of the database decides which files count.
    private func settle(with vault: Vault) {
        guard FileManager.default.fileExists(atPath: next.path) else { return }
        let fits = files(in: next).contains { (try? read($0, vault)) != nil }, old = files(in: folder)
        // Only complete copies may take the place of the old files.
        if fits, files(in: next).count >= old.count { try? finishRekey() } else if old.contains(where: { (try? read($0, vault)) != nil }) { cancelRekey() }
    }

    // MARK: Files

    private func read(_ url: URL, _ vault: Vault) throws -> StatementFile {
        guard let data = try vault.openSibling(Data(contentsOf: url)) else { throw VaultError.wrongPassword }
        return try PropertyListDecoder().decode(StatementFile.self, from: data)
    }

    private func makeFolder(_ place: URL) throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func write(_ file: StatementFile, _ vault: Vault, in place: URL) throws {
        try makeFolder(place)
        let encoder = PropertyListEncoder(), target = url(file.info.id, in: place)
        encoder.outputFormat = .binary
        let sealed = try vault.seal(encoder.encode(file))
        guard let back = try vault.openSibling(sealed), try PropertyListDecoder().decode(StatementFile.self, from: back).pdf == file.pdf else { throw VaultError.crypto }
        try sealed.write(to: target, options: Self.writing)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        guard try Data(contentsOf: target) == sealed else { throw VaultError.damaged }
    }
}

/// Finds number, days, and account in a statement that was added by hand.
public enum StatementGuess {
    /// Whether a file in the downloads looks like a statement. An extract from
    /// a register is also an "Auszug", so the name must speak of an account or a card.
    public static func isStatement(name: String) -> Bool {
        let name = name.precomposedStringWithCanonicalMapping.lowercased()
        guard name.hasSuffix(".pdf") else { return false }
        return name.contains(/konto.*(auszug|auszüge|auszuege)/) || name.contains(/kreditkarten?-?_?(abrechnung|auszug)/)
    }

    /// For the postbox of a savings bank, where statements lie between all other letters.
    /// A letter may well mention a statement, so in the text only its number counts.
    public static func isNotice(name: String, subject: String, text: String) -> Bool {
        let words = (name + " " + subject).precomposedStringWithCanonicalMapping.lowercased()
        // About statements, not one of them.
        if words.contains(/information|hinweis|mitteilung|änderung|bedingung|preis|einstellung|umstellung/) { return true }
        if isStatement(name: name) || words.contains(/konto-?\s?ausz[uü]g|kontoauszuege|(kreditkarten?|karten)-?\s?(abrechnung|umsatzaufstellung)|\bauszug\s*(nr\.?\s*)?\d/) { return false }
        return text.prefix(1_500).firstMatch(of: /(?i)kontoauszug\s*(?:nr\.?|nummer)?\s*\d{1,4}\s*\/\s*20\d{2}/) == nil
    }

    /// The subject in a row of the postbox, without its days and the words of its buttons.
    public static func subject(_ row: String) -> String {
        let plain = row.replacing(/\b\d{1,2}\.\d{1,2}\.(20)?\d{2}\b(,?\s*\d{1,2}:\d{2}(\s*Uhr)?)?/, with: " ").replacing(/(?i)\b(ungelesen|gelesen|neu|pdf|dokument|öffnen|herunterladen|anzeigen)\b/, with: " ")
        return String(plain.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: " -–|·,;:")).prefix(100))
    }

    public static func fill(_ info: inout StatementInfo, name: String, text: String, accounts: [(id: UUID, name: String, iban: String)], now: Date = .now) {
        info.file = name
        // "Konto_123-Auszug_2026_0012.PDF" is how savings banks name them.
        if let m = name.firstMatch(of: /(?i)auszug[ _-]*(20\d{2})[ _-](\d{1,4})(?!\d)/) { (info.year, info.number) = (Int(m.1), Int(m.2)) }
        else if let m = text.firstMatch(of: /(?i)auszug\s*(?:nr\.?|nummer)?\s*(\d{1,4})\s*\/\s*(20\d{2})(?!\d)/) { (info.number, info.year) = (Int(m.1), Int(m.2)) }
        func days(_ found: [Substring]) -> [Date] { found.compactMap { Day.parse(String($0)) }.filter { $0 <= now } }
        let closing = days(text.matches(of: /(?i)kontostand\s+(?:am|vom|per)?\s*(\d{2}\.\d{2}\.\d{4})/).map(\.1))
        let named = days(name.matches(of: /(20\d{2}-\d{2}-\d{2}|\d{2}\.\d{2}\.20\d{2})/).map(\.1))
        let any = days(text.matches(of: /\b(\d{2}\.\d{2}\.20\d{2})\b/).map(\.1))
        info.to = closing.max() ?? named.max() ?? any.max()
        if closing.count > 1, let first = closing.min(), first != info.to { info.from = first }
        let plain = IBAN.clean(text)
        if let account = accounts.first(where: { !$0.iban.isEmpty && plain.contains(IBAN.clean($0.iban)) }) { (info.account, info.accountName) = (account.id, account.name) }
    }
}

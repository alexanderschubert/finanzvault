import Foundation

/// Where the statements of one account come from, and how often to look.
public struct StatementPlan: Codable, Equatable, Sendable {
    public enum Source: String, Codable, CaseIterable, Sendable {
        case website, bank, downloads
        public var title: String { switch self { case .website: loc("Webseite"); case .bank: loc("Bankzugang (FinTS)"); case .downloads: loc("Download-Ordner") } }
    }
    public enum Rhythm: String, Codable, CaseIterable, Sendable {
        case never, daily, weekly, monthly
        public var title: String { switch self { case .never: loc("nie"); case .daily: loc("einmal am Tag"); case .weekly: loc("einmal pro Woche"); case .monthly: loc("einmal im Monat") } }
        var step: (Calendar.Component, Int)? { switch self { case .never: nil; case .daily: (.day, 1); case .weekly: (.day, 7); case .monthly: (.month, 1) } }
    }
    public var isOn = false, source = Source.website, address = "", rhythm = Rhythm.monthly
    /// When the person last looked.
    public var looked: Date?
    public init() {}

    /// Only secure addresses: the person types a password there.
    public var url: URL? { Self.url(address) }

    public static func url(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host(), host.contains("."), url.user() == nil, url.password() == nil else { return nil }
        return url
    }

    public func isDue(at now: Date = .now) -> Bool {
        // The downloads are watched all the time.
        guard isOn, source != .downloads, source != .website || url != nil, let step = rhythm.step else { return false }
        guard let looked, let next = Day.calendar.date(byAdding: step.0, value: step.1, to: Day.calendar.startOfDay(for: looked)) else { return true }
        return now >= next
    }

    /// The postbox of a savings bank. All of them share one system, so it is at the same place everywhere.
    public static func postbox(of url: URL) -> URL? {
        guard let host = url.host()?.lowercased(), isSavingsBank(host) else { return nil }
        return URL(string: "https://\(host)/de/home/onlinebanking/e_postfach.html")
    }
    public static func isSavingsBank(_ host: String) -> Bool {
        host.contains("sparkasse") || ["haspa.de", "sskm.de", "kskbb.de", "ksk-koeln.de", "lzo.com", "nospa.de"].contains { host == $0 || host.hasSuffix("." + $0) } || host.contains(/(^|\.)(ksk|spk|ssk)-/)
    }

    /// The website of a few banks, as a start. Everyone else types it once.
    public static func suggestion(for bank: String) -> String {
        let name = CategoryRule.fold(bank)
        return [("berliner sparkasse", "https://www.berliner-sparkasse.de"), ("american express", "https://www.americanexpress.com/de-de/"), ("amex", "https://www.americanexpress.com/de-de/"), ("fyrst", "https://www.fyrst.de"), ("paypal", "https://www.paypal.com/myaccount/activities/")]
            .first { name.contains($0.0) }?.1 ?? ""
    }
}

extension StatementFile {
    /// The PDFs in a downloaded file: itself, or what is inside of a ZIP. Empty for anything else.
    public static func pdfs(in data: Data, name: String) -> [(name: String, data: Data)] {
        if isPDF(data) { return [(name, data)] }
        guard data.prefix(2) == Data("PK".utf8), let zip = Zip(data) else { return [] }
        return zip.names.filter { $0.lowercased().hasSuffix(".pdf") && !$0.hasPrefix("__MACOSX") }.prefix(500).compactMap { entry in
            guard let inner = zip.file(entry), isPDF(inner) else { return nil }
            return (entry.split(separator: "/").last.map(String.init) ?? entry, inner)
        }
    }
}

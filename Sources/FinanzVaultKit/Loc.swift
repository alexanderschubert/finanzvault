import Foundation

/// The language of the app. German is in the source, English in `Localization/en.json` (see docs/sprache.md).
public enum Language {
    /// Decided once at the start: a change needs a new start, like in every app of the system.
    public static let isEnglish: Bool = {
        // A widget is a program of its own and does not see the choice made in the app.
        if Bundle.main.bundlePath.hasSuffix(".appex"), let code = WidgetStore.read()?.language { return code == "en" }
        return Bundle.main.preferredLocalizations.first == "en"
    }()
    /// Names of months and days. Amounts and days stay as German banks write them: 1.234,56 € and 31.12.2026.
    public static let locale = Locale(identifier: isEnglish ? "en_DE" : "de_DE")
    static let table: [String: String] = isEnglish ? read() : [:]

    /// Every text with its English one.
    public static func read(_ bundle: Bundle = .main) -> [String: String] {
        bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "en").flatMap { NSDictionary(contentsOf: $0) as? [String: String] } ?? [:]
    }
}

/// A text in the language of the app. `Text("…")` and the like of SwiftUI do that by themselves, a `String` needs this.
public func loc(_ text: Loc) -> String { text.string(Language.table) }

/// Keeps the text and what was put into it apart, so the text can be looked up.
public struct Loc: ExpressibleByStringInterpolation, Sendable {
    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = "", parts: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ text: String) { key += text.replacingOccurrences(of: "%", with: "%%") }
        public mutating func appendInterpolation<T>(_ value: T) { key += "%@"; parts.append("\(value)") }
    }
    let key: String, parts: [String]
    public init(stringLiteral text: String) { (key, parts) = (text, []) }
    public init(stringInterpolation text: StringInterpolation) { (key, parts) = (text.key, text.parts) }

    func string(_ table: [String: String]) -> String {
        let text = table[key] ?? key
        guard !parts.isEmpty else { return text }
        var out = "", rest = parts[...], chars = text[...]
        while let sign = chars.firstIndex(of: "%") {
            out += chars[..<sign]
            let next = chars.index(after: sign)
            guard next < chars.endIndex else { chars = chars[sign...]; break }
            if chars[next] == "@" { out += rest.popFirst() ?? "" } else if chars[next] == "%" { out += "%" } else { out += chars[sign...next] }
            chars = chars[chars.index(after: next)...]
        }
        return out + chars
    }
}

/// For a text that is stored as a value, like the raw value of an enum.
public func loc(key: String) -> String { Language.table[key] ?? key }

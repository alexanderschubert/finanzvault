import Foundation

/// The text form of FinTS 3.0: segments end with ', their elements are split
/// by +, groups inside an element by :, and binary parts look like @12@….
struct Segment: Equatable, Sendable {
    enum Value: Equatable, Sendable {
        case text(String), data(Data)
        var text: String { if case .text(let t) = self { t } else { "" } }
        var data: Data? { if case .data(let d) = self { d } else { nil } }
        var isEmpty: Bool { switch self { case .text(let t): t.isEmpty; case .data(let d): d.isEmpty } }
    }

    var name: String
    var number = 0
    var version: Int
    /// The number of the request segment this one answers.
    var reference: Int?
    var elements: [[Value]] = []

    /// Element and group as the specification counts them: element 1 is the first after the header.
    func value(_ element: Int, _ group: Int = 0) -> Value {
        guard elements.indices.contains(element - 1), elements[element - 1].indices.contains(group) else { return .text("") }
        return elements[element - 1][group]
    }
    func text(_ element: Int, _ group: Int = 0) -> String { value(element, group).text }
    func group(_ element: Int) -> [Value] { elements.indices.contains(element - 1) ? elements[element - 1] : [] }
}

extension Segment {
    /// Every string is one element. Use `FinTS.escape` for what comes from outside.
    init(_ name: String, _ version: Int, _ parts: [String]) {
        self.init(name: name, version: version, elements: parts.map { $0.isEmpty ? [] : Wire.groups($0) })
    }

    func encoded() -> Data {
        var out = Data("\(name):\(number):\(version)".utf8)
        if let reference { out += Data(":\(reference)".utf8) }
        var list = elements
        while let last = list.last, last.allSatisfy(\.isEmpty) { list.removeLast() }
        for element in list {
            out.append(Wire.plus)
            var groups = element
            while let last = groups.last, last.isEmpty { groups.removeLast() }
            for (i, value) in groups.enumerated() {
                if i > 0 { out.append(Wire.colon) }
                switch value {
                case .text(let text): out += Wire.latin1(Wire.escape(text))
                case .data(let data): out += Data("@\(data.count)@".utf8) + data
                }
            }
        }
        out.append(Wire.quote)
        return out
    }
}

enum Wire {
    static let plus = UInt8(ascii: "+"), colon = UInt8(ascii: ":"), quote = UInt8(ascii: "'")
    private static let question = UInt8(ascii: "?"), at = UInt8(ascii: "@")

    static func escape(_ text: String) -> String {
        text.reduce(into: "") { out, c in
            if "+:'?@".contains(c) { out.append("?") }
            out.append(c)
        }
    }

    static func latin1(_ text: String) -> Data { text.data(using: .isoLatin1, allowLossyConversion: true) ?? Data() }

    /// One element written by hand, like "280:12345678".
    static func groups(_ element: String) -> [Segment.Value] {
        var parts = [""], escaped = false
        for c in element {
            if escaped { parts[parts.count - 1].append(c); escaped = false }
            else if c == "?" { escaped = true }
            else if c == ":" { parts.append("") }
            else { parts[parts.count - 1].append(c) }
        }
        return parts.map(Segment.Value.text)
    }

    static func parse(_ data: Data) throws -> [Segment] {
        let bytes = [UInt8](data)
        var segments: [Segment] = [], elements: [[Segment.Value]] = [[]], text: [UInt8] = [], binary: Data?
        var i = 0

        func closeValue() {
            let value: Segment.Value = binary.map { .data($0) } ?? .text(String(bytes: text, encoding: .isoLatin1) ?? "")
            elements[elements.count - 1].append(value)
            (text, binary) = ([], nil)
        }
        func closeSegment() throws {
            closeValue()
            let head = elements[0].map(\.text)
            guard head.count >= 3, let number = Int(head[1]), let version = Int(head[2]) else { throw BankError.unreadable }
            // An empty element has no groups, however it was written.
            let rest = elements.dropFirst().map { $0.count == 1 && $0[0].isEmpty ? [] : $0 }
            segments.append(Segment(name: head[0], number: number, version: version,
                                    reference: head.count > 3 ? Int(head[3]) : nil, elements: Array(rest)))
            elements = [[]]
        }

        while i < bytes.count {
            let c = bytes[i]
            switch c {
            case question where i + 1 < bytes.count:
                text.append(bytes[i + 1])
                i += 1
            case at where text.isEmpty && binary == nil:
                guard let end = bytes[(i + 1)...].firstIndex(of: at), end - i <= 12,
                      let size = Int(String(decoding: bytes[(i + 1)..<end], as: UTF8.self)), size >= 0,
                      size <= bytes.count - end - 1 else { throw BankError.unreadable }
                binary = Data(bytes[(end + 1)..<(end + 1 + size)])
                i = end + size
            case colon: closeValue()
            case plus:
                closeValue()
                elements.append([])
            case quote: try closeSegment()
            // Some banks put line breaks between segments.
            case 10, 13: if !(text.isEmpty && elements.count == 1 && elements[0].isEmpty) { text.append(c) }
            default: text.append(c)
            }
            i += 1
        }
        guard text.isEmpty, binary == nil, elements.count == 1, elements[0].isEmpty else { throw BankError.unreadable }
        return segments
    }
}

/// What the bank says about a message or one segment of it.
struct Feedback: Equatable, Sendable {
    let code: Int, text: String, values: [String]
}

/// A message from the bank, without the wrapping around it.
struct BankReply: Sendable {
    let dialog: String
    let segments: [Segment]

    init(_ data: Data) throws {
        var all = try Wire.parse(data)
        guard let head = all.first, head.name == "HNHBK", all.last?.name == "HNHBS" else { throw BankError.unreadable }
        dialog = head.text(3)
        if let wrapped = all.first(where: { $0.name == "HNVSD" }) {
            guard let inner = wrapped.value(1).data else { throw BankError.unreadable }
            all = try Wire.parse(inner)
        }
        segments = all.filter { !["HNHBK", "HNHBS", "HNVSK", "HNSHK", "HNSHA"].contains($0.name) }
    }

    func all(_ name: String) -> [Segment] { segments.filter { $0.name == name } }
    func first(_ name: String) -> Segment? { segments.first { $0.name == name } }

    var feedback: [Feedback] {
        segments.filter { $0.name == "HIRMG" || $0.name == "HIRMS" }.flatMap(\.elements).compactMap { group in
            guard let code = group.first.flatMap({ Int($0.text) }) else { return nil }
            return Feedback(code: code, text: group.count > 2 ? group[2].text : "", values: group.dropFirst(3).map(\.text))
        }
    }
    func has(_ code: Int) -> Bool { feedback.contains { $0.code == code } }

    /// Locked access counts as an error, although the bank only calls it a warning.
    func check() throws {
        let bad = feedback.filter { (9000...9999).contains($0.code) || $0.code == 3931 || $0.code == 3938 }
        guard !bad.isEmpty else { return }
        // "Teilweise fehlerhaft" says nothing when there is a real reason.
        let real = bad.filter { ![9010, 9050].contains($0.code) }
        // "Dialog abgebrochen" is no reason either, so then show everything.
        throw BankError.rejected((real.allSatisfy { $0.code == 9800 } ? bad : real).map { .init(code: $0.code, text: $0.text) })
    }
}

public enum BankError: LocalizedError, Equatable {
    public struct Reason: Equatable, Sendable { public let code: Int, text: String }

    case unreadable, address, offline(String), status(Int), noModes, forbidden(String), timedOut, unsupported(String)
    case rejected([Reason])

    public var errorDescription: String? {
        switch self {
        case .unreadable: loc("Die Antwort der Bank ist nicht lesbar. Stimmt die FinTS-Adresse?")
        case .address: loc("Die FinTS-Adresse muss mit https:// beginnen.")
        case .offline(let text): loc("Die Bank ist nicht erreichbar: \(text)")
        case .status(let code): loc("Die Bank antwortet mit Fehler \(code). Stimmt die FinTS-Adresse?")
        case .noModes: loc("Die Bank nennt kein TAN-Verfahren, das FinanzVault kennt.")
        case .forbidden(let name): loc("FinanzVault darf hier nur lesen und sendet den Auftrag \(name) nicht.")
        case .timedOut: loc("Die Freigabe kam nicht rechtzeitig. Bitte versuche es noch einmal.")
        case .unsupported(let what): loc("\(what) bietet die Bank für dieses Konto nicht an.")
        case .rejected(let reasons):
            reasons.reduce(into: [String]()) { list, r in
                let text = r.text.isEmpty ? loc("Fehler \(r.code)") : "\(r.text) (\(r.code))"
                if !list.contains(text) { list.append(text) }
            }.joined(separator: "\n")
            + (concernsProduct ? "\n\nDie Bank kennt die Registrierungsnummer nicht. Vergleiche sie unter „Zugang ändern …“ Zeichen für Zeichen. Neue Nummern nehmen Banken oft erst nach Tagen oder Wochen an." : "")
        }
    }

    /// The registration number of the program is refused, not the person.
    public var concernsProduct: Bool {
        guard case .rejected(let reasons) = self else { return false }
        return reasons.contains { $0.code == 9078 || $0.text.localizedCaseInsensitiveContains("nicht registriert") }
    }

    /// Wrong PIN or locked access. Trying again could lock the account.
    public var concernsAccess: Bool {
        guard case .rejected(let reasons) = self else { return false }
        return reasons.contains { [3931, 3938, 9340, 9910, 9930, 9931, 9933, 9942].contains($0.code) }
    }
    /// The bank ended the conversation, so no further request makes sense.
    public var endsDialog: Bool {
        if case .unsupported = self { return false }
        guard case .rejected(let reasons) = self else { return true }
        return concernsAccess || reasons.contains { (9800...9999).contains($0.code) }
    }
}

import Foundation
import Security

/// Reads accounts through the PSD2 interface of banks. An app may not use it by itself, so a licensed
/// service stands between: Enable Banking (enablebanking.com). The person has an own access there. Only reads.
public enum OpenBankingProblem: LocalizedError, Equatable {
    case key, answer, expired, tooOften, address, denied(String), service(Int, String)

    public var errorDescription: String? {
        switch self {
        case .key: loc("Das ist kein lesbarer RSA-Schlüssel (.pem).")
        case .answer: loc("Die Antwort von Enable Banking ist nicht lesbar.")
        case .expired: loc("Die Freigabe der Bank ist abgelaufen. Verbinde die Bank neu.")
        case .tooOften: loc("Die Bank erlaubt heute keinen weiteren Abruf. Versuche es in ein paar Stunden noch einmal.")
        case .address: loc("Die Rücksprungadresse passt nicht. Trage bei Enable Banking genau die Adresse ein, die in den Einstellungen steht.")
        case .denied(let text): text.isEmpty ? loc("Die Bank hat die Freigabe nicht erteilt.") : loc("Die Bank hat die Freigabe nicht erteilt: \(text)")
        case .service(let code, let text): code == 401 || code == 403 ? loc("Enable Banking lehnt den Zugang ab. Prüfe Anwendungs-ID und Schlüssel und ob die Anwendung aktiv ist. (\(text))") : loc("Enable Banking meldet einen Fehler (\(code)): \(text)")
        }
    }
}

/// Id and private key of the person's own application there.
public struct OpenBankingKey: Sendable {
    public let app: String
    private let der: Data

    public init(app: String, pem: String) throws {
        self.app = app.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        der = try Self.read(pem)
        guard UUID(uuidString: self.app) != nil else { throw OpenBankingProblem.key }
        _ = try key()
    }

    /// PEM comes in two kinds. The newer one (PKCS#8) has the older one inside.
    private static func read(_ pem: String) throws -> Data {
        let lines = pem.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN") && $0.hasSuffix("PRIVATE KEY-----") && !$0.contains("ENCRYPTED") }),
              let end = lines[start...].firstIndex(where: { $0.hasPrefix("-----END") }), let data = Data(base64Encoded: lines[(start + 1)..<end].joined()) else { throw OpenBankingProblem.key }
        guard !lines[start].contains("RSA") else { return data }
        // SEQUENCE { INTEGER, SEQUENCE { algorithm }, OCTET STRING { key } }
        var bytes = ArraySlice(data)
        func open(_ tag: UInt8) throws -> ArraySlice<UInt8> {
            guard bytes.popFirst() == tag, var length = bytes.popFirst().map(Int.init) else { throw OpenBankingProblem.key }
            if length >= 0x80 {
                let count = length & 0x7F
                guard (1...4).contains(count), bytes.count >= count else { throw OpenBankingProblem.key }
                length = bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
                bytes = bytes.dropFirst(count)
            }
            guard length <= bytes.count else { throw OpenBankingProblem.key }
            defer { bytes = bytes.dropFirst(length) }
            return bytes.prefix(length)
        }
        bytes = try open(0x30)
        _ = try open(0x02)
        _ = try open(0x30)
        return Data(try open(0x04))
    }

    private func key() throws -> SecKey {
        let kind: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(der as CFData, kind as CFDictionary, nil) else { throw OpenBankingProblem.key }
        return key
    }

    /// Says who asks. Good for ten minutes.
    func token(at now: Date) throws -> String {
        func part(_ data: Data) -> String { data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
        let start = Int(now.timeIntervalSince1970)
        let head = try JSONSerialization.data(withJSONObject: ["typ": "JWT", "alg": "RS256", "kid": app], options: .sortedKeys)
        let body = try JSONSerialization.data(withJSONObject: ["iss": "enablebanking.com", "aud": "api.enablebanking.com", "iat": start, "exp": start + 600] as [String: Any], options: .sortedKeys)
        let text = part(head) + "." + part(body)
        guard let sign = SecKeyCreateSignature(try key(), .rsaSignatureMessagePKCS1v15SHA256, Data(text.utf8) as CFData, nil) else { throw OpenBankingProblem.key }
        return text + "." + part(sign as Data)
    }
}

public struct OpenBank: Identifiable, Hashable, Sendable {
    public let name: String, country: String
    /// How long the bank lets an approval last.
    public let seconds: Int
    public var id: String { country + name }
}

public struct OpenBankingAccount: Codable, Equatable, Sendable {
    public var uid: String, iban: String, name: String
    public init(uid: String, iban: String, name: String) { (self.uid, self.iban, self.name) = (uid, iban, name) }
}

public struct OpenBankingSession: Equatable, Sendable {
    public let id: String, until: Date?, accounts: [OpenBankingAccount]
}

public struct OpenBankingClient: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    private let key: OpenBankingKey, send: Send, now: @Sendable () -> Date

    public init(key: OpenBankingKey, now: @escaping @Sendable () -> Date = { .now }, send: @escaping Send) { (self.key, self.now, self.send) = (key, now, send) }

    private func ask(_ method: String, _ path: [String], _ query: [URLQueryItem] = [], _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var url = URL(string: "https://api.enablebanking.com")!
        for part in path { url.append(component: part) }
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = method
        request.setValue("Bearer \(try key.token(at: now()))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, code) = try await send(request)
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(code) else {
            let error = answer?["error"] as? String ?? "", text = String((answer?["message"] as? String ?? error).prefix(200))
            if ["EXPIRED_SESSION", "REVOKED_SESSION", "CLOSED_SESSION"].contains(error) { throw OpenBankingProblem.expired }
            if error == "REDIRECT_URI_NOT_ALLOWED" { throw OpenBankingProblem.address }
            if code == 429 { throw OpenBankingProblem.tooOften }
            throw OpenBankingProblem.service(code, [error, text].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        guard let answer else { if data.isEmpty { return [:] }; throw OpenBankingProblem.answer }
        return answer
    }

    public func banks(in country: String) async throws -> [OpenBank] {
        let answer = try await ask("GET", ["aspsps"], [.init(name: "country", value: country), .init(name: "psu_type", value: "personal")])
        guard let list = answer["aspsps"] as? [[String: Any]] else { throw OpenBankingProblem.answer }
        return list.compactMap { bank in (bank["name"] as? String).map { OpenBank(name: $0, country: bank["country"] as? String ?? country, seconds: bank["maximum_consent_validity"] as? Int ?? 90 * 86_400) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The page where the person signs in at the bank.
    public func start(_ bank: OpenBank, back: String, state: String) async throws -> URL {
        // A little less than allowed, because the clocks differ.
        let until = now().addingTimeInterval(Double(min(bank.seconds, 180 * 86_400) - 600))
        let answer = try await ask("POST", ["auth"], [], ["access": ["valid_until": until.formatted(.iso8601)], "aspsp": ["name": bank.name, "country": bank.country], "state": state, "redirect_url": back, "psu_type": "personal", "language": "de"])
        guard let url = (answer["url"] as? String).flatMap(URL.init(string:)), url.scheme == "https" else { throw OpenBankingProblem.answer }
        return url
    }

    /// The code in the address that the bank leads back to. nil for every other page.
    public static func code(in url: URL, back: String, state: String) throws -> String? {
        guard let here = URLComponents(url: url, resolvingAgainstBaseURL: false), let home = URLComponents(string: back),
              here.scheme == home.scheme, here.host == home.host, here.port == home.port, trim(here.path) == trim(home.path) else { return nil }
        func value(_ name: String) -> String? { here.queryItems?.first { $0.name == name }?.value }
        if let error = value("error") { throw OpenBankingProblem.denied(value("error_description") ?? error) }
        // Another state means: this answer belongs to another question.
        guard value("state") == state, let code = value("code"), !code.isEmpty else { throw OpenBankingProblem.denied("") }
        return code
    }
    private static func trim(_ path: String) -> String { path.hasSuffix("/") ? String(path.dropLast()) : path }

    public func session(_ code: String) async throws -> OpenBankingSession {
        let answer = try await ask("POST", ["sessions"], [], ["code": code])
        guard let id = answer["session_id"] as? String, let list = answer["accounts"] as? [[String: Any]] else { throw OpenBankingProblem.answer }
        let until = ((answer["access"] as? [String: Any])?["valid_until"] as? String).flatMap { text in
            (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        return OpenBankingSession(id: id, until: until, accounts: list.compactMap { a in
            guard let uid = a["uid"] as? String else { return nil }
            let names = ["product", "details", "name"].compactMap { a[$0] as? String }.filter { !$0.isEmpty }
            return OpenBankingAccount(uid: uid, iban: IBAN.clean((a["account_id"] as? [String: Any])?["iban"] as? String ?? ""), name: names.first ?? "")
        })
    }

    public func end(_ session: String) async throws { _ = try await ask("DELETE", ["sessions", session]) }

    /// Booked in euros, or what comes closest.
    public func balance(of account: String) async throws -> Int? {
        let list = try await ask("GET", ["accounts", account, "balances"])["balances"] as? [[String: Any]] ?? []
        let found = list.compactMap { b -> (kind: String, cents: Int)? in
            guard let amount = b["balance_amount"] as? [String: Any], amount["currency"] as? String == "EUR", let cents = Self.cents(amount["amount"]) else { return nil }
            return (b["balance_type"] as? String ?? "", cents)
        }
        return ["CLBD", "ITBD", "CLAV", "ITAV", "XPCD"].lazy.compactMap { kind in found.first { $0.kind == kind }?.cents }.first ?? found.first?.cents
    }

    public func bookings(of account: String, from: Date) async throws -> ImportResult {
        do { return try await pages(account, from, longest: false) } catch OpenBankingProblem.service(_, let text) where text.contains("WRONG_TRANSACTIONS_PERIOD") {
            // The bank keeps less than was asked for.
            return try await pages(account, from, longest: true)
        }
    }

    private func pages(_ account: String, _ from: Date, longest: Bool) async throws -> ImportResult {
        let parts = Day.text(from).split(separator: "."), day = parts.reversed().joined(separator: "-")
        var out = ImportResult(), next: String?
        for _ in 0..<200 {
            var query = [URLQueryItem(name: "date_from", value: day)]
            if longest { query.append(.init(name: "strategy", value: "longest")) }
            if let next { query.append(.init(name: "continuation_key", value: next)) }
            let answer = try await ask("GET", ["accounts", account, "transactions"], query)
            guard let list = answer["transactions"] as? [[String: Any]] else { throw OpenBankingProblem.answer }
            list.forEach { Self.read($0, into: &out) }
            guard let more = answer["continuation_key"] as? String, !more.isEmpty, more != next else { return out }
            next = more
        }
        throw OpenBankingProblem.answer
    }

    static func read(_ t: [String: Any], into out: inout ImportResult) {
        func map(_ name: String) -> [String: Any] { t[name] as? [String: Any] ?? [:] }
        guard t["status"] as? String != "PDNG" else { out.pending += 1; return }
        let amount = map("transaction_amount"), side = t["credit_debit_indicator"] as? String
        guard let cents = cents(amount["amount"]).map({ abs($0) }), side == "DBIT" || side == "CRDT",
              let date = ["booking_date", "value_date", "transaction_date"].lazy.compactMap({ (t[$0] as? String).flatMap { Day.parse(String($0.prefix(10))) } }).first else { out.unreadable += 1; return }
        guard amount["currency"] as? String == "EUR" else { out.foreign += 1; return }
        // On a payment the other side is the creditor, on income the debtor.
        let other = side == "DBIT" ? "creditor" : "debtor"
        let account = map(other + "_account"), agent = map(other + "_agent")
        out.bookings.append(ImportedBooking(
            date: date, payee: BankStatement.squeeze(map(other)["name"] as? String ?? ""), purpose: BankStatement.squeeze((t["remittance_information"] as? [String] ?? []).joined(separator: " ")), cents: side == "DBIT" ? -cents : cents,
            details: .init(kind: map("bank_transaction_code")["description"] as? String ?? "", value: (t["value_date"] as? String).flatMap { Day.parse(String($0.prefix(10))) }, account: account["iban"] as? String ?? "", bic: agent["bic_fi"] as? String ?? "")))
    }

    private static func cents(_ value: Any?) -> Int? {
        guard let text = value as? String else { return nil }
        let isMinus = text.hasPrefix("-")
        return BankStatement.cents(isMinus ? String(text.dropFirst()) : text).map { isMinus ? -$0 : $0 }
    }
}

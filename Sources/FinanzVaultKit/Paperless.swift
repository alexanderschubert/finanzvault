import Foundation

public enum PaperlessError: LocalizedError, Equatable {
    case address, insecure, token, moved, status(Int), unreadable, offline(String), refused(String)
    public var errorDescription: String? {
        switch self {
        case .address: loc("Die Adresse ist nicht lesbar. Sie sieht etwa so aus: http://192.168.1.20:8000")
        case .insecure: loc("Ohne https geht es nur im eigenen Netz, mit der IP-Adresse oder einem Namen auf .local. Sonst könnte jemand den API-Token mitlesen.")
        case .token: loc("Paperless lehnt den API-Token ab. Stimmt er, und darf der Benutzer Dokumente hinzufügen?")
        case .moved: loc("Unter dieser Adresse leitet der Server weiter. Trage die endgültige Adresse ein, oft beginnt sie mit https://.")
        case .status(let code): loc("Paperless antwortet mit Fehler \(code).")
        case .unreadable: loc("Unter dieser Adresse antwortet kein Paperless-ngx.")
        case .offline(let text): loc("Paperless ist nicht erreichbar: \(text)")
        case .refused(let text): loc("Paperless hat das Dokument nicht angenommen: \(text)")
        }
    }
}

/// Sends PDFs to the person's own Paperless-ngx server.
public struct Paperless: Codable, Equatable, Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    public struct Entry: Codable, Hashable, Identifiable, Sendable { public let id: Int, name: String }
    public enum Kind: String, CaseIterable, Sendable { case correspondents, types = "document_types", tags }
    public enum Outcome: Equatable, Sendable { case done, duplicate, working }

    public var address = "", token = ""
    public var correspondent: Int?, type: Int?, tag: Int?
    /// The kind of document for transfers. The one above is for statements.
    public var transferType: Int?
    /// Send new statements right after they came from the bank.
    public var isAutomatic = false

    public init() {}

    /// Address and token are there and may be used.
    public var isReady: Bool { !token.isEmpty && (try? base) != nil }

    var base: String {
        get throws {
            var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
            while text.hasSuffix("/") { text.removeLast() }
            if text.hasSuffix("/api") { text.removeLast(4) }
            guard let url = URL(string: text), let host = url.host(), !host.isEmpty, url.user() == nil, url.query() == nil, url.fragment() == nil else { throw PaperlessError.address }
            switch url.scheme?.lowercased() {
            case "https": return text
            case "http": if Self.isLocal(host) { return text } else { throw PaperlessError.insecure }
            default: throw PaperlessError.address
            }
        }
    }

    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased(), parts = host.split(separator: ".").compactMap { Int($0) }
        if host == "localhost" || host.hasSuffix(".local") || !host.contains(".") && !host.contains(":") { return true }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fd") && host.contains(":") }
        return parts[0] == 10 || parts[0] == 127 || parts[0] == 192 && parts[1] == 168 || parts[0] == 172 && (16...31).contains(parts[1])
            // Tailscale and other private networks between own devices.
            || parts[0] == 100 && (64...127).contains(parts[1])
    }

    private func request(_ path: String) throws -> URLRequest {
        guard let url = URL(string: try base + "/api/" + path) else { throw PaperlessError.address }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Token " + token.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func call(_ request: URLRequest, _ send: Send) async throws -> Data {
        let (data, answer) = try await send(request)
        switch answer.statusCode {
        case 200..<300: return data
        case 300..<400: throw PaperlessError.moved
        case 401, 403: throw PaperlessError.token
        case 400:
            // {"document": ["File type … not supported"]}
            let text = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?.values.flatMap { ($0 as? [String]) ?? [($0 as? String) ?? ""] }.joined(separator: " ")
            throw PaperlessError.refused(text.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) } ?? "Fehler 400")
        default: throw PaperlessError.status(answer.statusCode)
        }
    }

    /// Correspondents, document types, or tags, by name. Also tells whether address and token work.
    public func list(_ kind: Kind, send: Send = Paperless.https) async throws -> [Entry] {
        struct Page: Decodable { let results: [Entry] }
        let data = try await call(request("\(kind.rawValue)/?page_size=1000&ordering=name"), send)
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw PaperlessError.unreadable }
        return page.results
    }

    /// Uploads one statement and returns the number of the job that files it.
    public func upload(_ file: StatementFile, send: Send = Paperless.https) async throws -> String {
        try await upload(file.pdf, title: file.info.title + (file.info.accountName.isEmpty ? "" : " " + file.info.accountName), day: file.info.day, name: file.info.exportName,
                         correspondent: correspondent, type: type, send: send)
    }

    /// The record of a transfer. The correspondent of the statements is the bank, so Paperless decides here.
    public func upload(transfer pdf: Data, title: String, day: Date, name: String, send: Send = Paperless.https) async throws -> String {
        try await upload(pdf, title: title, day: day, name: name, correspondent: nil, type: transferType, send: send)
    }

    private func upload(_ pdf: Data, title: String, day: Date, name: String, correspondent: Int?, type: Int?, send: Send) async throws -> String {
        let line = "FinanzVault-\(UUID().uuidString)"
        // A name typed by the person must not end the header.
        let plain = String(name.map { "\"\\/\r\n".contains($0) || $0.isNewline ? " " : $0 })
        var request = try request("documents/post_document/"), body = Data()
        func part(_ name: String, _ value: String) { body += Data("--\(line)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8) }
        part("title", title.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " "))
        let c = Day.calendar.dateComponents([.year, .month, .day], from: day)
        part("created", String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
        if let correspondent { part("correspondent", "\(correspondent)") }
        if let type { part("document_type", "\(type)") }
        if let tag { part("tags", "\(tag)") }
        body += Data("--\(line)\r\nContent-Disposition: form-data; name=\"document\"; filename=\"\(plain)\"\r\nContent-Type: application/pdf\r\n\r\n".utf8)
        body += pdf + Data("\r\n--\(line)--\r\n".utf8)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(line)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data = try await call(request, send)
        guard let job = try? JSONDecoder().decode(String.self, from: data), !job.isEmpty else { throw PaperlessError.unreadable }
        return job
    }

    /// Waits until Paperless has read the document, about a minute at most.
    public func wait(for job: String, pause: Duration = .seconds(2), send: Send = Paperless.https) async throws -> Outcome {
        for _ in 0..<30 {
            try await Task.sleep(for: pause)
            let outcome = try await outcome(job, send: send)
            if outcome != .working { return outcome }
        }
        return .working
    }

    /// How far the job is. Older servers send a list, newer ones pages.
    public func outcome(_ job: String, send: Send = Paperless.https) async throws -> Outcome {
        guard let id = job.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) else { throw PaperlessError.unreadable }
        let json = try? JSONSerialization.jsonObject(with: try await call(request("tasks/?task_id=\(id)"), send))
        let list = json as? [[String: Any]] ?? (json as? [String: Any])?["results"] as? [[String: Any]] ?? []
        guard let task = list.first else { return .working }
        let text = Self.strings(task.filter { $0.key != "task_file_name" && $0.key != "input_data" })
        switch (task["status"] as? String)?.lowercased() {
        case "success": return .done
        case "failure", "failed", "revoked":
            if text.localizedCaseInsensitiveContains("duplicate") { return .duplicate }
            throw PaperlessError.refused(((task["result"] as? String) ?? loc("Fehler beim Einlesen")).prefix(200).description)
        default: return .working
        }
    }

    private static func strings(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let list = value as? [Any] { return list.map(strings).joined(separator: " ") }
        if let map = value as? [String: Any] { return map.values.map(strings).joined(separator: " ") }
        return ""
    }

    // MARK: The network

    /// Never follows to another address, or the token would go there too.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.waitsForConnectivity = false
        return URLSession(configuration: setup, delegate: Stay(), delegateQueue: nil)
    }()

    public static let https: Send = { request in
        do {
            let (data, answer) = try await session.data(for: request)
            guard let answer = answer as? HTTPURLResponse else { throw PaperlessError.unreadable }
            return (data, answer)
        } catch let error as URLError where error.code != .cancelled { throw PaperlessError.offline(error.localizedDescription) }
    }
}

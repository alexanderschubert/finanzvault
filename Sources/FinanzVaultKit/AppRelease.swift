import Foundation

/// A published version of the Mac app, as GitHub describes it.
public struct AppRelease: Equatable, Sendable {
    public enum Problem: LocalizedError {
        case unreadable
        public var errorDescription: String? { loc("Die Antwort von GitHub lässt sich nicht lesen. Versuche es später noch einmal.") }
    }
    public static let file = "FinanzVault.dmg", home = "github.com/alexanderschubert/finanzvault"
    public static var feed: URL { URL(string: "https://api.github.com/repos/alexanderschubert/finanzvault/releases/latest")! }
    public static var page: URL { URL(string: "https://\(home)/releases/latest")! }

    public let version: String, notes: String, download: URL, size: Int, sha256: String

    /// Nil when there is nothing to install: a draft, a trial version, or one without the file.
    public static func read(_ data: Data, allowsLocal: Bool = false) throws -> AppRelease? {
        struct Asset: Decodable { let name: String, size: Int, digest: String?, browser_download_url: URL }
        struct Answer: Decodable { let tag_name: String, body: String?, draft: Bool, prerelease: Bool, assets: [Asset] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem.unreadable }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        guard !answer.draft, !answer.prerelease, parts(version) != nil, let asset = answer.assets.first(where: { $0.name == file }) else { return nil }
        let digest = (asset.digest ?? "").lowercased(), sum = digest.hasPrefix("sha256:") ? String(digest.dropFirst(7)) : ""
        let isOwn = asset.browser_download_url.scheme == "https" && asset.browser_download_url.absoluteString.hasPrefix("https://\(home)/releases/download/")
        guard sum.count == 64, sum.allSatisfy(\.isHexDigit), (1...500_000_000).contains(asset.size), isOwn || allowsLocal && asset.browser_download_url.isFileURL else { throw Problem.unreadable }
        return AppRelease(version: version, notes: answer.body ?? "", download: asset.browser_download_url, size: asset.size, sha256: sum)
    }

    /// 4.10 comes after 4.9, and 4.3 is the same as 4.3.0.
    public static func isNewer(_ new: String, than old: String) -> Bool {
        guard var a = parts(new), var b = parts(old) else { return false }
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }

    private static func parts(_ version: String) -> [Int]? {
        let numbers = version.split(separator: ".", omittingEmptySubsequences: false).map { $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        return numbers.isEmpty || numbers.count > 4 || numbers.contains(nil) ? nil : numbers.compactMap(\.self)
    }

    /// GitHub leads from the release to its own store for files.
    public static func mayLead(to url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    /// The part about news, without marks and links. Everything when there is no such part.
    public var news: [String] {
        let lines = notes.components(separatedBy: .newlines).filter { !$0.isEmpty }.map { $0.trimmingCharacters(in: .whitespaces) }
        let start = lines.firstIndex { $0.hasPrefix("#") && $0.localizedStandardContains("neu") }
        let part = start.map { i in Array(lines[(i + 1)...].prefix { !$0.hasPrefix("#") }) } ?? lines.filter { !$0.hasPrefix("#") }
        return part.map { $0.replacing(/^[-*]\s+/, with: "").replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }.replacing(/[`*]/, with: "") }.filter { !$0.isEmpty }.prefix(12).map { String($0.prefix(300)) }
    }
}

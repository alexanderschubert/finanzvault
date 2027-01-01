import Foundation

/// Something secret that devices may share in a file of its own, each with its own switch.
public protocol Shareable: Codable, Equatable, Sendable {
    /// Written into the file, so one is never taken for the other.
    static var kind: String { get }
    static var fileName: String { get }
    init()
    var isEmpty: Bool { get }
    /// Joins two states that both come from `base`.
    static func merge(base: Self, mine: Self, theirs: Self) -> Self
}

/// What changed counts. Where both sides changed it, `clash` decides.
private func pick<T: Equatable>(_ base: T?, _ mine: T?, _ theirs: T?, _ clash: (T?, T?) -> T?) -> T? {
    if mine == theirs || theirs == base { return mine }
    return mine == base ? theirs : clash(mine, theirs)
}

/// The part of the bank accesses that devices may share: who and where, never the PIN.
/// What belongs to one device stays out: how the bank knows it, its way to approve,
/// when it last fetched, and its log of transfers.
public struct AccessShare: Shareable {
    public static let kind = "access", fileName = "Bankzugänge.fvzugang"
    public struct Bank: Codable, Equatable, Sendable {
        public var product: String, address: String, code: String, user: String
        public init(product: String, address: String, code: String, user: String) { (self.product, self.address, self.code, self.user) = (product, address, code, user) }
        /// The registration number may change without it being another access.
        public func isSame(as other: Bank?) -> Bool { other.map { ($0.address, $0.code, $0.user) == (address, code, user) } ?? false }
    }
    public struct Link: Codable, Equatable, Sendable {
        /// nil means: do not fetch this account.
        public var account: UUID?, name: String?
        public init(account: UUID?, name: String?) { (self.account, self.name) = (account, name) }
    }
    public struct Key: Codable, Equatable, Sendable {
        public var app: String, pem: String, back: String
        public init(app: String, pem: String, back: String) { (self.app, self.pem, self.back) = (app, pem, back) }
    }
    public struct Place: Codable, Equatable, Sendable {
        public var account: OpenBankingAccount, target: UUID?
        public init(account: OpenBankingAccount, target: UUID?) { (self.account, self.target) = (account, target) }
    }
    public struct Connection: Codable, Equatable, Sendable {
        public var id: String, bank: String, country: String, until: Date?, places: [Place]
        public init(id: String, bank: String, country: String, until: Date?, places: [Place]) {
            (self.id, self.bank, self.country, self.until, self.places) = (id, bank, country, until, places)
        }
        /// A new approval of the same bank takes the place of the old one.
        public var slot: String { "\(country)|\(bank)" }
    }

    /// FinTS. By the bank's id of the account.
    public var bank: Bank?, links: [String: Link] = [:]
    /// PSD2. By `Connection.slot`, so the order never differs between devices.
    public var key: Key?, connections: [String: Connection] = [:]

    public init() {}
    public var isEmpty: Bool { bank == nil && key == nil }

    /// Joins two states that both come from `base`. Where both sides changed the
    /// same thing, what is already shared counts, and of two approvals the later one.
    public static func merge(base: AccessShare, mine: AccessShare, theirs: AccessShare) -> AccessShare {
        var new = AccessShare()
        new.bank = pick(base.bank, mine.bank, theirs.bank) { $1 ?? $0 }
        if let bank = new.bank {
            func links(_ side: AccessShare) -> [String: Link] { bank.isSame(as: side.bank) ? side.links : [:] }
            // A side with another access says nothing about the accounts of this one.
            let sides = [mine, theirs].filter { bank.isSame(as: $0.bank) }
            new.links = sides.count == 2 ? join(links(base), links(mine), links(theirs)) { $1?.account == nil ? $0 ?? $1 : $1 } : sides.first?.links ?? [:]
        }
        new.key = pick(base.key, mine.key, theirs.key) { $1 ?? $0 }
        if let key = new.key {
            let sides = [mine, theirs].filter { $0.key?.app == key.app }
            new.connections = sides.count == 2 ? join(base.key?.app == key.app ? base.connections : [:], mine.connections, theirs.connections) { mine, theirs in
                guard let mine, let theirs else { return mine ?? theirs }
                return (mine.until ?? .distantPast) > (theirs.until ?? .distantPast) ? mine : theirs
            } : sides.first?.connections ?? [:]
        }
        return new
    }

    private static func join<T: Equatable>(_ base: [String: T], _ mine: [String: T], _ theirs: [String: T], _ clash: (T?, T?) -> T?) -> [String: T] {
        var new: [String: T] = [:]
        for name in Set(mine.keys).union(theirs.keys) { new[name] = pick(base[name], mine[name], theirs[name], clash) }
        return new
    }
}

/// The Paperless server of the person. Whether new statements go there by themselves is up to each device.
public struct PaperlessShare: Shareable {
    public static let kind = "paperless", fileName = "Paperless.fvzugang"
    public struct Server: Codable, Equatable, Sendable {
        public var address: String, token: String
        public init(address: String, token: String) { (self.address, self.token) = (address, token) }
    }
    public var server: Server?
    /// Numbers on that server.
    public var correspondent: Int?, type: Int?, tag: Int?, transferType: Int?

    public init() {}
    public var isEmpty: Bool { server == nil }

    public static func merge(base: PaperlessShare, mine: PaperlessShare, theirs: PaperlessShare) -> PaperlessShare {
        var new = PaperlessShare()
        new.server = pick(base.server, mine.server, theirs.server) { $1 ?? $0 }
        guard let address = new.server?.address else { return new }
        // The numbers of another server mean nothing here.
        let sides = [mine, theirs].filter { $0.server?.address == address }
        guard sides.count == 2 else { return with(sides.first, new.server) }
        let old = base.server?.address == address ? base : PaperlessShare()
        for path in [\PaperlessShare.correspondent, \.type, \.tag, \.transferType] {
            new[keyPath: path] = pick(old[keyPath: path], mine[keyPath: path], theirs[keyPath: path]) { $1 ?? $0 }
        }
        return new
    }

    private static func with(_ side: PaperlessShare?, _ server: Server?) -> PaperlessShare {
        var new = side ?? PaperlessShare()
        new.server = server
        return new
    }
}

public enum ShareProblem: LocalizedError {
    case damaged, newer
    public var errorDescription: String? {
        switch self {
        case .damaged: loc("Die Datei in iCloud Drive ist beschädigt.")
        case .newer: loc("Der Zugang stammt aus einer neueren Version. Aktualisiere FinanzVault auf diesem Gerät.")
        }
    }
}

private struct ShareHead: Codable { var kind: String, version: Int }

/// What lies in the shared folder, sealed with the key of the database.
public struct ShareFile<Share: Shareable>: Codable, Equatable, Sendable {
    private var kind = Share.kind, version = 1
    /// Nil after switching off everywhere: then every device stops, and nothing secret is left in the file.
    public var share: Share?

    public init(share: Share?) { self.share = share }

    public func sealed(with vault: Vault) throws -> Data { try vault.seal(JSONEncoder().encode(self)) }

    /// Nil when the file has the password from before.
    public static func open(_ data: Data, with vault: Vault) throws -> ShareFile? {
        guard let content = try vault.openSibling(data) else { return nil }
        guard let head = try? JSONDecoder().decode(ShareHead.self, from: content), head.kind == Share.kind else { throw ShareProblem.damaged }
        guard head.version <= 1 else { throw ShareProblem.newer }
        guard let file = try? JSONDecoder().decode(ShareFile.self, from: content) else { throw ShareProblem.damaged }
        return file
    }
}

public typealias AccessFile = ShareFile<AccessShare>

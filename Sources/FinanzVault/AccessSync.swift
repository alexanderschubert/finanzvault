import FinanzVaultKit
import SwiftUI

/// Shares accesses between devices, only when the person switches it on: those to banks,
/// and the one to Paperless, each with its own switch and file. The sealed files lie next
/// to the shared database. The rules for joining are in Kit `AccessShare.swift`. The PIN
/// never goes in, and neither does anything of transfers.
@Observable
final class AccessBook {
    /// The banks.
    static let shared = AccessBook("access")
    static let paperless = AccessBook("paperless")
    var problem: String?
    /// Goes up when another device brought something, so open settings read again.
    private(set) var arrivals = 0
    private(set) var isOn = false
    /// Another device shares an access, and this one does not take part. Looked up with every sync:
    /// a view that shows nothing yet never starts a search of its own.
    fileprivate(set) var isOffered = false
    @ObservationIgnored fileprivate var run: Task<Void, Never>?
    /// Switched on by hand just now: a note that everything is off does not count.
    @ObservationIgnored fileprivate var startsNew = false
    @ObservationIgnored private let name: String
    private var key: String { "sync.\(name).on" }

    init(_ name: String) {
        self.name = name
        isOn = !Store.isOverridden && UserDefaults.standard.bool(forKey: key)
    }

    fileprivate func set(_ on: Bool) {
        if !Store.isOverridden { UserDefaults.standard.set(on, forKey: key) }
        (isOn, problem, startsNew, isOffered) = (on, nil, on, false)
        forget()
    }
    /// With the sync itself.
    func end() { if isOn { set(false) } }
    /// For the self-test: a device that was on all the time.
    func resume() { isOn = true }
    fileprivate func arrived() { arrivals += 1 }

    /// The state both sides last had in common. In the keychain, because keys are in it.
    fileprivate func base<Share: Shareable>() throws -> Share { try BankSafe.sure(name + "base") ?? Share() }
    fileprivate func keep<Share: Shareable>(_ base: Share) -> Bool { BankSafe.keep(name + "base", base) }
    /// Another folder or a fresh start: nothing is common any more.
    func forget() { BankSafe.drop(name + "base") }
    static func forgetAll() { shared.forget(); paperless.forget() }
}

/// What this device has of it.
protocol LocalShare: Shareable {
    static var book: AccessBook { get }
    /// Throws when the keychain does not answer: that must never look like a removed access.
    static func here() throws -> Self
    /// Puts it into the keychain. What belongs to this device stays as long as it is the same access.
    func keep(insteadOf old: Self)
}

extension PaperlessShare: LocalShare {
    static var book: AccessBook { .paperless }

    static func here() throws -> PaperlessShare {
        var share = PaperlessShare()
        if let access = try PaperlessSafe.sure(), !access.address.isEmpty, !access.token.isEmpty {
            share.server = .init(address: access.address, token: access.token)
            (share.correspondent, share.type, share.tag, share.transferType) = (access.correspondent, access.type, access.tag, access.transferType)
        }
        return share
    }

    func keep(insteadOf old: PaperlessShare) {
        guard let server else { PaperlessSafe.access = nil; return }
        var access = PaperlessSafe.access ?? Paperless()
        (access.address, access.token) = (server.address, server.token)
        (access.correspondent, access.type, access.tag, access.transferType) = (correspondent, type, tag, transferType)
        PaperlessSafe.access = access
    }
}

extension AccessShare: LocalShare {
    static var book: AccessBook { .shared }

    static func here() throws -> AccessShare {
        var share = AccessShare()
        if let access: BankAccess = try BankSafe.sure("access"), access.login.isComplete {
            let login = access.login
            share.bank = .init(product: login.product, address: login.address, code: login.bankCode, user: login.user)
            share.links = access.links.mapValues { .init(account: $0.account, name: $0.name) }
        }
        if let access: OpenBankingAccess = try BankSafe.sure("openbanking"), !access.app.isEmpty, !access.pem.isEmpty {
            share.key = .init(app: access.app, pem: access.pem, back: access.back)
            for one in access.connections {
                let new = Connection(id: one.id, bank: one.bank, country: one.country, until: one.until, places: one.links.map { .init(account: $0.account, target: $0.target) })
                share.connections[new.slot] = new
            }
        }
        return share
    }

    func keep(insteadOf old: AccessShare) {
        if bank != old.bank || links != old.links {
            if let bank {
                var access = BankSafe.access ?? BankAccess()
                if !bank.isSame(as: old.bank) {
                    access.login.forget()
                    (access.links, access.keepsPIN, access.offers) = ([:], false, nil)
                    BankSafe.pin = nil
                }
                (access.login.product, access.login.address, access.login.bankCode, access.login.user) = (bank.product, bank.address, bank.code, bank.user)
                let known = access.links
                access.links = [:]
                for (id, link) in links {
                    // Another account starts from the beginning.
                    access.links[id] = .init(account: link.account, fetched: known[id]?.account == link.account ? known[id]?.fetched : nil, name: link.name)
                }
                BankSafe.access = access
            } else {
                (BankSafe.access, BankSafe.pin) = (nil, nil)
                PaymentLog.tidy()
            }
        }
        if key != old.key || connections != old.connections {
            if let key {
                let known = OpenBankingAccess.saved?.connections.flatMap(\.links) ?? []
                OpenBankingAccess.saved = OpenBankingAccess(app: key.app, pem: key.pem, back: key.back, connections: connections.values.sorted { $0.slot < $1.slot }.map { one in
                    .init(id: one.id, bank: one.bank, country: one.country, until: one.until, links: one.places.map { place in
                        let same = known.first { $0.target == place.target && ($0.account.uid == place.account.uid || !$0.account.iban.isEmpty && $0.account.iban == place.account.iban) }
                        return .init(account: place.account, target: place.target, fetched: same?.fetched)
                    })
                })
            } else { OpenBankingAccess.saved = nil }
        }
    }
}

extension AppModel {
    /// Starts after the database was synced, so this device has the key that counts and knows the accounts.
    func syncAccess() {
        sync(AccessShare.self)
        sync(PaperlessShare.self)
    }

    private func sync<Share: LocalShare>(_ share: Share.Type) {
        let book = Share.book
        guard book.run == nil, phase == .unlocked, SyncPlace.isOn else { return }
        book.run = Task {
            if book.isOn { await join(share) } else {
                let found = await finds(share)
                if book.isOffered != found { book.isOffered = found }
            }
            book.run = nil
        }
    }

    func finishAccess() async { for book in [AccessBook.shared, .paperless] { while let run = book.run { await run.value } } }

    private func place<Share: LocalShare>(_ share: Share.Type) -> URL? { SyncPlace.url?.deletingLastPathComponent().appending(path: Share.fileName) }

    /// `inWindow`: the bank window itself asks. Otherwise an open window keeps its access until it closes.
    private func join<Share: LocalShare>(_ share: Share.Type, inWindow: Bool = false) async {
        do {
            for _ in 0..<4 {
                switch try await joinOnce(share, inWindow) {
                case true?: Share.book.problem = nil; return
                case false?: continue
                case nil: return
                }
            }
        } catch { if phase == .unlocked { Share.book.problem = error.localizedDescription } }
    }

    /// False when another device wrote meanwhile, nil when it has to wait.
    private func joinOnce<Share: LocalShare>(_ share: Share.Type, _ inWindow: Bool) async throws -> Bool? {
        let book = Share.book, ticket = statements.sync.ticket
        guard let url = place(share) else { return nil }
        let remote = try await Task.detached { try SyncFile.read(url) }.value
        // Locked, another password, or switched off while the file was read.
        guard phase == .unlocked, let vault, statements.sync.ticket == ticket, book.isOn, inWindow || sheet == nil else { return nil }

        let main = try remote.data.flatMap { try ShareFile<Share>.open($0, with: vault) }
        if let main, main.share == nil, !book.startsNew { book.set(false); book.arrived(); return true }
        let mine = try Share.here(), base: Share = try book.base()
        var joined = mine
        for file in [main].compactMap(\.self) + remote.conflicts.compactMap({ try? ShareFile<Share>.open($0, with: vault) }) {
            if let theirs = file.share { joined = Share.merge(base: base, mine: joined, theirs: theirs) }
        }
        if joined != mine {
            joined.keep(insteadOf: mine)
            guard try Share.here() == joined else { throw AccessProblem.notKept }
            book.arrived()
        }
        let isNew = remote.data == nil && joined.isEmpty
        if !isNew, main?.share != joined || !remote.conflicts.isEmpty {
            let sealed = try ShareFile(share: joined).sealed(with: vault), resolving = !remote.conflicts.isEmpty
            guard try await Task.detached(operation: { try SyncFile.write(sealed, to: url, expecting: remote.data, resolving: resolving) }).value else { return false }
            guard phase == .unlocked, book.isOn else { return nil }
        }
        if base != joined, !book.keep(joined) { throw AccessProblem.notKept }
        book.startsNew = false
        return true
    }

    func share<Share: LocalShare>(_ share: Share.Type, inWindow: Bool = false) async {
        Share.book.set(true)
        // A run from before may still be on its way.
        await finishAccess()
        await join(share, inWindow: inWindow)
    }

    /// `everywhere` also empties the file, and the other devices stop as soon as they read it. Each keeps its access.
    func stopSharing<Share: LocalShare>(_ share: Share.Type, everywhere: Bool) async {
        Share.book.set(false)
        await finishAccess()
        guard everywhere, let vault, let url = place(share) else { return }
        do {
            let note = try ShareFile<Share>(share: nil).sealed(with: vault)
            for _ in 0..<4 {
                if try await Task.detached(operation: { try SyncFile.write(note, to: url, expecting: SyncFile.read(url).data, resolving: true) }).value { return }
            }
            throw AccessProblem.busy
        } catch { Share.book.problem = error.localizedDescription }
    }

    /// Another device shares an access, and this one does not take part yet.
    private func finds<Share: LocalShare>(_ share: Share.Type) async -> Bool {
        guard phase == .unlocked, !Share.book.isOn, SyncPlace.isOn, let vault, let url = place(share) else { return false }
        let data = try? await Task.detached { try SyncFile.read(url).data }.value
        return data.flatMap { try? ShareFile<Share>.open($0, with: vault) }?.share?.isEmpty == false
    }

    /// For pictures: what a second device sees after the first one shared its access.
    func pretendSharedAccess() async {
        guard Store.isOverridden, let url = SyncFile.testURL else { return }
        await connect(to: url)
        var paper = Paperless()
        (paper.address, paper.token) = ("http://192.168.1.20:8000", "abc")
        PaperlessSafe.access = paper
        await share(AccessShare.self)
        await share(PaperlessShare.self)
        AccessBook.shared.end()
        AccessBook.paperless.end()
        PaperlessSafe.access = nil
        (BankSafe.access, BankSafe.pin, OpenBankingAccess.saved) = (nil, nil, nil)
        await sync()
        await finishAccess()
    }
}

private enum AccessProblem: LocalizedError {
    case notKept, busy
    var errorDescription: String? {
        switch self {
        case .notKept: loc("Der Schlüsselbund hat den Zugang nicht gespeichert.")
        case .busy: loc("Die Datei in iCloud Drive wird gerade benutzt. Versuche es gleich noch einmal.")
        }
    }
}

/// In the settings, below the switch for iCloud Drive.
struct AccessSyncSettings: View {
    var body: some View {
        AccessSwitch<AccessShare>(title: loc("Bankzugänge"), detail: loc("FinTS und PSD2, verschlüsselt. Die PIN bleibt auf jedem Gerät."))
        AccessSwitch<PaperlessShare>(title: loc("Paperless-Zugang"), detail: loc("Adresse, Token und Auswahl beim Senden, verschlüsselt."))
    }
}

struct AccessSwitch<Share: LocalShare>: View {
    @Environment(AppModel.self) private var model
    let title: String, detail: String
    @State private var asks = false
    private var book: AccessBook { Share.book }

    var body: some View {
        Toggle(isOn: .init(get: { book.isOn }, set: { if $0 { Task { await model.share(Share.self) } } else { asks = true } })) {
            Text("\(title) mit abgleichen")
            Text(detail)
        }
        .confirmationDialog("\(title) nicht mehr abgleichen?", isPresented: $asks) {
            Button("Nur auf \(ThisDevice.name) ausschalten") { Task { await model.stopSharing(Share.self, everywhere: false) } }
            Button("Überall ausschalten und aus iCloud entfernen", role: .destructive) { Task { await model.stopSharing(Share.self, everywhere: true) } }
        } message: { Text("Jedes Gerät behält den Zugang, den es schon hat.") }
        if let problem = book.problem { Text("\(title): \(problem)").foregroundStyle(Tone.warning) }
    }
}

/// Where an access is set up: takes the one of another device instead of typing it again.
struct AccessOffer<Share: LocalShare>: View {
    @Environment(AppModel.self) private var model
    let share: Share.Type
    var detail = loc("Er liegt verschlüsselt in iCloud Drive. Die PIN gibst du hier einmal selbst ein.")
    var inWindow = false
    var done: () -> Void = {}
    @State private var isBusy = false
    private var book: AccessBook { Share.book }

    var body: some View {
        if book.isOffered || isBusy || book.problem != nil {
            Section {
                if book.isOffered || isBusy {
                    LabeledContent {
                        Button("Übernehmen") {
                            isBusy = true
                            Task {
                                await model.share(share, inWindow: inWindow)
                                isBusy = false
                                done()
                            }
                        }
                        .disabled(isBusy)
                    } label: {
                        Text("Zugang von deinem anderen Gerät")
                        Text(detail)
                    }
                }
                if let problem = book.problem { Text(problem).foregroundStyle(Tone.warning) }
            }
        }
    }
}

import Foundation

/// Keeps the statements of all devices in step through a folder in iCloud
/// Drive. Each statement is a file of its own, sealed with the key of the
/// database, so Apple sees neither content nor account. A deleted one leaves a
/// sealed note behind, or another device would bring it back.
///
/// Run it only right after the database was synced: then this device has the
/// key that counts, and files with another key are leftovers.
public final class StatementSync: @unchecked Sendable {
    /// What a pair of files looked like when both sides were last the same.
    private var settled: [String: String] = [:]
    /// One run at a time. A run can wait long for iCloud, so never take this on the main thread.
    private let lock = NSLock()
    /// Held only for a moment, whenever a run writes to the shelf.
    private let gate = NSLock()
    private var round = 0
    private var startsOver = false

    public init() {}

    /// Stands for the key of this moment. After `forget()` a run with it writes nothing more.
    public var ticket: Int { gate.withLock { round } }

    public struct Outcome: Equatable, Sendable {
        /// Something in the local shelf is new, changed, or gone.
        public var changedHere = false
        /// Files that iCloud still has to load.
        public var loading = 0
    }

    /// Ends a run at its next file, without waiting for it. Before locking and before a new key.
    public func forget() { gate.withLock { round += 1; startsOver = true } }

    /// Changes the shelf, unless the run was ended meanwhile.
    private func ifCurrent(_ ticket: Int, _ work: () throws -> Void) rethrows -> Bool {
        try gate.withLock {
            guard round == ticket else { return false }
            try work()
            return true
        }
    }

    /// Reads and writes files, so call it off the main thread. `report` hears
    /// after each statement that arrived how many are still to come.
    public func run(_ shelf: StatementShelf, with vault: Vault, folder: URL, ticket: Int? = nil, report: (Int) -> Void = { _ in }) throws -> Outcome {
        let ticket = ticket ?? self.ticket
        return try lock.withLock {
            var out = Outcome()
            if gate.withLock({ defer { startsOver = false }; return startsOver }) { settled = [:] }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var loading: Set<String> = []
            var there = try names(in: folder, &loading), here = Set(shelf.names())
            // Not here yet, so nobody knows which side is newer. The next round decides.
            here.subtract(loading)
            out.loading = loading.count

            // Deletions first, so nothing is copied that is about to go.
            let notes = here.union(there).filter { $0.hasSuffix(StatementShelf.goneEnding) }
            for note in notes.sorted() {
                let mine = shelf.folder.appending(path: note), theirs = folder.appending(path: note)
                let isMine = here.contains(note) && shelf.isNote(mine, with: vault), isTheirs = there.contains(note) && readable(theirs) { shelf.isNote($0, with: vault) }
                guard isMine || isTheirs, let id = shelf.id(of: note) else { continue }
                let file = StatementShelf.name(id)
                guard try ifCurrent(ticket, {
                    if !isMine { try shelf.markGone(id, with: vault); here.insert(note) }
                    if here.contains(file) { try shelf.drop(id); here.remove(file); out.changedHere = true }
                }) else { return out }
                if !isTheirs { try put(Data(contentsOf: mine), theirs) }
                if there.contains(file) { try delete(folder.appending(path: file)); there.remove(file) }
                settled[file] = nil
            }

            // iCloud loads all of them at the same time. Those that are here already come first.
            let new = there.subtracting(here).filter { $0.hasSuffix(StatementShelf.ending) }
            let far = new.filter { !isLoaded(folder.appending(path: $0)) }
            for name in far { try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appending(path: name)) }
            var left = new.count
            if left > 0 { report(left) }

            let all = here.union(there).filter { $0.hasSuffix(StatementShelf.ending) }
            for name in all.subtracting(far).sorted() + far.sorted() {
                guard ticket == self.ticket else { return out }
                defer { if new.contains(name) { left -= 1; report(left) } }
                guard let id = shelf.id(of: name) else { continue }
                let mine = shelf.folder.appending(path: name), theirs = folder.appending(path: name)
                if here.contains(name), there.contains(name), let mark = mark(mine, theirs), settled[name] == mark { continue }
                let ours = here.contains(name) ? try? Data(contentsOf: mine) : nil, other = there.contains(name) ? get(theirs) : nil
                let a = ours.flatMap { shelf.decode($0, with: vault) }, b = other.flatMap { shelf.decode($0, with: vault) }
                switch (a, b) {
                case (let a?, let b?):
                    if a.info != b.info {
                        // The later edit wins. Sent to Paperless stays sent.
                        var new = b.info.edited > a.info.edited ? b : a
                        new.info.sent = [a.info.sent, b.info.sent].compactMap(\.self).max()
                        new.info.seen = [a.info.seen, b.info.seen].compactMap(\.self).min()
                        if new.info != a.info {
                            // Edited here while this was running: the next round takes it.
                            var isSame = false
                            guard try ifCurrent(ticket, {
                                isSame = try Data(contentsOf: mine) == ours
                                if isSame { try shelf.write(new, with: vault) }
                            }) else { return out }
                            guard isSame else { continue }
                            out.changedHere = true
                        }
                        if new.info != b.info { try put(Data(contentsOf: mine), theirs) }
                    }
                case (_?, nil):
                    // Missing there, or sealed with an old key.
                    guard let ours else { continue }
                    try put(ours, theirs)
                case (nil, let b?) where b.info.id == id:
                    // Read back by the shelf before it counts.
                    var isGone = false
                    guard try ifCurrent(ticket, {
                        // Deleted here while the others were loading: the next round tells iCloud.
                        isGone = shelf.isGone(id)
                        if !isGone { try shelf.write(b, with: vault) }
                    }) else { return out }
                    if isGone { continue }
                    out.changedHere = true
                default: continue
                }
                settled[name] = mark(mine, theirs)
            }
            return out
        }
    }

    // MARK: The shared folder

    /// iCloud may show a file that is not on this device yet as ".name.icloud".
    private func names(in folder: URL, _ loading: inout Set<String>) throws -> Set<String> {
        var names: Set<String> = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(7))
                guard real.hasSuffix(StatementShelf.ending) || real.hasSuffix(StatementShelf.goneEnding) else { continue }
                try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appending(path: real))
                loading.insert(real)
            } else { names.insert(name) }
        }
        return names
    }

    /// False only for a file that iCloud still has to load.
    private func isLoaded(_ url: URL) -> Bool {
        guard let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus else { return true }
        return status != .notDownloaded
    }

    private func mark(_ mine: URL, _ theirs: URL) -> String? {
        func one(_ url: URL) -> String? {
            guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), let day = facts[.modificationDate] as? Date, let size = facts[.size] as? Int else { return nil }
            return "\(day.timeIntervalSince1970) \(size)"
        }
        guard let a = one(mine), let b = one(theirs) else { return nil }
        return a + "|" + b
    }

    private func readable(_ url: URL, _ work: (URL) -> Bool) -> Bool {
        var result = false, failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { result = work($0) }
        return result
    }

    private func get(_ url: URL) -> Data? {
        var data: Data?, failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { data = try? Data(contentsOf: $0) }
        return data
    }

    private func put(_ data: Data, _ url: URL) throws {
        try coordinate(url, .forReplacing) { place in
            // In a folder the person picked on an iPhone, only plain writing is allowed.
            #if os(macOS)
            try data.write(to: place, options: .atomic)
            #else
            try data.write(to: place)
            #endif
        }
    }

    private func delete(_ url: URL) throws { try coordinate(url, .forDeleting) { try FileManager.default.removeItem(at: $0) } }

    private func coordinate(_ url: URL, _ options: NSFileCoordinator.WritingOptions, _ work: (URL) throws -> Void) throws {
        var failure: NSError?, result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &failure) { place in result = Result { try work(place) } }
        if let failure { throw failure }
        try result?.get()
    }
}

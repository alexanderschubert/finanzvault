import FinanzVaultKit
import Foundation
import SwiftUI

/// Keeps this device in step with the others through one encrypted file in
/// iCloud Drive. The database on this device stays the working copy, so the
/// app also works without a network.
///
/// The file has the same password and key as the database. `base` is a copy of
/// the file as it was at the last sync: it shows which side changed what.
nonisolated enum SyncFile {
    /// Also set by tests: APP_SYNC=<file>.
    static var testURL: URL? {
        let path = ProcessInfo.processInfo.environment["APP_SYNC"] ?? ""
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    #if os(macOS)
    /// iCloud Drive as the Finder shows it. The app has no sandbox, so it needs no permission from Apple.
    static var drive: URL { URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs") }
    static var standard: URL { drive.appending(path: "\(Variant.folder)/FinanzVault.fvault") }
    static var isAvailable: Bool { testURL != nil || FileManager.default.fileExists(atPath: drive.path) }
    #endif

    /// The one shared file. Backups may lie next to it under other names.
    static let name = "FinanzVault.fvault"

    /// The shared file in a picked folder. Also right when the person picked the folder above, iCloud Drive itself.
    static func file(in folder: URL) -> URL {
        let here = folder.appending(path: name), below = folder.appending(path: "FinanzVault"), files = FileManager.default
        return !files.fileExists(atPath: here.path) && files.fileExists(atPath: below.path) ? below.appending(path: name) : here
    }

    struct Contents: Sendable {
        var data: Data?
        var conflicts: [Data]
    }

    /// Reads the file, fetched from iCloud when needed, and the versions that
    /// two devices wrote at the same time.
    static func read(_ url: URL) throws -> Contents {
        try scoped(url) {
            var failure: NSError?, result: Result<Contents, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { place in
                result = Result {
                    let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
                    let conflicts = versions.compactMap { try? Data(contentsOf: $0.url) }
                    do { return Contents(data: try Data(contentsOf: place), conflicts: conflicts) } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                        return Contents(data: nil, conflicts: conflicts)
                    }
                }
            }
            if let failure {
                if failure.domain == NSCocoaErrorDomain, failure.code == NSFileReadNoSuchFileError { return Contents(data: nil, conflicts: []) }
                throw failure
            }
            return try result?.get() ?? Contents(data: nil, conflicts: [])
        }
    }

    /// Replaces the file, but only while it still is what was read. False when another device was faster.
    static func write(_ data: Data, to url: URL, expecting old: Data?, resolving: Bool) throws -> Bool {
        try scoped(url) {
            #if os(macOS)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #endif
            var failure: NSError?, result: Result<Bool, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { place in
                result = Result {
                    guard (try? Data(contentsOf: place)) == old else { return false }
                    // A picked file cannot be swapped on iPhone, there only its content may change.
                    #if os(macOS)
                    try data.write(to: place, options: .atomic)
                    #else
                    try data.write(to: place)
                    #endif
                    if resolving {
                        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] { version.isResolved = true }
                        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
                    }
                    return true
                }
            }
            if let failure { throw failure }
            return try result?.get() ?? false
        }
    }

    private static func scoped<T>(_ url: URL, _ work: () throws -> T) rethrows -> T {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        return try work()
    }
}

enum SyncState: Equatable {
    case off, waiting, working
    case done(Date)
    /// The password was changed on another device.
    case needsPassword
    /// iPhone and iPad: the folder in iCloud Drive has to be picked.
    case needsFolder
    case failed(String)
}

/// Where the file is, remembered between launches. Test runs remember nothing.
enum SyncPlace {
    private static let key = "sync.place"
    private static var memory: Data?
    private static var saved: Data? {
        get { Store.isOverridden ? memory : UserDefaults.standard.data(forKey: key) }
        set { if Store.isOverridden { memory = newValue } else { UserDefaults.standard.set(newValue, forKey: key) } }
    }

    static var url: URL? {
        guard saved != nil else { return nil }
        if let test = SyncFile.testURL { return test }
        #if os(macOS)
        return SyncFile.standard
        #else
        return folder.map(SyncFile.file)
        #endif
    }

    static var isOn: Bool { saved != nil }

    #if os(iOS)
    enum Problem: LocalizedError {
        case wrongFolder, missing
        var errorDescription: String? {
            switch self {
            case .wrongFolder: loc("In diesem Ordner liegt keine Abgleichsdatei von FinanzVault. Wähle in iCloud Drive den Ordner „FinanzVault“, den dein Mac dort anlegt (am Mac unter Einstellungen > Allgemein > iCloud Drive).")
            case .missing: loc("Die Abgleichsdatei ist gerade nicht in iCloud Drive.")
            }
        }
    }

    /// The picked folder. It stays open for the app as long as it runs, so every file in it can be read.
    private static var opened: (saved: Data, folder: URL)?
    private static var folder: URL? {
        guard let saved else { return nil }
        if let opened, opened.saved == saved { return opened.folder }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: saved, bookmarkDataIsStale: &stale) else { return nil }
        let open = url.startAccessingSecurityScopedResource()
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            if open { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        if stale, let fresh = try? url.bookmarkData() { self.saved = fresh }
        opened?.folder.stopAccessingSecurityScopedResource()
        opened = (self.saved ?? saved, url)
        return url
    }

    /// Up to version 2.2 the person picked a file. That could be a backup lying
    /// next to the shared file, and then nothing ever arrived.
    static var needsFolder: Bool { isOn && SyncFile.testURL == nil && folder == nil }
    static var hadRightFile: Bool {
        guard base != nil, let saved else { return false }
        if folder != nil { return true }
        var stale = false
        return (try? URL(resolvingBookmarkData: saved, bookmarkDataIsStale: &stale))?.lastPathComponent == SyncFile.name
    }

    /// Version 2.2 already asked for the folder, for the statements.
    static func takeStatementFolder() {
        let old = "sync.statements"
        guard needsFolder, hadRightFile, !Store.isOverridden, let picked = UserDefaults.standard.data(forKey: old) else { return }
        saved = picked
        UserDefaults.standard.removeObject(forKey: old)
    }

    /// Checks a folder right after it was picked.
    static func check(_ picked: URL) async throws -> (bookmark: Data, content: Data) {
        let open = picked.startAccessingSecurityScopedResource()
        defer { if open { picked.stopAccessingSecurityScopedResource() } }
        let file = SyncFile.file(in: picked)
        guard let content = try await Task.detached(operation: { try SyncFile.read(file).data }).value else { throw Problem.wrongFolder }
        return (try picked.bookmarkData(), content)
    }
    static func remember(bookmark: Data) { saved = bookmark }
    #endif

    static func remember(_ url: URL?) throws {
        guard let url else { saved = nil; return }
        #if os(macOS)
        saved = Data(url.path.utf8)
        #else
        if SyncFile.testURL != nil { saved = Data(url.path.utf8); return }
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        saved = try url.bookmarkData()
        #endif
    }

    /// The file as it was at the last sync, still encrypted.
    static var baseURL: URL { Store.url.deletingPathExtension().appendingPathExtension("sync") }
    static var base: Data? { try? Data(contentsOf: baseURL) }
    /// The shared file as it was before this device changed the password.
    /// While it is still there, it may be replaced without asking.
    private static var outdatedURL: URL { baseURL.appendingPathExtension("alt") }
    static var outdated: Data? { try? Data(contentsOf: outdatedURL) }
    static func rekeyBase(_ data: Data, was old: Data) throws {
        try save(old, outdatedURL)
        try save(data, baseURL)
    }

    private static func save(_ data: Data, _ url: URL) throws {
        try data.write(to: url, options: Store.writing)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func setBase(_ data: Data?) throws {
        if FileManager.default.fileExists(atPath: outdatedURL.path) { try FileManager.default.removeItem(at: outdatedURL) }
        if let data { try save(data, baseURL) } else if FileManager.default.fileExists(atPath: baseURL.path) {
            try FileManager.default.removeItem(at: baseURL)
        }
    }
}

extension AppModel {
    // MARK: Switching on and off

    /// Starts to sync with `url`. An existing file is joined with this
    /// database, or replaced by it.
    func connect(to url: URL, replacing: Bool = false) async {
        do {
            try persist()
            try SyncPlace.setBase(nil)
            try SyncPlace.remember(url)
            AccessBook.forgetAll()
            if replacing, let sealed = try? Data(contentsOf: Store.url) {
                let old = try await Task.detached { try SyncFile.read(url).data }.value
                if try await Task.detached(operation: { try SyncFile.write(sealed, to: url, expecting: old, resolving: true) }).value {
                    try SyncPlace.setBase(sealed)
                }
            }
            syncState = .waiting
            await sync()
        } catch {
            try? SyncPlace.remember(nil)
            syncState = .failed(error.localizedDescription)
        }
    }

    /// Makes the content of the shared file the content of this device. What is
    /// here now counts as the last common state, so the other side wins everywhere.
    /// The old database stays next to the new one.
    func prepareTakeover() throws {
        guard let vault else { return }
        try persist()
        try Store.keepCopy("Vor Abgleich")
        try SyncPlace.setBase(vault.seal(currentData()))
    }

    #if os(iOS)
    /// Connects to the picked folder. `taking` replaces the data on this device,
    /// nil goes on from the last sync.
    func connect(bookmark: Data, taking: Bool?) async {
        do {
            if taking == true { try prepareTakeover() } else if taking == false { try persist(); try SyncPlace.setBase(nil) }
            SyncPlace.remember(bookmark: bookmark)
            AccessBook.forgetAll()
            syncState = .waiting
            await sync()
        } catch { syncState = .failed(error.localizedDescription) }
    }
    #endif

    /// This device keeps its data. The file in iCloud Drive stays for the others.
    func disconnect() {
        statements.sync.forget()
        (statements.left, statements.runsAgain) = (0, false)
        try? SyncPlace.remember(nil)
        try? SyncPlace.setBase(nil)
        AccessBook.shared.end()
        AccessBook.paperless.end()
        syncState = .off
    }

    /// First start on this device: the file from iCloud Drive becomes the database.
    func join(_ data: Data, at url: URL, password: String) async throws {
        let (vault, archive) = try await Self.open(data, password)
        guard phase == .joining(data, url) else { return }
        guard !Store.exists else { throw StoreError.exists }
        try Store.write(data)
        try? saveQuick(nil)
        try SyncPlace.remember(url)
        try SyncPlace.setBase(data)
        use(vault, archive)
    }

    func beginJoin(_ url: URL) async {
        do {
            #if os(iOS)
            let data = SyncFile.testURL == nil ? try await SyncPlace.check(url).content : try SyncFile.read(url).data ?? Data()
            #else
            guard let data = try await Task.detached(operation: { try SyncFile.read(url).data }).value else { throw VaultError.damaged }
            #endif
            guard phase == .setup else { return }
            phase = .joining(data, url)
        } catch { message = error.localizedDescription }
    }

    /// The password changed on another device: open the file with it once.
    func adopt(password: String) async throws {
        guard let url = SyncPlace.url, let before = vault else { return }
        guard let data = try await Task.detached(operation: { try SyncFile.read(url).data }).value else { throw VaultError.damaged }
        let (fresh, _) = try await Self.open(data, password)
        guard phase == .unlocked else { return }
        try rekey(from: before, to: fresh)
        syncState = .waiting
        await sync()
    }

    // MARK: Syncing

    /// A moment after the last change, so typing does not write every letter.
    func syncSoon() {
        guard SyncPlace.isOn else { return }
        pendingSync?.cancel()
        pendingSync = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await sync() }
        }
    }

    /// The button. Usually nothing is new and it takes no time, so show for a moment that it did something.
    func syncNow() async {
        guard syncState != .working else { return }
        syncState = .working
        try? await Task.sleep(for: .seconds(0.6))
        await sync()
    }

    /// Reads the shared file, joins it with this database, and writes back what is new.
    func sync() async {
        // One at a time. A run that already read the file would miss the latest change, so go again after it.
        while isSyncing {
            do { try await Task.sleep(for: .seconds(0.05)) } catch { return }
        }
        guard phase == .unlocked, SyncPlace.isOn, syncState != .needsPassword else { return }
        #if os(iOS)
        SyncPlace.takeStatementFolder()
        if SyncPlace.needsFolder { syncState = .needsFolder; return }
        #endif
        guard let url = SyncPlace.url else {
            syncState = .failed(loc("Die Datei in iCloud Drive wurde nicht gefunden. Verbinde sie neu."))
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        if case .done = syncState {} else { syncState = .working }
        do {
            // Someone else may write in between. Then start over with the newer file.
            for _ in 0..<4 {
                switch try await syncOnce(url) {
                case .finished:
                    syncState = .done(.now)
                    syncStatements()
                    syncAccess()
                    return
                case .again: continue
                case .later: syncState = .waiting; return
                case .otherPassword: syncState = .needsPassword; return
                }
            }
            syncState = .waiting
        } catch { syncState = .failed(error.localizedDescription) }
    }

    private enum Step { case finished, again, later, otherPassword }

    private func syncOnce(_ url: URL) async throws -> Step {
        guard let vault else { return .later }
        let mine = try currentData(), base = SyncPlace.base, outdated = SyncPlace.outdated
        let remote = try await Task.detached { try SyncFile.read(url) }.value
        #if os(iOS)
        // The Mac makes the file. While it is missing, a second one here would only do harm.
        if remote.data == nil, SyncFile.testURL == nil { throw SyncPlace.Problem.missing }
        #endif
        // Locked, or another password, while the file was read.
        guard phase == .unlocked, self.vault != nil else { return .later }

        // Nothing new on either side, which is the usual case.
        if let settled, remote.conflicts.isEmpty, remote.data == base, settled.base == base, settled.mine == mine { return .finished }

        var joined = mine
        // With the common state gone or in another key, nothing counts as deleted.
        let common = try base.flatMap { try vault.openSibling($0) }.map { try Self.upToDate($0) }
        for data in [remote.data].compactMap({ $0 }) + remote.conflicts {
            if data == base || data == outdated { continue }
            guard let content = try vault.openSibling(data) else { return .otherPassword }
            joined = try SyncMerge.merge(base: common, mine: joined, theirs: Self.upToDate(content, knowing: joined))
        }
        if joined != mine {
            // Never pull the data away under an open form.
            guard sheet == nil else { return .later }
            // Changed here while the file was read.
            guard try currentData() == mine else { return .again }
            try replaceContents(with: Archive.read(joined))
        }
        // Nil when the file still has the password from before.
        let theirs = try remote.data.flatMap { try vault.openSibling($0) }.map { try Self.upToDate($0) }
        if let data = remote.data, theirs == joined, remote.conflicts.isEmpty {
            if data != base { try SyncPlace.setBase(data) }
            settled = (joined, data)
            return .finished
        }
        let sealed = try vault.seal(joined)
        let resolving = !remote.conflicts.isEmpty, expected = remote.data
        guard try await Task.detached(operation: { try SyncFile.write(sealed, to: url, expecting: expected, resolving: resolving) }).value else { return .again }
        try SyncPlace.setBase(sealed)
        settled = (joined, sealed)
        return .finished
    }

    /// Before locking or quitting: hand over the last changes when nobody else wrote.
    func pushNow() {
        guard SyncPlace.isOn, syncState != .needsPassword, let vault, let url = SyncPlace.url, let base = SyncPlace.base,
              let mine = try? currentData(), let old = try? vault.openSibling(base), (try? Self.upToDate(old)) != mine,
              let sealed = try? vault.seal(mine) else { return }
        if (try? SyncFile.write(sealed, to: url, expecting: base, resolving: false)) == true { try? SyncPlace.setBase(sealed) }
    }

    private func currentData() throws -> Data {
        if context.hasChanges { canonical = nil; try context.save() }
        if let canonical { return canonical }
        let data = try SyncMerge.canonical(JSONEncoder().encode(Archive(from: context)))
        canonical = data
        return data
    }

    /// The content in today's format, so both sides compare field by field.
    /// An older version does not know pending transactions. It did not delete them, so they stay as in `mine`.
    private static func upToDate(_ data: Data, knowing mine: Data? = nil) throws -> Data {
        var archive = try Archive.read(data)
        if archive.pending == nil { archive.pending = try mine.flatMap { try Archive.read($0).pending } ?? [] }
        archive.version = Archive.current
        return try SyncMerge.canonical(JSONEncoder().encode(archive))
    }
}

/// Settings: iCloud Drive.
struct SyncSettings: View {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    @State private var picking = false
    @State private var password = ""
    @State private var problem: String?

    var body: some View {
        Section {
            if SyncPlace.isOn && model.syncState != .off {
                #if os(macOS)
                LabeledContent("Abgleich") {
                    HStack(spacing: Space.sm) { SyncStatus(state: model.syncState); now }
                }
                #else
                LabeledContent(loc("Abgleich")) { SyncStatus(state: model.syncState) }
                now
                Button(model.syncState == .needsFolder ? loc("Ordner in iCloud Drive wählen …") : loc("Anderen Ordner wählen …")) { picking = true }
                #endif
                if model.syncState == .needsPassword {
                    SecureField("Neues Passwort", text: $password).onSubmit(adopt)
                    Button("Übernehmen", action: adopt).disabled(password.isEmpty)
                    if let problem { Text(problem).foregroundStyle(Tone.warning) }
                }
                StatementSyncSettings()
                AccessSyncSettings()
                Button("Abgleich beenden") { model.disconnect() }
            } else {
                #if os(macOS)
                LabeledContent("Mit iPhone und iPad abgleichen") {
                    Button("Einschalten …") { start() }.disabled(model.phase != .unlocked || !SyncFile.isAvailable)
                }
                #else
                Button(loc("Ordner in iCloud Drive wählen …")) { picking = true }.disabled(model.phase != .unlocked)
                #endif
                if case .failed(let text) = model.syncState { Text(text).foregroundStyle(Tone.warning) }
            }
        } header: {
            Text("iCloud Drive")
        } footer: {
            Text(footer).foregroundStyle(.secondary)
        }
        .confirmationDialog("In iCloud Drive liegt schon eine Datei von FinanzVault.", isPresented: $asking) {
            Button("Zusammenführen") { connect(replacing: false) }
            Button("Datei ersetzen", role: .destructive) { connect(replacing: true) }
        } message: {
            Text("Beim Zusammenführen bleiben die Daten beider Seiten erhalten. Beim Ersetzen gilt nur der Stand auf \(ThisDevice.name).")
        }
        #if os(iOS)
        .modifier(SyncFolderPicker(isPicking: $picking))
        #endif
    }

    private var now: some View {
        Button("Jetzt abgleichen") { Task { await model.syncNow() } }
            .disabled([.needsPassword, .needsFolder, .working].contains(model.syncState))
    }

    private var footer: String {
        #if os(macOS)
        if !SyncFile.isAvailable { return loc("iCloud Drive ist auf diesem Mac nicht eingeschaltet (Systemeinstellungen > Apple Account > iCloud).") }
        #endif
        #if os(iOS)
        if !SyncPlace.isOn || model.syncState == .needsFolder { return loc("Wähle den Ordner „FinanzVault“, den dein Mac in iCloud Drive anlegt (am Mac unter Einstellungen > Allgemein > iCloud Drive). Die Dateien darin sind mit deinem Passwort verschlüsselt.") }
        #endif
        return loc("Legt eine Kopie deiner Datenbank in iCloud Drive in den Ordner \(Variant.folder). Sie ist mit deinem Passwort verschlüsselt, Apple kann sie nicht lesen.")
    }

    private func adopt() {
        problem = nil
        Task {
            do { try await model.adopt(password: password) } catch { problem = error.localizedDescription }
            password = ""
        }
    }

    #if os(macOS)
    private func start() {
        if FileManager.default.fileExists(atPath: target.path) { asking = true } else { connect(replacing: false) }
    }
    private var target: URL { SyncFile.testURL ?? SyncFile.standard }
    private func connect(replacing: Bool) { Task { await model.connect(to: target, replacing: replacing) } }
    #else
    private func connect(replacing: Bool) {}
    #endif
}

struct SyncStatus: View {
    let state: SyncState
    var body: some View {
        switch state {
        case .off: EmptyView()
        case .waiting: Text("Wartet").foregroundStyle(.secondary)
        case .working: ProgressView().controlSize(.small)
        case .done(let date): line(loc("Aktuell, \(date.formatted(.dateTime.hour().minute().locale(german))) Uhr"), "checkmark.icloud").foregroundStyle(.secondary)
        case .needsPassword: line(loc("Passwort geändert"), "key.icloud").foregroundStyle(Tone.warning)
        case .needsFolder: line(loc("Ordner fehlt"), "exclamationmark.icloud").foregroundStyle(Tone.warning)
        case .failed(let text): line(text, "exclamationmark.icloud").foregroundStyle(Tone.warning)
        }
    }

    /// Not a `Label`: inside `LabeledContent` on iPad it makes the row several times too high.
    private func line(_ text: String, _ symbol: String) -> some View {
        HStack(spacing: Space.xs) { Image(systemName: symbol); Text(text) }
    }
}

#if os(iOS)
/// Picks the folder, and asks what counts when this device already has data.
struct SyncFolderPicker: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPicking: Bool
    @State private var found: Data?
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
                    guard case .success(let url) = result else { return }
                    Task { await take(url) }
                }
            }
            .alert(loc("Welche Daten sollen gelten?"), isPresented: .init(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { bookmark in
                Button(loc("Aus iCloud übernehmen")) { Task { await model.connect(bookmark: bookmark, taking: true) } }
                Button(loc("Beides zusammenführen")) { Task { await model.connect(bookmark: bookmark, taking: false) } }
                Button(loc("Abbrechen"), role: .cancel) {}
            } message: { _ in
                Text(loc("In iCloud Drive liegt der Stand deiner anderen Geräte. Übernimmst du ihn, ersetzt er die Daten auf \(ThisDevice.name). Hier bleibt eine Kopie des alten Stands.\n\nBeim Zusammenführen bleiben beide Seiten erhalten. Bei Unterschieden gewinnt der Stand auf \(ThisDevice.name), und Gelöschtes kann wieder auftauchen."))
            }
            .alert(loc("Falscher Ordner"), isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
    }

    private func take(_ url: URL) async {
        do {
            let bookmark = try await SyncPlace.check(url).bookmark
            if SyncPlace.hadRightFile { await model.connect(bookmark: bookmark, taking: nil) } else { found = bookmark }
        } catch {
            // An alert of its own: the one of the main view does not show above the settings.
            problem = error.localizedDescription
        }
    }
}

/// On every page while nothing arrives from the other devices, so it does not go unnoticed.
struct SyncHint: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var isPicking = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let text {
                    HStack(spacing: Space.md) {
                        Image(systemName: "exclamationmark.icloud").foregroundStyle(Tone.warning)
                        Text(text).font(.app(.callout)).frame(maxWidth: .infinity, alignment: .leading)
                        if model.syncState == .needsPassword {
                            Button(loc("Öffnen …")) { model.showsSettings = true }.buttonStyle(.bordered)
                        } else {
                            Button(loc("Wählen …")) { isPicking = true }.buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
                    .background(.bar)
                }
            }
            .modifier(SyncFolderPicker(isPicking: $isPicking))
    }

    private var text: String? {
        switch model.syncState {
        case .needsFolder: loc("Es kommen keine neuen Daten an. Wähle einmal den Ordner „FinanzVault“ in iCloud Drive.")
        case .needsPassword: loc("Das Passwort wurde auf einem anderen Gerät geändert. Gib es in den Einstellungen ein.")
        default: nil
        }
    }
}
#endif

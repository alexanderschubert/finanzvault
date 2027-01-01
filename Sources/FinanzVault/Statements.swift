import FinanzVaultKit
import PDFKit
import Security
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The bank statements on this device, and what happens with them. They are files
/// of their own next to the database, so they never slow down saving. A backup
/// takes them along.
@Observable
final class StatementBook {
    private(set) var list: [StatementInfo] = []
    /// Files that belong to another password.
    private(set) var foreign = 0
    var selection: Set<UUID> = []
    var account: UUID?
    var period = StatementPeriod.all
    var status = StatementStatus.all
    var kind = StatementKind.all
    /// Small pictures of first pages, only in memory and gone when the app locks.
    @ObservationIgnored private var pictures: [String: CGImage] = [:]
    /// What is being sent to Paperless right now.
    private(set) var progress: String?
    /// Shared with the app while it was locked, or right now.
    var incoming: [URL] = []
    /// The one that just came in, so the iPhone opens it.
    var arrived: UUID?
    /// Something went wrong with the shared folder.
    var syncProblem: String?
    @ObservationIgnored let sync = StatementSync()
    /// Statements that iCloud still has to bring.
    var left = 0
    /// Runs beside the sync of the database, which never waits for it.
    @ObservationIgnored var run: Task<Void, Never>?
    @ObservationIgnored var runsAgain = false
    /// Statements in the downloads that are not on the shelf yet.
    private(set) var waiting: [URL] = []
    /// Look into the downloads. Off until the person wants it, because macOS asks for permission.
    var watches = !Store.isOverridden && UserDefaults.standard.bool(forKey: "statements.downloads") {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(watches, forKey: "statements.downloads") } }
    }
    /// Put a file from the downloads into the trash once it is on the shelf.
    var tidies = !Store.isOverridden && UserDefaults.standard.bool(forKey: "statements.trash") {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(tidies, forKey: "statements.trash") } }
    }
    /// How each account gets its statements. Nothing in it is secret, and it belongs to this Mac.
    var plans: [UUID: StatementPlan] = Store.isOverridden ? [:] : UserDefaults.standard.data(forKey: "statements.plans").flatMap { try? JSONDecoder().decode([UUID: StatementPlan].self, from: $0) } ?? [:] {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(try? JSONEncoder().encode(plans), forKey: "statements.plans") } }
    }
    /// "Nicht jetzt" counts until the next start.
    @ObservationIgnored private var dismissed: Set<URL> = []
    /// Contents that were read before, by path, day, and size.
    @ObservationIgnored private var hashes: [String: String] = [:]
    @ObservationIgnored private var vault: Vault?
    @ObservationIgnored private var task: Task<Void, Never>?

    static var shelf: StatementShelf { StatementShelf(folder: Store.url.deletingLastPathComponent().appending(path: loc("Kontoauszüge"))) }

    /// Tests have a folder of their own.
    static var downloads: URL { Store.isOverridden ? Store.url.deletingLastPathComponent().appending(path: "Downloads") : URL.downloadsDirectory }

    /// Reads only files with a fitting name. Nothing is changed there.
    func look() {
        guard vault != nil, watches else { waiting = []; return }
        let known = Set(list.map(\.hash)), keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.downloads, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        var seen: Set<String> = []
        waiting = files.filter { StatementGuess.isStatement(name: $0.lastPathComponent) && !dismissed.contains($0) }.prefix(200).filter { url in
            guard let facts = try? url.resourceValues(forKeys: keys), facts.isRegularFile == true, let size = facts.fileSize, size < 20_000_000 else { return false }
            let key = "\(url.path)|\(size)|\(facts.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            if hashes[key] == nil, let data = try? Data(contentsOf: url) { hashes[key] = StatementFile.isPDF(data) ? StatementFile.hash(data) : "" }
            // The same file twice, like "Auszug (1).pdf", counts once.
            guard let hash = hashes[key], !hash.isEmpty, !known.contains(hash) else { return false }
            return seen.insert(hash).inserted
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func dismissWaiting() { dismissed.formUnion(waiting); waiting = [] }

    var shown: [StatementInfo] { list.filter { (account == nil || $0.account == account) && period.contains($0.day) && kind.contains($0) && (status == .new ? isNew($0) : status.contains($0)) } }

    /// What was on the shelf before this mark existed does not count as new.
    @ObservationIgnored private lazy var newSince: Date = {
        if Store.isOverridden { return .distantPast }
        let key = "statements.newSince"
        if let known = UserDefaults.standard.object(forKey: key) as? Date { return known }
        UserDefaults.standard.set(Date.now, forKey: key)
        return .now
    }()
    /// Added and never opened. Gets a blue dot.
    func isNew(_ item: StatementInfo) -> Bool { item.seen == nil && item.added > newSince }
    func canBeNew(_ item: StatementInfo) -> Bool { item.added > newSince }
    var newCount: Int { list.count(where: isNew) }
    func markSeen(_ ids: Set<UUID>, _ seen: Bool = true) throws {
        for item in list where ids.contains(item.id) && isNew(item) == seen { try change(item.id) { $0.seen = seen ? .now : nil } }
    }
    /// New ones must be visible, whatever the filters say.
    func clearFilters() { (account, period, status, kind) = (nil, .all, .all, .all) }

    func picture(of item: StatementInfo) async -> CGImage? {
        if let known = pictures[item.hash] { return known }
        guard let vault else { return nil }
        let new = await Thumbnail.make(item.id, shelf: Self.shelf, vault: vault)
        // Locked meanwhile: nothing stays.
        guard self.vault != nil else { return nil }
        pictures[item.hash] = new
        return new
    }

    /// What the buttons act on, in the order of the list.
    var chosen: [StatementInfo] { shown.filter { selection.contains($0.id) } }

    func open(with vault: Vault) {
        guard self.vault == nil else { return }
        self.vault = vault
        (list, foreign) = Self.shelf.open(with: vault)
        selection = Set(list.prefix(1).map(\.id))
    }

    /// Locking forgets everything. Uploads end, too.
    func close() {
        sync.forget()
        task?.cancel()
        (list, foreign, selection, account, progress, vault, task) = ([], 0, [], nil, nil, nil, nil)
        (waiting, hashes, left, runsAgain, pictures, period, status, kind) = ([], [:], 0, false, [:], .all, .all, .all)
    }

    /// The database has a new key now, and the files have it as well.
    func follow(_ vault: Vault) { if self.vault != nil { self.vault = vault } }

    /// The words on the first pages, to find number and days.
    static func text(_ pdf: Data) -> String {
        guard let document = PDFDocument(data: pdf) else { return "" }
        return (0..<min(3, document.pageCount)).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
    }

    func pdf(_ id: UUID) -> Data? { vault.flatMap { try? Self.shelf.pdf(id, with: $0) } }
    func files() -> [StatementFile] { vault.map { v in list.compactMap { try? Self.shelf.file($0.id, with: v) } } ?? [] }

    /// False when it was there already.
    @discardableResult
    func add(_ item: StatementFile) throws -> Bool {
        guard let vault else { throw VaultError.unavailable }
        var file = item
        // Deleted once and back from a backup: with its old number, other devices would delete it again.
        if Self.shelf.isGone(file.info.id) { file.info.id = UUID() }
        guard !list.contains(where: { $0.hash == file.info.hash }) else { return false }
        try Self.shelf.write(file, with: vault)
        list.append(file.info)
        list.sort { ($0.day, $0.number ?? 0) > ($1.day, $1.number ?? 0) }
        return true
    }

    func change(_ id: UUID, _ edit: (inout StatementInfo) -> Void) throws {
        guard let vault, let i = list.firstIndex(where: { $0.id == id }) else { return }
        var file = try Self.shelf.file(id, with: vault)
        edit(&file.info)
        file.info.changed = .now
        try Self.shelf.write(file, with: vault)
        list[i] = file.info
    }

    func remove(_ ids: Set<UUID>) throws {
        guard let vault else { return }
        for id in ids {
            try Self.shelf.remove(id, with: vault)
            list.removeAll { $0.id == id }
            selection.remove(id)
        }
    }

    /// After a sync brought or changed files. What is open stays open.
    func reload() {
        guard let vault else { return }
        (list, foreign) = Self.shelf.open(with: vault)
        // The same PDF, added on two devices: all of them keep the same one.
        for twins in Dictionary(grouping: list, by: \.hash).values where twins.count > 1 {
            for extra in twins.sorted(by: { $0.id.uuidString < $1.id.uuidString }).dropFirst() {
                try? Self.shelf.remove(extra.id, with: vault)
                list.removeAll { $0.id == extra.id }
            }
        }
        selection.formIntersection(list.map(\.id))
    }

    // MARK: Paperless

    /// Uploads in the background. `done` gets one sentence for the person.
    func send(_ items: [StatementInfo], to paperless: Paperless, _ done: @escaping (String) -> Void) {
        guard task == nil, !items.isEmpty else { return }
        task = Task { [weak self] in
            var sent = 0, double = 0, slow = 0, problem: String?
            for (i, item) in items.enumerated() {
                self?.progress = items.count == 1 ? loc("Wird an Paperless gesendet …") : loc("\(i + 1) von \(items.count) an Paperless …")
                do {
                    guard let pdf = self?.pdf(item.id) else { throw VaultError.damaged }
                    let send = PaperlessSafe.testSend ?? Paperless.https
                    let job = try await paperless.upload(StatementFile(info: item, pdf: pdf), send: send)
                    // Reading a PDF takes Paperless some seconds.
                    let outcome = try await paperless.wait(for: job, pause: .seconds(PaperlessSafe.testSend == nil ? 2 : 0.01), send: send)
                    try Task.checkCancellation()
                    switch outcome { case .done: sent += 1; case .duplicate: double += 1; case .working: slow += 1 }
                    if outcome != .working { try self?.change(item.id) { $0.sent = .now } }
                } catch {
                    if Task.isCancelled { return }
                    problem = error.localizedDescription
                    break
                }
            }
            self?.progress = nil
            self?.task = nil
            var parts: [String] = []
            if sent > 0 { parts.append(sent == 1 ? loc("1 Kontoauszug ist jetzt in Paperless.") : loc("\(sent) Kontoauszüge sind jetzt in Paperless.")) }
            if double > 0 { parts.append(double == 1 ? loc("1 war dort schon vorhanden.") : loc("\(double) waren dort schon vorhanden.")) }
            if slow > 0 { parts.append(loc("\(slow) angekommen, aber noch nicht fertig eingelesen. Schau in Paperless unter „Dateiaufgaben“ nach.")) }
            if let problem { parts.append(problem) }
            done(parts.joined(separator: " "))
        }
    }
}

/// Address and token of the person's Paperless server, only in the keychain.
enum PaperlessSafe {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: BankSafe.home + ".paperless",
                                                 kSecAttrAccount: "access", kSecAttrSynchronizable: false]
    /// Tests never touch the real keychain or a real server.
    private static var memory: Paperless?
    static var testSend: Paperless.Send?

    /// Nil only when there really is none, see `BankSafe.sure`.
    static func sure() throws -> Paperless? {
        if Store.isOverridden { return memory }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return try JSONDecoder().decode(Paperless.self, from: data)
    }

    static var access: Paperless? {
        get {
            if Store.isOverridden { return memory }
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
            return status == errSecSuccess ? (result as? Data).flatMap { try? JSONDecoder().decode(Paperless.self, from: $0) } : nil
        }
        set {
            if Store.isOverridden { memory = newValue; return }
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else { SecItemDelete(query as CFDictionary); return }
            if SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary) == errSecItemNotFound {
                var new: [CFString: Any] = [kSecValueData: data, kSecAttrLabel: "FinanzVault Paperless"]
                #if os(iOS)
                new[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                #endif
                SecItemAdd(query.merging(new) { $1 } as CFDictionary, nil)
            }
        }
    }
}


extension AppModel {
    #if os(macOS)
    /// Opens the window that fetches statements instead of bookings.
    func fetchStatements() {
        guard sheet == nil else { return }
        openStatements()
        fetchesStatements = true
        markLooked(statements.plans.filter { $0.value.source == .bank }.map(\.key))
        sheet = .bank
    }

    #endif

    /// Reads the files once per unlocking.
    func openStatements() { if let vault { statements.open(with: vault) } }

    func markSeen(_ ids: Set<UUID>, _ seen: Bool = true) {
        do { try statements.markSeen(ids, seen) } catch { message = error.localizedDescription }
        syncSoon()
    }

    /// PDFs that were shared with the app, opened with it, or dropped on the Dock.
    /// While it is locked they wait, and the lock screen says so.
    func receive(_ urls: [URL]) {
        let files = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
        guard !files.isEmpty else { return }
        statements.incoming += files
        #if os(iOS)
        // Coming back from another app, this one may be about to lock. It takes them once that is decided.
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        takeIncoming()
    }

    #if os(iOS)
    /// Where the system puts files that other apps share with this one.
    private static var inboxes: [URL] {
        let id = Bundle.main.bundleIdentifier ?? ""
        return [URL.temporaryDirectory.appending(path: id + "-Inbox"), URL.documentsDirectory.appending(path: "Inbox")]
    }

    /// Shared earlier, but the app was closed before anyone unlocked it.
    func findIncoming() {
        let left = Self.inboxes.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        let waiting = Set(statements.incoming.map { $0.resolvingSymlinksInPath().path })
        statements.incoming += left.filter { $0.pathExtension.lowercased() == "pdf" && !waiting.contains($0.resolvingSymlinksInPath().path) }
    }
    #endif

    func takeIncoming() {
        guard phase == .unlocked, !statements.incoming.isEmpty else { return }
        let files = statements.incoming
        statements.incoming = []
        sheet = nil
        #if os(iOS)
        showsSettings = false
        #endif
        place = .page(.statements)
        statements.clearFilters()
        addStatements(files)
        #if os(iOS)
        // The system left an unencrypted copy for the app. What is on the shelf needs none.
        let known = Set(statements.list.map(\.hash))
        for url in files where Self.inboxes.contains(where: { url.resolvingSymlinksInPath().path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }) {
            if (try? Data(contentsOf: url)).map({ known.contains(StatementFile.hash($0)) || !StatementFile.isPDF($0) }) != false { try? FileManager.default.removeItem(at: url) }
        }
        #endif
        if let first = statements.chosen.first, statements.selection.count == 1 { statements.arrived = first.id }
    }

    #if os(macOS)

    /// Called when the app comes to the front, right after a download.
    func lookForStatements() {
        guard phase == .unlocked, statements.watches else { return }
        openStatements()
        statements.look()
    }

    /// Takes the statements from the downloads, and sends them on if wanted.
    func takeWaiting(send: Bool) {
        let files = statements.waiting
        guard !files.isEmpty else { return }
        statements.clearFilters()
        let new = addStatements(files)
        if statements.tidies {
            // Only what is safely on the shelf.
            let known = Set(statements.list.map(\.hash))
            for url in files where (try? Data(contentsOf: url)).map({ known.contains(StatementFile.hash($0)) }) == true { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
        statements.look()
        if send { sendStatements(statements.list.filter { new.contains($0.id) }) }
    }

    func chooseStatements() {
        let panel = NSOpenPanel()
        (panel.allowedContentTypes, panel.allowsMultipleSelection) = ([.pdf], true)
        panel.message = loc("Wähle Kontoauszüge als PDF, zum Beispiel aus dem Postfach deiner Bank oder aus MoneyMoney.")
        panel.prompt = loc("Hinzufügen")
        guard panel.runModal() == .OK else { return }
        addStatements(panel.urls)
    }
    #endif

    @discardableResult
    func addStatements(_ urls: [URL]) -> Set<UUID> {
        openStatements()
        let accounts = fetch(Account.self).map { (id: $0.uid, name: $0.name, iban: $0.iban) }
        var new: Set<UUID> = [], known = 0, bad: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard StatementFile.isPDF(data) else { throw VaultError.damaged }
                var info = StatementInfo()
                StatementGuess.fill(&info, name: url.lastPathComponent, text: StatementBook.text(data), accounts: accounts)
                if info.account == nil, let id = statements.account { (info.account, info.accountName) = (id, accounts.first { $0.id == id }?.name ?? "") }
                if try statements.add(StatementFile(info: info, pdf: data)) { new.insert(info.id) } else { known += 1 }
            } catch { bad.append(url.lastPathComponent) }
        }
        if !new.isEmpty { statements.selection = new; syncSoon() }
        var parts: [String] = []
        if known > 0 { parts.append(known == 1 ? loc("1 Kontoauszug war schon vorhanden.") : loc("\(known) Kontoauszüge waren schon vorhanden.")) }
        if !bad.isEmpty { parts.append(loc("Nicht hinzugefügt: \(bad.joined(separator: ", ")). Es gehen nur PDF-Dateien.")) }
        if !parts.isEmpty { message = parts.joined(separator: "\n") }
        return new
    }

    #if os(macOS)
    /// One file, or a folder for several.
    func exportStatements(_ items: [StatementInfo]) {
        do {
            if items.count == 1, let item = items.first {
                let panel = NSSavePanel()
                (panel.allowedContentTypes, panel.nameFieldStringValue) = ([.pdf], item.exportName)
                panel.message = loc("Die gesicherte Datei ist nicht mehr verschlüsselt.")
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try write(item, to: url)
            } else if !items.isEmpty {
                let panel = NSOpenPanel()
                (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
                panel.message = loc("In welchen Ordner sollen die \(items.count) Kontoauszüge? Dort sind sie nicht mehr verschlüsselt.")
                panel.prompt = loc("Exportieren")
                guard panel.runModal() == .OK, let folder = panel.url else { return }
                try exportStatements(items, into: folder)
            }
        } catch { message = loc("Der Export hat nicht geklappt: \(error.localizedDescription)") }
    }

    /// Never replaces a file that is there.
    func exportStatements(_ items: [StatementInfo], into folder: URL) throws {
        for item in items {
            let name = String(item.exportName.dropLast(4))
            var url = folder.appending(path: name + ".pdf"), i = 2
            while FileManager.default.fileExists(atPath: url.path) { url = folder.appending(path: "\(name) \(i).pdf"); i += 1 }
            try write(item, to: url)
        }
    }

    private func write(_ item: StatementInfo, to url: URL) throws {
        guard let pdf = statements.pdf(item.id) else { throw VaultError.damaged }
        try pdf.write(to: url, options: .atomic)
    }

    #endif

    /// All chosen statements in one print job.
    func printStatements(_ items: [StatementInfo]) {
        let all = PDFDocument()
        for item in items {
            guard let pdf = statements.pdf(item.id).flatMap(PDFDocument.init(data:)) else { continue }
            for i in 0..<pdf.pageCount { if let page = pdf.page(at: i) { all.insert(page, at: all.pageCount) } }
        }
        let name = items.count == 1 ? items[0].title : loc("Kontoauszüge")
        #if os(iOS)
        guard let data = all.dataRepresentation(), all.pageCount > 0 else { return }
        let info = UIPrintInfo(dictionary: nil)
        (info.jobName, info.outputType) = (name, .general)
        let controller = UIPrintInteractionController.shared
        (controller.printInfo, controller.printingItem) = (info, data)
        controller.present(animated: true)
        #else
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        guard all.pageCount > 0, let operation = all.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return }
        operation.jobTitle = name
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else { operation.run() }
        #endif
    }

    func sendStatements(_ items: [StatementInfo]) {
        guard let paperless = PaperlessSafe.access, paperless.isReady else {
            #if os(macOS)
            settingsTab = .paperless
            wantsSettings = true
            #else
            message = Self.needsPaperless
            #endif
            return
        }
        statements.send(items, to: paperless) { [weak self] text in
            Task {
                // Behind an open window the message would get lost.
                while self?.sheet != nil { try? await Task.sleep(for: .seconds(0.5)) }
                if self?.phase == .unlocked { self?.message = text }
            }
        }
    }

    /// Statements from a backup go back to the shelf. Others stay.
    func takeStatements(_ files: [StatementFile]) {
        openStatements()
        var failed = 0
        for file in files { do { try statements.add(file) } catch { failed += 1 } }
        if failed > 0 { message = loc("\(failed) Kontoauszüge aus der Sicherung konnten nicht gespeichert werden. Behalte die Sicherungsdatei.") }
    }
}

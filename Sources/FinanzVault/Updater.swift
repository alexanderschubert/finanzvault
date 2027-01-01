import FinanzVaultKit
#if os(macOS)
import AppKit
import CryptoKit
import Security
import SwiftUI

/// Finds a newer version on GitHub and puts it in the place of this one. It looks by itself
/// only when the person said yes. What it installs must carry the signature of the same
/// developer as the running app and the approval of Apple, whatever GitHub delivers.
@Observable
final class Updater {
    enum Step: Equatable { case asking, checking, current, found(AppRelease), loading(AppRelease, Double), installing(AppRelease), failed(String) }
    static let shared = Updater()
    private(set) var step = Step.checking
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var hasAsked = false

    // MARK: What is remembered

    private static let autoKey = "update.auto", dayKey = "update.day", skipKey = "update.skip"
    /// Nil until the person was asked.
    var looksByItself: Bool? = Store.isOverridden ? false : UserDefaults.standard.object(forKey: Updater.autoKey) as? Bool {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(looksByItself, forKey: Self.autoKey) } }
    }
    private var skipped: String? {
        get { Store.isOverridden ? nil : UserDefaults.standard.string(forKey: Self.skipKey) }
        set { if !Store.isOverridden { UserDefaults.standard.set(newValue, forKey: Self.skipKey) } }
    }

    // MARK: Looking

    /// Once after unlocking, then again with every hour that the app runs. Asks GitHub once a day at most.
    func lookIfWanted() {
        guard !Store.isOverridden, !Variant.isDevelopment, task == nil, AppModel.current?.phase == .unlocked, AppModel.current?.sheet == nil else { return }
        guard let looksByItself else {
            // Closed without an answer: not again before the next start.
            if !hasAsked { (hasAsked, step) = (true, .asking); UpdateWindow.show() }
            return
        }
        let last = UserDefaults.standard.object(forKey: Self.dayKey) as? Date ?? .distantPast
        guard looksByItself, Date.now.timeIntervalSince(last) > 20 * 3_600 || last > .now else { return }
        task = Task {
            defer { task = nil }
            guard let release = try? await Self.latest() else { return }
            UserDefaults.standard.set(Date.now, forKey: Self.dayKey)
            guard AppRelease.isNewer(release.version, than: AppFacts.version), release.version != skipped, AppModel.current?.sheet == nil else { return }
            step = .found(release)
            UpdateWindow.show()
        }
    }

    /// The menu. Shows an answer in any case.
    func look() {
        UpdateWindow.show()
        guard task == nil else { return }
        step = .checking
        task = Task {
            defer { task = nil }
            do {
                let release = try await Self.latest()
                step = release.map { AppRelease.isNewer($0.version, than: AppFacts.version) ? .found($0) : .current } ?? .current
            } catch { if !Task.isCancelled { step = .failed(error.localizedDescription) } }
        }
    }

    func skip(_ release: AppRelease) { skipped = release.version; UpdateWindow.close() }

    /// tools/update-test.sh: looks and installs without a click.
    func tryOut() async {
        guard Store.isOverridden, ProcessInfo.processInfo.environment["APP_UPDATE_FEED"] != nil else { return }
        look()
        while task != nil { try? await Task.sleep(for: .seconds(0.1)) }
        guard case .found(let release) = step else { print("UPDATE none \(step)"); return NSApp.terminate(nil) }
        if let obstacle = Self.obstacle { print("UPDATE obstacle \(obstacle)") }
        install(release)
        while task != nil { try? await Task.sleep(for: .seconds(0.1)) }
        if case .failed(let text) = step { print("UPDATE failed \(text)") }
        NSApp.terminate(nil)
    }

    /// For pictures.
    func pretend(_ new: Step) { if Store.isOverridden { step = new } }

    /// Closing the window ends a download, but never an exchange that has begun.
    func leave() { if case .installing = step { return }; task?.cancel() }

    private static var feed: URL {
        if Store.isOverridden, let test = ProcessInfo.processInfo.environment["APP_UPDATE_FEED"] { return URL(fileURLWithPath: test) }
        return AppRelease.feed
    }

    private static func latest() async throws -> AppRelease? {
        if feed.isFileURL { return try AppRelease.read(Data(contentsOf: feed), allowsLocal: true) }
        // A test never asks the real place.
        guard !Store.isOverridden else { throw URLError(.notConnectedToInternet) }
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FinanzVault", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, answer) = try await session.data(for: request)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.answer }
        return try AppRelease.read(data)
    }

    // MARK: Installing

    /// Why the app cannot exchange itself here. Nil when it can.
    static var obstacle: String? {
        let app = Bundle.main.bundleURL, files = FileManager.default
        if Variant.isDevelopment, !Store.isOverridden { return loc("Das ist die Entwicklungsversion, sie tauscht sich nicht selbst aus. Die veröffentlichte Version liegt auf GitHub.") }
        if AppSignature.own == nil { return loc("Diese App hast du selbst gebaut. Hol dir die neue Version aus dem Quellcode oder lade sie auf GitHub.") }
        if app.path.contains("/AppTranslocation/") || app.path.hasPrefix("/Volumes/") { return loc("Zieh FinanzVault zuerst in den Ordner „Programme“ und öffne es dort.") }
        if !files.isWritableFile(atPath: app.deletingLastPathComponent().path) || !files.isWritableFile(atPath: app.path) { return loc("FinanzVault darf in diesem Ordner nichts ändern. Lade die neue Version auf GitHub und ersetze die App selbst.") }
        return nil
    }

    func install(_ release: AppRelease) {
        guard task == nil, Self.obstacle == nil else { return }
        if let model = AppModel.current, model.sheet != nil || model.isBanking {
            step = .failed(loc("Schließe zuerst das offene Fenster in FinanzVault und suche dann noch einmal nach Updates."))
            return
        }
        step = .loading(release, 0)
        task = Task {
            defer { task = nil }
            do {
                let app = Bundle.main.bundleURL
                let place = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
                defer { try? FileManager.default.removeItem(at: place) }
                let image = place.appending(path: AppRelease.file)
                try await UpdateFile.load(release, to: image) { part in if case .loading = self.step { self.step = .loading(release, part) } }
                try Task.checkCancellation()
                step = .installing(release)
                let current = AppFacts.version
                try await Task.detached { try UpdateFile.exchange(app, with: image, release, in: place, current: current) }.value
                // The new one would start without the test database, so with the real one.
                if Store.isOverridden { print("UPDATE installed \(release.version)") } else { try Self.openAgain(app) }
                NSApp.terminate(nil)
            } catch { if !Task.isCancelled { step = .failed(error.localizedDescription) } }
        }
    }

    /// A helper waits until this app is gone, then opens the new one.
    static func openAgain(_ app: URL) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The path is a value of its own, never a part of the script.
        helper.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; exec /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try helper.run()
    }
}

nonisolated enum UpdateProblem: LocalizedError {
    case answer, incomplete, image, foreign, version, place
    var errorDescription: String? {
        switch self {
        case .answer: loc("GitHub antwortet gerade nicht. Versuche es später noch einmal.")
        case .incomplete: loc("Die geladene Datei ist unvollständig oder verändert. Es wurde nichts installiert.")
        case .image: loc("Die geladene Datei lässt sich nicht öffnen. Es wurde nichts installiert.")
        case .foreign: loc("Die geladene App trägt nicht die erwartete Signatur oder ist nicht von Apple bestätigt. Es wurde nichts installiert.")
        case .version: loc("Die geladene App hat nicht die angekündigte Version. Es wurde nichts installiert.")
        case .place: loc("Die App ließ sich nicht austauschen. Die bisherige Version ist weiter da.")
        }
    }
}

/// Who signed an app.
nonisolated enum AppSignature {
    /// Name and developer team of the running app. Nil when it has no team, like one built without an account.
    static let own: (id: String, team: String)? = {
        var code: SecCode?, still: SecStaticCode?, facts: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &facts) == errSecSuccess, let facts = facts as? [CFString: Any],
              let id = facts[kSecCodeInfoIdentifier] as? String, let team = facts[kSecCodeInfoTeamIdentifier] as? String,
              team.wholeMatch(of: /[A-Z0-9]{10}/) != nil, id.wholeMatch(of: /[A-Za-z0-9.-]+/) != nil else { return nil }
        return (id, team)
    }()

    /// Same app, same team, a certificate for apps outside the store, and approved by Apple.
    static func isOurs(_ app: URL) -> Bool {
        guard let own else { return false }
        let rule = "anchor apple generic and identifier \"\(own.id)\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(own.team)\" and notarized"
        var wish: SecRequirement?, code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &wish) == errSecSuccess, let wish,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, wish) == errSecSuccess
    }
}

nonisolated enum UpdateFile {
    private final class Guide: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var progress: Progress?
        var part: Double { lock.withLock { progress?.fractionCompleted ?? 0 } }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { lock.withLock { progress = task.progress } }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            AppRelease.mayLead(to: request.url) ? request : nil
        }
    }

    static func load(_ release: AppRelease, to place: URL, report: @escaping @MainActor (Double) -> Void) async throws {
        if release.download.isFileURL { try FileManager.default.copyItem(at: release.download, to: place) } else {
            let guide = Guide(), session = URLSession(configuration: .ephemeral, delegate: guide, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let watch = Task { while !Task.isCancelled { await report(guide.part); try? await Task.sleep(for: .seconds(0.2)) } }
            defer { watch.cancel() }
            let (file, answer) = try await session.download(from: release.download)
            guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.answer }
            try FileManager.default.moveItem(at: file, to: place)
        }
        guard try sum(of: place) == (release.size, release.sha256) else { throw UpdateProblem.incomplete }
    }

    private static func sum(of file: URL) throws -> (Int, String) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256(), size = 0
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part); size += part.count }
        return (size, hash.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private static func run(_ tool: String, _ words: [String]) -> Bool {
        let process = Process()
        (process.executableURL, process.arguments) = (URL(fileURLWithPath: tool), words)
        (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Checks before and after copying. The old app goes to the trash only once the new one stands in its place.
    static func exchange(_ app: URL, with image: URL, _ release: AppRelease, in place: URL, current: String) throws {
        let disk = place.appending(path: "disk"), new = place.appending(path: "neu.app"), old = place.appending(path: "FinanzVault \(current).app"), files = FileManager.default
        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path, image.path]) else { throw UpdateProblem.image }
        do {
            defer { _ = run("/usr/bin/hdiutil", ["detach", "-force", disk.path]) }
            let source = disk.appending(path: "FinanzVault.app")
            guard AppSignature.isOurs(source) else { throw UpdateProblem.foreign }
            guard run("/usr/bin/ditto", [source.path, new.path]) else { throw UpdateProblem.image }
        }
        guard AppSignature.isOurs(new) else { throw UpdateProblem.foreign }
        let facts = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist")), version = facts?["CFBundleShortVersionString"] as? String ?? ""
        guard version == release.version, AppRelease.isNewer(version, than: current) else { throw UpdateProblem.version }
        do { try files.moveItem(at: app, to: old) } catch { throw UpdateProblem.place }
        do { try files.moveItem(at: new, to: app) } catch {
            try? files.moveItem(at: old, to: app)
            throw UpdateProblem.place
        }
        try? files.trashItem(at: old, resultingItemURL: nil)
    }
}

/// A window of its own: it also works while FinanzVault is locked.
enum UpdateWindow {
    private static var window: NSWindow?
    private static let guardian = Guardian()
    private final class Guardian: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) { Updater.shared.leave() }
        func windowShouldClose(_ sender: NSWindow) -> Bool { if case .installing = Updater.shared.step { false } else { true } }
    }

    static func show() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: UpdateView().themed().font(.app(.body)).noInitialFocus()))
            new.styleMask = [.titled, .closable]
            new.title = "Update"
            new.isReleasedWhenClosed = false
            new.delegate = guardian
            new.center()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
    }
    static var current: NSWindow? { window?.isVisible == true ? window : nil }
    static func close() { window?.close() }
}

struct UpdateView: View {
    private let updater = Updater.shared

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            LogoMark(size: 56)
            VStack(alignment: .leading, spacing: Space.md) { content }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.margin)
        .frame(width: Space.text(480))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        switch updater.step {
        case .asking:
            title(loc("Nach neuen Versionen suchen?"))
            note(loc("FinanzVault kann einmal am Tag auf GitHub nachsehen, ob es eine neue Version gibt. Dabei sieht GitHub deine IP-Adresse, aber keine Daten aus FinanzVault. Installiert wird nur, wenn du zustimmst."))
            buttons {
                Button("Nein") { updater.looksByItself = false; UpdateWindow.close() }
                Button("Ja, täglich suchen") { updater.looksByItself = true; updater.look() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        case .checking:
            title(loc("Suche nach Updates …"))
            ProgressView().controlSize(.small)
        case .current:
            title(loc("FinanzVault ist aktuell"))
            note(loc("Du hast Version \(AppFacts.version), eine neuere gibt es nicht."))
            buttons { Button("OK") { UpdateWindow.close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        case .found(let release): found(release)
        case .loading(let release, let part):
            title(loc("Version \(release.version) wird geladen …"))
            ProgressView(value: part)
            buttons { Button("Abbrechen", role: .cancel) { UpdateWindow.close() }.keyboardShortcut(.cancelAction) }
        case .installing(let release):
            title(loc("Version \(release.version) wird geprüft und installiert …"))
            note(loc("FinanzVault startet danach neu."))
            ProgressView().controlSize(.small)
        case .failed(let text):
            title(loc("Das Update hat nicht geklappt"))
            note(text)
            buttons {
                Link("Auf GitHub ansehen", destination: AppRelease.page)
                Button("Noch einmal") { updater.look() }
                Button("OK") { UpdateWindow.close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private func found(_ release: AppRelease) -> some View {
        title(loc("Version \(release.version) ist da"))
        note(loc("Du hast \(AppFacts.version). Die Datei hat \(release.size.formatted(.byteCount(style: .file).locale(german)))."))
        if !release.news.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(release.news.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: Space.sm) { Text("•"); Text(line).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        if let obstacle = Updater.obstacle {
            Label(obstacle, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Später") { UpdateWindow.close() }.keyboardShortcut(.cancelAction)
                Link("Auf GitHub laden", destination: AppRelease.page).buttonStyle(.borderedProminent)
            }
        } else {
            note(loc("FinanzVault prüft die Signatur, tauscht die App aus und startet neu. Deine Daten bleiben, wie sie sind."))
            buttons {
                Button("Überspringen") { updater.skip(release) }.help("Diese Version nicht mehr von selbst anbieten")
                Button("Später") { UpdateWindow.close() }.keyboardShortcut(.cancelAction)
                Button("Installieren") { updater.install(release) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func title(_ text: String) -> some View { Text(text).font(.app(.headline)).fixedSize(horizontal: false, vertical: true) }
    private func note(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func buttons(@ViewBuilder _ content: () -> some View) -> some View { HStack(spacing: Space.md) { Spacer(); content() }.padding(.top, Space.xs) }
}

/// Settings > General.
struct UpdateSettings: View {
    private let updater = Updater.shared
    var body: some View {
        Section {
            if !Variant.isDevelopment { Toggle("Täglich nach Updates suchen", isOn: .init(get: { updater.looksByItself == true }, set: { updater.looksByItself = $0 })) }
            LabeledContent("Version \(AppFacts.label)") { Button("Jetzt suchen …") { updater.look() } }
        } header: { Text("Updates") } footer: {
            Text("FinanzVault fragt bei GitHub nach. Dabei werden keine Daten aus der App übertragen, GitHub sieht nur deine IP-Adresse.").foregroundStyle(.secondary)
        }
    }
}
#endif

import FinanzVaultKit
import SwiftUI

/// The folder for statements in iCloud Drive, next to the shared database.
enum StatementPlace {
    private static let key = "sync.statements.on"
    /// Test runs remember nothing.
    private static var isOff = false

    static var isOn: Bool {
        get { Store.isOverridden ? !isOff : UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { if Store.isOverridden { isOff = !newValue } else { UserDefaults.standard.set(newValue, forKey: key) } }
    }

    static var folder: URL? {
        guard isOn, let file = SyncFile.testURL ?? SyncPlace.url else { return nil }
        return file.deletingLastPathComponent().appending(path: loc("Kontoauszüge"))
    }
}

extension AppModel {
    /// Starts right after the database was synced, so this device has the key
    /// that counts. The first time it can take minutes, so nothing waits for it.
    func syncStatements() {
        guard phase == .unlocked, SyncPlace.isOn, let vault, let folder = StatementPlace.folder else { return }
        guard statements.run == nil else { statements.runsAgain = true; return }
        let shelf = StatementBook.shelf, book = statements, sync = book.sync, ticket = sync.ticket
        let (steps, feed) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(1))
        book.run = Task {
            let work = Task.detached {
                defer { feed.finish() }
                return try sync.run(shelf, with: vault, folder: folder, ticket: ticket) { feed.yield($0) }
            }
            var shown = ContinuousClock.now
            for await left in steps where sync.ticket == ticket {
                book.left = left
                // What has arrived can be read before the rest is here.
                if shown.duration(to: .now) > .seconds(5) { book.reload(); shown = .now }
            }
            let result = await work.result
            book.run = nil
            // After a lock or a new key, this result is about an old state.
            if sync.ticket == ticket {
                book.left = 0
                switch result {
                case .success(let outcome):
                    book.syncProblem = nil
                    if outcome.changedHere { book.reload() }
                case .failure(let error): book.syncProblem = error.localizedDescription
                }
            }
            if book.runsAgain { book.runsAgain = false; syncStatements() }
        }
    }

    /// Waits until the statements are in step, too.
    func finishStatements() async { while let run = statements.run { await run.value } }
}

/// In the settings, below the switch for iCloud Drive.
struct StatementSyncSettings: View {
    @Environment(AppModel.self) private var model
    @State private var isOn = StatementPlace.isOn

    var body: some View {
        Toggle("Kontoauszüge mit abgleichen", isOn: $isOn).onChange(of: isOn) { StatementPlace.isOn = isOn; if !isOn { model.statements.sync.forget(); model.statements.left = 0 } else { Task { await model.sync() } } }
        if model.statements.left > 0 {
            LabeledContent("Auszüge werden geladen") { Text("noch \(model.statements.left)").monospacedDigit() }
        }
        if let problem = model.statements.syncProblem { Text("Kontoauszüge: \(problem)").foregroundStyle(Tone.warning) }
    }
}

import FinanzVaultKit
import SwiftUI

/// German, English, or what the device uses. It is the setting of the system for one app, so menus and system windows follow, too.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "", german = "de", english = "en"
    var id: String { rawValue }
    var title: String { switch self { case .system: loc("Wie das Gerät"); case .german: "Deutsch"; case .english: "English" } }

    private static let key = "AppleLanguages"
    static var chosen: AppLanguage {
        get {
            // Only what was set for this app, not the list of the whole device.
            let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?[key] as? [String] }?.first
            return own.map { $0.hasPrefix("en") ? .english : .german } ?? .system
        }
        set { if newValue == .system { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set([newValue.rawValue], forKey: key) } }
    }
}

struct LanguageSettings: View {
    @Environment(AppModel.self) private var model
    @State private var choice = AppLanguage.chosen
    @State private var hasChanged = false

    var body: some View {
        Section {
            Picker("Sprache / Language", selection: $choice) { ForEach(AppLanguage.allCases) { Text($0.title).tag($0) } }
                .onChange(of: choice) { AppLanguage.chosen = choice; hasChanged = true }
            #if os(macOS)
            if hasChanged { LabeledContent("Die Sprache wechselt beim nächsten Start von FinanzVault.") { Button("Jetzt neu starten") { restart() } } }
            #endif
        } footer: {
            #if os(iOS)
            if hasChanged { Text("Beende FinanzVault im App-Umschalter und öffne es wieder. Dann gilt die neue Sprache.").foregroundStyle(Tone.warning) } else { note }
            #else
            note
            #endif
        }
    }

    private var note: some View { Text("Beträge und Tage stehen in beiden Sprachen so, wie deutsche Banken sie schreiben.").foregroundStyle(.secondary) }

    #if os(macOS)
    private func restart() {
        do { try Updater.openAgain(Bundle.main.bundleURL); NSApp.terminate(nil) } catch { model.message = error.localizedDescription }
    }
    #endif
}

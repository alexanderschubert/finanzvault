import FinanzVaultKit
#if os(macOS)
import AppKit
import SwiftUI

// FinanzVault
//   FinanzVault                      the app
//   APP_STORE=<file> FinanzVault     use another database (tests, experiments)
//   APP_SNAPSHOT=<dir> FinanzVault   save a PNG of every sidebar page and Settings tab in light and dark mode, then quit
//   APP_SEED=1 FinanzVault           fill an empty /tmp store with sample items (tools/snap.sh)
//   FinanzVault --selftest           run the self-test on a /tmp store and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> FinanzVault      run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 FinanzVault           draw the 8 pt grid and the layout probes over the window

@main
struct FinanzVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @ObservedObject private var menu = MenuState.shared

    var body: some Scene {
        Window("FinanzVault", id: "main") {
            ContentView()
                .environment(model)
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                .frame(minWidth: 984, minHeight: 560)
        }
        .defaultSize(width: 1320, height: 840)
        .defaultLaunchBehavior(.presented)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            InspectorCommands()
            CommandGroup(replacing: .appInfo) {
                Button("Über FinanzVault") { AboutWindow.show() }
                Button("Nach Updates suchen …") { Updater.shared.look() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Neuer Umsatz …") { model.newBooking() }.keyboardShortcut("n").disabled(!menu.unlocked)
                Button("Konto hinzufügen …") { model.sheet = .addAccount }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Button("Neue Kategorie …") { model.sheet = .category(nil) }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Neue Gruppe …") { model.sheet = .group(nil) }.keyboardShortcut("g", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Neue Regel …") { model.sheet = .rule(nil, from: nil) }.keyboardShortcut("e", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Neuer Vertrag …") { model.sheet = .contract(nil, from: nil) }.disabled(!menu.unlocked)
                Button("Neue wiederkehrende Buchung …") { model.newRecurring() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Neuer Planposten …") { model.sheet = .post(nil) }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Neuer Kleinkredit …") { model.newSmallLoan() }.keyboardShortcut("k", modifiers: [.command, .option, .shift]).disabled(!menu.unlocked)
                Button("Neuer Kredit …") { model.openLoan(nil) }.keyboardShortcut("k", modifiers: [.command, .option]).disabled(!menu.unlocked)
            }
            CommandGroup(replacing: .importExport) {
                Button("Kontoumsätze abrufen …") { model.fetchFromBank() }.keyboardShortcut("b", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Button("Überweisen …") { model.pay() }.keyboardShortcut("u", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Kontoauszüge abrufen …") { model.sidebar = .statements; model.getStatements() }.keyboardShortcut("b", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Einstellungen für Kontoauszüge …") { model.sidebar = .statements; model.sheet = .statementPlans }.disabled(!menu.unlocked)
                Button("Kontoauszüge hinzufügen …") { model.sidebar = .statements; model.chooseStatements() }.disabled(!menu.unlocked)
                Button("Umsätze importieren …") { model.choosingFile = true }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Button("Aus anderer App importieren …") { model.sheet = .importGuide }.keyboardShortcut("i", modifiers: [.command, .shift, .option]).disabled(!menu.unlocked)
                Button("Als CSV exportieren …") { model.exporting = true }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Divider()
                Button("Umsätze zuordnen …") { model.sheet = .assign }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(!menu.unlocked)
                Button("Alle Kategorien von Umsätzen entfernen …") { model.clearing = .all }.disabled(!menu.unlocked)
                Button("Umbuchungen erkennen …") { model.sheet = .transfers }.keyboardShortcut("u", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Divider()
                Button("Sicherung speichern …") { model.saveBackup() }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!menu.unlocked)
                Button("Sicherung wiederherstellen …") { model.chooseBackup() }
                Divider()
                Button("FinanzVault sperren") { model.lock() }.keyboardShortcut("l", modifiers: [.command, .shift]).disabled(!menu.unlocked)
            }
            CommandGroup(replacing: .help) {
                Button("Einführungstour") { model.sheet = .tour(.welcome) }.keyboardShortcut("?", modifiers: .command).disabled(!menu.unlocked)
            }
            CommandGroup(replacing: .printItem) {
                Button("Drucken …") { model.printBookings() }.keyboardShortcut("p").disabled(!menu.unlocked || !menu.prints)
            }
            CommandMenu("Gehe zu") {
                Button("Zurück") { model.goBack() }.keyboardShortcut("[").disabled(!menu.unlocked)
                Button("Vor") { model.goForward() }.keyboardShortcut("]").disabled(!menu.unlocked)
                Divider()
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, page in
                    Button(page.title) { model.sidebar = page }
                        // There are ten digits. The payments have ⌃⌘ and a digit.
                        .keyboardShortcut(KeyEquivalent(Character("\((index + 1) % 10)")), modifiers: index < 10 ? .command : [.command, .control])
                        .disabled(!menu.unlocked)
                }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from a terminal, the process is not a foreground app yet.
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = ThemeStore.shared.mode.appearance
        NSApp.activate()
        // So nobody takes it for the published one.
        if Variant.isDevelopment { NSApp.dockTile.badgeLabel = "DEV" }
        // Here and not in the window: without one the app still runs in the menu bar.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(leave), name: .init("com.apple.screenIsLocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(leave), name: NSWorkspace.willSleepNotification, object: nil)
        MenuBar.shared.update()
        // With only an icon in the menu bar the app would seem not to have started.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if MenuBar.window?.isVisible != true, MenuBar.window?.isMiniaturized != true { print("LAUNCH without a window"); MenuBar.shared.showWindow() }
        }
        Task {
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled { Updater.shared.lookIfWanted(); try? await Task.sleep(for: .seconds(1_800)) }
        }
        Task { try? await Task.sleep(for: .seconds(2)); await Updater.shared.tryOut() }
        // tools/window-test.sh: is there a window after it was closed before quitting?
        if Store.isOverridden, let test = ProcessInfo.processInfo.environment["APP_WINDOWTEST"] {
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                print("WINDOWTEST \(test) visible \(MenuBar.window?.isVisible == true)")
                if test == "close" { MenuBar.isTried = true; MenuBar.window?.close(); try? await Task.sleep(for: .seconds(1)) }
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func leave() {
        if UserDefaults.standard.object(forKey: "lockWithScreen") as? Bool ?? true { AppModel.current?.lock() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !MenuBar.isOn && !SelfTest.requested }

    /// "Öffnen mit" in the Finder, and files dropped on the Dock.
    func application(_ application: NSApplication, open urls: [URL]) { AppModel.current?.receive(urls) }

    /// Nothing typed gets lost: write the file, and ask when that fails.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do {
            try AppModel.current?.persist()
            AppModel.current?.pushNow()
            return .terminateNow
        } catch {
            let alert = NSAlert()
            alert.messageText = loc("Die letzten Änderungen konnten nicht gespeichert werden.")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: loc("Abbrechen"))
            alert.addButton(withTitle: loc("Trotzdem beenden"))
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
    }

    /// The self-test's result becomes the exit code, after a normal quit.
    func applicationWillTerminate(_ notification: Notification) {
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}
#endif

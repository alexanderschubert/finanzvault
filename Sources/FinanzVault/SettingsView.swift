import FinanzVaultKit
import SwiftUI

/// The Settings window (Command-Comma). One tab per topic, at most about
/// six. Each tab is a grouped Form that sizes to its content, so the
/// window grows to fit and shows no scroll bar it does not need.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .general: GeneralSettings()
            case .security: SecuritySettings()
            case .appearance: AppearanceSettings()
            #if os(macOS)
            case .refresh: RefreshSettings()
            case .bank: BankSettings()
            case .psd2: OpenBankingSettings()
            case .paperless: PaperlessSettings()
            #endif
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .sheetWidth(500)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    #if os(macOS)
    case refresh, bank, psd2, paperless
    #endif
    case security, appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: loc("Allgemein")
        #if os(macOS)
        case .refresh: loc("Aktualisierung")
        case .bank: loc("Bankzugang")
        case .psd2: "PSD2"
        case .paperless: loc("Kontoauszüge")
        #endif
        case .security: loc("Sicherheit")
        case .appearance: loc("Darstellung")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        #if os(macOS)
        case .refresh: "arrow.clockwise"
        case .bank: "building.columns"
        case .psd2: "link"
        case .paperless: "doc.text"
        #endif
        case .security: "lock"
        case .appearance: "paintpalette"
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    @State private var choosing = false

    var body: some View {
        Section {
            #if os(macOS)
            LabeledContent("Speicherort") {
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([Store.url]) }
            }
            #else
            LabeledContent(loc("Speicherort"), value: loc("Auf \(ThisDevice.name)"))
            #endif
        } footer: {
            Text("Alle Daten liegen auf \(ThisDevice.name), in einer mit deinem Passwort verschlüsselten Datei.")
                .foregroundStyle(.secondary)
        }
        LanguageSettings()
        SyncSettings()
        #if os(macOS)
        MenuBarSettings()
        UpdateSettings()
        #endif
        WidgetSettings()
        Section("Löschen") {
            LabeledContent("Nur Umsätze einzelner Konten") {
                Button("Konten wählen …") { choosing = true }
                    .disabled(model.phase != .unlocked)
            }
            .sheet(isPresented: $choosing) { ClearSheet() }
            LabeledContent("Konten, Umsätze, Termine, Verträge, Plan und Kredite") {
                Button("Alle löschen …", role: .destructive) { asking = true }
                    .disabled(model.phase != .unlocked)
            }
        }
        .confirmationDialog("Alle Konten, Umsätze, wiederkehrenden Buchungen, Verträge, Planposten und Kredite löschen?", isPresented: $asking) {
            Button("Alles löschen", role: .destructive) { model.deleteEverything() }
        } message: {
            Text("Kategorien und Regeln bleiben erhalten. Das lässt sich nicht rückgängig machen.")
        }
    }
}

/// Which accounts lose their bookings. Nothing is chosen at first, and the button says how many go.
struct ClearSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var chosen: Set<UUID> = []
    /// Without its bookings, the opening balance of an account mostly makes no sense.
    @State private var resetsBalance = true

    var body: some View {
        let accounts = model.phase == .unlocked ? model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt } : []
        let ledger = model.ledger
        let count = chosen.reduce(0) { $0 + ledger.list(of: $1).count }
        FormSheet(title: loc("Umsätze löschen"), confirm: count == 0 && !chosen.isEmpty ? loc("Auf 0 setzen") : count == 1 ? loc("1 Umsatz löschen") : loc("\(count.formatted(.number.locale(german))) Umsätze löschen"),
                  valid: count > 0 || resetsBalance && accounts.contains { chosen.contains($0.uid) && ($0.openingCents != 0 || $0.bankDay != nil) }, action: {
            do { try model.deleteBookings(of: chosen, resetsBalance: resetsBalance) } catch { model.message = loc("Nichts gelöscht: \(error.localizedDescription)") }
        }) {
            Section {
                ForEach(accounts.filter { !$0.isPoints }) { account in
                    let own = ledger.list(of: account.uid).count
                    Toggle(isOn: .init(get: { chosen.contains(account.uid) }, set: { if $0 { chosen.insert(account.uid) } else { chosen.remove(account.uid) } })) {
                        HStack(spacing: Space.md) {
                            AccountIcon(account: account)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(account.name).lineLimit(1)
                                Text(own == 0 ? account.openingCents == 0 && account.bankDay == nil ? "Keine Umsätze" : "Keine Umsätze, Kontostand \(Money.format(ledger.balance(of: account)))" : own == 1 ? "1 Umsatz" : "\(own.formatted(.number.locale(german))) Umsätze").font(.app(.callout)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(own == 0 && account.openingCents == 0 && account.bankDay == nil)
                }
            }
            Section {
                Toggle("Kontostand auf 0 € setzen", isOn: $resetsBalance)
            } footer: {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(loc("Konten, Kategorien, Regeln, Plan, wiederkehrende Buchungen und Kontoauszüge bleiben. ") + (resetsBalance ? loc("Der Kontostand ist danach 0 €, bis du neue Umsätze holst.") : loc("Der Kontostand bleibt der letzte der Bank. Ohne einen Stand der Bank zeigt er den Anfangssaldo.")))
                    #if os(macOS)
                    Text("Vorher legt FinanzVault eine verschlüsselte Kopie neben deine Daten. Mit dem Abgleich verschwinden die Umsätze auch auf deinen anderen Geräten.")
                    #else
                    Text(loc("Mit dem Abgleich verschwinden die Umsätze auch auf deinen anderen Geräten. Speichere vorher eine Sicherung, wenn du sie noch brauchst."))
                    #endif
                }
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: model.phase) { dismiss() }
    }
}

import FinanzVaultKit
import SwiftUI

/// How the bookings of one account come here, as plain values.
struct RefreshWay: Identifiable {
    enum Kind: Equatable { case bank, psd2, both(usesPSD2: Bool), website, payback, none }
    let id: UUID, name: String, provider: Provider?, symbol: String, kind: Kind, last: Date?
    /// What the person has to do before it works again.
    var problem: String?

    var title: String {
        switch kind {
        case .bank, .both(false): "FinTS"
        case .psd2, .both(true): "PSD2"
        case .website: loc("Webseite")
        case .payback: ThisDevice.isMac ? loc("Webseite") : loc("über den Mac")
        case .none: loc("von Hand")
        }
    }
    var canRefresh: Bool { kind != .none && (kind != .payback || ThisDevice.isMac) }
}

extension AppModel {
    /// Every account with its way, in the order of the sidebar.
    var refreshWays: [RefreshWay] {
        let access = BankSafe.access, sites = Set(webAccounts.map(\.uid))
        return fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.map { account in
            func way(_ kind: RefreshWay.Kind, _ last: Date?, _ problem: String? = nil) -> RefreshWay {
                RefreshWay(id: account.uid, name: account.name, provider: account.bankProvider, symbol: account.symbol, kind: kind, last: last, problem: problem)
            }
            if account.isPoints {
                #if os(macOS)
                let state = PaybackState.saved
                return way(.payback, account.pointsDay, !state.isOn ? loc("noch nicht verbunden") : state.needsPerson ? loc("bitte neu anmelden") : nil)
                #else
                return way(.payback, account.pointsDay)
                #endif
            }
            let connection = psd2Connection(for: account), iban = IBAN.clean(account.iban)
            let byBank = access?.links.values.filter { $0.account == account.uid }.compactMap(\.fetched).max()
            let byPSD2 = connection?.links.filter { $0.target == account.uid || !iban.isEmpty && $0.account.iban == iban }.compactMap(\.fetched).max()
            let over = connection?.isOver == true ? loc("Freigabe abgelaufen") : nil
            if hasFinTS(account) {
                guard connection != nil else { return way(.bank, byBank) }
                let wantsPSD2 = account.route == FetchRoute.psd2.rawValue
                return way(.both(usesPSD2: wantsPSD2), [byBank, byPSD2].compactMap(\.self).max(), wantsPSD2 ? over.map { $0 + loc(", bis dahin läuft FinTS") } : nil)
            }
            if connection != nil { return way(.psd2, byPSD2, over) }
            if sites.contains(account.uid) { return way(.website, statements.plans[account.uid]?.looked) }
            return way(.none, nil)
        }
    }

    /// One account on its own way. FinTS always brings all accounts of the access.
    func refresh(_ id: UUID) {
        guard phase == .unlocked, sheet == nil, let account = fetch(Account.self).first(where: { $0.uid == id }) else { return }
        #if os(macOS)
        if account.isPoints { return refreshPayback() }
        #endif
        if usesPSD2(account), let connection = psd2Connection(for: account) { sheet = .openBanking(.fetch(connection.id)) } else if hasFinTS(account) { openBank() } else if webSite(for: account) != nil { openWebSite(account) }
    }

    /// Fetch everything once after each start. Kept with the bank access, or here when there is only PSD2.
    var refreshesAtStart: Bool {
        get { BankSafe.access?.atStart ?? (Store.isOverridden ? false : UserDefaults.standard.bool(forKey: "refresh.start")) }
        set {
            if var access = BankSafe.access { access.atStart = newValue; BankSafe.access = access }
            if !Store.isOverridden { UserDefaults.standard.set(newValue, forKey: "refresh.start") }
        }
    }

    /// Asked in the settings: on the phone they close first, on the Mac the main window comes to the front.
    func leaveSettings(_ then: @escaping @MainActor () -> Void) {
        #if os(iOS)
        // The window cannot open while the settings still close.
        showsSettings = false
        Task { try? await Task.sleep(for: .seconds(0.6)); then() }
        #else
        then()
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible && !$0.isSheet && $0 !== NSApp.keyWindow }?.makeKeyAndOrderFront(nil)
        #endif
    }
}

/// Settings: everything about fetching bookings in one place. The accesses themselves have pages of their own.
struct RefreshSettings: View {
    @Environment(AppModel.self) private var model
    /// Plain copies: the Settings window outlives the database that locking throws away.
    @State private var ways: [RefreshWay] = []
    @State private var atStart = false
    @State private var hasPIN = false

    var body: some View {
        if model.phase != .unlocked {
            Section { Text("Entsperre FinanzVault, um die Aktualisierung einzurichten.").foregroundStyle(.secondary) }.onChange(of: model.phase) { load() }
        } else {
            all.onAppear(perform: load)
                .onChange(of: model.sheet?.id) { load() }
                .onChange(of: AccessBook.shared.arrivals) { load() }
            accounts
            #if os(macOS)
            if ways.contains(where: { $0.kind == .payback }) { PaybackSettings() }
            #endif
            WebAccountsSection()
        }
    }

    private var all: some View {
        Section {
            #if os(macOS)
            Picker("Automatisch aktualisieren", selection: .init(get: { atStart }, set: { atStart = $0; model.refreshesAtStart = $0 })) {
                Text("Nie").tag(false)
                Text("Bei jedem Start").tag(true)
            }
            #endif
            LabeledContent("Alle Konten") {
                Button("Jetzt aktualisieren", systemImage: "arrow.clockwise") { model.leaveSettings { model.refreshAll() } }
                    .buttonStyle(.borderedProminent).disabled(model.sheet != nil || !ways.contains { $0.canRefresh && $0.kind != .website })
            }
        } footer: {
            #if os(macOS)
            if atStart {
                Text(hasPIN ? "Nach dem Entsperren holt FinanzVault neue Umsätze und zeigt sie dir vor dem Übernehmen. Gibt es nichts Neues, schließt sich das Fenster von selbst."
                     : "Nach dem Entsperren fragt FinanzVault nach deiner PIN. Damit es von selbst losgeht, schalte beim Abrufen „PIN im Schlüsselbund \(ThisDevice.owner) merken“ ein.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            #endif
        }
    }

    private var accounts: some View {
        Section {
            ForEach(ways) { row($0) }
            let both = ways.compactMap { way -> (UUID, Bool)? in if case .both(let psd2) = way.kind { (way.id, psd2) } else { nil } }
            if both.count > 1 {
                HStack {
                    Button("Alle über FinTS") { choose(.bank, both.map(\.0)) }.disabled(!both.contains(where: \.1))
                    Button("Alle über PSD2") { choose(.psd2, both.map(\.0)) }.disabled(both.allSatisfy(\.1))
                }
            }
            if ways.isEmpty { Text("Noch keine Konten").foregroundStyle(.secondary) }
        } header: { Text("Konten") } footer: {
            Text("Ist ein Konto über beide Wege verbunden, wählst du hier FinTS oder PSD2. FinTS kennt auch vorgemerkte Umsätze. PSD2 braucht keine PIN, erlaubt aber meist nur etwa vier Abrufe am Tag.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ way: RefreshWay) -> some View {
        LabeledContent {
            HStack(spacing: Space.sm) {
                if case .both(let usesPSD2) = way.kind {
                    Picker("Abrufweg", selection: .init(get: { usesPSD2 }, set: { choose($0 ? .psd2 : .bank, [way.id]) })) {
                        Text("FinTS").tag(false)
                        Text("PSD2").tag(true)
                    }
                    .labelsHidden().fixedSize()
                } else { Text(way.title).foregroundStyle(.secondary) }
                // Keeps its room, so the column stays straight.
                Button("„\(way.name)“ aktualisieren", systemImage: "arrow.clockwise") { model.leaveSettings { model.refresh(way.id) } }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Nur dieses Konto aktualisieren")
                    .disabled(model.sheet != nil).opacity(way.canRefresh ? 1 : 0).allowsHitTesting(way.canRefresh).accessibilityHidden(!way.canRefresh)
            }
        } label: {
            HStack(spacing: Space.sm) {
                if let provider = way.provider { BankTile(provider: provider, size: 24) } else { Image(systemName: way.symbol).foregroundStyle(Palette.accentText).frame(width: 24) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(way.name).lineLimit(1)
                    if let problem = way.problem { Text(problem).font(.app(.caption)).foregroundStyle(Tone.warning) } else if way.kind != .none {
                        Text(way.last.map { loc("Zuletzt \(Day.text($0))") } ?? loc("Noch nie aktualisiert")).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func choose(_ route: FetchRoute, _ ids: [UUID]) { model.setRoute(route, of: ids); load() }

    private func load() {
        guard model.phase == .unlocked else { ways = []; return }
        (ways, atStart, hasPIN) = (model.refreshWays, model.refreshesAtStart, BankSafe.pin != nil || BankSafe.access == nil)
    }
}

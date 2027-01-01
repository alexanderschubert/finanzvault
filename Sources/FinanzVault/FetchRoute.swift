import FinanzVaultKit
import SwiftUI

/// Which way the bookings of an account come: from the bank by FinTS, or by PSD2. The choice is in the
/// account, so it counts on every device. Without a choice FinTS goes first: it also knows what is announced.
enum FetchRoute: String { case bank = "", psd2 = "psd2" }

extension AppModel {
    /// The connection that has this account, whatever the choice.
    func psd2Connection(for account: Account) -> OpenBankingAccess.Connection? {
        let iban = IBAN.clean(account.iban)
        return OpenBankingAccess.saved?.connections.first { $0.links.contains { $0.target == account.uid || !iban.isEmpty && $0.account.iban == iban } }
    }
    func hasFinTS(_ account: Account) -> Bool { BankSafe.access?.links.values.contains { $0.account == account.uid } == true }

    /// PSD2 when it was chosen or is the only way. An approval that is over does not stop the account: FinTS steps in.
    func usesPSD2(_ account: Account) -> Bool {
        guard let connection = psd2Connection(for: account) else { return false }
        return !hasFinTS(account) || account.route == FetchRoute.psd2.rawValue && !connection.isOver
    }

    func setRoute(_ route: FetchRoute, of ids: [UUID]) {
        for account in fetch(Account.self) where ids.contains(account.uid) && account.route != route.rawValue { account.route = route.rawValue }
        save()
        syncSoon()
    }

    /// What to know about a choice for this account, for its window. Nothing to say when the way is ready.
    func routeNote(_ route: FetchRoute, for account: Account) -> (text: String, isWarning: Bool)? {
        let connection = psd2Connection(for: account), other = hasFinTS(account)
        switch route {
        case .psd2:
            let until = other ? loc(" Bis dahin läuft FinTS.") : ""
            if connection == nil { return (loc("Dieses Konto ist noch nicht über PSD2 verbunden. Das geht unter „Einstellungen > PSD2“ mit „Bank verbinden …“.") + until, true) }
            return connection?.isOver == true ? (loc("Die Freigabe der Bank ist abgelaufen. Verbinde sie unter „Einstellungen > PSD2“ neu.") + until, true) : nil
        case .bank:
            if other { return nil }
            return connection == nil ? (loc("Für dieses Konto ist noch kein Abruf eingerichtet. FinTS richtest du unter „Einstellungen > Bankzugang“ ein."), false)
                : (loc("FinTS ist für dieses Konto nicht eingerichtet. Bis dahin läuft PSD2."), true)
        }
    }

    /// Accounts that can go both ways or only by PSD2, as plain values.
    var routes: [AccountRoute] {
        fetch(Account.self).filter { !$0.isPoints }.sorted { $0.createdAt < $1.createdAt }.compactMap { account in
            guard let connection = psd2Connection(for: account) else { return nil }
            return AccountRoute(id: account.uid, name: account.name, bank: connection.bank, hasBoth: hasFinTS(account), usesPSD2: usesPSD2(account), isChosen: account.route == FetchRoute.psd2.rawValue, isOver: connection.isOver)
        }
    }

    /// Everything that is not on another way: first FinTS, then one connection after the other.
    func fetchEverything(byItself: Bool = false) {
        guard sheet == nil else { return }
        let accounts = fetch(Account.self), access = BankSafe.access
        var queue: [String] = []
        for connection in OpenBankingAccess.saved?.connections ?? [] where !connection.isOver {
            let mine = accounts.filter { psd2Connection(for: $0)?.id == connection.id }
            guard mine.isEmpty || mine.contains(where: usesPSD2) else { continue }
            // Banks allow about four looks a day. A start of the app must not use them up.
            if byItself, let last = connection.links.compactMap(\.fetched).max(), Date.now.timeIntervalSince(last) < 6 * 3_600 { continue }
            queue.append(connection.id)
        }
        let linked = access?.links.values.compactMap(\.account) ?? []
        let needsBank = access?.login.isComplete == true ? linked.isEmpty || accounts.contains { linked.contains($0.uid) && !usesPSD2($0) } : queue.isEmpty
        fetchQueue = queue
        queueIsAutomatic = byItself
        if needsBank { sheet = .bank } else { nextFetch() }
    }

    /// Called when a window closed.
    func nextFetch() {
        guard phase == .unlocked, sheet == nil, !fetchQueue.isEmpty else { return }
        opensAlone = queueIsAutomatic
        sheet = .openBanking(.fetch(fetchQueue.removeFirst()))
    }
}

struct AccountRoute: Identifiable, Equatable { let id: UUID, name: String, bank: String, hasBoth: Bool, usesPSD2: Bool, isChosen: Bool, isOver: Bool }

/// The choice for each account, in the settings and after connecting a bank.
struct RouteSection: View {
    @Environment(AppModel.self) private var model
    /// Only accounts of this bank.
    var bank: String?
    @State private var routes: [AccountRoute] = []

    var body: some View {
        Section {
            ForEach(routes) { route in
                if route.hasBoth {
                    Picker(selection: .init(get: { route.isChosen }, set: { model.setRoute($0 ? .psd2 : .bank, of: [route.id]); load() })) {
                        Text("FinTS").tag(false)
                        Text("PSD2").tag(true)
                    } label: {
                        Text(route.name)
                        if route.isChosen, route.isOver { Text("Freigabe abgelaufen, bis dahin läuft FinTS").foregroundStyle(Tone.warning) }
                    }
                } else {
                    LabeledContent(route.name) { Text("nur PSD2").foregroundStyle(.secondary) }
                }
            }
            let both = routes.filter(\.hasBoth)
            if both.count > 1 {
                HStack {
                    Button("Alle über PSD2") { model.setRoute(.psd2, of: both.map(\.id)); load() }.disabled(both.allSatisfy(\.isChosen))
                    Button("Alle über FinTS") { model.setRoute(.bank, of: both.map(\.id)); load() }.disabled(!both.contains(where: \.isChosen))
                }
            }
            if routes.isEmpty { Text("Hier wählst du den Weg, sobald eine Bank über PSD2 verbunden ist.").foregroundStyle(.secondary) }
        } header: { Text("Abrufweg je Konto") } footer: {
            Text("Gilt auf allen Geräten. FinTS kennt auch vorgemerkte Umsätze und Überweisungen. PSD2 braucht keine PIN in FinanzVault, erlaubt aber meist nur etwa vier Abrufe am Tag. Überweisen läuft immer über FinTS.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: load)
        .onChange(of: model.sheet?.id) { load() }
        .onChange(of: AccessBook.shared.arrivals) { load() }
        .onChange(of: model.phase) { load() }
    }

    private func load() { routes = model.phase == .unlocked ? model.routes.filter { bank == nil || $0.bank == bank } : [] }
}

/// The switch that brings accesses to the other devices, where they are set up.
struct AccessShareSection: View {
    var body: some View {
        Section {
            if SyncPlace.isOn { AccessSwitch<AccessShare>(title: loc("Bankzugänge"), detail: loc("FinTS und PSD2 kommen verschlüsselt auf alle deine Geräte. Die PIN bleibt auf jedem Gerät.")) } else {
                Text("Schalte unter „Allgemein“ zuerst den Abgleich über iCloud Drive ein. Dann kannst du die Zugänge auf deine anderen Geräte übertragen.").foregroundStyle(.secondary)
            }
        } header: { Text("Andere Geräte") }
    }
}

/// Another device shares its accesses: asked once, right when it is noticed, not only deep in the settings.
struct OffersAccess: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var asks = false
    private static let key = "access.asked"

    func body(content: Content) -> some View {
        content
            .onChange(of: AccessBook.shared.isOffered && model.sheet == nil && model.phase == .unlocked, initial: true) { _, now in
                guard now, !asks, Store.isOverridden ? ProcessInfo.processInfo.environment["APP_ASKACCESS"] != nil : !UserDefaults.standard.bool(forKey: Self.key) else { return }
                if !Store.isOverridden { UserDefaults.standard.set(true, forKey: Self.key) }
                asks = true
            }
            .alert("Bankzugänge übernehmen?", isPresented: $asks) {
                Button("Übernehmen") { Task { await model.share(AccessShare.self); if let problem = AccessBook.shared.problem { model.message = problem } } }
                Button("Nicht jetzt", role: .cancel) {}
            } message: { Text("Ein anderes Gerät von dir teilt seine Zugänge für FinTS und PSD2, verschlüsselt über iCloud Drive. Die PIN gibst du hier einmal selbst ein. Später findest du das in den Einstellungen.") }
    }
}

import FinanzVaultKit
#if os(macOS)
import SwiftData
import SwiftUI

/// Every account in one list: a switch, where its statements come from, and how often.
/// The address and the login of a website are behind "Anmeldung …", most people need them once.
struct StatementPlansSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var search = ""
    @State private var editing: Account?
    @State private var helps = false
    @State private var hasForgotten = false
    /// By host. Read when the window opens and after a change, because the keychain is slow.
    @State private var logins: [String: SiteLogin] = [:]

    private var shown: [Account] {
        accounts.filter { $0.kind != AccountKind.cash.rawValue && !$0.isPoints && (search.isEmpty || "\($0.name) \($0.bank)".localizedStandardContains(search)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("Automatischer Abruf von Kontoauszügen").font(.app(.title2).weight(.semibold))
                TextField("Konto suchen", text: $search).textFieldStyle(.roundedBorder).frame(width: Space.text(240))
            }
            .padding(Space.margin)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shown) { account in
                        row(account)
                        Divider()
                    }
                    if shown.isEmpty { Text(accounts.isEmpty ? "Noch keine Konten." : "Kein Konto passt zur Suche.").foregroundStyle(.secondary).padding(Space.xxl) }
                }
            }
            .fitsContent(max: 480)
            Divider()
            HStack {
                Button("Hilfe", systemImage: "questionmark") { helps = true }.labelStyle(.iconOnly).buttonBorderShape(.circle).help("Wie der Abruf funktioniert")
                    .popover(isPresented: $helps, arrowEdge: .top) { help }
                Spacer()
                Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Space.margin).padding(.vertical, Space.lg)
        }
        .font(.app(.body))
        .frame(width: Space.text(600))
        .noInitialFocus()
        .onAppear(perform: load)
        .sheet(item: $editing, onDismiss: { let before = logins; load(); model.speedUp(Set(logins.keys).subtracting(before.keys)) }) { SiteAccessSheet(account: $0, plan: plan($0)).environment(model).themed() }
    }

    private func load() {
        let hosts = Set(accounts.compactMap { postbox(plan($0).wrappedValue) })
        logins = Dictionary(uniqueKeysWithValues: hosts.compactMap { host in SiteLogin.load(host).map { (host, $0) } })
    }

    private func plan(_ account: Account) -> Binding<StatementPlan> {
        .init(get: { model.statements.plans[account.uid] ?? fresh(account) }, set: { model.statements.plans[account.uid] = $0 })
    }
    private func postbox(_ plan: StatementPlan) -> String? { plan.source == .website ? plan.url.flatMap(StatementPlan.postbox)?.host() : nil }

    private func row(_ account: Account) -> some View {
        let plan = plan(account), now = plan.wrappedValue
        return HStack(alignment: .top, spacing: Space.md) {
            AccountIcon(account: account).frame(width: 24)
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(account.name).fontWeight(.semibold).lineLimit(1)
                    Text(account.bank).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                }
                if now.isOn { options(account, plan) }
            }
            Spacer(minLength: Space.md)
            Toggle("Abruf für \(account.name)", isOn: .init(get: { now.isOn }, set: { on in
                var new = now
                new.isOn = on
                // The app does it alone there, so once a day costs nobody anything.
                if on, model.statements.plans[account.uid] == nil, postbox(new) != nil { new.rhythm = .daily }
                plan.wrappedValue = new
                load()
            }))
            .labelsHidden().toggleStyle(.switch)
        }
        .padding(.horizontal, Space.margin).padding(.vertical, Space.lg)
        .onChange(of: now.isOn && now.source == .downloads) { _, on in if on { model.statements.watches = true; model.lookForStatements() } }
    }

    @ViewBuilder private func options(_ account: Account, _ plan: Binding<StatementPlan>) -> some View {
        let now = plan.wrappedValue, host = postbox(now), login = host.flatMap { logins[$0] }
        HStack(spacing: Space.sm) {
            Text("Abruf von:")
            Picker("Abruf von", selection: plan.source) { ForEach(StatementPlan.Source.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            if now.source == .website { Button(host == nil ? "Adresse …" : "Anmeldung …") { editing = account }.help(host == nil ? "Adresse der Webseite" : "Adresse, Anmeldename und PIN") }
        }
        if now.source == .downloads {
            Text("Neue Auszüge in deinen Downloads erkennt FinanzVault von selbst.").foregroundStyle(.secondary)
        } else {
            HStack(spacing: Space.sm) {
                // Only where the app can sign in alone it is more than a reminder.
                Text(host == nil ? "Erinnern:" : "Automatischer Abruf:")
                Picker("Wie oft", selection: plan.rhythm) { ForEach(StatementPlan.Rhythm.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                Button("Jetzt abrufen") { model.getStatements(for: account.uid) }.disabled(now.source == .website && now.url == nil)
            }
            if now.source == .website, now.url == nil { warning(loc("Die Adresse der Webseite fehlt.")) } else if host != nil, login?.isComplete != true {
                warning(loc("Ohne Anmeldename und PIN meldest du dich selbst an."))
            } else if login?.isUnproven == true { warning(loc("Die Sparkasse hat die letzte Anmeldung nicht bestätigt. Prüfe die Anmeldung.")) } else {
                Text(now.looked.map { "Zuletzt am \(Day.text($0))" } ?? "Noch nie abgerufen").font(.app(.callout)).foregroundStyle(.secondary)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.app(.callout)).foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Sparkassen").fontWeight(.semibold)
            Text("Mit Anmeldename und PIN holt FinanzVault Kontoauszüge und Mitteilungen selbst aus dem Postfach. Alle Konten einer Sparkasse teilen sich ein Postfach, ein Abruf reicht für alle.")
            Text("Andere Webseiten").fontWeight(.semibold)
            Text("Dort meldest du dich selbst an und klickst auf „Alles holen“. FinanzVault erinnert dich daran.")
            Divider()
            HStack {
                Text("Cookies bleiben auf diesem Mac, damit deine Bank ihn wiedererkennt.").foregroundStyle(.secondary)
                Button(hasForgotten ? "Gelöscht" : "Löschen") { Task { await BankBrowser.forgetCookies(); TakenStatements.forget(); TakenLetters.forget(); hasForgotten = true } }.disabled(hasForgotten)
            }
        }
        .font(.app(.body)).fixedSize(horizontal: false, vertical: true).frame(width: Space.text(320), alignment: .leading).padding(Space.lg)
    }

    /// The same bank was entered before, or is one of the few known ones.
    private func fresh(_ account: Account) -> StatementPlan {
        var plan = StatementPlan()
        let twin = accounts.first { $0.uid != account.uid && !account.bank.isEmpty && $0.bank == account.bank && model.statements.plans[$0.uid]?.url != nil }
        plan.address = twin.flatMap { model.statements.plans[$0.uid]?.address } ?? StatementPlan.suggestion(for: "\(account.bank) \(account.name)")
        return plan
    }
}

extension AppModel {
    /// A login was stored for these hosts: from now on the app looks there alone, so once a day.
    func speedUp(_ hosts: Set<String>) {
        guard !hosts.isEmpty else { return }
        for (id, plan) in statements.plans where plan.isOn && plan.source == .website && plan.url.flatMap(StatementPlan.postbox)?.host().map(hosts.contains) == true { statements.plans[id]?.rhythm = .daily }
    }
}

/// The address of a website, and for a savings bank the login to its postbox.
struct SiteAccessSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @Binding var plan: StatementPlan
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Anmeldung für „\(account.name)“").font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin)
            Form {
                Section {
                    Field(loc("Adresse"), text: $plan.address, prompt: Text("https://www.deine-bank.de"))
                    if !plan.address.isEmpty, plan.url == nil { Label("Das ist keine gesicherte Adresse (https).", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning) }
                } footer: { if plan.url.flatMap(StatementPlan.postbox) == nil { Text("Auf dieser Seite meldest du dich selbst an.").foregroundStyle(.secondary) } }
                if let host = plan.url.flatMap(StatementPlan.postbox)?.host() {
                    SiteLoginSection(host: host, bank: AppModel.siteName(account), isOpen: $isOpen).id(host)
                }
            }
            .formStyle(.grouped).fitsContent(max: 520)
            HStack {
                Spacer()
                if isOpen { Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction) }
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).disabled(isOpen).help(isOpen ? "Sichere zuerst die Anmeldung" : "")
            }
            .padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(480))
        .noInitialFocus()
    }
}
#endif

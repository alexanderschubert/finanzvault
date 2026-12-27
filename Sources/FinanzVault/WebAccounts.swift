import FinanzVaultKit
import SwiftUI

/// Accounts without a bank connection, whose bookings come from a website: PayPal, American Express, and others.
enum WebAccount: String, CaseIterable, Identifiable {
    case paypal, amex
    var id: String { rawValue }
    var name: String { self == .paypal ? "PayPal" : "American Express" }
    var provider: String { self == .paypal ? "paypal" : "american-express" }
    var kind: AccountKind { self == .paypal ? .wallet : .card }
}

extension AppModel {
    /// The open account, when its bookings come from a website and never from the bank.
    var openWebAccount: Account? {
        guard case .account(let id) = place, let account = fetch(Account.self).first(where: { $0.uid == id }),
              BankSafe.access?.links.values.contains(where: { $0.account == id }) != true else { return nil }
        if webAccounts.contains(where: { $0.uid == id }) { return account }
        return account.kind == AccountKind.wallet.rawValue || WebAccount.allCases.contains { $0.provider == account.bankProvider?.id } ? account : nil
    }
}

extension AppModel {
    /// The site of an account, also when nobody switched it on in the settings yet.
    func webSite(for account: Account) -> BankSite? {
        if let site = bankSites.first(where: { $0.accounts.contains(account.uid) }) { return site }
        return webPlan(account).url.map { BankSite(url: $0, name: account.bank.isEmpty ? account.name : account.bank, accounts: [account.uid]) }
    }

    /// Everything that can come from a website, and is not fetched from the bank already.
    var webAccounts: [Account] {
        let linked = Set(BankSafe.access?.links.values.compactMap(\.account) ?? [])
        return fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.filter { account in
            guard account.kind != AccountKind.cash.rawValue, !account.isPoints, !linked.contains(account.uid) else { return false }
            if let plan = statements.plans[account.uid], plan.isOn, plan.source == .website { return true }
            return WebAccount.allCases.contains { $0.provider == account.bankProvider?.id }
        }
    }

    /// What was entered, or a start with the address of a known site.
    func webPlan(_ account: Account) -> StatementPlan {
        var plan = statements.plans[account.uid] ?? StatementPlan()
        if plan.address.isEmpty { plan.address = StatementPlan.suggestion(for: "\(account.bank) \(account.name)") }
        if plan.address.isEmpty, let known = account.bankProvider { plan.address = StatementPlan.suggestion(for: known.name) }
        return plan
    }

    func openWebSite(_ account: Account) {
        guard let site = webSite(for: account) else {
            message = "Für „\(account.name)“ fehlt die Adresse der Webseite. Trage sie in den Einstellungen unter „\(Self.bankSettingsName)“ ein."
            return
        }
        #if os(macOS)
        if sheet == nil { sheet = .bankSite(site) }
        #else
        // First what the Mac already fetched: an open window holds back the sync.
        Task { await sync(); if phase == .unlocked, sheet == nil { sheet = .bankSite(site) } }
        #endif
    }

    #if os(macOS)
    private static let bankSettingsName = "Kontoabruf"
    #else
    private static let bankSettingsName = "Bankzugang"
    #endif

    @discardableResult
    func addWebAccount(_ new: WebAccount) -> Account {
        let account = Account(name: new.name, bank: new.name, kind: new.kind, openingCents: 0)
        context.insert(account)
        save()
        var plan = webPlan(account)
        (plan.isOn, plan.source) = (true, .website)
        statements.plans[account.uid] = plan
        return account
    }
}

/// The part of the settings for these accounts.
struct WebAccountsSection: View {
    @Environment(AppModel.self) private var model
    /// Plain copies: the Settings window outlives the database that locking throws away.
    @State private var accounts: [(id: UUID, name: String, provider: Provider?)] = []
    @State private var missing: [WebAccount] = []
    @State private var hasForgotten = false

    var body: some View {
        Section {
            ForEach(accounts, id: \.id) { account in row(account) }
            ForEach(missing) { new in
                LabeledContent {
                    Button("Hinzufügen") { model.addWebAccount(new); load() }
                } label: { label(new.name, Provider.with(id: new.provider)) }
            }
            #if os(iOS)
            // The Mac has it in the settings for statements.
            if !accounts.isEmpty {
                LabeledContent("Anmeldung bei den Webseiten") {
                    Button(hasForgotten ? "Gelöscht" : "Cookies löschen") { Task { await BankBrowser.forgetCookies(); TakenStatements.forget(); hasForgotten = true } }.disabled(hasForgotten)
                }
            }
            #endif
        } header: { Text("PayPal, American Express und andere Webseiten") } footer: {
            Text("Diese Anbieter haben keinen Bankzugang für Apps. FinanzVault öffnet ihre Webseite, du meldest dich dort selbst an und holst mit „Alles holen“ deine Umsätze.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: load)
        .onChange(of: model.sheet?.id) { load() }
    }

    private func label(_ name: String, _ provider: Provider?) -> some View {
        HStack(spacing: Space.sm) {
            if let provider { BankTile(provider: provider, size: 20) } else { Image(systemName: "globe").foregroundStyle(.secondary) }
            Text(name)
        }
    }

    @ViewBuilder private func row(_ account: (id: UUID, name: String, provider: Provider?)) -> some View {
        let plan = Binding(get: { model.statements.plans[account.id] ?? StatementPlan() }, set: { model.statements.plans[account.id] = $0 })
        let isOn = plan.wrappedValue.isOn && plan.wrappedValue.source == .website
        Toggle(isOn: .init(get: { isOn }, set: { switchOn(account.id, $0) })) { label(account.name, account.provider) }
        if isOn {
            TextField("Adresse", text: plan.address, prompt: Text("https://www.…"))
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                #endif
            if !plan.wrappedValue.address.isEmpty, plan.wrappedValue.url == nil {
                Label("Das ist keine gesicherte Adresse (https).", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning)
            }
            LabeledContent(plan.wrappedValue.looked.map { "Zuletzt \(Day.text($0))" } ?? "Noch nie abgerufen") {
                Button("Umsätze abrufen …") { fetch(account.id) }.disabled(plan.wrappedValue.url == nil || model.sheet != nil)
            }
        }
    }

    private func load() {
        guard model.phase == .unlocked else { (accounts, missing) = ([], []); return }
        accounts = model.webAccounts.map { ($0.uid, $0.name, $0.bankProvider) }
        let all = model.fetch(Account.self).compactMap { $0.bankProvider?.id }
        missing = WebAccount.allCases.filter { !all.contains($0.provider) }
    }

    private func switchOn(_ id: UUID, _ on: Bool) {
        guard let account = model.fetch(Account.self).first(where: { $0.uid == id }) else { return }
        var plan = model.webPlan(account)
        if on { (plan.isOn, plan.source) = (true, .website) } else { plan.isOn = false }
        model.statements.plans[id] = plan
    }

    private func fetch(_ id: UUID) {
        guard model.sheet == nil else { return }
        #if os(iOS)
        guard let account = model.fetch(Account.self).first(where: { $0.uid == id }) else { return }
        // The window cannot open while the settings still close.
        model.showsSettings = false
        Task { try? await Task.sleep(for: .seconds(0.6)); model.openWebSite(account) }
        #else
        model.getStatements(for: id)
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible && !$0.isSheet && $0 !== NSApp.keyWindow }?.makeKeyAndOrderFront(nil)
        #endif
    }
}

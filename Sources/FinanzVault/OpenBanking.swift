import FinanzVaultKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The person's own access to Enable Banking, and the banks connected with it. In the keychain of this
/// device like the bank access: not in the archive or a backup. `AccessSync` shares it when the person wants that.
struct OpenBankingAccess: Codable, Equatable {
    struct Link: Codable, Equatable { var account: OpenBankingAccount, target: UUID?, fetched: Date? }
    struct Connection: Codable, Equatable, Identifiable {
        var id: String, bank: String, country: String, until: Date?, links: [Link]
        var isOver: Bool { until.map { $0 < .now } ?? false }
    }
    static let standardAddress = "https://localhost/finanzvault"
    var app = "", pem = "", back = standardAddress
    var connections: [Connection] = []

    static var saved: OpenBankingAccess? {
        get { BankSafe.item("openbanking") }
        set { banks = newValue?.connections.map { ($0.id, $0.bank) } ?? []; if let newValue { _ = BankSafe.keep("openbanking", newValue) } else { BankSafe.drop("openbanking") } }
    }
    /// For the toolbar, which asks often: only names, read once from the keychain.
    private(set) static var banks: [(id: String, bank: String)] = saved?.connections.map { ($0.id, $0.bank) } ?? []

    var client: OpenBankingClient { get throws { OpenBankingClient(key: try OpenBankingKey(app: app, pem: pem), send: OpenBankingLine.send) } }
}

enum OpenBankingLine {
    /// Tests put their own service here. Nothing ever leaves in a test.
    static var testSend: OpenBankingClient.Send?

    static var send: OpenBankingClient.Send {
        if let testSend { return testSend }
        guard !Store.isOverridden else { return { _ in throw URLError(.notConnectedToInternet) } }
        return { request in
            // No cookies and no copy of the answers on the disk.
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (data, answer) = try await session.data(for: request)
            return (data, (answer as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
}

enum OpenBankingWish: Hashable { case connect, fetch(String) }

extension AppModel {
    /// The connection that brings the bookings of the open account.
    var openConnection: OpenBankingAccess.Connection? {
        guard case .account(let id) = place, let account = fetch(Account.self).first(where: { $0.uid == id }), usesPSD2(account) else { return nil }
        return psd2Connection(for: account)
    }

    /// What the bank calls an account that is fetched on this device.
    func originalName(of account: Account) -> String? {
        let name = BankSafe.access?.links.values.first { $0.account == account.uid }?.name
            ?? OpenBankingAccess.saved?.connections.flatMap(\.links).first { $0.target == account.uid }?.account.name
        return name?.isEmpty == false ? name : nil
    }

    /// Remembers what was taken over, so the next fetch starts there and goes into the same account.
    func noteOpenBanking(_ session: String, _ plans: [ImportPlan], slots: [Int] = []) {
        guard var access = OpenBankingAccess.saved, let c = access.connections.firstIndex(where: { $0.id == session }) else { return }
        let accounts = fetch(Account.self)
        for plan in plans {
            let slot = slots.indices.contains(plan.id) ? slots[plan.id] : plan.id
            guard access.connections[c].links.indices.contains(slot) else { continue }
            switch plan.target {
            case .skip: continue
            case .existing(let id):
                access.connections[c].links[slot].target = id
                // Announced by the other way, and nobody would take it back.
                replacePending(of: id, with: [])
            case .new: access.connections[c].links[slot].target = accounts.filter { $0.iban == plan.source.iban && $0.name == plan.name.trimmingCharacters(in: .whitespaces) }.max { $0.createdAt < $1.createdAt }?.uid
            }
            access.connections[c].links[slot].fetched = .now
        }
        OpenBankingAccess.saved = access
    }
}

/// One connection or one fetch.
@Observable
final class OpenBankingRun {
    enum Step { case working(String), banks([OpenBank]), page(URL), connected(OpenBankingAccess.Connection), done(String), failed(String) }
    static weak var current: OpenBankingRun?
    private(set) var step = Step.working(loc("Verbindung zu Enable Banking …"))
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var bank: OpenBank?
    @ObservationIgnored private(set) var state = UUID().uuidString
    let back = OpenBankingAccess.saved?.back ?? ""

    init(model: AppModel) { self.model = model; Self.current = self }

    /// While a page of the bank is open, too: the person may be in another app to approve.
    var isDone: Bool { if case .done = step { true } else { false } }
    var isBusy: Bool { if case .page = step { true } else { task != nil } }

    private func run(_ work: @escaping (OpenBankingRun, OpenBankingClient) async throws -> Void) {
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard let access = OpenBankingAccess.saved else { throw OpenBankingProblem.key }
                try await work(self, access.client)
            } catch { if !Task.isCancelled { step = .failed(error.localizedDescription) } }
            model?.fetching = []
            task = nil
        }
    }

    func cancel() { task?.cancel(); model?.fetching = [] }

    func loadBanks() { run { run, client in run.step = .banks(try await client.banks(in: "DE")) } }

    func open(_ bank: OpenBank) {
        self.bank = bank
        step = .working(loc("\(bank.name) wird geöffnet …"))
        run { run, client in
            run.state = UUID().uuidString
            run.step = .page(try await client.start(bank, back: run.back, state: run.state))
        }
    }

    /// Every page before it loads. True ends the browser: the bank led back.
    func leads(to url: URL) -> Bool {
        do {
            guard let code = try OpenBankingClient.code(in: url, back: back, state: state) else { return false }
            step = .working(loc("Freigabe wird gespeichert …"))
            run { run, client in
                let session = try await client.session(code)
                try Task.checkCancellation()
                guard let bank = run.bank, var access = OpenBankingAccess.saved, run.model?.phase == .unlocked else { throw CancellationError() }
                guard !session.accounts.isEmpty else { throw OpenBankingProblem.denied(loc("Es kam kein Konto zurück. Verknüpfe deine Konten zuerst bei Enable Banking mit deiner Anwendung.")) }
                // The same bank again: accounts keep their place.
                let old = access.connections.filter { $0.bank == bank.name && $0.country == bank.country }.flatMap(\.links)
                let new = OpenBankingAccess.Connection(id: session.id, bank: bank.name, country: bank.country, until: session.until, links: session.accounts.map { account in
                    let known = old.first { !account.iban.isEmpty && $0.account.iban == account.iban }
                    return .init(account: account, target: known?.target, fetched: known?.fetched)
                })
                access.connections.removeAll { $0.bank == bank.name && $0.country == bank.country }
                access.connections.append(new)
                OpenBankingAccess.saved = access
                run.step = .connected(new)
            }
        } catch { step = .failed(error.localizedDescription) }
        return true
    }

    func fetch(_ id: String) {
        run { run, client in
            guard let model = run.model, let connection = OpenBankingAccess.saved?.connections.first(where: { $0.id == id }) else { return }
            guard !connection.isOver else { throw OpenBankingProblem.expired }
            model.fetching = Set(connection.links.compactMap(\.target))
            var accounts: [ImportedAccount] = [], targets: [Int: UUID] = [:], slots: [Int] = []
            let all = model.fetch(Account.self), own = Set(all.map(\.uid)), filled = Set(model.fetch(Booking.self).map(\.accountID))
            for (slot, link) in connection.links.enumerated() {
                // An account on the other way stays there.
                let mine = all.first { $0.uid == link.target } ?? all.first { !link.account.iban.isEmpty && IBAN.clean($0.iban) == link.account.iban }
                if let mine, !model.usesPSD2(mine) { continue }
                let i = slots.count
                slots.append(slot)
                run.step = .working(loc("\(link.account.name.isEmpty ? connection.bank : link.account.name) wird abgerufen …"))
                // Emptied or new: everything again, else two weeks overlap, because banks sometimes book late.
                let target = link.target.flatMap { own.contains($0) ? $0 : nil } ?? mine?.uid, last = target.map(filled.contains) == true ? link.fetched : nil
                let from = Day.calendar.date(byAdding: .day, value: last == nil ? -89 : -14, to: last ?? .now) ?? .now
                let result = try await client.bookings(of: link.account.uid, from: from), balance = try? await client.balance(of: link.account.uid)
                try Task.checkCancellation()
                accounts.append(ImportedAccount(number: link.account.iban, name: link.account.name.isEmpty ? connection.bank : link.account.name, result: result, closing: balance.map { DayBalance(date: .now, cents: $0) }))
                targets[i] = target
            }
            guard model.phase == .unlocked else { return }
            guard !accounts.isEmpty else { run.step = .done(loc("Diese Konten rufst du über FinTS ab. Den Weg änderst du in den Einstellungen unter „PSD2“.")); return }
            let draft = ImportDraft(name: connection.bank, file: ImportFile(app: "PSD2-Abruf", accounts: accounts), targets: targets, session: id, slots: slots)
            let plans = model.plans(for: draft)
            if plans.allSatisfy({ $0.fresh.isEmpty && $0.target != .new }) {
                for plan in plans { if case .existing(let id) = plan.target {
                    model.fillDetails(of: id, from: plan.bookings)
                    if let closing = plan.closing { model.setBankBalance(closing.cents, of: id, on: closing.date) }
                } }
                model.save()
                model.noteOpenBanking(id, plans, slots: slots)
                run.step = .done(loc("Es gibt nichts Neues."))
            } else { model.sheet = .importing(draft) }
        }
    }
}

struct OpenBankingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let wish: OpenBankingWish
    @State private var run: OpenBankingRun?
    @State private var search = ""
    @State private var isAlone = false

    private var isPage: Bool { if case .page = run?.step { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(wish == .connect ? "Bank verbinden" : "Kontoumsätze abrufen").font(.app(.title2).weight(.semibold))
            if let run { content(run) }
            HStack { Spacer(); buttons }
        }
        .padding(Space.margin)
        #if os(macOS)
        .frame(width: isPage ? 760 : Space.text(480), height: isPage ? 720 : nil)
        #endif
        .noInitialFocus()
        .interactiveDismissDisabled()
        .onAppear {
            guard run == nil else { return }
            (isAlone, model.opensAlone) = (model.opensAlone, false)
            let new = OpenBankingRun(model: model)
            run = new
            if case .fetch(let id) = wish { new.fetch(id) } else { new.loadBanks() }
        }
        .onDisappear { run?.cancel() }
        // Started by the app and nothing new: nobody has to close it.
        .onChange(of: run?.isDone == true) { _, done in if done, isAlone { dismiss() } }
    }

    @ViewBuilder private func content(_ run: OpenBankingRun) -> some View {
        switch run.step {
        case .working(let text): HStack(spacing: Space.md) { ProgressView().controlSize(.small); Text(text) }.frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        case .banks(let list):
            let shown = search.isEmpty ? list : list.filter { $0.name.localizedStandardContains(search) }
            Text("Du meldest dich gleich auf der Seite deiner Bank an. Danach laufen Kontostand und Umsätze dieser Konten über Enable Banking.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Bank suchen", text: $search).textFieldStyle(.roundedBorder)
            List(shown) { bank in
                Button { run.open(bank) } label: { Text(bank.name).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
            }
            .sheetList(320)
            .overlay { if shown.isEmpty { ContentUnavailableView("Keine Bank gefunden", systemImage: "magnifyingglass") } }
        case .page(let url): SignInPage(url: url) { run.leads(to: $0) }
        case .connected(let connection):
            Label("\(connection.bank) ist verbunden", systemImage: "checkmark.circle").fontWeight(.medium)
            Text("\(connection.links.count == 1 ? loc("1 Konto") : loc("\(connection.links.count) Konten"))\(connection.until.map { loc(", freigegeben bis \(Day.text($0))") } ?? "").").foregroundStyle(.secondary)
            // Known from FinTS: nothing changes before the person says so.
            if model.routes.contains(where: { $0.bank == connection.bank && $0.hasBoth }) { Form { RouteSection(bank: connection.bank) }.formStyle(.grouped).scrollDisabled(true).fitsContent(max: 360) }
        case .done(let text): Label(text, systemImage: "checkmark.circle")
        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch run?.step {
        case .connected(let connection):
            Button("Später") { dismiss() }
            Button("Umsätze abrufen") { run?.fetch(connection.id) }.mainButton()
        case .done, .failed: Button("Schließen") { dismiss() }.mainButton()
        default: Button("Abbrechen", role: .cancel) { model.fetchQueue = []; dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

/// The page of the bank. The person signs in there, the app types nothing and only looks where it leads.
private struct SignInPage: View {
    let url: URL
    let leads: (URL) -> Bool
    @State private var host = ""

    var body: some View {
        VStack(spacing: Space.sm) {
            // The real address, so nobody types a password on a wrong page.
            Label(host.isEmpty ? url.host() ?? "" : host, systemImage: "lock.fill").font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            SignInView(url: url, leads: leads) { host = $0 }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SignInView {
    let url: URL, leads: (URL) -> Bool, moved: (String) -> Void

    func makeCoordinator() -> Guide { Guide(self) }

    @MainActor func make(_ guide: Guide) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        let view = WKWebView(frame: .zero, configuration: settings)
        (view.navigationDelegate, view.uiDelegate) = (guide, guide)
        view.load(URLRequest(url: url))
        return view
    }

    final class Guide: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let page: SignInView
        private var isOver = false
        init(_ page: SignInView) { self.page = page }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard !isOver, let url = action.request.url else { return .cancel }
            if action.targetFrame?.isMainFrame != false, page.leads(url) { isOver = true; return .cancel }
            return ["https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel
        }
        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { page.moved(view.url?.host() ?? "") }
        /// A new window opens in the same place.
        func webView(_ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            view.load(action.request)
            return nil
        }
    }
}

#if os(macOS)
extension SignInView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
extension SignInView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif

/// An own sign for PSD2, which has no logo: a bank, and the connection to it. Not the logo of any company.
struct PSD2Logo: View {
    var size: CGFloat = 64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        VStack(spacing: size * 0.04) {
            Image(systemName: "building.columns.fill").font(.system(size: size * (size < 40 ? 0.52 : 0.4), weight: .semibold))
            // Too small to read in a list.
            if size >= 40 { Text("PSD2").font(.system(size: size * 0.2, weight: .heavy, design: .rounded)).fixedSize() }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(LinearGradient(colors: [Color(hex: 0x3156C8), Color(hex: 0x0B7F86)], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
        .overlay(alignment: .topTrailing) {
            if size >= 40 {
                Image(systemName: "link").font(.system(size: size * 0.17, weight: .bold)).foregroundStyle(.white.opacity(0.85)).padding(size * 0.1)
            }
        }
        .overlay { shape.strokeBorder(.white.opacity(0.3)) }
        .accessibilityHidden(true)
    }
}

/// The page of the settings for other banks.
struct OpenBankingSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Section {
            HStack(spacing: Space.lg) {
                PSD2Logo()
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Weitere Banken über PSD2").font(.app(.headline))
                    Text("Für Banken ohne FinTS. Deine Sparkasse braucht das nicht.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, Space.xs)
        }
        if model.phase == .unlocked {
            OpenBankingSection()
            AccessShareSection()
        } else {
            Section { Text("Entsperre FinanzVault, um PSD2 einzurichten.").foregroundStyle(.secondary) }
        }
    }
}

private struct OpenBankingSection: View {
    @Environment(AppModel.self) private var model
    @State private var access = OpenBankingAccess()
    @State private var app = ""
    @State private var choosesKey = false
    @State private var problem = ""
    @State private var asksRemoval = false
    @State private var doomed: OpenBankingAccess.Connection?

    private var isReady: Bool { !access.app.isEmpty && !access.pem.isEmpty }

    var body: some View {
        if !isReady { AccessOffer(share: AccessShare.self, done: load) }
        Section {
            if isReady {
                LabeledContent("Anwendungs-ID") { Text(access.app).monospacedDigit().lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                ForEach(access.connections) { connection in
                    LabeledContent {
                        Button("Abrufen …") { open(.fetch(connection.id)) }.disabled(connection.isOver)
                        Button("Trennen …") { doomed = connection }
                    } label: {
                        HStack(spacing: Space.sm) {
                            if let provider = Provider.find(in: connection.bank) { BankTile(provider: provider) }
                            Text(connection.bank)
                        }
                        Text(connection.isOver ? "Freigabe abgelaufen, bitte neu verbinden" : "\(connection.links.count == 1 ? loc("1 Konto") : loc("\(connection.links.count) Konten"))\(connection.until.map { loc(", bis \(Day.text($0))") } ?? "")")
                    }
                }
                Button("Bank verbinden …") { open(.connect) }
                Button("PSD2-Zugang entfernen …", role: .destructive) { asksRemoval = true }
            } else {
                LabeledContent("1. Anwendung anlegen") { Link("enablebanking.com", destination: URL(string: "https://enablebanking.com")!) }
                Field(loc("2. Rücksprungadresse"), text: $access.back)
                Field(loc("3. Anwendungs-ID"), text: $app, prompt: Text("aaaaaaaa-bbbb-…"))
                LabeledContent("4. Schlüssel (.pem)") { Button("Datei wählen …") { choosesKey = true } }
            }
            if !problem.isEmpty { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true) }
        } header: { Text(isReady ? "Verbundene Banken" : "Einrichten") } footer: {
            Text(isReady ? "Banken erlauben meist etwa vier Abrufe am Tag und wollen spätestens nach 180 Tagen eine neue Freigabe. FinanzVault liest nur, Überweisungen gehen hier nicht."
                 : "Der Zugang läuft über den Dienst Enable Banking: Du legst dort selbst eine Anwendung an, trägst die Rücksprungadresse ein und verknüpfst deine Konten. Kontostände und Umsätze dieser Konten laufen dann über diesen Dienst.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: load)
        .onChange(of: model.sheet?.id) { load() }
        .onChange(of: AccessBook.shared.arrivals) { load() }
        .fileImporter(isPresented: $choosesKey, allowedContentTypes: [.item]) { result in if case .success(let url) = result { take(url) } }
        .confirmationDialog("PSD2-Zugang entfernen?", isPresented: $asksRemoval) {
            Button("Entfernen", role: .destructive) {
                access.connections.forEach(end)
                OpenBankingAccess.saved = nil
                load()
                model.syncSoon()
            }
        } message: { Text("Schlüssel und Verbindungen werden auf \(AccessBook.shared.isOn ? loc("allen Geräten, die Bankzugänge abgleichen,") : loc("diesem Gerät")) gelöscht. Deine Konten und Umsätze bleiben erhalten.") }
        .confirmationDialog("„\(doomed?.bank ?? "")“ trennen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { connection in
            Button("Trennen", role: .destructive) {
                end(connection)
                access.connections.removeAll { $0.id == connection.id }
                OpenBankingAccess.saved = access
                model.syncSoon()
            }
        } message: { _ in Text("Die Freigabe endet. Deine Konten und Umsätze bleiben erhalten.") }
    }

    private func load() {
        access = model.phase == .unlocked ? OpenBankingAccess.saved ?? OpenBankingAccess() : OpenBankingAccess()
        app = access.app
    }

    /// Also there, as far as it can be reached.
    private func end(_ connection: OpenBankingAccess.Connection) {
        guard let client = try? access.client else { return }
        Task { try? await client.end(connection.id) }
    }

    private func take(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 100_000 else { problem = OpenBankingProblem.key.localizedDescription; return }
        // The file from there is named like the id.
        let name = url.deletingPathExtension().lastPathComponent
        if app.trimmingCharacters(in: .whitespaces).isEmpty, UUID(uuidString: name) != nil { app = name }
        guard UUID(uuidString: app.trimmingCharacters(in: .whitespaces)) != nil else { problem = loc("Trage zuerst die Anwendungs-ID ein."); return }
        let back = access.back.trimmingCharacters(in: .whitespaces)
        guard let home = URL(string: back), home.scheme == "https", home.host() != nil else { problem = loc("Die Rücksprungadresse muss mit https:// beginnen."); return }
        do {
            let pem = String(decoding: data, as: UTF8.self), key = try OpenBankingKey(app: app, pem: pem)
            var new = access
            (new.app, new.pem, new.back) = (key.app, pem, back)
            OpenBankingAccess.saved = new
            problem = OpenBankingAccess.saved == new ? "" : loc("Der Schlüsselbund hat den Zugang nicht gespeichert.")
            load()
            model.syncSoon()
        } catch { problem = error.localizedDescription }
    }

    private func open(_ wish: OpenBankingWish) {
        #if os(iOS)
        // The window cannot open while the settings still close.
        model.showsSettings = false
        Task { try? await Task.sleep(for: .seconds(0.6)); if model.sheet == nil { model.sheet = .openBanking(wish) } }
        #else
        guard model.sheet == nil else { return }
        model.sheet = .openBanking(wish)
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible && !$0.isSheet && $0 !== NSApp.keyWindow }?.makeKeyAndOrderFront(nil)
        #endif
    }
}

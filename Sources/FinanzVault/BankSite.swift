import FinanzVaultKit
import SwiftData
import SwiftUI
import WebKit

/// One website, and the accounts whose statements come from it.
struct BankSite: Identifiable, Equatable {
    let url: URL, name: String, accounts: [UUID]
    var id: String { url.absoluteString }
}

/// The website of a bank in a window of FinanzVault. The person signs in there.
/// The app types nothing there. It takes the files that the person downloads:
/// PDFs go on the shelf, bookings to the import. Only after a click on "Alles
/// holen" or "Einzeln" it looks at the page (PageScan.swift).
@Observable
final class BankBrowser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static weak var current: BankBrowser?
    /// A practice site in tests may be on this Mac without https.
    static var allowsLocal: Bool { Store.isOverridden }
    /// Cookies of bank sites stay apart from everything else, so a bank can recognize this device.
    private static let storeID = UUID(uuidString: "6E1B7C52-6C0B-4E8E-9C57-0B6C2B1F6D11")!

    let site: BankSite
    /// The page, and windows it opened, the last one on top.
    private(set) var views: [WKWebView] = []
    private(set) var host = ""
    private(set) var isSecure = false
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var working = 0
    /// Downloads that came to their end, whatever was in them.
    private(set) var finished = 0
    /// What the last look at the page found, until the person decides.
    var found: [PageDocument]?
    var loop: Task<Void, Never>?
    var wish = PageScan.Wish.statements
    /// After something did not work, see `describe`.
    var report: String?
    @ObservationIgnored var trace: [String] = []
    /// What came before the bookings, for the bar below.
    @ObservationIgnored var summary = ""
    /// PAYBACK points seen while this window was open.
    @ObservationIgnored var lastPoints: Int?
    /// The balance of the card, seen in the same run.
    @ObservationIgnored var lastBalance: Int?
    /// Files with bookings, one window after the other.
    var imports: [ImportDraft] = []
    /// What came in, for the bar below.
    var news = ""
    private(set) var taken = 0
    /// The statement of the last download, new or not.
    @ObservationIgnored private(set) var arrived: UUID?
    var problem: String?
    /// nil: FinanzVault finds the account by the IBAN and the kind of document.
    var account: UUID?
    @ObservationIgnored private(set) weak var model: AppModel?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []
    @ObservationIgnored private var files: [ObjectIdentifier: URL] = [:]

    var top: WKWebView? { views.last }

    init(site: BankSite, model: AppModel) {
        self.site = site
        self.model = model
        super.init()
        Self.current = self
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = Store.isOverridden ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: Self.storeID)
        // Many banks turn away browsers they do not know. This is the engine of Safari.
        settings.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        #if os(iOS)
        // The page as on the Mac, where the menus say in words what "Alles holen" looks for.
        settings.defaultWebpagePreferences.preferredContentMode = .desktop
        #endif
        push(WKWebView(frame: .zero, configuration: settings))
        top?.load(URLRequest(url: site.url))
    }

    static func forgetCookies() async { try? await WKWebsiteDataStore.remove(forIdentifier: storeID) }

    private func push(_ view: WKWebView) {
        (view.navigationDelegate, view.uiDelegate, view.allowsBackForwardNavigationGestures) = (self, self, true)
        views.append(view)
        watch()
    }

    private func watch() {
        watchers = []
        guard let top else { return }
        let update: @Sendable (WKWebView) -> Void = { [weak self] _ in Task { @MainActor in self?.refresh() } }
        watchers = [top.observe(\.url) { v, _ in update(v) }, top.observe(\.isLoading) { v, _ in update(v) }, top.observe(\.canGoBack) { v, _ in update(v) },
                    top.observe(\.canGoForward) { v, _ in update(v) }, top.observe(\.hasOnlySecureContent) { v, _ in update(v) }]
        refresh()
    }

    private func refresh() {
        guard let top else { return }
        (host, isLoading, canGoBack, canGoForward) = (top.url?.host() ?? "", top.isLoading, top.canGoBack, top.canGoForward)
        isSecure = top.url?.scheme == "https" && top.hasOnlySecureContent
    }

    #if os(iOS)
    /// A page for small screens is easier to sign in on.
    var isSmall = false {
        didSet { if isSmall != oldValue { top?.reload() } }
    }
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = isSmall ? .mobile : .desktop
        return (await webView(view, decidePolicyFor: action), preferences)
    }
    #endif

    func closeTop() {
        guard views.count > 1 else { return }
        views.removeLast().stopLoading()
        watch()
    }

    /// Closing the window or locking the app: the page is gone, and so is what was half loaded.
    func end() {
        loop?.cancel()
        views.forEach { $0.stopLoading() }
        (views, watchers) = ([], [])
        for file in files.values { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        files = [:]
    }

    static func isAllowed(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if ["https", "about", "blob", "data"].contains(scheme) { return true }
        return allowsLocal && scheme == "http" && url.host() == "127.0.0.1"
    }

    // MARK: Pages

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard Self.isAllowed(action.request.url) else {
            if action.targetFrame?.isMainFrame != false { problem = "FinanzVault öffnet nur gesicherte Seiten (https)." }
            return .cancel
        }
        return action.shouldPerformDownload ? .download : .allow
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        // A PDF shown on the page is one the person wants to have.
        if response.response.mimeType == "application/pdf" || header.lowercased().hasPrefix("attachment") || !response.canShowMIMEType { return .download }
        return .allow
    }

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { begin(download) }
    func webView(_ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { begin(download) }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { problem = nil }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // Stopped, or it became a download.
        guard error.code != NSURLErrorCancelled, !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
        problem = "Die Seite lässt sich nicht laden: \(error.localizedDescription)"
    }

    func webView(_ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard views.count < 6 else { return nil }
        let new = WKWebView(frame: .zero, configuration: settings)
        push(new)
        return new
    }

    func webViewDidClose(_ view: WKWebView) {
        guard views.count > 1 else { return }
        views.removeAll { $0 === view }
        watch()
    }

    #if os(iOS)
    private func alert(_ text: String, cancel: Bool) async -> Bool {
        var screen = top?.window?.rootViewController
        while let next = screen?.presentedViewController { screen = next }
        guard let screen, !screen.isBeingDismissed else { return false }
        return await withCheckedContinuation { done in
            let box = UIAlertController(title: host, message: String(text.prefix(500)), preferredStyle: .alert)
            if cancel { box.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in done.resume(returning: false) }) }
            box.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume(returning: true) })
            screen.present(box, animated: true)
        }
    }
    #else
    private func alert(_ text: String, cancel: Bool) async -> Bool {
        let box = NSAlert()
        (box.messageText, box.informativeText) = (host, String(text.prefix(500)))
        box.addButton(withTitle: "OK")
        if cancel { box.addButton(withTitle: "Abbrechen") }
        return box.runModal() == .alertFirstButtonReturn
    }
    #endif
    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { _ = await alert(message, cancel: false) }
    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool { await alert(message, cancel: true) }

    // MARK: Downloads

    func track(_ download: WKDownload) { begin(download) }

    private func begin(_ download: WKDownload) {
        download.delegate = self
        working += 1
    }

    /// A folder of its own that only this user can read. The file is deleted as soon as it is on the shelf.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let folder = URL.temporaryDirectory.appending(path: "FinanzVault-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) } catch { return nil }
        let name = suggestedFilename.split(separator: "/").last.map(String.init) ?? "Auszug.pdf"
        let file = folder.appending(path: name.hasPrefix(".") ? "Auszug.pdf" : name)
        files[ObjectIdentifier(download)] = file
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        working -= 1
        finished += 1
        guard let file = files.removeValue(forKey: ObjectIdentifier(download)) else { return }
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // A window that only showed the PDF has done its job.
        if views.count > 1, let top, top.url == nil || top.url?.absoluteString == "about:blank" { closeTop() }
        guard let model, model.phase == .unlocked, let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count < 200_000_000 else { return }
        let found = StatementFile.pdfs(in: data, name: file.lastPathComponent)
        guard !found.isEmpty else { return read(data, file.lastPathComponent) }
        let result = model.take(found, from: site.accounts, chosen: account)
        let hashes = Set(found.map { StatementFile(info: StatementInfo(), pdf: $0.data).info.hash })
        arrived = model.statements.list.first { hashes.contains($0.hash) }?.id
        taken += result.new.count
        news = result.new.isEmpty ? (found.count == 1 ? "Dieser Auszug war schon vorhanden." : "Alle \(found.count) Auszüge waren schon vorhanden.")
            : result.new.count == 1 ? "Hinzugefügt: \(result.titles[0])" : "\(result.new.count) Auszüge hinzugefügt."
    }

    /// Where bookings of this site most likely belong.
    var likely: UUID? {
        let cards = model?.fetch(Account.self).filter { site.accounts.contains($0.uid) && $0.kind == AccountKind.card.rawValue } ?? []
        return account ?? (site.accounts.count == 1 ? site.accounts[0] : cards.count == 1 ? cards[0].uid : nil)
    }

    /// Not a PDF: maybe bookings as CSV or Excel.
    private func read(_ data: Data, _ name: String) {
        news = "„\(name)“ wird gelesen …"
        Task {
            let result = await AppModel.read([(name: name, data: data)])
            guard let model, model.phase == .unlocked, !views.isEmpty else { return }
            guard let file = result.file, file.accounts.contains(where: { !$0.result.bookings.isEmpty }) else { news = "„\(name)“ ist kein PDF und keine Umsatzdatei. Die Datei wurde verworfen."; return }
            imports.append(ImportDraft(name: name, file: file, account: likely))
            news = [summary, "Umsätze gefunden: „\(name)“"].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        working -= 1
        if let file = files.removeValue(forKey: ObjectIdentifier(download)) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        problem = "Der Download hat nicht geklappt: \(error.localizedDescription)"
    }
}

extension AppModel {
    /// Puts downloaded PDFs on the shelf. `accounts` are those the site stands for.
    func take(_ pdfs: [(name: String, data: Data)], from accounts: [UUID], chosen: UUID?) -> (new: Set<UUID>, titles: [String]) {
        openStatements()
        let own = fetch(Account.self), here = own.filter { accounts.contains($0.uid) }, known = own.map { (id: $0.uid, name: $0.name, iban: $0.iban) }
        var new: Set<UUID> = [], titles: [String] = []
        for (name, data) in pdfs {
            var info = StatementInfo()
            StatementGuess.fill(&info, name: name, text: StatementBook.text(data), accounts: known)
            // A card statement names the giro account that pays it. So the kind of document counts more than the IBAN.
            let cards = here.filter { $0.kind == AccountKind.card.rawValue }
            let isCard = name.lowercased().contains(/kreditkarte|abrechnung|statement/) || info.account == nil
            let target = own.first { $0.uid == chosen } ?? (isCard && cards.count == 1 ? cards[0] : nil) ?? own.first { $0.uid == info.account } ?? (here.count == 1 ? here[0] : nil)
            (info.account, info.accountName) = (target?.uid, target?.name ?? "")
            let file = StatementFile(info: info, pdf: data)
            if (try? statements.add(file)) == true { new.insert(file.info.id); titles.append(file.info.title) }
        }
        if !new.isEmpty {
            statements.clearFilters()
            statements.selection = new
            syncSoon()
        }
        return (new, titles)
    }

    /// The websites that are switched on, each with its accounts.
    var bankSites: [BankSite] {
        let accounts = fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
        var out: [BankSite] = []
        for account in accounts {
            guard let plan = statements.plans[account.uid], plan.isOn, plan.source == .website, let url = plan.url else { continue }
            if let i = out.firstIndex(where: { $0.url.host() == url.host() }) { out[i] = BankSite(url: out[i].url, name: out[i].name, accounts: out[i].accounts + [account.uid]) } else {
                out.append(BankSite(url: url, name: Self.siteName(account), accounts: [account.uid]))
            }
        }
        return out
    }

    /// Never an address: the bank, a known company, or the account.
    static func siteName(_ account: Account) -> String {
        let bank = account.bank.trimmingCharacters(in: .whitespaces)
        return bank.isEmpty || bank.contains("://") || bank.wholeMatch(of: /(?i)(www\.)?[\w.-]+\.(de|com|eu|net|org)(\/.*)?/) != nil ? account.bankProvider?.name ?? account.name : bank
    }

    #if os(macOS)
    /// Accounts whose time has come.
    var dueStatements: [Account] {
        fetch(Account.self).filter { statements.plans[$0.uid]?.isDue() == true }.sorted { $0.createdAt < $1.createdAt }
    }

    #endif

    func markLooked(_ accounts: [UUID]) { for id in accounts { statements.plans[id]?.looked = .now } }

    #if os(macOS)
    /// "Jetzt abrufen" for one account, or for all that are due.
    func getStatements(for account: UUID) {
        guard let plan = statements.plans[account] else { return }
        switch plan.source {
        case .website: if let site = bankSites.first(where: { $0.accounts.contains(account) }) { sheet = .bankSite(site) }
        case .bank:
            sheet = nil
            fetchStatements()
        case .downloads:
            statements.watches = true
            lookForStatements()
            sheet = nil
        }
    }

    /// The button on the page: what is due first, then the first way there is.
    func getStatements() {
        openStatements()
        let on = fetch(Account.self).filter { statements.plans[$0.uid]?.isOn == true }.sorted { $0.createdAt < $1.createdAt }
        guard let next = dueStatements.first ?? on.first else { sheet = .statementPlans; return }
        getStatements(for: next.uid)
    }
    #endif
}

#if os(iOS)
private struct WebPage: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ box: UIView, context: Context) {
        guard view.superview !== box else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        view.frame = box.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(view)
    }
}
#else
private struct WebPage: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ box: NSView, context: Context) {
        guard view.superview !== box else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
    }
}
#endif

struct BankSiteSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    let site: BankSite
    @State private var browser: BankBrowser?
    #if os(iOS)
    @Environment(\.scenePhase) private var scene
    #endif

    var body: some View {
        page
            .interactiveDismissDisabled()
            .onAppear { if browser == nil { browser = BankBrowser(site: site, model: model) } }
            // Only while something is read or loaded, not while the person signs in.
            .onChange(of: browser.map { $0.loop != nil || $0.working > 0 } ?? false) { _, busy in
                model.fetching = busy ? browser?.account.map { [$0] } ?? Set(site.accounts) : []
            }
            .onDisappear { browser?.end(); model.fetching = [] }
            .sheet(item: .init(get: { browser?.imports.first.map(ActiveSheet.importing) }, set: { if $0 == nil, browser?.imports.isEmpty == false { browser?.imports.removeFirst() } })) {
                SheetView(sheet: $0).environment(model).themed()
            }
            .sheet(isPresented: .init(get: { browser?.found != nil }, set: { if !$0 { browser?.found = nil } })) {
                if let browser, let found = browser.found { PageDocumentsSheet(documents: found, wish: browser.wish) { browser.loadAll($0) } }
            }
    }

    #if os(iOS)
    private var page: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let browser {
                    if let problem = browser.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").font(.app(.callout)).foregroundStyle(Tone.warning).padding(Space.md)
                        Divider()
                    }
                    if let top = browser.top { WebPage(view: top) }
                    Divider()
                    foot(browser)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let browser {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button("Zurück", systemImage: "chevron.left") { browser.top?.goBack() }.disabled(!browser.canGoBack)
                        more(browser)
                    }
                    ToolbarItem(placement: .principal) { address(browser) }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { model.markLooked(site.accounts); dismiss() } }
            }
        }
        .presentationSizing(.page)
        // The app switcher must not show the account.
        .overlay { if scene != .active { PrivacyCover() } }
    }

    private func more(_ browser: BankBrowser) -> some View {
        @Bindable var browser = browser
        return Menu("Weiteres", systemImage: "ellipsis") {
            Button("Vor", systemImage: "chevron.right") { browser.top?.goForward() }.disabled(!browser.canGoForward)
            Button("Neu laden", systemImage: "arrow.clockwise") { browser.top?.reload() }
            if browser.views.count > 1 { Button("Fenster der Seite schließen", systemImage: "xmark") { browser.closeTop() } }
            Toggle("Seite für kleine Bildschirme", systemImage: "iphone", isOn: $browser.isSmall)
            Section("Einzeln") { single(browser) }.disabled(browser.isLoading || browser.working > 0 || browser.loop != nil)
            if site.accounts.count > 1 { picker(browser).pickerStyle(.menu) }
            if browser.loop == nil, let report = browser.report {
                Button("Diagnose kopieren", systemImage: "doc.on.doc") {
                    // For this device only, and not for long.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": report]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
                    browser.news = Self.copied
                }
            }
        }
    }

    private func foot(_ browser: BankBrowser) -> some View {
        HStack(spacing: Space.md) {
            if browser.working > 0 || browser.loop != nil { ProgressView().controlSize(.small) } else if browser.taken > 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.incomeBar) }
            Text(browser.news.isEmpty ? "Melde dich an und tippe dann auf „Alles holen“." : browser.news)
                .font(.app(.callout)).foregroundStyle(browser.news.isEmpty ? .secondary : .primary).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            if browser.loop != nil { Button("Anhalten") { browser.stopAll() }.buttonStyle(.bordered) } else { all(browser).buttonStyle(.borderedProminent) }
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        .background(.bar)
    }
    #else
    private var page: some View {
        VStack(spacing: 0) {
            if let browser {
                bar(browser)
                Divider()
                if let problem = browser.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).padding(Space.md)
                    Divider()
                }
                if let top = browser.top { WebPage(view: top) }
                Divider()
                footer(browser)
            }
        }
        .frame(width: 1040, height: 720)
        .noInitialFocus()
    }
    #endif

    private static let copied = "Kopiert: nur Aufbau und Knöpfe der Seite, ohne Ziffern, Namen und Beträge."

    /// The real address, so nobody types a password on a wrong page.
    private func address(_ browser: BankBrowser) -> some View {
        HStack(spacing: Space.xs) {
            if browser.isLoading { ProgressView().controlSize(.mini) } else { Image(systemName: browser.isSecure ? "lock.fill" : "lock.open.fill").foregroundStyle(browser.isSecure ? AnyShapeStyle(.secondary) : AnyShapeStyle(Tone.warning)) }
            Text(browser.host).lineLimit(1).truncationMode(.head)
        }
        .font(.app(.callout))
        .help(browser.isSecure ? "Die Verbindung ist gesichert" : "Die Verbindung ist nicht gesichert")
    }

    @ViewBuilder private func single(_ browser: BankBrowser) -> some View {
        Button("Umsätze dieser Seite laden") { Task { await browser.scan(.bookings) } }.help("Auf der offenen Seite die Umsätze als CSV oder Excel laden und importieren")
        Button("Umsätze von der Seite ablesen") { browser.readList() }.help("Für Seiten ohne CSV: liest Datum, Name und Betrag aus der Liste. Du prüfst sie vor dem Import")
        if browser.balanceAccount != nil { Button("Kontostand ablesen") { Task { await browser.readBalance(tells: true) } }.help("Übernimmt den Kontostand der Karte, wenn er auf der offenen Seite steht") }
        if browser.pointsAccount != nil { Button("PAYBACK-Punkte ablesen") { Task { await browser.readPoints(tells: true) } }.help("Liest den Punktestand, wenn er auf der offenen Seite steht") }
        Button("Auszüge dieser Seite laden …") { Task { await browser.scan() } }.help("Auszüge auf der offenen Seite suchen und nacheinander laden")
    }

    private func all(_ browser: BankBrowser) -> some View {
        Button("Alles holen") { if site.isRead { browser.fetchByReading() } else { browser.fetchEverything(bookings: wantsBookings) } }.disabled(browser.isLoading || browser.working > 0)
            .help(site.isRead ? "Nach deiner Anmeldung: liest deine Umsätze von der Seite" : "Nach deiner Anmeldung: sucht die Kontoauszüge\(wantsBookings ? " und Umsätze" : "") selbst und lädt, was neu ist")
    }

    private func picker(_ browser: BankBrowser) -> some View {
        @Bindable var browser = browser
        return Picker("Konto", selection: $browser.account) {
            Text("Konto erkennen").tag(UUID?.none)
            ForEach(accounts.filter { site.accounts.contains($0.uid) }) { Text($0.name).tag(Optional($0.uid)) }
        }
    }

    /// Accounts with FinTS get their bookings from there, which is more exact.
    private var wantsBookings: Bool {
        let links = BankSafe.access?.links.values.compactMap(\.account) ?? []
        return site.accounts.contains { !links.contains($0) }
    }

    #if os(macOS)
    private func bar(_ browser: BankBrowser) -> some View {
        HStack(spacing: Space.md) {
            Button("Zurück", systemImage: "chevron.left") { browser.top?.goBack() }.disabled(!browser.canGoBack)
            Button("Vor", systemImage: "chevron.right") { browser.top?.goForward() }.disabled(!browser.canGoForward)
            Button("Neu laden", systemImage: "arrow.clockwise") { browser.top?.reload() }
            Spacer()
            address(browser).textSelection(.enabled)
            Spacer()
            if browser.views.count > 1 { Button("Fenster der Seite schließen") { browser.closeTop() }.labelStyle(.titleOnly) }
        }
        .labelStyle(.iconOnly).font(.app(.body))
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
    }

    private func footer(_ browser: BankBrowser) -> some View {
        HStack(spacing: Space.md) {
            if browser.working > 0 { ProgressView().controlSize(.small) } else if browser.taken > 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.incomeBar) }
            Text(browser.news.isEmpty ? "Melde dich an und klicke dann auf „Alles holen“. Du kannst Dateien auch selbst anklicken." : browser.news)
                .font(.app(.callout)).foregroundStyle(browser.news.isEmpty ? .secondary : .primary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if browser.loop == nil, let report = browser.report {
                Button("Diagnose kopieren") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    browser.news = Self.copied
                }
                .help("Beschreibt die Knöpfe dieser Seite, damit sich der Fehler finden lässt")
            }
            if browser.loop != nil { Button("Anhalten") { browser.stopAll() } } else {
                Menu("Einzeln") { single(browser) }
                .fixedSize().disabled(browser.isLoading || browser.working > 0)
                all(browser)
            }
            picker(browser).labelsHidden().fixedSize().help("In welches Konto die nächsten Auszüge kommen")
            Button("Fertig") { model.markLooked(site.accounts); dismiss() }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
    }
    #endif
}

/// What would be loaded. Nothing happens before the person says so.
private struct PageDocumentsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let documents: [PageDocument]
    let wish: PageScan.Wish
    let load: ([PageDocument]) -> Void
    @State private var left: Set<Int> = []

    var body: some View {
        let chosen = documents.filter { !left.contains($0.id) }
        #if os(iOS)
        NavigationStack {
            Form { rows }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", role: .cancel) { dismiss() } }
                    if wish == .statements { ToolbarItem(placement: .confirmationAction) { Button("\(chosen.count) laden") { dismiss(); load(chosen) }.disabled(chosen.isEmpty) } }
                }
        }
        #else
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin)
            Form { rows }
            .formStyle(.grouped).fitsContent(max: 460)
            HStack {
                if wish == .statements { Button(left.isEmpty ? "Keine" : "Alle") { left = left.isEmpty ? Set(documents.map(\.id)) : [] } }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if wish == .statements { Button("\(chosen.count) laden") { dismiss(); load(chosen) }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty) }
            }
            .padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(520))
        .noInitialFocus()
        #endif
    }

    private var title: String { wish == .bookings ? "Welcher Knopf lädt die Umsätze?" : documents.count == 1 ? "1 Dokument gefunden" : "\(documents.count) Dokumente gefunden" }

    private var rows: some View {
        Section {
            if wish == .bookings { ForEach(documents) { item in Button(item.label) { dismiss(); load([item]) } } } else { ForEach(documents) { item in
                Toggle(isOn: .init(get: { !left.contains(item.id) }, set: { if $0 { left.remove(item.id) } else { left.insert(item.id) } })) { Text(item.label).lineLimit(2) }
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
            } }
        } footer: {
            Text(wish == .bookings ? "FinanzVault klickt nur diesen einen Knopf an." : "FinanzVault klickt sie nacheinander an. Nimm heraus, was kein Kontoauszug ist. Was schon vorhanden ist, wird nicht doppelt abgelegt.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if os(macOS)
/// Every account with its switch, its source, and how often to look.
struct StatementPlansSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var search = ""
    @State private var hasForgotten = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Einstellungen für Kontoauszüge").font(.app(.title2).weight(.semibold))
                if accounts.count > 5 { TextField("Konto suchen", text: $search).textFieldStyle(.roundedBorder).frame(width: Space.text(240)) }
            }
            .padding([.top, .horizontal], Space.margin)
            Form {
                ForEach(accounts.filter { $0.kind != AccountKind.cash.rawValue && !$0.isPoints && (search.isEmpty || "\($0.name) \($0.bank)".localizedStandardContains(search)) }) { row($0) }
                Section {
                    LabeledContent("Anmeldung bei den Webseiten") {
                        Button(hasForgotten ? "Gelöscht" : "Cookies löschen") { Task { await BankBrowser.forgetCookies(); TakenStatements.forget(); hasForgotten = true } }.disabled(hasForgotten)
                    }
                } footer: {
                    Text("Du meldest dich auf der Seite deiner Bank immer selbst an. FinanzVault speichert kein Passwort. Die Seite liest und bedient es nur, nachdem du auf „Alles holen“ oder „Einzeln“ klickst. Cookies bleiben auf diesem Mac, damit deine Bank ihn wiedererkennt.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped).fitsContent(max: 560)
            HStack { Spacer(); Button("Schließen") { dismiss() }.keyboardShortcut(.defaultAction) }.padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(560))
        .noInitialFocus()
    }

    private func row(_ account: Account) -> some View {
        let plan = Binding(get: { model.statements.plans[account.uid] ?? fresh(account) }, set: { model.statements.plans[account.uid] = $0 })
        return Section {
            Toggle(isOn: plan.isOn) {
                HStack(spacing: Space.sm) {
                    AccountIcon(account: account)
                    Text(account.name).fontWeight(.semibold)
                    Text(account.bank).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if plan.wrappedValue.isOn {
                Picker("Abruf von", selection: plan.source) { ForEach(StatementPlan.Source.allCases, id: \.self) { Text($0.title).tag($0) } }
                if plan.wrappedValue.source == .website {
                    TextField("Adresse", text: plan.address, prompt: Text("https://www.deine-bank.de"))
                    if !plan.wrappedValue.address.isEmpty, plan.wrappedValue.url == nil {
                        Label("Das ist keine gesicherte Adresse (https).", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning)
                    }
                }
                if plan.wrappedValue.source == .downloads {
                    Text("FinanzVault erkennt neue Auszüge in deinen Downloads von selbst.").foregroundStyle(.secondary)
                } else {
                    Picker("Erinnern", selection: plan.rhythm) { ForEach(StatementPlan.Rhythm.allCases, id: \.self) { Text($0.title).tag($0) } }
                    LabeledContent(plan.wrappedValue.looked.map { "Zuletzt \(Day.text($0))" } ?? "Noch nie abgerufen") {
                        Button("Jetzt abrufen") { model.getStatements(for: account.uid) }.disabled(plan.wrappedValue.source == .website && plan.wrappedValue.url == nil)
                    }
                }
            }
        }
        .onChange(of: plan.wrappedValue.isOn && plan.wrappedValue.source == .downloads) { _, on in if on { model.statements.watches = true; model.lookForStatements() } }
    }

    /// The same bank was entered before, or is one of the few known ones.
    private func fresh(_ account: Account) -> StatementPlan {
        var plan = StatementPlan()
        let twin = accounts.first { $0.uid != account.uid && !account.bank.isEmpty && $0.bank == account.bank && model.statements.plans[$0.uid]?.url != nil }
        plan.address = twin.flatMap { model.statements.plans[$0.uid]?.address } ?? StatementPlan.suggestion(for: "\(account.bank) \(account.name)")
        return plan
    }
}
#endif

import FinanzVaultKit
import SwiftData
import SwiftUI
import WebKit

/// One website, and the accounts whose statements come from it.
struct BankSite: Identifiable, Equatable {
    let url: URL, name: String, accounts: [UUID]
    var id: String { url.absoluteString }
    /// Practice sites in tests have a postbox, too.
    static var testsPostbox = false
    /// Where a savings bank keeps statements and letters.
    var postbox: URL? { Self.testsPostbox && url.host() == "127.0.0.1" ? url.appending(path: "postfach") : StatementPlan.postbox(of: url) }
}

/// The website of a bank in a window of FinanzVault. The person signs in there.
/// The app types nothing there, except for a savings bank whose login the person stored (Postbox.swift). It takes the files that the person downloads:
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
    /// The same for the credit at PayPal.
    @ObservationIgnored var lastCredit: Int?
    /// New lines of points since this window opened.
    @ObservationIgnored var gathered = 0
    /// The balance of the card, seen in the same run.
    @ObservationIgnored var lastBalance: Int?
    /// Files with bookings, one window after the other.
    var imports: [ImportDraft] = []
    /// What came in, for the bar below.
    var news = ""
    private(set) var taken = 0
    /// The statement of the last download, new or not.
    @ObservationIgnored var arrived: UUID?
    var problem: String?
    /// While letters of a postbox are loaded: they are told apart from statements, and this is their row.
    @ObservationIgnored var isPostbox = false
    @ObservationIgnored var subject = ""
    /// nil: FinanzVault finds the account by the IBAN and the kind of document.
    var account: UUID?
    @ObservationIgnored private(set) weak var model: AppModel?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []
    @ObservationIgnored private var files: [ObjectIdentifier: URL] = [:]

    var top: WKWebView? { views.last }

    init(site: BankSite, model: AppModel, start: URL? = nil) {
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
        top?.load(URLRequest(url: start ?? site.url))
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
            if action.targetFrame?.isMainFrame != false { problem = loc("FinanzVault öffnet nur gesicherte Seiten (https).") }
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
        problem = loc("Die Seite lässt sich nicht laden: \(error.localizedDescription)")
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
            if cancel { box.addAction(UIAlertAction(title: loc("Abbrechen"), style: .cancel) { _ in done.resume(returning: false) }) }
            box.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume(returning: true) })
            screen.present(box, animated: true)
        }
    }
    #else
    private func alert(_ text: String, cancel: Bool) async -> Bool {
        let box = NSAlert()
        (box.messageText, box.informativeText) = (host, String(text.prefix(500)))
        box.addButton(withTitle: "OK")
        if cancel { box.addButton(withTitle: loc("Abbrechen")) }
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
        guard !found.isEmpty else {
            // The postbox only has letters. What is no PDF is no letter, and nobody waits for a window.
            if !isPostbox { read(data, file.lastPathComponent) }
            return
        }
        let result = model.take(found, from: site.accounts, chosen: account, letter: isPostbox ? subject : nil)
        let hashes = Set(found.map { StatementFile(info: StatementInfo(), pdf: $0.data).info.hash })
        arrived = model.statements.list.first { hashes.contains($0.hash) }?.id
        taken += result.new.count
        news = result.new.isEmpty ? (found.count == 1 ? loc("Dieser Auszug war schon vorhanden.") : loc("Alle \(found.count) Auszüge waren schon vorhanden."))
            : result.new.count == 1 ? loc("Hinzugefügt: \(result.titles[0])") : loc("\(result.new.count) Auszüge hinzugefügt.")
    }

    /// Where bookings of this site most likely belong.
    var likely: UUID? {
        let cards = model?.fetch(Account.self).filter { site.accounts.contains($0.uid) && $0.kind == AccountKind.card.rawValue } ?? []
        return account ?? (site.accounts.count == 1 ? site.accounts[0] : cards.count == 1 ? cards[0].uid : nil)
    }

    /// Not a PDF: maybe bookings as CSV or Excel.
    private func read(_ data: Data, _ name: String) {
        news = loc("„\(name)“ wird gelesen …")
        Task {
            let result = await AppModel.read([(name: name, data: data)])
            guard let model, model.phase == .unlocked, !views.isEmpty else { return }
            guard let file = result.file, file.accounts.contains(where: { !$0.result.bookings.isEmpty }) else { news = loc("„\(name)“ ist kein PDF und keine Umsatzdatei. Die Datei wurde verworfen."); return }
            imports.append(ImportDraft(name: name, file: file, account: likely))
            news = [summary, loc("Umsätze gefunden: „\(name)“")].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        working -= 1
        if let file = files.removeValue(forKey: ObjectIdentifier(download)) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        problem = loc("Der Download hat nicht geklappt: \(error.localizedDescription)")
    }
}

extension AppModel {
    /// Puts downloaded PDFs on the shelf. `accounts` are those the site stands for.
    func take(_ pdfs: [(name: String, data: Data)], from accounts: [UUID], chosen: UUID?, letter: String? = nil) -> (new: Set<UUID>, titles: [String]) {
        openStatements()
        let own = fetch(Account.self), here = own.filter { accounts.contains($0.uid) }, known = own.map { (id: $0.uid, name: $0.name, iban: $0.iban) }
        var new: Set<UUID> = [], titles: [String] = []
        for (name, data) in pdfs {
            var info = StatementInfo()
            let text = StatementBook.text(data)
            StatementGuess.fill(&info, name: name, text: text, accounts: known)
            if let letter {
                let subject = StatementGuess.subject(letter)
                if StatementGuess.isNotice(name: name, subject: subject, text: text) {
                    (info.notice, info.subject, info.number, info.year, info.from) = (true, subject, nil, nil, nil)
                    // The day in the postbox, not some day in the letter.
                    if let day = letter.firstMatch(of: /\b(\d{1,2}\.\d{1,2}\.20\d{2})\b/).flatMap({ Day.parse(String($0.1)) }) { info.to = day }
                }
            }
            // A card statement names the giro account that pays it. So the kind of document counts more than the IBAN.
            let cards = here.filter { $0.kind == AccountKind.card.rawValue }
            let isCard = letter == nil ? name.lowercased().contains(/kreditkarte|abrechnung|statement/) || info.account == nil : (name + letter!).lowercased().contains(/kreditkarte|kartenabrechnung/)
            let target = own.first { $0.uid == chosen } ?? (isCard && cards.count == 1 ? cards[0] : nil) ?? own.first { $0.uid == info.account } ?? (here.count == 1 ? here[0] : nil)
                // A letter without any number most likely belongs to the giro account.
                ?? (info.isNotice ? { let giros = here.filter { $0.kind == AccountKind.giro.rawValue }; return giros.count == 1 ? giros[0] : nil }() : nil)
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
        case .website: 
            guard let site = bankSites.first(where: { $0.accounts.contains(account) }) else { return }
            if canSignIn(site) { sheet = nil; sidebar = .statements; fetchPostbox(site) } else { sheet = .bankSite(site) }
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
            .onAppear {
                guard browser == nil else { return }
                #if os(macOS)
                // Goes on where the visit in the background stopped.
                if let run = model.postbox, run.site == site, !run.browser.views.isEmpty { browser = run.browser; return }
                #endif
                browser = BankBrowser(site: site, model: model)
            }
            #if os(macOS)
            .task(id: browser == nil) { if site.isPayback { await browser?.watchPayback() } }
            #endif
            .task(id: browser == nil) { if site.isRead { await browser?.watchCredit() } }
            // Only while something is read or loaded, not while the person signs in.
            .onChange(of: browser.map { $0.loop != nil || $0.working > 0 } ?? false) { _, busy in
                model.fetching = busy ? browser?.account.map { [$0] } ?? Set(site.accounts) : []
            }
            .onDisappear {
                browser?.end(); model.fetching = []
                #if os(macOS)
                if model.postbox?.browser === browser { model.postbox = nil }
                #endif
            }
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
                        Button(loc("Zurück"), systemImage: "chevron.left") { browser.top?.goBack() }.disabled(!browser.canGoBack)
                        more(browser)
                    }
                    ToolbarItem(placement: .principal) { address(browser) }
                }
                ToolbarItem(placement: .confirmationAction) { Button(loc("Fertig")) { model.markLooked(site.accounts); dismiss() } }
            }
        }
        .presentationSizing(.page)
        // The app switcher must not show the account.
        .overlay { if scene != .active { PrivacyCover() } }
    }

    private func more(_ browser: BankBrowser) -> some View {
        @Bindable var browser = browser
        return Menu(loc("Weiteres"), systemImage: "ellipsis") {
            Button(loc("Vor"), systemImage: "chevron.right") { browser.top?.goForward() }.disabled(!browser.canGoForward)
            Button(loc("Neu laden"), systemImage: "arrow.clockwise") { browser.top?.reload() }
            if browser.views.count > 1 { Button(loc("Fenster der Seite schließen"), systemImage: "xmark") { browser.closeTop() } }
            Toggle(loc("Seite für kleine Bildschirme"), systemImage: "iphone", isOn: $browser.isSmall)
            Section(loc("Einzeln")) { single(browser) }.disabled(browser.isLoading || browser.working > 0 || browser.loop != nil)
            if site.accounts.count > 1 { picker(browser).pickerStyle(.menu) }
            if browser.loop == nil, let report = browser.report {
                Button(loc("Diagnose kopieren"), systemImage: "doc.on.doc") {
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
            Text(browser.news.isEmpty ? loc("Melde dich an und tippe dann auf „Alles holen“.") : browser.news)
                .font(.app(.callout)).foregroundStyle(browser.news.isEmpty ? .secondary : .primary).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            if browser.loop != nil { Button(loc("Anhalten")) { browser.stopAll() }.buttonStyle(.bordered) } else { all(browser).buttonStyle(.borderedProminent) }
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

    private static let copied = loc("Kopiert: nur Aufbau und Knöpfe der Seite, ohne Ziffern, Namen und Beträge.")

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
        if browser.creditAccount != nil { Button("Guthaben ablesen") { Task { await browser.readCredit(tells: true) } }.help("Übernimmt das Guthaben, wenn es auf der offenen Seite steht") }
        if browser.pointsAccount != nil { Button("PAYBACK-Punkte ablesen") { Task { await browser.readPoints(tells: true) } }.help("Liest den Punktestand, wenn er auf der offenen Seite steht") }
        Button("Auszüge dieser Seite laden …") { Task { await browser.scan() } }.help("Auszüge auf der offenen Seite suchen und nacheinander laden")
    }

    private func all(_ browser: BankBrowser) -> some View {
        Button("Alles holen") {
            #if os(macOS)
            if site.postbox != nil, !wantsBookings {
                guard browser.loop == nil else { return }
                browser.loop = Task { _ = await browser.fetchPostbox { browser.news = $0 }; browser.loop = nil }
                return
            }
            #endif
            if site.isRead { browser.fetchByReading() } else { browser.fetchEverything(bookings: wantsBookings) } }.disabled(browser.isLoading || browser.working > 0)
            .help(site.isRead ? "Nach deiner Anmeldung: liest deine Umsätze von der Seite" : "Nach deiner Anmeldung: sucht die Kontoauszüge\(wantsBookings ? loc(" und Umsätze") : "") selbst und lädt, was neu ist")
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
            Text(browser.news.isEmpty ? site.isPayback ? loc("Melde dich an und bleib auf Wunsch angemeldet. Punktestand und Umsätze liest FinanzVault dann von selbst. Siehst du sie noch nicht, öffne „Punktekonto“.") : loc("Melde dich an und klicke dann auf „Alles holen“. Du kannst Dateien auch selbst anklicken.") : browser.news)
                .font(.app(.callout)).foregroundStyle(browser.news.isEmpty ? .secondary : .primary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if browser.loop == nil, let report = browser.report {
                Button("Diagnose kopieren") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    browser.news = site.isPayback ? loc("Kopiert, alle Ziffern sind ausgeblendet. Prüfe vor dem Senden, ob dein Name darin steht.") : Self.copied
                }
                .help("Beschreibt die Knöpfe dieser Seite, damit sich der Fehler finden lässt")
            }
            if site.isPayback, browser.loop == nil {
                Button("Alle Umsätze laden") { browser.gatherPoints() }.disabled(browser.isLoading).help("Blättert die offene Liste bis zum Ende durch und übernimmt die Punkte-Umsätze")
            } else if browser.loop != nil { Button("Anhalten") { browser.stopAll() } } else {
                Menu("Einzeln") { single(browser) }
                .fixedSize().disabled(browser.isLoading || browser.working > 0)
                all(browser)
            }
            if !site.isPayback { picker(browser).labelsHidden().fixedSize().help("In welches Konto die nächsten Auszüge kommen") }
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
                    ToolbarItem(placement: .cancellationAction) { Button(loc("Abbrechen"), role: .cancel) { dismiss() } }
                    if wish == .statements { ToolbarItem(placement: .confirmationAction) { Button(loc("\(chosen.count) laden")) { dismiss(); load(chosen) }.disabled(chosen.isEmpty) } }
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

    private var title: String { wish == .bookings ? loc("Welcher Knopf lädt die Umsätze?") : documents.count == 1 ? loc("1 Dokument gefunden") : loc("\(documents.count) Dokumente gefunden") }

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

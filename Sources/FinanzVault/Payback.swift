#if os(macOS)
import FinanzVaultKit
import SwiftUI
import WebKit

/// The points at payback.de. The person signs in there themselves: the page keeps programs out of the
/// sign-in, and this app does not try to get past that. It may fill in the stored name and password, as a
/// password manager does, but the person presses the buttons. While the person stays signed in, it only reads.
struct PaybackState: Codable, Equatable {
    /// Where the points were found, so the next look goes straight there.
    var page = Self.start
    /// Where the list of points was found, when that is another page.
    var list: String?
    var isOn = false
    /// Signed out, or the site asks for a person. Nothing happens by itself until they sign in again.
    var needsPerson = false
    /// Open the window for the sign-in by itself. nil in what version 4.9 stored.
    var opensItself: Bool?
    /// Only when the person asks. nil means once a day.
    var isManual: Bool?
    var tried: Date?
    /// The whole list was read once. From then on only what is new. A new name since 6.1: the reader
    /// before it missed lines, so everything is read once more.
    var hasAll: Bool?
    private enum CodingKeys: String, CodingKey { case page, list, isOn, needsPerson, opensItself, isManual, tried, hasAll = "hasEveryLine" }

    static let start = "https://www.payback.de/punktekonto"
    /// Name and password go into pages of this host only.
    static var host: String { BankSite.testPayback?.host() ?? "www.payback.de" }
    private static let key = "payback"
    private static var memory: PaybackState?
    static var saved: PaybackState {
        get { (Store.isOverridden ? memory : UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(PaybackState.self, from: $0) }) ?? PaybackState() }
        set { if Store.isOverridden { memory = newValue } else { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) } }
    }
}

/// One look at the page.
struct PaybackLook: Equatable {
    var points: Int?, isSignedOut = false, wantsPerson = false
    /// What the page says about points, every digit hidden, for a report.
    var words: [String] = []
}

extension BankSite {
    static var testPayback: URL?
    var isPayback: Bool { url.host()?.lowercased().hasSuffix("payback.de") == true || Self.testPayback.map { url.host() == $0.host() && url.port == $0.port } == true }
}

extension PageScan {
    /// Clicks and types nothing.
    static let payback = """
    (() => {
    \(tools)
      const login = all(document, "input").some(f => seen(f) && (f.type === "password" || f.name === "loginAlias" || f.autocomplete === "username"))
        || all(document, controls).some(b => seen(b) && /^(einloggen|anmelden|login|jetzt einloggen)$/i.test(said(b)));
      const wall = /just a moment|nur einen moment|attention required/i.test(document.title) || [...document.querySelectorAll("iframe")].some(f => /challenges\\.cloudflare\\.com/.test(f.src) && seen(f));
      const list = all(document, "*").filter(el => !/^(SCRIPT|STYLE|NOSCRIPT)$/.test(el.tagName) && /°\\s?P|punkt/i.test(el.textContent) && /\\d/.test(el.textContent) && seen(el))
        .map(el => ({ text: clean(el.innerText), head: !!el.closest("header, nav, [role=banner]") })).filter(t => t.text.length > 0 && t.text.length < 140);
      return { login, wall, texts: list.slice(0, 200).map(t => t.text), head: list.filter(t => t.head).slice(0, 40).map(t => t.text) };
    })()
    """
}

extension BankBrowser {
    func lookAtPayback() async -> PaybackLook? {
        guard let page = top, !page.isLoading, Self.isAllowed(page.url), page.url?.host()?.lowercased().hasSuffix("payback.de") == true || site.isPayback && Self.allowsLocal,
              let raw = try? await page.evaluateJavaScript(PageScan.payback, in: nil, contentWorld: PageScan.world) as? [String: Any] else { return nil }
        var look = PaybackLook()
        (look.isSignedOut, look.wantsPerson) = (raw["login"] as? Bool ?? false, raw["wall"] as? Bool ?? false)
        look.words = Array(Set((raw["texts"] as? [String] ?? []).filter { $0.count < 60 }.map { $0.replacing(/[0-9]/, with: "#") })).sorted().prefix(30).map(\.self)
        if !look.isSignedOut, !look.wantsPerson { look.points = PaybackPoints.readOwnPage(raw["texts"] as? [String] ?? [], head: raw["head"] as? [String] ?? []) }
        return look
    }

    /// In the window of the person: waits for them to sign in and takes the points as soon as they show.
    func watchPayback() async {
        var inside = 0, filled: Set<String> = []
        let login = SiteLogin.load(PaybackState.host)
        while !Task.isCancelled, !views.isEmpty {
            _ = await wait(Store.isOverridden ? 0.2 : 1.5) { false }
            let look = await lookAtPayback()
            if look?.isSignedOut == true, let login { await fillIn(login, &filled) }
            guard let points = look?.points, let model, model.phase == .unlocked else {
                // Signed in for a while, and still nothing that is clearly the state.
                if let look, !look.isSignedOut, !look.wantsPerson { inside += 1 }
                if inside > 12, let look {
                    report = "FinanzVault, PAYBACK\nSeite: \((top?.url?.path ?? "").replacing(/[0-9]/, with: "#"))\n" + look.words.joined(separator: "\n")
                    news = loc("Hier finde ich keinen eindeutigen Punktestand. Öffne dein „Punktekonto“.")
                }
                continue
            }
            report = nil
            // The same number twice, or the page still counts up.
            _ = await wait(Store.isOverridden ? 0.2 : 1.5) { false }
            guard await lookAtPayback()?.points == points, model.setPoints(points) else { continue }
            lastPoints = points
            var state = PaybackState()
            let old = PaybackState.saved
            (state.isOn, state.tried, state.list, state.opensItself, state.isManual, state.hasAll) = (true, .now, old.list, old.opensItself, old.isManual, old.hasAll)
            state.page = place ?? state.page
            PaybackState.saved = state
            model.closePayback()
            news = loc("\(points.formatted(.number.locale(german))) Punkte übernommen.")
            break
        }
        // The list may be here or on another page the person opens, and grows while they scroll.
        var last = -1, isTold = false, done: Set<String> = []
        while !Task.isCancelled, !views.isEmpty {
            let lines = loop == nil ? await pointLines() : []
            if !lines.isEmpty, lines.count == last {
                keepPoints(lines)
                isTold = true
                // Everything there is, without another click. Once for each page the person opens.
                if PaybackState.saved.hasAll != true, done.insert(place ?? "").inserted { gatherPoints() }
            } else if !isTold, loop == nil { news = (lastPoints.map { loc("\($0.formatted(.number.locale(german))) Punkte übernommen. ") } ?? "") + loc("Öffne jetzt deine Umsätze, FinanzVault liest sie mit.") }
            last = lines.count
            _ = await wait(Store.isOverridden ? 0.2 : 1.5) { false }
        }
    }

    /// Fills each field once and presses nothing: a refused password must not go out again unseen.
    private func fillIn(_ login: SiteLogin, _ filled: inout Set<String>) async {
        guard let page = top, let state = await signInState(on: page) else { return }
        for (name, id, text, secret) in [("user", state.user, login.user, false), ("password", state.pin, login.pin, true)] where !text.isEmpty && !filled.contains(name) {
            guard let id else { continue }
            filled.insert(name)
            if await type(text, into: id, secret: secret, host: login.host, on: page) == "ok" {
                news = secret ? loc("Passwort eingetragen. Klick jetzt auf „Einloggen“.") : loc("Anmeldename eingetragen. Klick jetzt auf „Weiter“.")
            } else { news = loc("Dieses Feld füllt FinanzVault nicht aus, weil die Seite anders aussieht als erwartet. Trag es bitte selbst ein.") }
        }
    }

    /// The page without what the site hangs on to it.
    private var place: String? {
        guard let url = top?.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        (parts.query, parts.fragment) = (nil, nil)
        return parts.string
    }

    func pointLines() async -> [PointLine] {
        guard let page = top, !page.isLoading, let look = await lookAtPayback(), !look.isSignedOut, !look.wantsPerson else { return [] }
        return await points(on: page).lines
    }

    /// What the page shows now. The reading is work for another thread.
    func points(on page: WKWebView) async -> (lines: [PointLine], last: Int?, page: PointNode) {
        let node = PointNode(try? await page.evaluateJavaScript(PageScan.pointTree, in: nil, contentWorld: PageScan.world)) ?? .box([])
        let (lines, last) = await Task.detached { PointList.read(node) }.value
        return (lines, last, node)
    }

    private func keepPoints(_ lines: [PointLine]) {
        guard let model, model.phase == .unlocked else { return }
        gathered += model.takePoints(lines)
        noteList()
        news = (lastPoints.map { loc("\($0.formatted(.number.locale(german))) Punkte und ") } ?? "") + (gathered == 1 ? loc("1 neuer Umsatz") : loc("\(gathered) neue Umsätze")) + loc(" übernommen.")
    }

    /// The next look goes straight to the page with the list.
    func noteList() {
        var state = PaybackState.saved
        if let place, place != state.page, place != state.list { state.list = place; PaybackState.saved = state }
    }

    /// The whole list, in the window of the person.
    func gatherPoints() {
        guard loop == nil, let page = top else { return }
        report = nil
        loop = Task {
            let (all, seen, isWhole) = await wholeList(on: page) { self.news = loc("Lese die Umsätze … \($0)") }
            loop = nil
            // Always there: only the person sees whether a line is missing.
            report = await describe(page) + "\nPunkteliste: \(all.count) gelesen\n" + PointList.outline(seen).joined(separator: "\n")
            if all.isEmpty {
                news = loc("Hier finde ich keine Umsätze mit Datum und Punkten. Öffne die Umsätze in deinem „Punktekonto“.")
            } else {
                keepPoints(all)
                if isWhole { noteWhole() }
                news = loc("\(all.count) Umsätze auf der Webseite gelesen, \(gathered) davon neu. Fehlt etwas, klick auf „Diagnose kopieren“.")
            }
        }
    }

    func noteWhole() {
        var state = PaybackState.saved
        state.hasAll = true
        PaybackState.saved = state
    }

    /// Goes through every time the page offers and every page of the list. With `known` it stops where the list meets what is already here.
    func wholeList(on page: WKWebView, known: Set<UUID>? = nil, tell: @MainActor (Int) -> Void = { _ in }) async -> (lines: [PointLine], seen: PointNode, isWhole: Bool) {
        var all: [PointLine] = [], seen = PointNode.box([]), pressed: [String] = []
        let pause = Store.isOverridden ? 0.3 : 1.2, account = site.accounts.first ?? UUID()
        /// To the end of what is open now. False when it was stopped or the page asks for the person.
        func toTheEnd() async -> Bool {
            var quiet = 0, patience = 3
            for _ in 0..<400 {
                if Task.isCancelled || views.isEmpty { return false }
                if let look = await lookAtPayback(), look.isSignedOut || look.wantsPerson { return false }
                let now = await points(on: page), more = PointList.merged(all, now.lines)
                if !now.lines.isEmpty || all.isEmpty { seen = now.page }
                quiet = more.count > all.count ? 0 : quiet + 1
                all = more
                tell(all.count)
                // The newest stands on top: once the last line is known, so is everything after it.
                if let known, let last = PointList.named(now.lines, account: account).last, known.contains(last.id) { return true }
                if quiet > patience { return true }
                if let next = try? await page.evaluateJavaScript(PageScan.morePoints(now.last, done: pressed), in: nil, contentWorld: PageScan.world) as? [String: Any], let id = next["id"] as? Int {
                    // A year may pass without points, and the whole list may take a while to come.
                    if next["back"] as? Bool == true { patience = 12 }
                    if let once = next["once"] as? String, !once.isEmpty { pressed.append(once); quiet = 0; patience = max(patience, 6) }
                    _ = await click(id, on: page)
                }
                _ = await wait(pause) { false }
                _ = await wait(10) { !page.isLoading }
            }
            return false
        }
        func times() async -> (names: [String], now: Int)? {
            guard let raw = try? await page.evaluateJavaScript(PageScan.pointSpans, in: nil, contentWorld: PageScan.world) as? [String: Any], let names = raw["names"] as? [String] else { return nil }
            return (names, raw["now"] as? Int ?? -1)
        }
        func everyTime(_ names: [String]) async -> Bool {
            // What is open now may be gone after the choice.
            all = PointList.merged(all, await points(on: page).lines)
            for name in PointList.spans(names).map({ names[$0] }) {
                // The page may have drawn its choices again since.
                guard !Task.isCancelled, let now = await times(), let index = now.names.firstIndex(of: name) else { return false }
                if now.now != index {
                    if let id = try? await page.evaluateJavaScript(PageScan.chooseSpan(index), in: nil, contentWorld: PageScan.world) as? Int, id >= 0 { _ = await click(id, on: page) }
                    _ = await wait(pause) { false }
                    _ = await wait(10) { !page.isLoading }
                }
                if await !toTheEnd() { return false }
            }
            return true
        }
        if known != nil { let done = await toTheEnd(); return (all, seen, done && !all.isEmpty) }
        var handled: Set<[String]> = [], isWhole = true
        // A short list may lead to the whole one on another page, with choices of its own.
        for _ in 0..<3 {
            let clicks = pressed.count
            if let names = await times()?.names, !PointList.spans(names).isEmpty, handled.insert(names).inserted { isWhole = await everyTime(names) } else { isWhole = await toTheEnd() }
            if !isWhole || pressed.count == clicks { break }
        }
        if all.isEmpty, !Task.isCancelled { isWhole = await toTheEnd() }
        return (all, seen, isWhole && !all.isEmpty)
    }
}

/// A look at the points without a window. Loads one page and reads it.
@Observable
final class PaybackRun {
    enum Phase: Equatable { case working, done, needsPerson, failed }
    private(set) var phase = Phase.working
    private(set) var text = loc("Punktestand wird abgelesen …")
    @ObservationIgnored private let browser: BankBrowser
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private weak var model: AppModel?

    init(site: BankSite, model: AppModel) {
        self.model = model
        browser = BankBrowser(site: site, model: model)
        if let view = browser.top { window = NSWindow.unseen(view) }
        task = Task { [weak self] in await self?.run() }
    }

    func close() {
        task?.cancel()
        browser.end()
        window?.orderOut(nil)
        window = nil
    }

    private func run() async {
        var state = PaybackState.saved, last: PaybackLook?
        state.tried = .now
        PaybackState.saved = state
        let end = ContinuousClock.now + .seconds(Store.isOverridden ? 5 : 30)
        while ContinuousClock.now < end, !Task.isCancelled {
            _ = await browser.wait(Store.isOverridden ? 0.2 : 1.5) { false }
            guard let look = await browser.lookAtPayback() else { continue }
            defer { last = look }
            // Pages come in pieces: only what stays the same counts.
            guard look == last else { continue }
            if let points = look.points {
                guard let model, model.setPoints(points) else { return finish(.failed, loc("Es gibt kein Konto für PAYBACK-Punkte mehr.")) }
                var lines = await browser.pointLines()
                if let list = state.list.flatMap(StatementPlan.url), list.host() == browser.site.url.host(), let page = browser.top {
                    page.load(URLRequest(url: list))
                    _ = await browser.wait(2) { page.isLoading }
                    for _ in 0..<12 where !Task.isCancelled {
                        _ = await browser.wait(Store.isOverridden ? 0.2 : 1.5) { false }
                        let next = await browser.pointLines()
                        if !next.isEmpty { lines = next; break }
                    }
                }
                if !Task.isCancelled, let page = browser.top {
                    let here = Set(model.fetch(PointEntry.self).map(\.uid)), isKnown = PaybackState.saved.hasAll == true && !here.isEmpty
                    let whole = await browser.wholeList(on: page, known: isKnown ? here : nil) { self.text = loc("Umsätze werden geladen … \($0)") }
                    lines = PointList.merged(lines, whole.lines)
                    if whole.isWhole { browser.noteWhole() }
                    if !whole.lines.isEmpty { browser.noteList() }
                }
                guard !Task.isCancelled, model.phase == .unlocked else { return }
                let new = model.takePoints(lines)
                return finish(.done, loc("\(points.formatted(.number.locale(german))) Punkte, \(new == 0 ? loc("keine neuen Umsätze") : new == 1 ? loc("1 neuer Umsatz") : loc("\(new) neue Umsätze"))."))
            }
            if look.isSignedOut || look.wantsPerson {
                state.needsPerson = true
                PaybackState.saved = state
                return finish(.needsPerson, look.isSignedOut ? loc("PAYBACK hat dich abgemeldet. Bitte neu anmelden.") : loc("PAYBACK möchte sehen, dass du es bist. Bitte öffne das Fenster."))
            }
        }
        guard !Task.isCancelled else { return }
        finish(.failed, browser.problem ?? loc("Auf der Seite von PAYBACK steht kein eindeutiger Punktestand."))
    }

    private func finish(_ phase: Phase, _ text: String) {
        (self.phase, self.text) = (phase, text)
        browser.end()
        window?.orderOut(nil)
        window = nil
    }
}

extension NSWindow {
    /// A page needs a window to live in. This one is far outside the screen.
    static func unseen(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -6_000, y: -6_000, width: 1_200, height: 1_000), styleMask: .borderless, backing: .buffered, defer: false)
        (window.isReleasedWhenClosed, window.isExcludedFromWindowsMenu, window.ignoresMouseEvents) = (false, true, true)
        window.collectionBehavior = [.transient, .ignoresCycle]
        let box = NSView(frame: CGRect(x: 0, y: 0, width: 1_200, height: 1_000))
        window.contentView = box
        (view.frame, view.autoresizingMask) = (box.bounds, [.width, .height])
        box.addSubview(view)
        window.orderBack(nil)
        return window
    }
}

extension AppModel {
    /// The account that holds the points. False when there is none.
    func setPoints(_ points: Int) -> Bool {
        guard phase == .unlocked, let account = fetch(Account.self).filter(\.isPoints).min(by: { $0.createdAt < $1.createdAt }) else { return false }
        (account.points, account.pointsDay) = (points, .now)
        save()
        return true
    }

    private func paybackSite(_ page: String) -> BankSite? {
        guard let account = fetch(Account.self).filter(\.isPoints).min(by: { $0.createdAt < $1.createdAt }), let url = BankSite.testPayback ?? StatementPlan.url(page) else { return nil }
        return BankSite(url: url, name: "PAYBACK", accounts: [account.uid])
    }

    /// The window where the person signs in.
    func connectPayback() {
        guard sheet == nil, let site = paybackSite(PaybackState.saved.page) else { return }
        closePayback()
        sheet = .bankSite(site)
    }

    func fetchPayback() {
        guard phase == .unlocked, payback?.phase != .working, let site = paybackSite(PaybackState.saved.page) else { return }
        closePayback()
        payback = PaybackRun(site: site, model: self)
    }

    /// What the button does: read the points, or open the window for the sign-in when that is needed first.
    func refreshPayback() {
        let state = PaybackState.saved
        if state.isOn, !state.needsPerson { fetchPayback() } else { connectPayback() }
    }

    /// Reads every line again, also those that are long here.
    func readPaybackAgain() {
        var state = PaybackState.saved
        state.hasAll = nil
        PaybackState.saved = state
        refreshPayback()
    }

    func closePayback() { payback?.close(); payback = nil }

    /// Once a day, as long as the person is signed in there.
    func lookAtPayback(now: Date = .now) {
        var state = PaybackState.saved
        guard state.isManual != true else { return }
        if state.isOn, state.needsPerson, state.opensItself == true, sheet == nil, SiteLogin.load(PaybackState.host)?.isComplete == true, !(state.tried.map { Day.calendar.isDate($0, inSameDayAs: now) } ?? false), !Store.isOverridden || BankSite.testPayback != nil {
            // Once a day, so nobody has to close it again and again.
            state.tried = now
            PaybackState.saved = state
            return connectPayback()
        }
        guard state.isOn, !state.needsPerson, payback?.phase != .working, !(state.tried.map { Day.calendar.isDate($0, inSameDayAs: now) } ?? false), !Store.isOverridden || BankSite.testPayback != nil else { return }
        fetchPayback()
    }

    func forgetPayback() {
        closePayback()
        SiteLogin.remove(PaybackState.host)
        PaybackState.saved = PaybackState()
    }
}

/// What the last look brought, below the number of points.
struct PaybackNews: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let run = model.payback {
            HStack(spacing: Space.sm) {
                switch run.phase {
                case .working: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.incomeBar)
                case .needsPerson, .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Tone.warning)
                }
                Text(run.text).fixedSize(horizontal: false, vertical: true)
            }
        } else if PaybackState.saved.isOn, PaybackState.saved.needsPerson {
            Label("PAYBACK hat dich abgemeldet. Bitte neu anmelden.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning)
        }
    }
}

/// In the toolbar above the points, like the button of every other account.
struct PaybackButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Menu {
            Button("PAYBACK öffnen …") { model.connectPayback() }
            Button("Alle Umsätze neu einlesen") { model.readPaybackAgain() }
            Divider()
            Button("Aktualisierung einstellen …") { model.settingsTab = .refresh; openSettings() }
        } label: { Label("Abrufen", systemImage: BankSymbol.fetch).toolLabel() } primaryAction: { model.refreshPayback() }
            .disabled(model.payback?.phase == .working)
            .help("Punktestand und Umsätze bei PAYBACK abrufen (⇧⌘B). Beim ersten Mal meldest du dich dort an")
    }
}

/// In the settings, with all other accounts.
struct PaybackSettings: View {
    @Environment(AppModel.self) private var model
    @State private var state = PaybackState.saved
    @State private var editsLogin = false
    @State private var hasLogin = SiteLogin.load(PaybackState.host) != nil

    var body: some View {
        Section {
            Picker("Automatisch aktualisieren", selection: .init(get: { state.isManual != true }, set: { state.isManual = $0 ? nil : true; PaybackState.saved = state })) {
                Text("Nie").tag(false)
                Text("Einmal am Tag").tag(true)
            }
            LabeledContent("Verbindung") {
                if state.isOn, !state.needsPerson { Button("Trennen") { model.forgetPayback(); load() } } else {
                    Button(state.isOn ? "Neu anmelden …" : "Mit PAYBACK verbinden …") { model.leaveSettings { model.connectPayback() } }.disabled(model.sheet != nil)
                }
            }
            LabeledContent("Anmeldedaten") { Button(hasLogin ? "Ändern …" : "Hinterlegen …") { editsLogin = true } }
            if state.isOn, !state.needsPerson {
                LabeledContent("Alle Umsätze") { Button("Neu einlesen") { model.leaveSettings { model.readPaybackAgain() } }.disabled(model.payback?.phase == .working) }
            }
        } header: { Text("PAYBACK") } footer: {
            Text("Du meldest dich selbst bei PAYBACK an. Solange du dort angemeldet bleibst, liest FinanzVault Punktestand und Umsätze ab.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $editsLogin, onDismiss: load) { PaybackLoginSheet().environment(model).themed() }
        .onAppear(perform: load)
        .onChange(of: model.sheet?.id) { load() }
        .onChange(of: model.payback?.phase) { load() }
    }

    private func load() { (state, hasLogin) = (PaybackState.saved, SiteLogin.load(PaybackState.host) != nil) }
}

/// Name and password for payback.de, only in the keychain of this Mac.
struct PaybackLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""
    @State private var opens = true
    @State private var isSaved = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Anmeldedaten für PAYBACK").font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin)
            Form {
                Section {
                    TextField("E-Mail oder Kundennummer", text: $user).textContentType(.username)
                    SecureField("Passwort", text: $password)
                    Toggle("Fenster von selbst öffnen, wenn ich abgemeldet bin", isOn: $opens)
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning) }
                } footer: {
                    Text("Die Daten liegen nur im Schlüsselbund dieses Macs und kommen nur auf \(PaybackState.host) in die Felder. PAYBACK prüft bei der Anmeldung, ob ein Mensch davor sitzt. Auf „Weiter“ und „Einloggen“ klickst du deshalb selbst. Das Fenster öffnet sich höchstens einmal am Tag.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped).fitsContent(max: 520)
            HStack {
                if isSaved { Button("Entfernen", role: .destructive) { SiteLogin.remove(PaybackState.host); dismiss() } }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sichern", action: save).keyboardShortcut(.defaultAction).disabled(user.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
            .padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(480))
        .noInitialFocus()
        .onAppear {
            guard let login = SiteLogin.load(PaybackState.host) else { return }
            (user, password, isSaved, opens) = (login.user, login.pin, true, PaybackState.saved.opensItself ?? true)
        }
    }

    private func save() {
        let login = SiteLogin(host: PaybackState.host, user: user.trimmingCharacters(in: .whitespacesAndNewlines), pin: password)
        guard login.save() else { problem = loc("Der Schlüsselbund hat die Daten nicht gespeichert."); return }
        var state = PaybackState.saved
        state.opensItself = opens
        PaybackState.saved = state
        dismiss()
    }
}
#endif

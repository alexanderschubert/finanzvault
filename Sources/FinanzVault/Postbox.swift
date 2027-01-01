#if os(macOS)
import FinanzVaultKit
import SwiftUI
import WebKit

/// How FinanzVault signs in at the website of a savings bank. Only in the keychain of
/// this Mac: not in the database, a backup, `AccessSync`, or a message.
struct SiteLogin: Codable, Equatable {
    /// The PIN goes to exactly this host and to no other.
    var host = "", user = "", pin = ""
    /// Set right before the PIN is sent and cleared once the bank let us in. While it is set,
    /// nothing signs in by itself: three wrong PINs lock the access.
    var isUnproven: Bool?
    /// The last run without a click.
    var tried: Date?

    var isComplete: Bool { !host.isEmpty && !user.isEmpty && !pin.isEmpty }
    static func load(_ host: String) -> SiteLogin? { BankSafe.item("site." + host.lowercased()) }
    @discardableResult func save() -> Bool { BankSafe.keep("site." + host.lowercased(), self) }
    static func remove(_ host: String) { BankSafe.drop("site." + host.lowercased()) }
}

/// What the page shows while signing in.
struct SignInState: Equatable {
    var user: Int?, pin: Int?, go: Int?, consent: Int?
    var isInside = false, asksApproval = false
    var problem = ""
}

/// Questions to the pages of a savings bank. Everything runs in the app's own world, so the page cannot listen.
enum PostboxScan {
    /// Clicks nothing and types nothing.
    static let state = """
    (() => {
    \(PageScan.tools)
      const add = el => el ? (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1 : null;
      const fields = all(document, "input").filter(seen);
      const pin = fields.find(f => f.type === "password");
      const user = fields.find(f => /^(text|email|)$/.test(f.getAttribute("type") || "") && (f.autocomplete === "username" || /anmeldename|legitimations|benutzername/i.test([...(f.labels || [])].map(l => l.innerText).join(" "))));
      const form = (pin || user)?.form;
      const go = form ? all(form, "button, input[type=submit]").find(b => seen(b) && b.tabIndex >= 0 && /^(weiter|anmelden|login|einloggen)$/i.test(clean(b.innerText || b.value))) : null;
      // Only what is necessary, never "Zustimmen".
      const consent = all(document, controls).find(b => seen(b) && /^(ablehnen|alle ablehnen|nur (notwendige|erforderliche)( cookies)?)$/i.test(said(b)) && /cookie/i.test(b.closest("[class*=cookie], [class*=privacy], [class*=consent], [role=dialog], section, div")?.parentElement?.innerText || ""));
      const isInside = !pin && !user && all(document, controls).some(b => /^(abmelden|logout|ausloggen)\\b/i.test(said(b)) || /logout|abmelden/i.test(b.getAttribute("href") || ""));
      const text = clean(document.body?.innerText).slice(0, 6000);
      const errors = all(document, ".msgerror, [role=alert], [class*=error]").filter(seen).map(e => clean(e.innerText)).filter(t => t.length > 8 && t.length < 400);
      const refused = text.match(/[^.!]{0,120}(anmeldung (ist )?(fehlgeschlagen|nicht möglich)|falsche? pin|pin (ist )?(falsch|gesperrt|ungültig|nicht korrekt)|zugang (ist |wurde )?gesperrt|anmeldedaten .{0,20}(falsch|nicht korrekt|ungültig)|fehlversuch)[^.!]{0,120}/i);
      const asks = /pushtan|freigabe-?app|push-?tan-?app/i.test(text) && /(gib|geben sie|bestätigen sie|bestätige|freigeben|freigabe|öffnen sie)/i.test(text);
      return { user: add(user), pin: add(pin), go: add(go), consent: add(consent), isInside, asksApproval: asks && !pin && !user && !isInside, problem: (refused ? refused[0].trim() : errors[0] || "").slice(0, 240) };
    })()
    """

    /// Types into one field of the sign-in form. The page itself is asked once more where it is and where
    /// the form goes, in the same moment. `text` is an argument, never part of a script.
    static let type = """
    \(PageScan.tools)
    const d = (window.__documents || [])[id];
    if (!d || !d.el.isConnected || window.top !== window || location.host !== host) return "place";
    if (location.protocol !== "https:" && !(local && location.hostname === "127.0.0.1")) return "place";
    const el = d.el, form = el.form;
    if (!form || el.ownerDocument !== document || !seen(el) || (secret ? el.type !== "password" : el.type === "password")) return "field";
    const goal = new URL(form.getAttribute("action") || location.href, location.href);
    if (goal.host !== host || goal.protocol !== location.protocol || form.method.toLowerCase() !== "post") return "form";
    el.focus();
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(el, text);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    return el.value === text ? "ok" : "field";
    """

    /// The letters in the postbox: one control for each row, a download if there is one, else the subject.
    static let letters = """
    (() => {
    \(PageScan.tools)
      const other = /such|filter|sortier|anwenden|zurücksetzen|kalender|hilfe|einstellung|antwort|neue nachricht|verfassen|drucken|ablage|verschieb|markier|auswähl|ordner|vorherige|nächste|\\bseite\\b|mehr aktionen|abmelden/i;
      const line = "tr, li, article, [role=row], [role=listitem]", rows = new Map(), hidden = new Set();
      for (const el of all(document, controls)) {
        if (!seen(el) || inMenu(el)) continue;
        let row = null;
        for (let p = el, n = 0; p && n < 10; p = p.parentElement, n++) {
          const text = clean(p.innerText);
          if (text.length > 400 || p.querySelectorAll(controls).length > 8) break;
          if (dated.test(text)) { row = p.closest(line) || p; break; }
        }
        if (!row || clean(row.innerText).length > 400) continue;
        const twins = row.matches(line) || row.className && [...(row.parentElement?.children || [])].filter(x => x !== row && x.className === row.className).length > 0;
        const href = el.tagName === "A" ? el.href || "" : "", own = words(el), short = said(el);
        const isFile = file.test(href) || el.hasAttribute("download"), loads = action.test(own) || /\\bpdf\\b/i.test(own);
        if (!twins && !isFile && !loads) continue;
        if (bad.test(own)) { hidden.add(row); continue; }
        if (href && !/^(https?|blob|javascript):/i.test(href) || !isFile && !loads && (other.test(own) || short.length < 4)) continue;
        const score = isFile ? 4 : loads ? 3 : /öffnen|anzeigen|ansehen/i.test(own) ? 2 : 1, old = rows.get(row);
        if (!old || score > old.score || score === 1 && old.score === 1 && short.length > old.short.length) rows.set(row, { el, score, short, url: isFile && /^https?:/i.test(href) ? href : "" });
      }
      const out = [...rows].slice(0, 300).map(([row, r]) => {
        const copy = row.cloneNode(true);
        copy.querySelectorAll("script, style, svg, input, select").forEach(x => x.remove());
        // Not the words of its buttons, only the subject.
        copy.querySelectorAll(controls).forEach(x => { const t = clean(x.textContent); if (t.length < 30 && (bad.test(t) || action.test(t) || /^(dokument )?(öffnen|anzeigen|ansehen|antworten|drucken|mehr|pdf)$/i.test(t))) x.remove(); });
        const text = clean([...copy.querySelectorAll("*")].filter(x => !x.children.length).map(x => x.textContent).join(" ") || copy.textContent);
        return { el: r.el, label: text.slice(0, 200), url: r.url };
      });
      all(document, "*").forEach(x => { if (x.__asked || x.__known) x.__asked = x.__known = false; });
      window.__documents = out;
      return { list: out.map((d, i) => ({ id: i, label: d.label, url: d.url })), left: [...hidden].filter(r => !rows.has(r)).length };
    })()
    """

    /// The PDF of a letter that was just opened, on a page of its own, in a window, or below its row.
    static let attachment = """
    (() => {
    \(PageScan.tools)
      const box = all(document, "[role=dialog], dialog[open], [aria-modal=true]").filter(b => seen(b) && !b.__known).pop(), isFresh = !window.__labels;
      const wanted = /\\bpdf\\b|anhang|anlage|dokument (öffnen|anzeigen|laden|herunterladen)|herunterladen|download/i;
      const list = all(box || document, controls).filter(el => seen(el) && !el.__asked && (box || !inMenu(el)) && (box || isFresh || !el.__known) && !bad.test(words(el))
        && (el.tagName === "A" && file.test(el.href || "") || el.hasAttribute("download") || wanted.test(words(el))));
      // Many of them: this is a list again, and nobody knows which one belongs to the letter.
      if (!list.length || list.length > 4) return null;
      return (window.__documents = window.__documents || []).push({ el: list[0], label: "", url: "" }) - 1;
    })()
    """

    /// The next page of the list, or more of it below.
    static let next = """
    (() => {
    \(PageScan.tools)
      const names = /^(nächste seite|nächste|zur nächsten seite|vorwärts( blättern)?|weitere (dokumente|nachrichten|einträge)( (anzeigen|laden))?|mehr (dokumente |nachrichten |einträge )?(anzeigen|laden)|›|»|>)$/i;
      const el = all(document, controls).find(b => seen(b) && !bad.test(words(b)) && !b.matches("[class*=disabled]") && [b.innerText, b.title, b.getAttribute("aria-label")].some(t => names.test(clean(t))));
      return el ? (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1 : null;
    })()
    """
}

/// Rows of the postbox that were taken, by a hash, only on this Mac. They stay done when the person deletes the letter.
enum TakenLetters {
    private static let key = "postbox.rows"
    private static var memory: [String: [String]] = [:]
    private static var all: [String: [String]] {
        get { Store.isOverridden ? memory : UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:] }
        set { if Store.isOverridden { memory = newValue } else { UserDefaults.standard.set(newValue, forKey: key) } }
    }
    static func name(_ row: String) -> String { String(StatementFile.hash(Data(row.utf8)).prefix(24)) }
    static func names(at host: String) -> Set<String> { Set(all[host] ?? []) }
    static func add(_ name: String, at host: String) { all[host, default: []].append(name) }
    static func forget() { all = [:] }
}

/// One visit to the postbox of a savings bank: sign in, take what is new, sign off. The page lies in a
/// window nobody sees, until the person wants to look.
@Observable
final class PostboxRun {
    enum Phase: Equatable { case working, approval, done, failed }
    let site: BankSite, host: String
    let browser: BankBrowser
    /// Without a click of the person.
    let isByItself: Bool
    private(set) var phase = Phase.working
    private(set) var text = loc("Verbindung zur Sparkasse …")
    private(set) var isOver = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private weak var model: AppModel?

    init(site: BankSite, model: AppModel, isByItself: Bool) {
        (self.site, self.model, self.isByItself) = (site, model, isByItself)
        host = site.postbox?.host() ?? site.url.host() ?? ""
        browser = BankBrowser(site: site, model: model, start: site.postbox)
        if let view = browser.top { window = NSWindow.unseen(view) }
        task = Task { [weak self] in await self?.run() }
    }

    func cancel() {
        task?.cancel()
        browser.stopAll()
        end(.failed, loc("Angehalten."))
    }

    /// The page moves into the window of the person, who goes on from here.
    func show() {
        task?.cancel()
        window?.orderOut(nil)
        window = nil
        isOver = true
    }

    /// Nothing of the page stays.
    func close() {
        task?.cancel()
        browser.end()
        window?.orderOut(nil)
        window = nil
        isOver = true
    }

    private func end(_ phase: Phase, _ text: String) {
        guard !isOver else { return }
        (self.phase, self.text) = (phase, text)
        isOver = true
        // After a failure the page stays, so the person can look at it.
        if phase == .done { browser.end(); window?.orderOut(nil); window = nil }
    }

    private func run() async {
        guard let page = browser.top, var login = SiteLogin.load(host), login.isComplete else { return end(.failed, loc("Die Anmeldedaten fehlen. Trage sie in den Einstellungen für Kontoauszüge unter „Anmeldung …“ ein.")) }
        login.tried = .now
        guard login.save() else { return end(.failed, loc("Der Schlüsselbund antwortet nicht. Es wurde nichts gesendet.")) }
        if let problem = await signIn(login, on: page) {
            guard !Task.isCancelled else { return }
            return end(.failed, problem)
        }
        guard !Task.isCancelled else { return }
        (phase, text) = (.working, loc("Postfach wird gelesen …"))
        let result = await browser.fetchPostbox { [weak self] in self?.text = $0 }
        guard !Task.isCancelled else { return }
        model?.markLooked(site.accounts)
        await browser.signOff()
        end(result.isGood ? .done : .failed, result.text)
    }

    /// nil when we are in. Sends the PIN once and never again in this run.
    private func signIn(_ login: SiteLogin, on page: WKWebView) async -> String? {
        var login = login, didUser = false, didPIN = false, consents = 0
        var until = ContinuousClock.now + .seconds(Store.isOverridden ? 12 : 45), quiet = 0
        while ContinuousClock.now < until {
            if Task.isCancelled { return loc("Angehalten.") }
            _ = await browser.wait(Store.isOverridden ? 0.2 : 0.8) { false }
            guard !page.isLoading else { continue }
            if let problem = browser.problem { return problem }
            guard let state = await browser.signInState(on: page) else { continue }
            if state.isInside {
                if didPIN || login.isUnproven == true { login.isUnproven = nil; login.save() }
                return nil
            }
            if didPIN, state.pin != nil || state.user != nil || !state.problem.isEmpty {
                // The page may need a moment to go away.
                quiet += 1
                if quiet < 4, state.problem.isEmpty { continue }
                return loc("Die Sparkasse hat die Anmeldung nicht angenommen.") + (state.problem.isEmpty ? "" : loc(" Sie schreibt: „\(state.problem)“")) + loc(" FinanzVault versucht es nicht noch einmal von selbst. Prüfe die Daten in den Einstellungen für Kontoauszüge.")
            }
            if state.asksApproval {
                if phase != .approval {
                    (phase, text) = (.approval, loc("Gib die Anmeldung in deiner S-pushTAN-App frei."))
                    until = .now + .seconds(Store.isOverridden ? 12 : 240)
                }
                continue
            }
            if let consent = state.consent, consents < 2 { consents += 1; _ = await browser.click(consent, on: page); continue }
            if let pin = state.pin, !didPIN {
                guard browser.isSafe(for: host) else { return wrongPlace }
                if login.isUnproven == true { return loc("Bei der letzten Anmeldung kam keine Bestätigung der Sparkasse. Damit dein Zugang nicht gesperrt wird, meldet sich FinanzVault nicht mehr von selbst an. Prüfe die Daten in den Einstellungen für Kontoauszüge und sichere sie noch einmal.") }
                // Some pages ask for both at once.
                if let user = state.user, await browser.type(login.user, into: user, secret: false, host: host, on: page) != "ok" { return wrongPlace }
                guard await browser.type(login.pin, into: pin, secret: true, host: host, on: page) == "ok" else { return wrongPlace }
                guard let go = state.go else { return loc("Auf der Anmeldeseite fehlt der Knopf zum Anmelden.") }
                login.isUnproven = true
                guard login.save() else { return loc("Der Schlüsselbund antwortet nicht. Die PIN wurde nicht gesendet.") }
                text = loc("Anmeldung …")
                didPIN = true
                guard await browser.click(go, on: page) else {
                    login.isUnproven = nil
                    login.save()
                    return loc("Der Knopf zum Anmelden ist verdeckt. Die PIN wurde nicht gesendet.")
                }
                until = .now + .seconds(Store.isOverridden ? 12 : 60)
                continue
            }
            if let user = state.user, !didUser {
                guard browser.isSafe(for: host) else { return wrongPlace }
                guard await browser.type(login.user, into: user, secret: false, host: host, on: page) == "ok" else { return wrongPlace }
                guard let go = state.go, await browser.click(go, on: page) else { return loc("Auf der Anmeldeseite geht es nicht weiter. Der Knopf „Weiter“ fehlt oder ist verdeckt.") }
                (didUser, text) = (true, loc("Anmeldung …"))
                continue
            }
            if didUser, !state.problem.isEmpty { return loc("Die Sparkasse meldet: „\(state.problem)“") }
        }
        browser.report = await browser.describe(page)
        return phase == .approval ? loc("Die Freigabe in der S-pushTAN-App kam nicht rechtzeitig.") : loc("Die Seite der Sparkasse sieht anders aus als erwartet. Öffne das Fenster und schau nach.")
    }

    private var wrongPlace: String { loc("Die Anmeldeseite ist nicht die gesicherte Seite von \(host). Es wurde keine PIN eingetragen.") }
}

extension BankBrowser {
    /// The page is where the login belongs, encrypted from end to end.
    func isSafe(for host: String) -> Bool {
        guard let page = top, views.count == 1, let url = page.url, url.host()?.lowercased() == host.lowercased() else { return false }
        return url.scheme == "https" && page.hasOnlySecureContent || Self.allowsLocal && url.host() == "127.0.0.1"
    }

    func signInState(on page: WKWebView) async -> SignInState? {
        guard let raw = try? await page.evaluateJavaScript(PostboxScan.state, in: nil, contentWorld: PageScan.world) as? [String: Any] else { return nil }
        return SignInState(user: raw["user"] as? Int, pin: raw["pin"] as? Int, go: raw["go"] as? Int, consent: raw["consent"] as? Int,
                           isInside: raw["isInside"] as? Bool ?? false, asksApproval: raw["asksApproval"] as? Bool ?? false, problem: raw["problem"] as? String ?? "")
    }

    func type(_ text: String, into id: Int, secret: Bool, host: String, on page: WKWebView) async -> String {
        // With a port, only in tests.
        let place = page.url.map { url in (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "") } ?? ""
        guard isSafe(for: host) else { return "place" }
        let facts: [String: Any] = ["id": id, "text": text, "secret": secret, "host": place, "local": Self.allowsLocal]
        return (try? await page.callAsyncJavaScript(PostboxScan.type, arguments: facts, in: nil, contentWorld: PageScan.world) as? String) ?? "place"
    }

    struct Letters { var isGood = false, text = "" }
    private struct Letter { let document: PageDocument, name: String }

    private func letters(on page: WKWebView) async -> (list: [Letter], left: Int) {
        guard let raw = try? await page.evaluateJavaScript(PostboxScan.letters, in: nil, contentWorld: PageScan.world) as? [String: Any], let rows = raw["list"] as? [[String: Any]] else { return ([], 0) }
        let list = rows.compactMap { d -> PageDocument? in
            guard let id = d["id"] as? Int, let label = d["label"] as? String else { return nil }
            let url = (d["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            return PageDocument(id: id, label: label, url: Self.isAllowed(url) && url?.host() == page.url?.host() ? url : nil)
        }
        // Read or not must not change the name of a row. Two equal rows are counted from the end, because new ones come on top.
        var counts: [String: Int] = [:], out: [Letter] = []
        for document in list.reversed() {
            let plain = document.label.replacing(/(?i)\b(ungelesen|gelesen|neu)\b/, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            counts[plain, default: 0] += 1
            out.append(Letter(document: document, name: TakenLetters.name("\(plain)#\(counts[plain]!)")))
        }
        return (out.reversed(), raw["left"] as? Int ?? 0)
    }

    /// The list comes in pieces. Waits until it no longer grows.
    private func settled(on page: WKWebView, _ fits: ([Letter]) -> Bool = { !$0.isEmpty }) async -> (list: [Letter], left: Int) {
        let quick = Store.isOverridden, end = ContinuousClock.now + .seconds(quick ? 4 : 15)
        var last = -1, found: (list: [Letter], left: Int) = ([], 0)
        while ContinuousClock.now < end, !Task.isCancelled {
            _ = await wait(quick ? 0.2 : 0.8) { false }
            guard !page.isLoading else { last = -1; continue }
            found = await letters(on: page)
            if fits(found.list), found.list.count == last { break }
            last = found.list.count
        }
        return found
    }

    private func open(_ url: URL, on page: WKWebView) async {
        page.load(URLRequest(url: url))
        _ = await wait(1) { page.isLoading }
        _ = await wait(30) { !page.isLoading }
    }

    /// Takes every letter that was not taken before. Deletes, moves, and answers nothing.
    func fetchPostbox(limit: Int = 150, _ tell: @escaping (String) -> Void) async -> Letters {
        guard let page = top, let address = site.postbox else { return Letters(text: loc("Diese Seite hat kein Postfach, das FinanzVault kennt.")) }
        let host = site.url.host() ?? "", before = taken
        (report, trace, problem, isPostbox) = (nil, [], nil, true)
        defer { (isPostbox, subject) = (false, "") }
        var found = await settled(on: page)
        if found.list.isEmpty || page.url?.path != address.path {
            trace.append("Weg: Postfach")
            await open(address, on: page)
            found = await settled(on: page)
        }
        var known = TakenLetters.names(at: host), tried: Set<String> = [], empty: [String] = [], good = 0, missed = 0, old = 0, inRow = 0, pages = 0, left = found.left
        var counted: Set<String> = [], stopped: String?
        guard !found.list.isEmpty else {
            report = await describe(page)
            return Letters(text: loc("Im Postfach finde ich keine Dokumente. Öffne das Fenster und schau nach."))
        }
        while !Task.isCancelled, good + missed < limit {
            for letter in found.list where known.contains(letter.name) && !tried.contains(letter.name) && counted.insert(letter.name).inserted { old += 1 }
            guard let letter = found.list.first(where: { !tried.contains($0.name) && !known.contains($0.name) }) else {
                // The next page. A page that brings nothing new was the last one.
                let seen = Set(found.list.map(\.name))
                guard pages < 80, let id = try? await page.evaluateJavaScript(PostboxScan.next, in: nil, contentWorld: PageScan.world) as? Int, await click(id, on: page) else { break }
                pages += 1
                trace.append(loc("Seite \(pages + 1)"))
                found = await settled(on: page) { !Set($0.map(\.name)).isSubset(of: seen) }
                left += found.left
                guard !Set(found.list.map(\.name)).isSubset(of: seen) else { break }
                continue
            }
            tried.insert(letter.name)
            tell(loc("Postfach: Dokument \(good + missed + 1) wird geladen …"))
            subject = letter.document.label
            let start = page.url
            if await load(letter.document, on: page) {
                (good, inRow) = (good + 1, 0)
                TakenLetters.add(letter.name, at: host)
                known.insert(letter.name)
            } else {
                (missed, inRow) = (missed + 1, inRow + 1)
                empty.append(letter.name)
                if report == nil { report = await describe(page) }
                // Nothing worked at all: do not open one letter after the other.
                if good == 0, inRow == 3 { stopped = loc("Die Dokumente lassen sich so nicht laden. Öffne das Fenster und lade eines von Hand."); break }
            }
            while views.count > 1, top !== page { closeTop() }
            if let shut = try? await page.evaluateJavaScript(PageScan.close, in: nil, contentWorld: PageScan.world) as? Int { _ = await click(shut, on: page) }
            found = await letters(on: page)
            if page.url != start || found.list.isEmpty {
                // The letter has a page of its own. Back to the list by its address, a form is never sent twice.
                await open(pages == 0 ? start ?? address : address, on: page)
                if await signInState(on: page)?.pin != nil { stopped = loc("Die Sparkasse hat abgemeldet. Beim nächsten Abruf geht es weiter."); break }
                pages = 0
                found = await settled(on: page)
                if found.list.isEmpty { stopped = loc("Die Liste im Postfach ist nicht mehr da. Beim nächsten Abruf geht es weiter."); break }
            }
            _ = await wait(Store.isOverridden ? 0.05 : 0.8) { false }
        }
        // Plain messages without a PDF. Only once others worked, or the page is just not understood.
        if good > 0 { for name in empty { TakenLetters.add(name, at: host) } }
        let new = taken - before
        var parts = [new == 0 ? loc("Nichts Neues im Postfach.") : new == 1 ? loc("1 neues Dokument.") : loc("\(new) neue Dokumente.")]
        if missed > 0 { parts.append(missed == 1 ? loc("1 Nachricht ohne PDF.") : loc("\(missed) Nachrichten ohne PDF.")) }
        if left > 0 { parts.append(left == 1 ? loc("1 Eintrag blieb ungeöffnet, weil sein Knopf etwas ändern könnte.") : loc("\(left) Einträge blieben ungeöffnet, weil ihre Knöpfe etwas ändern könnten.")) }
        if good + missed >= limit { parts.append(loc("Beim nächsten Abruf geht es weiter.")) }
        if let stopped { parts.append(stopped) }
        news = parts.joined(separator: " ")
        return Letters(isGood: stopped == nil, text: news)
    }

    /// True once a file came. A letter may first open a page or a window with its PDF.
    private func load(_ document: PageDocument, on page: WKWebView) async -> Bool {
        let ended = finished
        let hasCome: @MainActor () -> Bool = { self.working > 0 || self.finished > ended }
        arrived = nil
        if let url = document.url { track(await page.startDownload(using: URLRequest(url: url))) } else if !(await click(document.id, on: page, first: true)) {
            trace.append("Zeile: verdeckt oder weg")
            return false
        }
        var steps = 0
        let end = ContinuousClock.now + .seconds(Store.isOverridden ? 3 : 12)
        while !(await wait(0.6, hasCome)), ContinuousClock.now < end, !Task.isCancelled {
            guard !page.isLoading, steps < 3, top === page, let id = try? await page.evaluateJavaScript(PostboxScan.attachment, in: nil, contentWorld: PageScan.world) as? Int else { continue }
            steps += 1
            trace.append("Zeile: Anhang")
            _ = await click(id, on: page)
        }
        if hasCome() { _ = await wait(90) { self.working == 0 } }
        // Only what is safely on the shelf counts as taken.
        return arrived != nil
    }

    /// Ends the visit at the bank, so nobody else goes on with it.
    func signOff() async {
        guard let page = top else { return }
        let script = """
        (() => { \(PageScan.tools)
          const el = all(document, controls).find(b => seen(b) && /^(abmelden|logout|ausloggen)$/i.test(said(b)));
          return el ? (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1 : null; })()
        """
        guard let id = try? await page.evaluateJavaScript(script, in: nil, contentWorld: PageScan.world) as? Int, await click(id, on: page) else { return }
        _ = await wait(1) { page.isLoading }
        _ = await wait(8) { !page.isLoading }
    }
}

extension AppModel {
    /// The savings bank of this site with a login, when there is one.
    func canSignIn(_ site: BankSite) -> Bool { site.postbox?.host().flatMap(SiteLogin.load)?.isComplete == true }

    func fetchPostbox(_ site: BankSite, byItself: Bool = false) {
        guard phase == .unlocked, postbox?.isOver != false else { return }
        openStatements()
        postbox?.close()
        postbox = PostboxRun(site: site, model: self, isByItself: byItself)
    }

    func closePostbox() { postbox?.close(); postbox = nil }

    /// The page of the running visit, in a window.
    func showPostbox() {
        guard let postbox, sheet == nil else { return }
        postbox.show()
        sheet = .bankSite(postbox.site)
    }

    /// After unlocking and then once in a while: what is due, at most once a day, and never after a refused login.
    func lookIntoPostboxes(now: Date = .now) {
        guard phase == .unlocked, postbox == nil || postbox?.phase == .done, !Store.isOverridden || BankSite.testsPostbox else { return }
        openStatements()
        let due = Set(dueStatements.map(\.uid))
        for site in bankSites where !due.isDisjoint(with: site.accounts) {
            guard let host = site.postbox?.host(), let login = SiteLogin.load(host), login.isComplete, login.isUnproven != true else { continue }
            if let tried = login.tried, Day.calendar.isDate(tried, inSameDayAs: now) { continue }
            return fetchPostbox(site, byItself: true)
        }
    }
}

/// Above the statements: what the visit does right now, and what came of it.
struct PostboxBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let run = model.postbox {
            HStack(spacing: Space.md) {
                switch run.phase {
                case .working: ProgressView().controlSize(.small)
                case .approval: Image(systemName: "iphone.radiowaves.left.and.right").foregroundStyle(Palette.accentText)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.incomeBar)
                case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Tone.warning)
                }
                Text(run.text).lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: Space.md)
                if run.isOver {
                    if run.phase == .failed {
                        if let report = run.browser.report {
                            Button("Diagnose kopieren") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(report, forType: .string)
                            }
                            .help("Beschreibt die Knöpfe der Seite, ohne Ziffern, Namen und Beträge")
                        }
                        if !run.browser.views.isEmpty { Button("Fenster öffnen") { model.showPostbox() }.help("Die Seite der Sparkasse zeigen und dort selbst weitermachen") }
                    }
                    Button("Schließen", systemImage: "xmark") { model.closePostbox() }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Schließen")
                } else {
                    Button("Anhalten") { run.cancel() }
                }
            }
            .font(.app(.body)).padding(.horizontal, Space.lg).padding(.vertical, Space.md)
            Divider()
        }
    }
}

/// Login for one savings bank, in the settings for statements.
struct SiteLoginSection: View {
    let host: String, bank: String
    /// Something was typed and not stored yet.
    @Binding var isOpen: Bool
    @State private var login = SiteLogin()
    @State private var saved: SiteLogin?
    @State private var problem: String?
    @State private var asks = false

    private var bankLogin: BankLogin? { BankSafe.access?.login }

    var body: some View {
        Section {
            TextField("Anmeldename", text: $login.user).textContentType(.username)
            SecureField("PIN", text: $login.pin, prompt: Text("Online-Banking-PIN"))
            if let bankLogin, !bankLogin.user.isEmpty, saved == nil {
                Button("Vom Bankzugang übernehmen") {
                    login.user = bankLogin.user
                    if let pin = BankSafe.pin { login.pin = pin }
                }
                .help("Bei Sparkassen sind Anmeldename und PIN meist dieselben wie beim Abruf der Umsätze")
            }
            if saved?.isUnproven == true {
                Label("Die letzte Anmeldung wurde nicht bestätigt. Prüfe die Daten und sichere sie noch einmal.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning) }
            HStack {
                if saved != nil { Button("Entfernen …", role: .destructive) { asks = true } }
                Spacer()
                if saved != nil, saved == login, saved?.isUnproven != true { Label("Gesichert", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                Button("Sichern", action: save).disabled(login.user.trimmingCharacters(in: .whitespaces).isEmpty || login.pin.isEmpty || saved == login && saved?.isUnproven != true)
            }
        } header: { Text("Postfach der \(bank)") } footer: {
            Text("Anmeldename und PIN liegen nur im Schlüsselbund dieses Macs und gehen nur an \(host). FinanzVault meldet sich damit an, lädt Kontoauszüge und Mitteilungen aus dem Postfach und meldet sich wieder ab. Lehnt die Sparkasse die PIN einmal ab, versucht es FinanzVault nicht noch einmal. Manchmal musst du die Anmeldung in der S-pushTAN-App freigeben.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { saved = SiteLogin.load(host); login = saved ?? SiteLogin(host: host) }
        .onChange(of: login != saved && !(login.user + login.pin).isEmpty) { _, open in isOpen = open }
        .onDisappear { isOpen = false }
        .confirmationDialog("Anmeldedaten entfernen?", isPresented: $asks) {
            Button("Entfernen", role: .destructive) { SiteLogin.remove(host); (saved, login) = (nil, SiteLogin(host: host)) }
        } message: { Text("Geladene Dokumente bleiben. Danach meldest du dich wieder selbst an.") }
    }

    private func save() {
        var new = login
        (new.host, new.user, new.isUnproven, new.tried) = (host, login.user.trimmingCharacters(in: .whitespacesAndNewlines), nil, nil)
        guard new.save() else { problem = loc("Der Schlüsselbund hat die Daten nicht gespeichert."); return }
        (saved, login, problem) = (new, new, nil)
    }
}
#endif

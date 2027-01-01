import FinanzVaultKit
import Foundation
import WebKit

/// Reads the list of bookings that a page shows, for services without a
/// simple file, like PayPal. Only after a click of the person. `PageList` (Kit)
/// says what the lines mean; here is only what stands together.
extension PageScan {
    /// Every row around an amount, and the headings between them, from top to bottom.
    static let rows = rows(around: money)
    private static let money = #"t.length < 30 && /\d[.,]\d{2}(?!\d)/.test(t) && /^[+\-−–]?\s?[^\d\s+\-−–]{0,4}\s?[+\-−–]?\s?\d{1,3}(?:[.,\s'’]?\d{3})*[.,]\d{2}\s?-?\s?[^\d\s]{0,3}(?:\s?[A-Z]{3})?$/.test(t) && (/[€$£]|[A-Z]{3}/.test(t) || /,\d{2}\D*$/.test(t))"#

    private static func rows(around test: String) -> String { """
    (() => {
      const clean = t => (t || "").replace(/\\s+/g, " ").trim();
      const money = t => \(test);
      const heading = /^.{0,5}\\d{1,2}\\.\\s?\\d{1,2}\\.|20\\d{2}|\\b(jan|feb|mär|mrz|apr|mai|jun|jul|aug|sep|okt|nov|dez)|heute|gestern|today|yesterday|ausstehend|abgeschlossen|vorgemerkt|pending|completed/i;
      const hidden = el => { const s = getComputedStyle(el); if (s.display === "none" || s.visibility === "hidden") return true; if (s.display === "contents") return false; const b = el.getBoundingClientRect(); return (b.width <= 1 || b.height <= 1) && s.overflow !== "visible"; };
      const skip = el => /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|SELECT|OPTION|SVG|TEXTAREA)$/i.test(el.tagName) || el.matches("nav, footer, aside, [role=navigation]") || hidden(el);
      const kids = el => { if (el.tagName === "IFRAME") { try { return el.contentDocument?.body ? [el.contentDocument.body] : []; } catch (e) { return []; } } return [...(el.shadowRoot || el).childNodes]; };
      const parent = n => n.parentElement || n.getRootNode().host || n.ownerDocument?.defaultView?.frameElement || null;
      const amounts = [];
      (function look(el) {
        if (skip(el)) return;
        if (money(clean(el.textContent))) { amounts.push(el); return; }
        for (const k of kids(el)) { if (k.nodeType === 3) { if (money(clean(k.data))) amounts.push(k); } else if (k.nodeType === 1) look(k); }
      })(document.body);
      const count = new Map();
      for (const a of amounts) for (let p = a; p; p = parent(p)) count.set(p, (count.get(p) || 0) + 1);
      const lines = el => { const out = []; (function walk(n) {
        if (n.nodeType === 3) { const t = clean(n.data); if (t) out.push(t); return; }
        if (n.nodeType !== 1 || skip(n)) return;
        const t = clean(n.textContent); if (money(t)) { out.push(t); return; }
        kids(n).forEach(walk);
      })(el); return out; };
      const words = el => lines(el).some(t => !money(t) && /\\p{L}{2}/u.test(t));
      const list = /^(BODY|HTML|MAIN|UL|OL|TABLE|TBODY|SECTION|IFRAME)$/;
      // A title beside it: this is already the list, with a single row in it.
      const titled = (p, r) => [...p.querySelectorAll("h1, h2, h3, h4, h5, [role=heading]")].some(h => !r.contains(h));
      const rows = new Set();
      for (const a of amounts) {
        let r = a.nodeType === 3 ? parent(a) : a, n = 0;
        while (r && !words(r) && n++ < 8 && parent(r) && !list.test(parent(r).tagName)) r = parent(r);
        for (let p = r && parent(r); p && !list.test(p.tagName) && !p.matches("[role=list], [role=grid], [role=rowgroup], [role=main]") && count.get(p) === count.get(r) && !titled(p, r) && clean(p.textContent).length < 400; p = parent(p)) r = p;
        if (r && !list.test(r.tagName)) rows.add(r);
      }
      for (const r of [...rows]) for (let p = parent(r); p; p = parent(p)) if (rows.has(p)) rows.delete(p);
      const out = [];
      (function walk(n) {
        if (n.nodeType === 1 && skip(n)) return;
        if (rows.has(n)) { out.push({ row: true, lines: lines(n).slice(0, 30), shape: n.tagName + "." + (typeof n.className === "string" ? n.className.split(" ")[0] : "") }); return; }
        const t = n.nodeType === 3 ? clean(n.data) : [...rows].some(r => n.contains(r)) ? "" : clean(n.textContent);
        if (t && t.length < 40 && heading.test(t)) { out.push({ row: false, lines: [t], shape: "" }); return; }
        if (n.nodeType === 1) kids(n).forEach(walk);
      })(document.body);
      window.__last = [...rows].pop();
      return out.slice(0, 3000);
    })()
    """ }

    /// Shows the end of the list, so the page loads more. Returns the button for
    /// more, when there is one.
    static let further = """
    (() => {
    \(tools)
      window.__last?.scrollIntoView({ block: "end", behavior: "instant" });
      window.scrollTo(0, document.documentElement.scrollHeight);
      const el = all(document, controls).find(b => seen(b) && !bad.test(words(b)) && /^((mehr|weitere)( (umsätze|aktivitäten|transaktionen|einträge))?( (anzeigen|laden))?|(show|load|view) more)$/i.test(said(b)));
      return el ? (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1 : null;
    })()
    """
}

#if os(macOS)
extension PageScan {
    /// The visible text of the page in its boxes, for `PointReader`. Parts of a page can hide in shadow trees and
    /// slots, and a partner may be only a picture with a description.
    static let pointTree = """
    (() => {
    \(tools)
      const leaves = window.__leaves = [];
      const hidden = el => { const s = getComputedStyle(el); if (s.display === "none" || s.visibility === "hidden") return true; if (s.display === "contents") return false; const b = el.getBoundingClientRect(); return (b.width <= 1 || b.height <= 1) && s.overflow !== "visible"; };
      const kids = el => {
        if (el.tagName === "IFRAME") { try { return el.contentDocument?.body ? [el.contentDocument.body] : []; } catch (e) { return []; } }
        if (el.tagName === "SLOT") { const given = el.assignedNodes({ flatten: true }); return given.length ? given : [...el.childNodes]; }
        return [...(el.shadowRoot || el).childNodes];
      };
      const leaf = (el, t, p) => t && leaves.length < 12000 ? { i: leaves.push(el) - 1, t: t.slice(0, 300), p } : null;
      function read(n) {
        if (n.nodeType === 3) return leaf(n.parentElement || n.getRootNode().host, clean(n.data), false);
        if (n.nodeType !== 1 || /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|SELECT|OPTION|TEXTAREA)$/i.test(n.tagName) || n.matches("nav, footer, [role=navigation]") || hidden(n)) return null;
        if (/^(IMG|SVG)$/i.test(n.tagName) || n.getAttribute("role") === "img") return leaf(n, clean(n.getAttribute("alt") || n.getAttribute("aria-label") || n.getAttribute("title") || n.querySelector("title")?.textContent), true);
        const inside = kids(n).map(read).filter(Boolean);
        return inside.length > 1 ? inside : inside[0] || null;
      }
      return read(document.body) || [];
    })()
    """

    /// The way to more of the list, seen from its last line: what stands nearest to it counts. Also other pages and
    /// earlier months, and the way from a short list to the whole one. Never anything that spends or activates.
    /// Returns the button, whether it goes back a month, and its words when one click is enough.
    static func morePoints(_ last: Int?, done: [String]) -> String {
        """
        (() => {
        \(tools)
          const last = window.__leaves?.[\(last ?? -1)], here = last?.isConnected ? last : null, done = \(quoted(done));
          const never = /einlös|coupon|aktivier|prämie|spende|shop|kaufen|abmelden|ausloggen/i;
          const parent = n => n.assignedSlot || n.parentElement || n.getRootNode().host || n.ownerDocument?.defaultView?.frameElement || null;
          const way = []; for (let p = here; p; p = parent(p)) way.push(p);
          here?.scrollIntoView({ block: "end", behavior: "instant" });
          window.scrollTo(0, document.documentElement.scrollHeight);
          const noun = "(deine |meine )?(letzten )?(payback )?(punkte-?)?(umsätze|umsatzübersicht|aktivitäten|transaktionen|einträge|buchungen|bewegungen|historie|übersicht)n?";
          const whole = new RegExp("^((alle|sämtliche) " + noun + "|(zu|zu den|zur|zum) " + noun + "|" + noun + " (anzeigen|ansehen))( (anzeigen|ansehen))?$|^(zum )?punktekonto( (anzeigen|ansehen|öffnen))?$", "i");
          const named = new RegExp("^(mehr|weitere|ältere|frühere) " + noun + "( (anzeigen|laden|ansehen))?$", "i");
          const all_ = /^alle( (anzeigen|ansehen))?$/i, more = /^((mehr|weitere|ältere)( (anzeigen|laden))?|(show|load|view) more)$/i, next = /^((zur )?nächsten?( seite)?|(eine )?seite (vor|weiter)|weiter|ältere|›|»|>)$/i;
          const back = /^(vorheriger|voriger|früherer|vorhergehender) (monat|zeitraum)$|^vormonat$/i;
          const names = b => [b.innerText, b.value, b.title, b.getAttribute("aria-label")].map(clean).filter(Boolean);
          const head = b => b.matches("h1, h2, h3, h4, [role=heading]") || !!b.querySelector("h1, h2, h3, h4, [role=heading]");
          const found = [];
          for (const b of all(document, controls)) {
            const said = names(b);
            if (!said.length || !seen(b) || said.some(t => never.test(t))) continue;
            let kind = -1;
            if (said.some(t => named.test(t))) kind = 1; else if (said.some(t => more.test(t))) kind = 2; else if (said.some(t => next.test(t))) kind = 3; else if (said.some(t => whole.test(t))) kind = 0; else if (said.some(t => all_.test(t))) kind = 4; else if (said.some(t => back.test(t))) kind = 5;
            if (kind < 0 || (kind === 0 || kind === 4) && done.includes(said[0])) continue;
            // Without a line on the page only a name that is clear counts.
            if (!here) { if (kind < 2) found.push({ b, kind, far: 0 }); continue; }
            let p = b, below = b, far = -1;
            for (; p; below = p, p = parent(p)) { far = way.indexOf(p); if (far >= 0) break; }
            if (far < 0) continue;
            // "Mehr" in a part with a heading of its own belongs to something else.
            if (kind >= 2 && kind <= 4 && below !== b && head(below)) continue;
            if ((kind === 2 || kind === 3) && b.getBoundingClientRect().bottom < here.getBoundingClientRect().top) continue;
            found.push({ b, kind, far });
          }
          const rank = f => (f.kind === 5 ? 1e6 : f.kind === 4 || f.kind === 0 ? 1e3 : 0) + f.far;
          const best = found.sort((a, b) => rank(a) - rank(b))[0];
          if (!best) return null;
          return { id: (window.__documents = window.__documents || []).push({ el: best.b, label: "", url: "" }) - 1, back: best.kind === 5, once: best.kind === 0 || best.kind === 4 ? names(best.b)[0] : "" };
        })()
        """
    }
    private static func quoted(_ list: [String]) -> String { (try? JSONEncoder().encode(list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }

    /// The choices of time on the page: a field with options, or buttons side by side.
    static let pointSpans = """
    (() => {
    \(tools)
      const time = /\\d+ (tag|woche|monat|jahr)|^20\\d{2}$|^(januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember) 20\\d{2}$|zeitraum|zeiträume/i;
      for (const s of all(document, "select")) {
        const names = [...s.options].map(o => clean(o.textContent));
        if (seen(s) && names.some(n => time.test(n))) { window.__span = s; return { names, now: s.selectedIndex }; }
      }
      const near = all(document, controls + ", [role=radio], [role=tab], [role=option], [role=menuitemradio], label").filter(b => seen(b) && said(b).length < 30 && (time.test(said(b)) || /^(alle|alles|gesamt)$/i.test(said(b))));
      const chips = near.filter(b => time.test(said(b))).length ? near : [];
      window.__span = chips;
      return chips.length ? { names: chips.map(said), now: chips.findIndex(b => /true/.test(b.getAttribute("aria-selected") + b.getAttribute("aria-checked") + b.getAttribute("aria-pressed")) || b.control?.checked) } : null;
    })()
    """

    /// Chooses an option of the field. For buttons it returns the place in `__documents` to click.
    static func chooseSpan(_ index: Int) -> String {
        """
        (() => {
          const s = window.__span;
          if (Array.isArray(s)) return s[\(index)] ? (window.__documents = window.__documents || []).push({ el: s[\(index)], label: "", url: "" }) - 1 : null;
          if (!s?.isConnected) return null;
          s.selectedIndex = \(index);
          for (const kind of ["input", "change"]) s.dispatchEvent(new Event(kind, { bubbles: true }));
          return -1;
        })()
        """
    }
}
#endif

extension BankSite {
    /// These offer no simple file: the list on the page is the way, and there are no statements worth a search.
    var isRead: Bool { url.host()?.lowercased().hasSuffix("paypal.com") == true }
    /// The start page after signing in. It shows the credit, and only the last few bookings.
    var summary: URL { URL(string: "/myaccount/summary", relativeTo: url)?.absoluteURL ?? url }
}

extension BankBrowser {
    /// As far back as a first fetch from a bank.
    private static let days = 90

    func items(on page: WKWebView) async -> [PageItem] {
        let raw = try? await page.evaluateJavaScript(PageScan.rows, in: nil, contentWorld: PageScan.world) as? [[String: Any]]
        return (raw ?? []).compactMap { d in (d["lines"] as? [String]).map { PageItem(isRow: d["row"] as? Bool == true, lines: $0, shape: d["shape"] as? String ?? "") } }
    }

    /// The account at PayPal that this window is for.
    var creditAccount: UUID? {
        let wallets = model?.fetch(Account.self).filter { site.accounts.contains($0.uid) && $0.isWallet } ?? []
        return wallets.count == 1 ? wallets[0].uid : nil
    }

    /// Takes the credit when the page shows it. Clicks nothing.
    @discardableResult
    func readCredit(tells: Bool = false) async -> Int? {
        guard let id = creditAccount, let page = top, !page.isLoading, Self.isAllowed(page.url), page.url?.host()?.hasSuffix(site.url.host()?.replacing("www.", with: "") ?? "-") == true, Self.allowsLocal || page.url?.path.contains("/myaccount") == true else { return nil }
        let texts = (try? await page.evaluateJavaScript(PageScan.credits, in: nil, contentWorld: PageScan.world) as? [String]) ?? []
        guard let cents = PageCredit.read(texts), let model, model.phase == .unlocked, let account = model.fetch(Account.self).first(where: { $0.uid == id }) else {
            if tells { news = loc("Auf dieser Seite finde ich kein Guthaben. Öffne die Übersicht von PayPal und blende das Guthaben ein.") }
            return nil
        }
        if lastCredit != cents || tells {
            model.setBankBalance(cents, of: id)
            model.save()
        }
        lastCredit = cents
        if tells { news = loc("Guthaben \(Money.format(cents)) in „\(account.name)“ übernommen.") }
        return cents
    }

    /// As long as the window is open: whatever page the person looks at, a credit on it is taken.
    func watchCredit() async {
        while !Task.isCancelled, !views.isEmpty {
            await readCredit()
            _ = await wait(Store.isOverridden ? 0.3 : 2) { false }
        }
    }

    func readList() {
        guard loop == nil, let page = top else { return }
        (found, report, trace, summary) = (nil, nil, [], "")
        loop = Task {
            let did = await readBookings(on: page)
            if !did { news = loc("Auf dieser Seite finde ich keine Umsatzliste. Öffne die Liste mit Datum und Betrag und versuche es noch einmal.") }
            loop = nil
        }
    }

    /// Reads what the page shows, scrolls on, and puts everything into the import, where the person checks it.
    func readBookings(on page: WKWebView) async -> Bool {
        news = loc("Lese die Umsätze der Seite …")
        // While a new page is on its way, the old one still answers.
        _ = await wait(15) { !page.isLoading }
        let start = page.url, limit = Day.calendar.date(byAdding: .day, value: -Self.days, to: .now) ?? .now
        var list: [ImportedBooking] = [], pending = 0, foreign = 0, unreadable = 0, quiet = 0, last: [PageItem] = []
        for round in 0..<60 {
            if Task.isCancelled || page.url?.path != start?.path { break }
            let items = await items(on: page), result = PageList.read(items), before = list.count
            list = PageList.join(list, result.bookings)
            (pending, foreign, unreadable) = (max(pending, result.pending), max(foreign, result.foreign), max(unreadable, result.unreadable))
            if !items.isEmpty { last = items }
            // The page may still be on its way at first, and answers late after scrolling.
            quiet = list.count == before ? quiet + 1 : 0
            if quiet > (list.isEmpty ? 5 : 3) { break }
            if let oldest = list.map(\.date).min(), oldest < limit { break }
            if !list.isEmpty { news = loc("Lese die Umsätze der Seite … \(list.count)") }
            if let more = try? await page.evaluateJavaScript(PageScan.further, in: nil, contentWorld: PageScan.world) as? Int, !list.isEmpty { _ = await click(more, on: page) }
            _ = await wait(Store.isOverridden ? 0.4 : round == 0 ? 1.5 : 1) { false }
        }
        guard !list.isEmpty, let model, model.phase == .unlocked, !views.isEmpty else {
            let lines = last.prefix(25).map { ($0.isRow ? "Zeile \($0.shape): " : "Überschrift: ") + $0.lines.map { PageList.masked($0) }.joined(separator: " | ") }
            report = await describe(page) + "\nUmsatzliste:\n" + (lines.isEmpty ? "keine Beträge gefunden" : lines.joined(separator: "\n"))
            return false
        }
        var notes = [loc("Von der Webseite abgelesen, \(Day.text(list.map(\.date).min()!)) bis \(Day.text(list.map(\.date).max()!)). Vergleiche Beträge und Vorzeichen, bevor du importierst.")]
        if !list.contains(where: { $0.cents < 0 }) { notes.append(loc("Die Seite zeigt keine Ausgaben mit Minus. Vielleicht musst du das Vorzeichen umkehren.")) }
        let result = ImportResult(bookings: list, unreadable: unreadable, foreign: foreign, pending: pending)
        imports.append(ImportDraft(name: page.url?.host() ?? site.name, file: ImportFile(app: loc("Umsatzliste einer Webseite"), accounts: [ImportedAccount(result: result)], notes: notes), account: likely, isPage: true))
        news = list.count == 1 ? loc("1 Umsatz gelesen.") : loc("\(list.count) Umsätze gelesen.")
        return true
    }

    /// "Alles holen" for a site without files: open the list if it is not there, and read it.
    func fetchByReading() {
        guard loop == nil, let page = top else { return }
        (found, report, trace, summary) = (nil, nil, [], "")
        loop = Task {
            var left = false
            _ = await wait(15) { !page.isLoading }
            // A page often draws its numbers a moment after it came.
            if await readCredit() == nil, creditAccount != nil { _ = await wait(Store.isOverridden ? 0.3 : 1.5) { false } }
            // The start page shows the credit. Its short list must not pass for the whole one.
            if await readCredit() == nil, creditAccount != nil {
                news = loc("Lese das Guthaben …")
                left = true
                page.load(URLRequest(url: site.summary))
                _ = await wait(0.5) { false }
                _ = await wait(15) { !page.isLoading }
                for _ in 0..<(Store.isOverridden ? 10 : 8) where !Task.isCancelled {
                    if await readCredit() != nil { break }
                    _ = await wait(Store.isOverridden ? 0.2 : 1) { false }
                }
            }
            let isEmpty = PageList.read(await items(on: page)).bookings.isEmpty
            if left || page.url?.path == site.summary.path || isEmpty && page.url?.path != site.url.path {
                news = loc("Öffne die Umsatzliste …")
                page.load(URLRequest(url: site.url))
                _ = await wait(0.5) { false }
                _ = await wait(15) { !page.isLoading }
            }
            if !(await readBookings(on: page)) { news = loc("Ich finde keine Umsatzliste. Öffne deine Aktivitäten und klicke dann auf „Einzeln“ > „Umsätze von der Seite ablesen“.") }
            if creditAccount != nil { news += " " + (lastCredit.map { loc("Guthaben \(Money.format($0)).") } ?? loc("Das Guthaben habe ich nicht gefunden.")) }
            loop = nil
        }
    }
}

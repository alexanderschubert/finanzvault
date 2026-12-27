import FinanzVaultKit
import Foundation
import WebKit

/// Reads the list of bookings that a page shows, for services without a
/// simple file, like PayPal. Only after a click of the person. `PageList` (Kit)
/// says what the lines mean; here is only what stands together.
extension PageScan {
    /// Every row around an amount, and the headings between them, from top to bottom.
    static let rows = """
    (() => {
      const clean = t => (t || "").replace(/\\s+/g, " ").trim();
      const money = t => t.length < 30 && /\\d[.,]\\d{2}(?!\\d)/.test(t) && /^[+\\-−–]?\\s?[^\\d\\s+\\-−–]{0,4}\\s?[+\\-−–]?\\s?\\d{1,3}(?:[.,\\s'’]?\\d{3})*[.,]\\d{2}\\s?-?\\s?[^\\d\\s]{0,3}(?:\\s?[A-Z]{3})?$/.test(t) && (/[€$£]|[A-Z]{3}/.test(t) || /,\\d{2}\\D*$/.test(t));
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
    """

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

extension BankSite {
    /// These offer no simple file: the list on the page is the way, and there are no statements worth a search.
    var isRead: Bool { url.host()?.lowercased().hasSuffix("paypal.com") == true }
}

extension BankBrowser {
    /// As far back as a first fetch from a bank.
    private static let days = 90

    private func items(on page: WKWebView) async -> [PageItem] {
        let raw = try? await page.evaluateJavaScript(PageScan.rows, in: nil, contentWorld: PageScan.world) as? [[String: Any]]
        return (raw ?? []).compactMap { d in (d["lines"] as? [String]).map { PageItem(isRow: d["row"] as? Bool == true, lines: $0, shape: d["shape"] as? String ?? "") } }
    }

    func readList() {
        guard loop == nil, let page = top else { return }
        (found, report, trace, summary) = (nil, nil, [], "")
        loop = Task {
            let did = await readBookings(on: page)
            if !did { news = "Auf dieser Seite finde ich keine Umsatzliste. Öffne die Liste mit Datum und Betrag und versuche es noch einmal." }
            loop = nil
        }
    }

    /// Reads what the page shows, scrolls on, and puts everything into the import, where the person checks it.
    func readBookings(on page: WKWebView) async -> Bool {
        news = "Lese die Umsätze der Seite …"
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
            if !list.isEmpty { news = "Lese die Umsätze der Seite … \(list.count)" }
            if let more = try? await page.evaluateJavaScript(PageScan.further, in: nil, contentWorld: PageScan.world) as? Int, !list.isEmpty { _ = await click(more, on: page) }
            _ = await wait(Store.isOverridden ? 0.4 : round == 0 ? 1.5 : 1) { false }
        }
        guard !list.isEmpty, let model, model.phase == .unlocked, !views.isEmpty else {
            let lines = last.prefix(25).map { ($0.isRow ? "Zeile \($0.shape): " : "Überschrift: ") + $0.lines.map { PageList.masked($0) }.joined(separator: " | ") }
            report = await describe(page) + "\nUmsatzliste:\n" + (lines.isEmpty ? "keine Beträge gefunden" : lines.joined(separator: "\n"))
            return false
        }
        var notes = ["Von der Webseite abgelesen, \(Day.text(list.map(\.date).min()!)) bis \(Day.text(list.map(\.date).max()!)). Vergleiche Beträge und Vorzeichen, bevor du importierst."]
        if !list.contains(where: { $0.cents < 0 }) { notes.append("Die Seite zeigt keine Ausgaben mit Minus. Vielleicht musst du das Vorzeichen umkehren.") }
        let result = ImportResult(bookings: list, unreadable: unreadable, foreign: foreign, pending: pending)
        imports.append(ImportDraft(name: page.url?.host() ?? site.name, file: ImportFile(app: "Umsatzliste einer Webseite", accounts: [ImportedAccount(result: result)], notes: notes), account: likely, isPage: true))
        news = list.count == 1 ? "1 Umsatz gelesen." : "\(list.count) Umsätze gelesen."
        return true
    }

    /// "Alles holen" for a site without files: open the list if it is not there, and read it.
    func fetchByReading() {
        guard loop == nil, let page = top else { return }
        (found, report, trace, summary) = (nil, nil, [], "")
        loop = Task {
            if PageList.read(await items(on: page)).bookings.isEmpty, page.url?.path != site.url.path {
                news = "Öffne die Umsatzliste …"
                page.load(URLRequest(url: site.url))
                _ = await wait(0.5) { false }
                _ = await wait(15) { !page.isLoading }
            }
            if !(await readBookings(on: page)) { news = "Ich finde keine Umsatzliste. Öffne deine Aktivitäten und klicke dann auf „Einzeln“ > „Umsätze von der Seite ablesen“." }
            loop = nil
        }
    }
}

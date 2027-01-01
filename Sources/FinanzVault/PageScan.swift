import FinanzVaultKit
import Foundation
import WebKit

/// Something on a bank's page that looks like the download of one document.
struct PageDocument: Identifiable, Equatable {
    let id: Int
    let label: String
    /// A plain link to the file. nil: it needs a click.
    let url: URL?
}

/// Looks for documents on the page, only when the person asks. It runs in a
/// world of its own: the page sees nothing of it and cannot change it.
enum PageScan {
    static let world = WKContentWorld.world(name: "FinanzVault")

    /// Never clicked, whatever else the label says.
    static let forbidden = "lösch|loesch|delete|entfern|remove|überweis|ueberweis|transfer|zahlung|bezahl|senden|send\\\\b|versend|bestätig|bestaetig|confirm|freigeb|freigabe|kündig|kuendig|cancel|widerruf|abmeld|logout|log out|sign out|beantrag|bestell|kaufen|sperren|ändern|aendern|bearbeit|\\\\bedit|archivier|umbenenn|alle |mehrere|zip\\\\b"

    /// What the person wants from the page.
    enum Wish: String { case statements, bookings }

    /// Helpers for both questions to the page: every visible control, also in frames and shadow trees.
    static let tools = """
      const bad = new RegExp("\(forbidden)", "i"), file = /\\.pdf($|[?#])/i;
      const dated = /\\d{1,2}[.\\/]\\s?\\d{2,4}|20\\d{2}/, action = /herunterladen|download|exportieren|\\bexport\\b/i;
      const clean = t => (t || "").replace(/\\s+/g, " ").trim();
      const controls = "a, button, [role=button], [role=link], input[type=button], input[type=submit], input[type=image]";
      const seen = el => { const b = el.getBoundingClientRect(), s = getComputedStyle(el); return b.width > 3 && b.height > 3 && s.visibility !== "hidden" && s.display !== "none"; };
      function all(root, wanted, out = []) {
        for (const el of root.querySelectorAll("*")) {
          if (el.shadowRoot) all(el.shadowRoot, wanted, out);
          if (el.tagName === "IFRAME") { try { if (el.contentDocument) all(el.contentDocument, wanted, out); } catch (e) {} continue; }
          if (el.matches(wanted) && !el.disabled && el.getAttribute("aria-disabled") !== "true") out.push(el);
        }
        return out;
      }
      const words = el => clean([el.innerText, el.value, el.title, el.getAttribute("aria-label"), el.getAttribute("download"),
        ...[...el.querySelectorAll("img, svg, i, span, use")].flatMap(x => [x.getAttribute("alt"), x.getAttribute("title"), x.getAttribute("aria-label"), typeof x.className === "string" ? x.className : "", x.getAttribute("href"), x.getAttribute("xlink:href")])].join(" "));
      // Savings banks say the same word as text and as title.
      const said = el => [...new Set([el.innerText, el.value, el.title, el.getAttribute("aria-label")].map(clean).filter(Boolean))].join(" ");
      const inMenu = el => !!el.closest("nav, aside, header, footer, [role=navigation], [role=tablist], [role=menubar], [role=banner]") || el.getAttribute("role") === "tab" || el.hasAttribute("aria-current");
    """

    static func find(_ wish: Wish) -> String {
        """
        (() => {
        \(tools)
          const out = [];
          for (const el of all(document, controls)) {
            if (!seen(el) || inMenu(el)) continue;
            const href = el.tagName === "A" ? el.href || "" : "", own = words(el) + (file.test(href) ? " " + href.split("/").pop() : "");
            if (bad.test(own) || href && !/^(https?|blob|javascript):/i.test(href)) continue;
            // The smallest part around it that says a date: the row of one statement.
            let row = null;
            for (let p = el, n = 0; p && n < 8; p = p.parentElement, n++) {
              const text = clean(p.innerText);
              // More buttons than one row has: this is already the list or the page.
              if (text.length > 300 || p.querySelectorAll(controls).length > 4) break;
              if (dated.test(text)) { row = p; break; }
            }
            const isFile = file.test(href) || el.hasAttribute("download"), says = /\\bpdf\\b|kontoauszug|auszug|abrechnung|statement|rechnungsabschluss/i.test(own);
            if ("\(wish.rawValue)" === "statements") {
              // Without a date it is a menu or a button for something else.
              if (row && !says && /transaktion|umsätz|umsatz|buchung/i.test(clean(row.innerText))) continue;
              if (!(row && (isFile || action.test(own) || says)) && !(isFile && says)) continue;
            }
            // Bookings: the button beside the list. The words count more than a picture's name.
            let score = 0;
            if ("\(wish.rawValue)" === "bookings") {
              const word = said(el), kind = /\\bcsv\\b|\\bexcel\\b|\\bxlsx?\\b/i;
              if (file.test(href) || /\\bpdf\\b|abrechnung|kontoauszug/i.test(own) || !(action.test(word) || kind.test(word) || !word && action.test(own))) continue;
              const alone = row && row !== el ? (() => { const c = row.cloneNode(true); c.querySelectorAll(controls).forEach(x => x.remove()); return clean(c.textContent); })() : "";
              if (alone && alone.length < 30 && dated.test(alone)) continue;
              if (/^(umsätze |transaktionen |buchungen )?(herunterladen|download|exportieren|export|runterladen)$/i.test(word)) score += 3;
              if (kind.test(word)) score += 3;
              for (let p = el.parentElement, n = 0; p && n < 6; p = p.parentElement, n++) {
                const text = clean(p.innerText);
                if (/transaktion|umsätze|umsatz|buchung|kontobewegung/i.test(text)) { score += 6 - n; break; }
              }
              if (/drucken|print/i.test(clean(el.parentElement?.parentElement?.innerText))) score += 2;
            }
            // The name of the row, without the words on its buttons.
            let name = "";
            if (row && row !== el) { const copy = row.cloneNode(true); copy.querySelectorAll(controls + ", script, style").forEach(x => x.remove()); name = clean([...copy.querySelectorAll("*")].filter(x => !x.children.length).map(x => x.textContent).join(" ") || copy.textContent); }
            const label = [name, clean(el.innerText), own].find(x => x && ("\(wish.rawValue)" === "bookings" || dated.test(x))) || own || "Dokument";
            const url = isFile && /^https?:/i.test(href) ? href : "";
            if (url && out.some(o => o.url === url)) continue;
            out.push({ el, row, score, label: label.slice(0, 120), url });
            if (out.length >= 200) break;
          }
          // One per row: a picture and a word may do the same.
          if ("\(wish.rawValue)" === "bookings" && out.length) {
            const best = Math.max(...out.map(o => o.score));
            for (let i = out.length - 1; i >= 0; i--) if (out[i].score < best) out.splice(i, 1);
          }
          window.__kind = false;
          all(document, "*").forEach(x => { if (x.__asked || x.__known) { x.__asked = x.__known = false; } });
          window.__documents = out.filter((a, i) => !out.some((b, k) => b !== a && b.el.contains(a.el)) && !(a.row && a.row !== a.el && out.some((b, k) => k < i && b.row === a.row)));
          return window.__documents.map((d, i) => ({ id: i, label: d.label, url: d.url }));
        })()
        """
    }

    /// The page asks back, like "PDF or CSV?", in a window, below the button, or
    /// on a page of its own. Only what was not there before the click counts, so
    /// a menu that says "PDF" stays alone. Returns the next thing to click: first
    /// the kind of file, then the button that loads it. -1: a window is open, but
    /// nothing in it is clear.
    static func answer(_ wish: Wish) -> String {
        """
        (() => {
        \(tools)
          const box = all(document, "[role=dialog], [role=alertdialog], dialog[open], [aria-modal=true]").filter(b => seen(b) && !b.__known).pop();
          const isBookings = "\(wish.rawValue)" === "bookings", known = window.__labels;
          // A new document knows nothing of before.
          if (!box && !known && !isBookings) return null;
          const place = box || document, kinds = isBookings ? [/\\bcsv\\b/i, /\\bexcel\\b|\\bxlsx?\\b/i] : [/\\bpdf\\b/i];
          const add = el => { el.__asked = true; return (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1; };
          const text = o => clean([o.innerText, o.value, o.getAttribute("aria-label"), ...(o.labels ? [...o.labels].map(l => l.innerText) : []), o.closest("label")?.innerText].join(" "));
          const isOn = o => o.checked || o.getAttribute("aria-checked") === "true";
          const labels = o => [...(o.labels || []), o.closest("label")].filter(l => l && seen(l));
          const shownFor = o => labels(o)[0] || (seen(o) ? o : null);
          const isNew = el => box || !el.__known && !(known && known.has(said(el))) && !inMenu(el);
          const radios = all(place, "input[type=radio], [role=radio], [role=menuitemradio]").filter(o => { const s = shownFor(o); return s && (box || !s.__known) && kinds.some(k => k.test(text(o))); });
          const free = b => seen(b) && !b.__asked && !bad.test(words(b)) && isNew(b);
          const best = kinds.map(k => radios.find(o => k.test(text(o)))).find(Boolean);
          let chosen = !!best && isOn(best);
          if (best && !chosen) {
            // Nothing is loaded before the page shows that the choice arrived.
            best.__tries = (best.__tries || 0) + 1;
            if (best.__tries > 4) return -1;
            return add(best.__tries % 2 ? shownFor(best) : seen(best) ? best : shownFor(best));
          }
          if (!best) for (const kind of kinds) {
            const direct = all(place, controls + ", label, [role=menuitem], [role=option], [role=tab]").find(b => free(b) && kind.test(words(b)) && said(b).length < 80);
            if (direct) { window.__kind = true; return add(direct); }
          }
          chosen = chosen || window.__kind;
          // The first button had the same word, so here only the place or the element tells them apart.
          const go = (chosen || box && !radios.length) && all(place, controls).find(b => seen(b) && !b.__asked && !bad.test(words(b)) && (box || !b.__known && !inMenu(b)) && action.test(words(b)));
          return go ? add(go) : box ? -1 : null;
        })()
        """
    }

    /// The way to the right page: links the person would click in the menu, the
    /// clearest first. `tried` are words that were clicked before.
    static func way(_ wish: Wish, tried: [String]) -> String {
        let names = wish == .statements
            ? [#"^pdf-abrechnungen$"#, #"^(elektronische )?konto(auszug|auszüge)$"#, #"^(kreditkarten)?abrechnungen$"#, #"kontoauszüge|abrechnungen"#, #"^(elektronisches )?postfach|^dokumente$|^online-dokumente$"#]
            : [#"^aktuelle (transaktionen|umsätze)$"#, #"^(kürzliche )?(transaktionen|umsätze)$"#, #"kontobewegungen|transaktionen|umsätze"#]
        func list(_ items: [String]) -> String { (try? JSONEncoder().encode(items)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
        return """
        (() => {
        \(tools)
          const tried = new Set(\(list(tried))), names = \(list(names)).map(n => new RegExp(n, "i"));
          const links = all(document, controls + ", [role=tab], [role=menuitem]").filter(el => seen(el) && !tried.has(said(el)) && !bad.test(words(el)) && said(el).length < 60 && !action.test(said(el)));
          for (const [i, name] of names.entries()) {
            const el = links.find(l => name.test(said(l)));
            if (!el) continue;
            const id = (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1;
            return { id, name: said(el), clear: i === 0 };
          }
          return null;
        })()
        """
    }

    /// What brings older statements: "Vergangene Abrechnungen", once inside also years and "Mehr anzeigen".
    /// `tried` were clicked before. "Mehr" may come again and again while the list grows.
    static func older(tried: [String], isInside: Bool) -> String {
        let words = (try? JSONEncoder().encode(tried)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return """
        (() => {
        \(tools)
          const tried = new Set(\(words)), names = [/^(vergangene|frühere|ältere|vorherige|bisherige|past|previous|older) (pdf-?|online-?|konto|kreditkarten)?\\s?(abrechnung(en|\\(en\\))?|auszüge|kontoauszüge|statements)( (anzeigen|ansehen))?$/i];
          if (\(isInside)) names.push(/^(jahr )?20\\d{2}$/i, /^(mehr|weitere|ältere)( (abrechnungen|auszüge|dokumente))?( (anzeigen|laden))$/i);
          const links = all(document, controls + ", [role=tab], [role=menuitem], summary").filter(el => seen(el) && !bad.test(words(el)) && !action.test(said(el)) && said(el).length < 60);
          for (const [i, name] of names.entries()) {
            const el = links.find(l => name.test(said(l)) && (i === 2 || !tried.has(said(l))));
            if (el) return { id: (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1, name: said(el) };
          }
          return null;
        })()
        """
    }

    /// Short pieces of the page that name PAYBACK, for `PaybackPoints` to read.
    static let points = """
    (() => {
    \(tools)
      return all(document, "*").filter(el => !/^(SCRIPT|STYLE|NOSCRIPT)$/.test(el.tagName) && /payback/i.test(el.textContent) && seen(el)).map(el => clean(el.innerText)).filter(t => t.length < 160 && /\\d/.test(t)).slice(0, 80);
    })()
    """

    /// Short pieces of the page that name a balance, for `PageBalance` to read.
    static let balances = """
    (() => {
    \(tools)
      return all(document, "*").filter(el => !/^(SCRIPT|STYLE|NOSCRIPT)$/.test(el.tagName) && /saldo|kontostand|(offener|ausstehender|aktueller) (gesamt)?betrag|balance/i.test(el.textContent) && seen(el)).map(el => clean(el.innerText)).filter(t => t.length < 240 && /\\d,\\d{2}/.test(t)).slice(0, 80);
    })()
    """

    /// Short pieces of the page that name the credit, for `PageCredit` to read.
    static let credits = """
    (() => {
    \(tools)
      return all(document, "*").filter(el => !/^(SCRIPT|STYLE|NOSCRIPT)$/.test(el.tagName) && /guthaben|balance|verfügbar|available/i.test(el.textContent) && seen(el)).map(el => clean(el.innerText)).filter(t => t.length < 160 && /\\d,\\d{2}/.test(t)).slice(0, 120);
    })()
    """

    /// A window that stays open after the file came would cover the next row.
    static let close = """
    (() => {
    \(tools)
      const box = all(document, "[role=dialog], [role=alertdialog], dialog[open], [aria-modal=true]").filter(b => seen(b) && !b.__known).pop();
      if (!box) return null;
      const el = all(box, controls).find(b => seen(b) && /^(schließen|close|fertig|abbrechen|cancel|x|×|✕)$/i.test(said(b)));
      return el ? (window.__documents = window.__documents || []).push({ el, label: "", url: "" }) - 1 : null;
    })()
    """

    /// What helps to find out why a page does not work. Only words of buttons
    /// about files, with every digit hidden: no names, no amounts, no accounts.
    static let report = """
    (() => {
    \(tools)
      const about = /laden|download|export|csv|excel|xls|pdf|format|datei|schließen|abbrechen|weiter|kontoausz|abrechnung|umsätze|transaktionen|postfach|dokumente/i;
      const line = el => el.tagName.toLowerCase() + (el.getAttribute("role") ? "[" + el.getAttribute("role") + "]" : "") + " „" + said(el).slice(0, 60).replace(/\\d/g, "#") + "“" + (seen(el) ? "" : " unsichtbar") + (inMenu(el) ? " Menü" : "") + (el.__asked ? " geklickt" : "") + (el.__known ? "" : " neu");
      const list = all(document, controls + ", input[type=radio], [role=radio], label, [role=menuitem], [role=option], [role=dialog], [aria-modal=true]");
      const far = [...document.querySelectorAll("iframe")].filter(f => { try { return !f.contentDocument; } catch (e) { return true; } }).length;
      return ["Fremde Rahmen: " + far, ...list.filter(el => el.matches("[role=dialog], [aria-modal=true]") || about.test(said(el)) && said(el).length < 80).slice(0, 40).map(el => el.matches("[role=dialog], [aria-modal=true]") ? "Fenster" + (seen(el) ? "" : " unsichtbar") : line(el))].join("\\n");
    })()
    """

    /// The place of the click, once it is in view and nothing covers it.
    /// `first` remembers what is there before anything opens.
    static func place(_ id: Int, first: Bool = false) -> String {
        """
        (() => {
        \(first ? "(() => { \(tools) window.__labels = new Set(); window.__kind = false; all(document, controls + ', label, input[type=radio], [role=radio], [role=menuitem], [role=menuitemradio], [role=option], [role=tab], [role=dialog], [role=alertdialog], dialog, [aria-modal=true]').forEach(x => { x.__known = seen(x); x.__tries = 0; const s = x.__known ? said(x) : ''; if (s && s.length < 80 && !action.test(s)) window.__labels.add(s); }); })();" : "")
          const d = (window.__documents || [])[\(id)];
          if (!d || !d.el.isConnected) return null;
          d.el.__asked = true;
          d.el.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
          const r = d.el.getBoundingClientRect(), x = r.x + r.width / 2, y = r.y + r.height / 2;
          let hit = d.el.getRootNode().elementFromPoint(x, y);
          if (!hit || !(d.el === hit || d.el.contains(hit) || [...(d.el.labels || [])].some(l => l.contains(hit)) || d.el.control && d.el.control === hit || hit.contains(d.el) && hit.getBoundingClientRect().width < r.width + 40)) return null;
          let dx = 0, dy = 0, w = d.el.ownerDocument.defaultView;
          while (w && w !== window && w.frameElement) { const f = w.frameElement.getBoundingClientRect(); dx += f.x; dy += f.y; w = w.parent; }
          return [x + dx, y + dy];
        })()
        """
    }

    /// iPhone and iPad: no app can touch the screen for the person there. So the page
    /// gets the events of a click at the place that `place` just checked. WebKit counts
    /// a script from the app as the wish of the person, so downloads start.
    static func press(_ id: Int) -> String {
        """
        (() => {
          const d = (window.__documents || [])[\(id)];
          if (!d || !d.el.isConnected) return false;
          const r = d.el.getBoundingClientRect(), x = r.x + r.width / 2, y = r.y + r.height / 2, hit = d.el.getRootNode().elementFromPoint(x, y);
          const at = hit && d.el.contains(hit) ? hit : d.el, w = d.el.ownerDocument.defaultView;
          const facts = { bubbles: true, cancelable: true, composed: true, view: w, clientX: x, clientY: y, button: 0, detail: 1 };
          const pointer = { ...facts, pointerId: 1, pointerType: "touch", isPrimary: true };
          at.dispatchEvent(new w.PointerEvent("pointerdown", { ...pointer, buttons: 1 }));
          at.dispatchEvent(new w.MouseEvent("mousedown", { ...facts, buttons: 1 }));
          at.dispatchEvent(new w.PointerEvent("pointerup", pointer));
          at.dispatchEvent(new w.MouseEvent("mouseup", facts));
          at.dispatchEvent(new w.MouseEvent("click", facts));
          return true;
        })()
        """
    }
}

/// Which statement came from which row of a site. Only days and numbers, and only on this device.
enum TakenStatements {
    private static let key = "statements.rows"
    private static var memory: [String: [String: String]] = [:]
    private static var all: [String: [String: String]] {
        get { Store.isOverridden ? memory : UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:] }
        set { if Store.isOverridden { memory = newValue } else { UserDefaults.standard.set(newValue, forKey: key) } }
    }
    static func id(_ label: String, at host: String) -> UUID? { all[host]?[label].flatMap(UUID.init(uuidString:)) }
    static func add(_ label: String, _ id: UUID, at host: String) { all[host, default: [:]][label] = id.uuidString }
    static func forget() { all = [:] }
}

extension BankBrowser {
    private struct Outcome {
        var done = 0, missed = 0, stopped: String?
        mutating func add(_ other: Outcome) { (done, missed, stopped) = (done + other.done, missed + other.missed, other.stopped ?? stopped) }
    }

    /// The card that the points belong to: the chosen one, or the only one.
    var pointsAccount: UUID? {
        let cards = model?.fetch(Account.self).filter { site.accounts.contains($0.uid) && $0.kind == AccountKind.card.rawValue } ?? []
        return cards.first { $0.uid == account }?.uid ?? (cards.count == 1 ? cards[0].uid : nil)
    }

    /// Reads the points of PAYBACK, when the page shows them. Clicks nothing.
    @discardableResult
    func readPoints(tells: Bool = false) async -> Int? {
        guard let id = pointsAccount, let page = top else { return nil }
        let texts = (try? await page.evaluateJavaScript(PageScan.points, in: nil, contentWorld: PageScan.world) as? [String]) ?? []
        guard let points = PaybackPoints.read(texts), let model, model.phase == .unlocked, let card = model.fetch(Account.self).first(where: { $0.uid == id }) else {
            if tells { news = loc("Auf dieser Seite finde ich keinen PAYBACK-Punktestand.") }
            // Seen on a page before, in the same run.
            return tells ? nil : lastPoints
        }
        // An own account for the points, when there is one, else they stand at the card.
        let target = model.fetch(Account.self).filter(\.isPoints).min { $0.createdAt < $1.createdAt } ?? card
        (target.points, target.pointsDay, lastPoints) = (points, .now, points)
        if target !== card { (card.points, card.pointsDay) = (nil, nil) }
        model.save()
        if tells { news = loc("\(points.formatted(.number.locale(german))) PAYBACK-Punkte in „\(target.name)“ gespeichert.") }
        return points
    }

    /// Only where the page can mean no other account: the one card of this site, or the one that was chosen.
    var balanceAccount: UUID? {
        guard let id = pointsAccount, site.accounts.count == 1 || id == account || site.url.host()?.lowercased().hasSuffix("americanexpress.com") == true else { return nil }
        return id
    }

    /// Takes the balance the page shows for the card. Clicks nothing.
    @discardableResult
    func readBalance(tells: Bool = false) async -> Int? {
        guard let id = balanceAccount, let page = top else { return nil }
        let texts = (try? await page.evaluateJavaScript(PageScan.balances, in: nil, contentWorld: PageScan.world) as? [String]) ?? []
        guard let cents = PageBalance.read(texts), let model, model.phase == .unlocked, let card = model.fetch(Account.self).first(where: { $0.uid == id }) else {
            if tells { news = loc("Auf dieser Seite finde ich keinen eindeutigen Kontostand. Du kannst ihn unter „Konto bearbeiten“ selbst eintragen.") }
            return tells ? nil : lastBalance
        }
        model.setBankBalance(cents, of: id)
        model.save()
        lastBalance = cents
        if tells { news = loc("Kontostand \(Money.format(cents)) in „\(card.name)“ übernommen.") }
        return cents
    }

    /// Loaded from this row before and still on the shelf, or clearly the same day.
    func isHere(_ label: String) -> Bool {
        guard let list = model?.statements.list else { return false }
        if let id = TakenStatements.id(label, at: site.url.host() ?? "") , list.contains(where: { $0.id == id }) { return true }
        guard let one = account ?? (site.accounts.count == 1 ? site.accounts[0] : nil) else { return false }
        return StatementRow.isHere(label, in: list.filter { $0.account == one })
    }

    private func look(_ wish: PageScan.Wish, on page: WKWebView) async -> [PageDocument] {
        let raw = try? await page.evaluateJavaScript(PageScan.find(wish), in: nil, contentWorld: PageScan.world) as? [[String: Any]]
        return (raw ?? []).compactMap { d in
            guard let id = d["id"] as? Int, let label = d["label"] as? String else { return nil }
            let url = (d["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            return PageDocument(id: id, label: label, url: Self.isAllowed(url) ? url : nil)
        }
    }

    /// Asks the page once. Changes nothing there.
    func scan(_ wish: PageScan.Wish = .statements) async {
        guard let top, !isLoading, loop == nil else { return }
        found = nil
        let list = await look(wish, on: top)
        self.wish = wish
        switch wish {
        case .statements:
            if list.isEmpty { news = loc("Auf dieser Seite finde ich keine Auszüge. Öffne zuerst die Liste in deinem Postfach oder lade sie einzeln.") } else { found = list }
        case .bookings:
            // One button is clear. Several: the person says which.
            if list.isEmpty { news = loc("Hier finde ich keinen Knopf zum Herunterladen von Umsätzen. Öffne die Umsätze deines Kontos und versuche es noch einmal.") } else if list.count == 1 { loadAll(list) } else { found = list }
        }
    }

    func stopAll() { loop?.cancel() }

    /// What the person chose, one after the other.
    func loadAll(_ documents: [PageDocument]) {
        guard loop == nil, let page = top, !documents.isEmpty else { return }
        (found, report, trace, summary) = (nil, nil, [], "")
        let wish = wish
        loop = Task {
            let before = taken, out = await load(documents, wish, on: page)
            loop = nil
            if wish == .bookings { if out.done == 0 { news = out.stopped ?? loc("Es kam keine Datei. Lade die Umsätze bitte selbst als CSV oder Excel herunter.") } } else { news = say(out, before) }
        }
    }

    /// Goes to the statements and to the bookings by itself, once the person has
    /// signed in, and takes what is new.
    func fetchEverything(bookings: Bool) {
        guard loop == nil, let page = top else { return }
        (found, report, trace, summary, lastBalance) = (nil, nil, [], "", nil)
        loop = Task {
            let before = taken
            var parts: [String] = []
            news = loc("Suche die Kontoauszüge …")
            wish = .statements
            // The first page after signing in mostly shows the balance.
            await readBalance()
            let all = await reach(.statements, on: page), new = all.filter { !isHere($0.label) }
            await readPoints()
            if lastBalance == nil { await readBalance() }
            var total = new.isEmpty ? Outcome() : await load(new, .statements, on: page), skipped = all.count - new.count
            // Then the older ones, page by page.
            var tried: [String] = [], isInside = false, seen = Set(all.map(\.label))
            while total.stopped == nil, !Task.isCancelled, tried.count < 40,
                  let way = try? await page.evaluateJavaScript(PageScan.older(tried: tried, isInside: isInside), in: nil, contentWorld: PageScan.world) as? [String: Any],
                  let id = way["id"] as? Int, let name = way["name"] as? String {
                let isMore = tried.contains(name)
                tried.append(name)
                trace.append(loc("Ältere: \(name.replacing(/[0-9]/, with: "#"))"))
                news = loc("Suche ältere Abrechnungen …")
                guard await click(id, on: page) else { if isMore { break }; continue }
                isInside = true
                let known = seen, list = await settle(.statements, on: page, isNew: { list in list.contains { !known.contains($0.label) } })
                let next = list.filter { !seen.contains($0.label) }
                // "Mehr" that brings nothing more is at its end.
                if next.isEmpty, isMore { break }
                seen.formUnion(next.map(\.label))
                let fresh = next.filter { !isHere($0.label) }
                skipped += next.count - fresh.count
                if !fresh.isEmpty { total.add(await load(fresh, .statements, on: page)) }
            }
            if seen.isEmpty { parts.append(loc("Kontoauszüge nicht gefunden.")) } else if total.done + total.missed == 0 { parts.append(skipped == 1 ? loc("1 Auszug ist schon vorhanden, nichts Neues.") : loc("Alle \(skipped) Auszüge sind schon vorhanden.")) } else { parts.append(say(total, before, skipped: skipped)) }
            if bookings, !Task.isCancelled {
                news = loc("Suche die Umsätze …")
                wish = .bookings
                let buttons = await reach(.bookings, on: page)
                if let button = buttons.first {
                    summary = parts.joined(separator: " ")
                    let out = await load([button], .bookings, on: page)
                    parts.append(out.done > 0 ? loc("Umsätze geladen.") : out.stopped ?? loc("Umsätze: Es kam keine Datei."))
                } else if await readBookings(on: page) { parts.append(news) } else { parts.append(loc("Umsätze nicht gefunden.")) }
            }
            if let cents = lastBalance == nil ? await readBalance() : lastBalance { parts.append(loc("Kontostand \(Money.format(cents)).")) } else if balanceAccount != nil { parts.append(loc("Kontostand nicht gefunden.")) }
            if let points = await readPoints() { parts.append(loc("\(points.formatted(.number.locale(german))) PAYBACK-Punkte.")) }
            if Task.isCancelled { parts.append(loc("Angehalten.")) }
            if parts.contains(where: { [loc("Kontoauszüge nicht gefunden."), loc("Umsätze nicht gefunden.")].contains($0) }), report == nil { report = await describe(page) }
            news = parts.joined(separator: " ")
            summary = ""
            loop = nil
        }
    }

    /// Follows the menu until the page has what is wanted.
    private func reach(_ wish: PageScan.Wish, on page: WKWebView) async -> [PageDocument] {
        var tried: [String] = [], list = await look(wish, on: page)
        for _ in 0..<4 {
            if Task.isCancelled { return [] }
            let way = try? await page.evaluateJavaScript(PageScan.way(wish, tried: tried), in: nil, contentWorld: PageScan.world) as? [String: Any]
            // "Aktuelle Transaktionen" is better than whatever period is open now.
            guard list.isEmpty || way?["clear"] as? Bool == true && tried.isEmpty else { return list }
            guard let id = way?["id"] as? Int, let name = way?["name"] as? String else { return list }
            tried.append(name)
            trace.append("Weg: \(name.replacing(/[0-9]/, with: "#"))")
            guard await click(id, on: page) else { continue }
            list = await settle(wish, on: page, orElse: {
                // Nothing yet, but the menu shows the next step: no need to wait for the end.
                (try? await page.evaluateJavaScript(PageScan.way(wish, tried: tried), in: nil, contentWorld: PageScan.world) as? [String: Any]) != nil
            })
        }
        return list
    }

    /// New pages come in pieces. Waits until the list is there and no longer grows.
    private func settle(_ wish: PageScan.Wish, on page: WKWebView, isNew: ([PageDocument]) -> Bool = { !$0.isEmpty }, orElse: () async -> Bool = { false }) async -> [PageDocument] {
        var list: [PageDocument] = [], last = -1, end = ContinuousClock.now + .seconds(12)
        _ = await wait(1.2) { false }
        while ContinuousClock.now < end, !Task.isCancelled {
            if !page.isLoading { list = await look(wish, on: page) }
            if isNew(list), list.count == last { break }
            if list.isEmpty, last == 0, !page.isLoading, ContinuousClock.now > end - .seconds(8), await orElse() { break }
            last = list.count
            _ = await wait(0.7) { false }
            if Store.isOverridden, end > .now + .seconds(9) { end = .now + .seconds(9) }
        }
        return list
    }

    private func say(_ out: Outcome, _ before: Int, skipped: Int = 0) -> String {
        let new = taken - before
        var parts = [new == 1 ? loc("1 neuer Auszug") : loc("\(new) neue Auszüge")]
        let known = max(0, out.done - new) + skipped
        if known > 0 { parts.append(loc("\(known) schon vorhanden")) }
        if out.missed > 0 { parts.append(loc("\(out.missed) ohne Datei")) }
        return parts.joined(separator: ", ") + "." + (out.stopped.map { " " + $0 } ?? "")
    }

    /// Clicks one after the other, with a pause, like a person would.
    private func load(_ documents: [PageDocument], _ wish: PageScan.Wish, on page: WKWebView) async -> Outcome {
        let start = page.url, host = site.url.host() ?? ""
        var out = Outcome(), inRow = 0
        for (i, document) in documents.enumerated() {
            if Task.isCancelled { out.stopped = loc("Angehalten."); break }
            news = wish == .bookings ? loc("Umsätze werden geladen …") : loc("Lade \(i + 1) von \(documents.count) …")
            let ended = finished
            let hasCome: @MainActor () -> Bool = { self.working > 0 || self.finished > ended }
            var isAsking = false, isGone = false
            if let url = document.url { track(await page.startDownload(using: URLRequest(url: url))) } else { isGone = !(await click(document.id, on: page, first: true)) }
            if isGone { trace.append("Zeile \(i + 1): verdeckt oder weg") } else {
                // The page may ask for the kind of file first, and take its time for that.
                var steps = 0, puzzled = 0, end = ContinuousClock.now + .seconds(10)
                while !(await wait(0.6, hasCome)), ContinuousClock.now < end, !Task.isCancelled {
                    let next = try? await page.evaluateJavaScript(PageScan.answer(wish), in: nil, contentWorld: PageScan.world) as? Int
                    trace.append("Zeile \(i + 1): Antwort \(next.map(String.init) ?? "keine")")
                    if let next, next >= 0, steps < 6, await click(next, on: page) {
                        steps += 1
                        puzzled = 0
                        end = .now + .seconds(15)
                    } else if next != nil {
                        puzzled += 1
                        if puzzled > 6 { isAsking = true; break }
                    }
                }
                if hasCome() { _ = await wait(90) { self.working == 0 } }
            }
            while views.count > 1, top !== page { closeTop() }
            if finished > ended {
                (out.done, inRow) = (out.done + 1, 0)
                if wish == .statements, let arrived { TakenStatements.add(document.label, arrived, at: host) }
                if let shut = try? await page.evaluateJavaScript(PageScan.close, in: nil, contentWorld: PageScan.world) as? Int { _ = await click(shut, on: page); _ = await wait(0.6) { false } }
            } else {
                (out.missed, inRow) = (out.missed + 1, inRow + 1)
                report = await describe(page)
                if isAsking { out.stopped = wish == .bookings ? loc("Die Seite fragt nach. Wähle CSV oder Excel und lade die Datei, FinanzVault übernimmt sie dann.") : loc("Die Seite fragt nach. Beantworte es dort, FinanzVault nimmt das PDF dann an."); break }
                if page.url?.path != start?.path { out.stopped = wish == .bookings ? loc("Die Seite hat gewechselt. Wähle dort CSV oder Excel, FinanzVault übernimmt die Datei dann.") : loc("Die Seite hat gewechselt. Gehe zurück zur Liste und versuche es noch einmal."); break }
                if inRow == 2 { out.stopped = loc("Diese Seite gibt die Dateien so nicht heraus. Lade sie bitte einzeln."); break }
            }
            _ = await wait(Store.isOverridden ? 0.1 : 0.8) { false }
        }
        return out
    }

    /// For the clipboard, when the person wants to ask for help. Only words of
    /// buttons about files and menus, with every digit hidden.
    func describe(_ page: WKWebView) async -> String {
        let seen = try? await page.evaluateJavaScript(PageScan.report, in: nil, contentWorld: PageScan.world) as? String
        let path = (page.url?.path ?? "").replacing(/[0-9]/, with: "#")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return "FinanzVault \(version), \(wish.rawValue)\nSeite: \(page.url?.host() ?? "")\(path)\n\(trace.suffix(40).joined(separator: "\n"))\n\(seen ?? loc("Die Seite antwortet nicht."))"
    }

    /// False when it is gone or something covers it.
    func click(_ id: Int, on page: WKWebView, first: Bool = false) async -> Bool {
        guard let place = try? await page.evaluateJavaScript(PageScan.place(id, first: first), in: nil, contentWorld: PageScan.world) as? [Double], place.count == 2 else { return false }
        #if os(macOS)
        Self.click(page, at: CGPoint(x: place[0], y: place[1]))
        return true
        #else
        return (try? await page.evaluateJavaScript(PageScan.press(id), in: nil, contentWorld: PageScan.world) as? Bool) == true
        #endif
    }

    func wait(_ seconds: Double, _ fits: @MainActor () -> Bool) async -> Bool {
        let began = ContinuousClock.now
        while began.duration(to: .now) < .seconds(seconds) {
            if fits() { return true }
            do { try await Task.sleep(for: .seconds(0.05)) } catch { return false }
        }
        return false
    }

    #if os(macOS)
    /// A real click: a page may only start a download by script after one.
    static func click(_ view: WKWebView, at place: CGPoint) {
        guard let window = view.window else { return }
        let inside = CGPoint(x: place.x, y: view.isFlipped ? place.y : view.bounds.height - place.y), point = view.convert(inside, to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0) else { return }
            if kind == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }
    #endif
}

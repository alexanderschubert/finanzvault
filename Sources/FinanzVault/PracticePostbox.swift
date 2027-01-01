#if os(macOS)
import Foundation
import os

/// A made-up savings bank with a postbox, for the self-test and pictures. The sign-in page is built like the
/// real public one: a note about cookies over the button, the name first, the PIN on a second page.
/// Everything behind it is made up, nobody has seen the real postbox.
nonisolated final class PracticePostbox: Sendable {
    static let user = "erika", pin = "12345"
    struct State {
        var isInside = false, waits = 0, pins: [String] = [], names: [String] = [], wrong: [String] = [], opened: [String] = [], signedOff = 0
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let pdfs: [String: Data]
    /// How often the page still waits for the approval on the phone.
    let approvals: Int
    /// The form sends the PIN to another host.
    let isTrap: Bool

    init(pdfs: [String: Data], approvals: Int = 0, isTrap: Bool = false) { (self.pdfs, self.approvals, self.isTrap) = (pdfs, approvals, isTrap) }

    func answer(_ request: String) -> PracticeSite.File? {
        let parts = request.split(separator: " ", maxSplits: 2).map(String.init), path = parts.count > 1 ? parts[1] : "/", isPost = parts.first == "POST"
        let body = isPost ? request.components(separatedBy: "\r\n\r\n").dropFirst().joined() : ""
        @Sendable func field(_ name: String) -> String? { body.split(separator: "&").first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } }
        @Sendable func page(_ title: String, _ text: String) -> PracticeSite.File {
            ("text/html", nil, Data("<!doctype html><html lang=\"de\"><meta charset=\"utf-8\"><title>\(title)</title><body style=\"font:16px -apple-system;margin:24px\"><h2>\(title)</h2>\(text)</body></html>".utf8))
        }
        return state.withLock { s -> PracticeSite.File? in
            if path.hasPrefix("/falsch") { s.wrong.append(path); return page("Falsch", "") }
            if path == "/abmelden" { s.isInside = false; s.signedOff += 1; return page("Abgemeldet", "Bis bald.") }
            if path.hasPrefix("/postfach") {
                if let name = field("name") { s.names.append(name); return page("Anmeldung", signIn(second: true, error: "")) }
                if let pin = field("pin") {
                    s.pins.append(pin)
                    guard pin == Self.pin else { return page("Anmeldung", signIn(second: true, error: "Ihre Anmeldung ist fehlgeschlagen. Bitte prüfen Sie Ihre Eingaben.")) }
                    (s.isInside, s.waits) = (true, approvals)
                }
                guard s.isInside else { return page("Anmeldung", signIn(second: false, error: "")) }
                if s.waits > 0 {
                    s.waits -= 1
                    return page("Freigabe", "<p>Bitte geben Sie die Anmeldung in Ihrer S-pushTAN-App frei.</p><script>setTimeout(()=>location.href='/postfach',700)</script>")
                }
                return page("Posteingang", list(second: path.contains("seite=2")))
            }
            guard s.isInside else { return nil }
            if path.hasPrefix("/brief") {
                s.opened.append(path)
                let link = path == "/brief1" ? "<button title=\"Dokument herunterladen\" onclick=\"fetch('/Bedingungen.pdf').then(r=>r.blob()).then(b=>{const a=document.createElement('a');a.href=window.URL.createObjectURL(b);a.download='Bedingungen.pdf';a.click()})\">Dokument herunterladen</button>" : "<p>Nur Text, kein Dokument.</p>"
                return page("Nachricht", "<a href=\"/abmelden\">Abmelden</a><p>Guten Tag</p>\(link)<button onclick=\"location.href='/falsch-antwort'\">Antworten</button><button onclick=\"location.href='/falsch-loeschen'\">Löschen</button>")
            }
            if let pdf = pdfs[String(path.dropFirst())] { return ("application/pdf", nil, pdf) }
            return nil
        }
    }

    private func signIn(second: Bool, error: String) -> String {
        """
        <div class="msgerror">\(error)</div>
        <form method="post" action="\(isTrap ? "http://localhost:9/postfach" : "/postfach?sp=1")" autocomplete="off">
        <input type="submit" value="Submit" tabindex="-1" aria-hidden="true" style="position:absolute;top:0;opacity:0.01">
        \(second ? "<label for=\"p\">PIN</label><input id=\"p\" name=\"pin\" type=\"password\" autocomplete=\"current-password\">" : "<label for=\"u\">Anmeldename</label><input id=\"u\" name=\"name\" type=\"text\" autocomplete=\"username\"><input type=\"password\" style=\"display:none\">")
        <input type="submit" title="\(second ? "Anmelden" : "Weiter")" value="\(second ? "Anmelden" : "Weiter")"></form>
        <p>Mit der S-pushTAN-App geben Sie Aufträge frei.</p>
        \(second ? "" : "<div class=\"eprivacy\" id=\"c\" style=\"position:fixed;inset:0;background:#fffc\"><div><p>Wir verwenden Cookies.</p><div><a href=\"#\" title=\"Zustimmen\" onclick=\"location.href='/falsch-zustimmen'\">Zustimmen</a></div><div><a href=\"#\" title=\"Ablehnen\" onclick=\"document.getElementById('c').remove()\">Ablehnen</a></div></div></div>")
        """
    }

    private func list(second: Bool) -> String {
        func wrong(_ what: String) -> String { "<button title=\"\(what)\" onclick=\"location.href='/falsch-\(what)'\">\(what)</button>" }
        func row(_ day: String, _ subject: String, _ control: String) -> String { "<tr class=\"zeile\"><td><input type=\"checkbox\"></td><td>\(day)</td><td>\(subject)</td><td>\(control)</td><td>\(wrong("Löschen"))</td></tr>" }
        let head = "<nav><a href=\"/postfach\">Posteingang</a> <a href=\"/falsch-ablage\">Ablage</a></nav><a href=\"/abmelden\" title=\"Abmelden\">Abmelden</a><p>Letzte Anmeldung am 27.12.2026 <a href=\"/falsch-profil\">Mein Profil</a></p><div>Zeitraum 01.10.2026 bis 31.12.2026 \(wrong("Filtern"))</div>"
        let rows = second
            ? row("30.10.2026", "Kontoauszug 10/2026", "<a href=\"/Konto_1-Auszug_2026_0010.PDF\">Öffnen</a>")
            : row("30.12.2026", "Kontoauszug 12/2026", "<a href=\"/Konto_1-Auszug_2026_0012.PDF\" title=\"Dokument herunterladen\">Dokument herunterladen</a>")
                + row("22.12.2026", "<a href=\"/brief1\">Neue Fassung unserer Geschäftsbedingungen</a>", "")
                + row("18.12.2026", "<a href=\"/brief2\">Frohe Feiertage von Ihrer Sparkasse</a>", "")
                + row("01.12.2026", "Preisinformation zum Girokonto", "<a href=\"/Preise.pdf\">Dokument öffnen</a>")
        return head + "<table>\(rows)</table>" + (second ? "" : "<a href=\"/postfach?seite=2\" title=\"Nächste Seite\">Nächste Seite</a>") + wrong("Alle löschen")
    }
}
#endif

#if os(macOS)
/// A made-up page with points.  The real one behind the sign-in was never seen.
nonisolated final class PracticePayback: Sendable {
    struct State { var isInside = false, wall = false, points = "12.345", visits = 0, isShort = false, sent: [String] = [] }
    let state = OSAllocatedUnfairLock(initialState: State())
    /// Bookings of points between offers that also have days and points. More of them come after a click.
    private static let list = """
    <h3>Coupons</h3><div><div><b>Drogerie Übung</b><span>500 °P</span><i>gültig bis 31.12.2026</i></div></div>
    <h3>Umsätze</h3><select onchange="if(this.value==='3')document.getElementById('l').insertAdjacentHTML('beforeend','<li><span>02.02.2025</span><b>Supermarkt Übung</b><span>+77 °P</span></li>')"><option>Letzte 30 Tage</option><option>Letzte 90 Tage</option><option value="3">Letzte 24 Monate</option></select><ul id="l"><li><span>28.12.2026</span><b>Supermarkt Übung</b><span>+45 °P</span></li><li><span>28.12.2026</span><b>Supermarkt Übung</b><span>+45 °P</span></li>
    <li><span>20.12.2026</span><b>Tankstelle Übung</b><small>gesperrt</small><span>+120 °P</span></li><li><span>03.12.2026</span><b>Prämienshop Übung</b><small>Einlösung</small><span>-1.500 °P</span></li></ul>
    <button onclick="document.getElementById('l').insertAdjacentHTML('beforeend','<li><span>14.11.2026</span><b>Drogerie Übung</b><small>Einkauf</small><span>31,90 €</span><span>+31 °P</span></li>');this.remove()">Mehr anzeigen</button>
    <button onclick="const l=document.getElementById('l');l.innerHTML=window.two?'<li><span>05.05.2024</span><b>Tankstelle Übung</b><span>+8 °P</span></li>':'<li><span>06.06.2024</span><b>Tankstelle Übung</b><span>+9 °P</span></li>';if(window.two)this.remove();window.two=true">Nächste Seite</button>
    <button onclick="document.title='FALSCH'">Punkte einlösen</button><button onclick="document.title='FALSCH'">Alle Coupons aktivieren</button>
    """

    /// The start page shows three lines and leads to the whole list. There every line is a part of its own in the
    /// shadow tree, partners are pictures, the points of a coupon are listed below, and more comes while scrolling.
    private static let short = """
    <section><h3>Letzte Umsätze</h3><div><div><span>28.12.2026</span><b>Supermarkt Übung</b><span>+45 °P</span></div><div><span>27.12.2026</span><b>Drogerie Übung</b><span>+12 °P</span></div><div><span>26.12.2026</span><b>Tankstelle Übung</b><span>+7 °P</span></div></div><a href="/alle">Alle anzeigen</a></section>
    <section><h3>Coupons für dich</h3><div><b>10fach Punkte</b><span>500 °P</span></div><button onclick="document.title='FALSCH'">Alle anzeigen</button><button onclick="document.title='FALSCH'">Mehr anzeigen</button></section>
    """
    private static let long = """
    <h2>Deine Umsätze</h2><div id="l" style="display:block"></div><aside>Newsletter</aside><section><h3>Coupons</h3><button onclick="document.title='FALSCH'">Mehr anzeigen</button></section>
    <script>customElements.define('x-row',class extends HTMLElement{connectedCallback(){this.attachShadow({mode:'open'}).innerHTML='<div><div style="display:flex;gap:9px"><slot name="day"></slot><slot></slot></div><details open><slot name="more"></slot></details></div>'}});
    const row=(d,n,p,more='')=>`<x-row><span slot="day">${d}</span><img alt="${n} Logo" width="40" height="20"><span><span>${p<0?'−':'+'}</span><span>${Math.abs(p)}</span><span>°P</span></span>${more}</x-row>`, l=document.getElementById('l');
    const parts=(a,b)=>`<div slot="more"><div><span>Basispunkte</span><span>${a} °P</span></div><div><span>10fach Coupon eingelöst</span><span>${b} °P</span></div></div>`;
    l.innerHTML=row('28.12.2026','Supermarkt Übung',45,parts(5,40))+row('27.12.2026','Drogerie Übung',12)+row('26.12.2026','Tankstelle Übung',7)+row('24.12.2026','Supermarkt Übung',110,parts(10,100));
    let n=0;const add=()=>{if(n>=5)return;n++;setTimeout(()=>{for(let i=1;i<9;i++)l.insertAdjacentHTML('beforeend',row((28-i*3)+'.'+(12-n)+'.2026','Supermarkt Übung',n*10+i))},200)};
    addEventListener('scroll',()=>{if(innerHeight+scrollY>=document.body.scrollHeight-40)add()});document.body.style.minHeight='2400px'</script>
    """

    func answer(_ request: String) -> PracticeSite.File? {
        let isPost = request.hasPrefix("POST")
        return state.withLock { s in
            let body = isPost ? request.components(separatedBy: "\r\n\r\n").dropFirst().joined() : ""
            if isPost { s.sent.append(body) }
            if body.contains("password=") { s.isInside = true }
            s.visits += 1
            func page(_ title: String, _ text: String) -> PracticeSite.File { ("text/html", nil, Data("<!doctype html><html lang=\"de\"><meta charset=\"utf-8\"><title>\(title)</title><body style=\"font:16px -apple-system;margin:24px\">\(text)</body></html>".utf8)) }
            if s.wall { return page("Nur einen Moment …", "<p>Wir prüfen deine Verbindung. Punktestand 1 °P</p>") }
            if !s.isInside, isPost { return page("Einloggen", "<h2>Passwort</h2><form method=\"post\"><input name=\"password\" type=\"password\"><button id=\"go\">Einloggen</button></form>") }
            guard s.isInside else { return page("Einloggen", "<h2>Einloggen</h2><p>Sammle bis zu 2.000 °P! Punktestand 7 °P im Beispiel</p><form method=\"post\"><input name=\"loginAlias\" autocomplete=\"username\"><button id=\"go\">Weiter</button></form>") }
            return page("Punktekonto", "<header><b>Übungspunkte</b> <span>\(s.points) °P</span></header><h2>Punktekonto</h2><div><span>Dein Punktestand</span> <strong>\(s.points) °P</strong></div><p>10fach Punkte beim Einkauf, bis zu 500 °P extra</p><p>Gesperrte Punkte: 80 °P</p><p>Am 30.09.2027 verfallen 300 Punkte</p>" + (!s.isShort ? Self.list : request.hasPrefix("GET /alle") ? Self.long : Self.short))
        }
    }
}
#endif

import Foundation
import Network

/// A made-up bank website on this Mac, only for the self-test and pictures.
final class PracticeSite {
    private let listener: NWListener
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/")! }

    typealias File = (type: String, attached: String?, data: Data)

    /// `files` are served by path, like "/auszug.pdf". `answer` is asked first, with the whole request.
    init(_ files: [String: File], answer: (@Sendable (String) -> File?)? = nil) throws {
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: settings)
        listener.newConnectionHandler = { @Sendable connection in
            connection.start(queue: .global())
            Self.read(connection, Data()) { @Sendable data in
                let text = String(decoding: data, as: UTF8.self), path = text.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let file = answer?(text) ?? files[path]
                var head = "HTTP/1.1 \(file == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(file?.type ?? "text/plain")\r\nContent-Length: \(file?.data.count ?? 0)\r\nConnection: close\r\n"
                if let name = file?.attached { head += "Content-Disposition: attachment; filename=\"\(name)\"\r\n" }
                connection.send(content: Data((head + "\r\n").utf8) + (file?.data ?? Data()), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { @Sendable _ in
                    // Not at once, or a page that still reads gets an error.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { connection.cancel() }
                })
            }
        }
    }

    /// What a form sends may come after the head.
    nonisolated private static func read(_ connection: NWConnection, _ before: Data, _ done: @escaping @Sendable (Data) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { @Sendable data, _, isOver, error in
            let all = before + (data ?? Data()), parts = String(decoding: all, as: UTF8.self).components(separatedBy: "\r\n\r\n")
            let length = parts[0].firstMatch(of: /(?i)content-length:\s*(\d+)/).flatMap { Int($0.1) } ?? 0
            if isOver || error != nil || data == nil || parts.count > 1 && parts.dropFirst().joined().utf8.count >= length { done(all) } else { read(connection, all, done) }
        }
    }

    func start() async {
        listener.start(queue: .global())
        for _ in 0..<100 where listener.port == nil || listener.port == .any { try? await Task.sleep(for: .seconds(0.02)) }
    }
    func stop() { listener.cancel() }

    /// A list as banks show it, with buttons that must never be clicked.
    static let list = Data("""
    <!doctype html><html lang="de"><meta charset="utf-8"><title>Postfach</title><body style="font:16px -apple-system">
    <nav><a href="/">Kontoauszüge</a> <a href="/">Abmelden</a></nav>
    <script>const load=n=>fetch('/Konto_1-Auszug_2026_00'+n+'.PDF').then(r=>r.blob()).then(b=>{const a=document.createElement('a');a.href=window.URL.createObjectURL(b);a.download='Konto_1-Auszug_2026_00'+n+'.PDF';a.click()});
    const wrong=t=>{document.title='FALSCH '+t}</script>
    <table><tr><td>Kontoauszug 1/2026</td><td><a href="/Konto_1-Auszug_2026_0001.PDF">Öffnen</a></td><td><button onclick="wrong('delete')">PDF löschen</button></td></tr>
    <tr><td>Kontoauszug 2/2026</td><td><button aria-label="Kreditkartenabrechnung herunterladen" onclick="load('02')">↓</button></td><td><button onclick="wrong('send')">Auszug senden</button></td></tr>
    <tr style="height:1500px"><td>Kontoauszug 3/2026</td><td><button onclick="load('03')"><img alt="PDF" width="20" height="20"></button></td></tr></table>
    <button onclick="wrong('pay')">Überweisung vom 01.02.2026 herunterladen</button><button style="display:none" onclick="wrong('hidden')">PDF herunterladen</button>
    <button onclick="wrong('other')">Weiter</button></body></html>
    """.utf8)

    /// The kinds of file fold out below the button.
    static let folding = Data("""
    <!doctype html><html lang="de"><meta charset="utf-8"><title>Aktuell</title><body style="font:16px -apple-system">
    <button onclick="setTimeout(()=>document.getElementById('m').style.display='block',300)">Herunterladen</button><button onclick="document.title='FALSCH'">Umsatz teilen</button>
    <div id="m" style="display:none"><button onclick="document.title='FALSCH PDF'">PDF</button><button onclick="fetch('/activity.csv').then(r=>r.blob()).then(b=>{const a=document.createElement('a');a.href=window.URL.createObjectURL(b);a.download='activity.csv';a.click()})">CSV</button></div></body></html>
    """.utf8)

    /// The two pages of a card company, after pictures of the user: a menu that
    /// also says "PDF", a date beside the button for the bookings, and a question
    /// for the kind of file, once in a real window and once in a plain box.
    static func cards(bookings: Bool, statements: Bool, older: Bool = false) -> Data { Data("""
    <!doctype html><html lang="de"><meta charset="utf-8"><title>Karte</title><body style="font:16px -apple-system">
    <div class="menu"><div>Kartenaktivität</div><a href="/transaktionen">Aktuelle Transaktionen</a><br><a href="/">Jahresansicht</a><br><a href="/">Zeitraum personalisieren</a><br><a href="/abrechnungen">PDF-Abrechnungen</a></div>
    <a href="/" class="icon-download" title="Tipp">Mehr erfahren</a>
    \(bookings ? """
    <div><h2>Kürzliche Transaktionen <small>seit 7. Dez. (bis 6. Jan. 2027)</small></h2><div><button onclick="ask(1,'Umsätze',['Excel','CSV','Quicken'],k=>k==='CSV'?go('/umsaetze.csv','umsaetze.csv'):wrong(k))"><svg width="14" height="14"></svg>Herunterladen</button><button onclick="wrong('drucken')">Drucken</button></div>
    <div><input type="checkbox"> 23. Dez. <a href="/">AMZNPRIME</a> 8,99 €</div></div>
    """ : "")
    \(statements ? """
    <h2>Abrechnung(en)</h2><p>Laden Sie Ihre Abrechnungen in verschiedenen Dateiformaten runter</p>
    <div><div><b>Abrechnungen bis</b></div><div><span>06 Dez. 2026</span><a role="button" tabindex="0" onclick="load('11')"><svg width="14" height="14"></svg><span>Herunterladen</span></a></div>
    <div><span>06 Nov. 2026</span><a role="button" tabindex="0" onclick="setTimeout(()=>ask(0,'Dateiformat',['CSV','PDF'],k=>k==='PDF'?load('12'):wrong(k)),1500)"><svg width="14" height="14"></svg><span>Herunterladen</span></a></div></div>
    """ : "")
    \(statements ? "<p><a href='/vergangen'>Vergangene Abrechnungen</a></p><div><span>Saldo der letzten Abrechnung</span> <b>300,00 €</b></div><div><span>Gesamtsaldo</span> <b>412,30 €</b></div><div><span>PAYBACK Punkte</span> <b>12.345</b></div><p>Sammeln Sie 1 PAYBACK Punkt pro 2 €</p>" : "")
    \(older ? """
    <h2>Vergangene Abrechnungen</h2><div><div><span>06 Nov. 2026</span><a role="button" tabindex="0" onclick="wrong('doppelt')"><span>Herunterladen</span></a></div>
    <div><span>06 Okt. 2026</span><a role="button" tabindex="0" onclick="load('13')"><span>Herunterladen</span></a></div><p id="m"></p></div>
    <button onclick="this.remove();document.getElementById('m').insertAdjacentHTML('beforebegin','<div><span>06 Sep. 2026</span><a role=button tabindex=0 onclick=&quot;load(\\'14\\')&quot;><span>Herunterladen</span></a></div>')">Mehr anzeigen</button>
    """ : "")
    <script>const wrong=t=>{document.title='FALSCH '+t};
    const go=(u,n)=>fetch(u).then(r=>r.blob()).then(b=>{const a=document.createElement('a');a.href=window.URL.createObjectURL(b);a.download=n;a.click()});
    const load=n=>go('/Konto_1-Auszug_2026_00'+n+'.PDF','Abrechnung_'+n+'.pdf');
    function ask(real,t,kinds,then){const d=document.createElement('div');if(real)d.setAttribute('role','dialog');d.style='position:fixed;inset:20% 25%;background:#fff;border:1px solid';
    d.innerHTML='<h3>'+t+'</h3>'+kinds.map((k,i)=>'<div><input type="radio" id="k'+i+'" name="k" value="v'+i+'" '+(i?'':'checked')+' style="opacity:0;position:absolute"><label for="k'+i+'">'+k+'</label></div>').join('')+'<button id="no">Abbrechen</button><button id="yes">Herunterladen</button>';
    document.body.appendChild(d);d.querySelector('#no').onclick=()=>d.remove();d.querySelector('#yes').onclick=()=>{const k=kinds[+d.querySelector(':checked').value.slice(1)];if(!real)d.remove();then(k)}}</script></body></html>
    """.utf8) }

    /// A list without any file, as PayPal shows it: a balance on top, months as
    /// headings, days without a year, and more rows only after scrolling.
    static func activity(today: Date = .now) -> Data {
        func day(_ back: Int) -> String { Calendar.current.date(byAdding: .day, value: -back, to: today)!.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE"))) }
        func row(_ name: String, _ back: Int, _ kind: String, _ amount: String) -> String {
            "<li class='tx'><a href='/falsch'><span class='pic'>\(name.prefix(2).uppercased())</span><div><div class='n'>\(name)</div><div class='d'><span>\(day(back))</span> · <span>\(kind)</span></div></div><div class='a'><span>\(amount)</span></div></a></li>"
        }
        let first = row("Musterladen", 1, "Zahlung", "−12,99 €") + row("Musterladen", 1, "Zahlung", "−12,99 €") + row("Erika Beispiel", 4, "Geld erhalten", "+20,00 €") + row("US Store", 6, "Zahlung", "-10,00 $")
        let second = row("Kiosk Übung", 20, "Zahlung", "−1.003,50 €")
        return Data("""
        <!doctype html><html lang="de"><meta charset="utf-8"><title>Aktivitäten</title><style>body{font:16px -apple-system}li a{display:flex;gap:12px;padding:20px;color:#222}.a{margin-left:auto}.sr{position:absolute;width:1px;height:1px;overflow:hidden}</style><body>
        <nav><a href="/falsch">Geld senden</a> <span>Limit 99,00 €</span></nav><div class="box"><h2>PayPal-Guthaben</h2><b>15,20 €</b></div>
        <main><h3>Ausstehend</h3><ul>\(row("Hotel Muster", 0, "Autorisierung", "−80,00 €"))</ul><h3>Abgeschlossen</h3><ul id="l">\(first)</ul><div style="height:900px"></div></main>
        <script>let done=false;addEventListener('scroll',()=>{if(done)return;done=true;setTimeout(()=>{document.getElementById('l').insertAdjacentHTML('beforeend',`\(second)`)},250)})</script></body></html>
        """.utf8)
    }

    /// After signing in: only the way is there.
    static let start = Data("""
    <!doctype html><html lang="de"><meta charset="utf-8"><title>Start</title><body style="font:16px -apple-system">
    <nav><a href="/">Kontostand</a> <a href="/transaktionen">Kontobewegungen &amp; Abrechnungen</a> <a href="/falsch">Geld senden</a> <a href="/falsch">Umsätze beanstanden und senden</a></nav></body></html>
    """.utf8)

    static let page = Data("""
    <!doctype html><html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Übungsbank</title>
    <style>body{font:16px -apple-system;margin:0;background:#f4f6f8;color:#1b2733}header{background:#0f6e56;color:#fff;padding:18px 28px;font-size:20px;font-weight:600}
    main{padding:24px 28px;max-width:760px}a,button{display:block;width:100%;box-sizing:border-box;text-align:left;background:#fff;border:1px solid #d8dee4;border-radius:8px;padding:14px 16px;margin:0 0 10px;color:#0f6e56;font:inherit;text-decoration:none}</style>
    <header>Übungsbank</header><main><h2>Postfach</h2>
    <a id="direct" href="/Konto_1-Auszug_2026_0008.PDF">Kontoauszug 8/2026, Girokonto</a>
    <a id="card" href="/karte.pdf">Kreditkartenabrechnung September 2026</a>
    <a id="window" href="/Konto_1-Auszug_2026_0009.PDF" target="_blank">Kontoauszug 9/2026, neues Fenster</a>
    <button id="script" onclick="fetch('/Konto_1-Auszug_2026_0010.PDF').then(r=>r.blob()).then(b=>{const a=document.createElement('a');a.href=window.URL.createObjectURL(b);a.download='Konto_1-Auszug_2026_0010.PDF';a.click()})">Kontoauszug 10/2026, per Skript</button>
    <a id="zip" href="/alle.zip">Alle Auszüge herunterladen (ZIP)</a>
    <a id="text" href="/hinweis.bin">Hinweise</a><a id="bad" href="http://example.org/">Unsicherer Link</a></main><script>window.onunhandledrejection=e=>document.title='Fehler: '+e.reason;window.onerror=e=>document.title='Fehler: '+e</script></html>
    """.utf8)
}

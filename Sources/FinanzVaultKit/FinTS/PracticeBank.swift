import Foundation

/// A made-up savings bank for tests, the self-test, and pictures. It answers
/// like a real one, with pushTAN 2.0, and never touches the network.
public actor PracticeBank {
    public static let pin = "geheim"
    public static let bankCode = "99999999"
    public static let iban = "DE73999999990000001234", savings = "DE74999999990000005678"

    public var send: BankClient.Send { { _, data in try await self.answer(data) } }
    /// Every request that arrived, by name.
    public private(set) var orders: [String] = []
    /// How often the bank says that the approval is still missing.
    var openChecks: Int
    public func setOpenChecks(_ n: Int) { openChecks = n }
    private var waiting: String?
    private let statement: String, pending: String, balance: Int, asksForStatements: Bool, card: String?
    /// Statements that nobody has confirmed yet, the oldest first. nil: the bank offers none.
    public private(set) var documents: [Data]?
    public static let cardNumber = "5555000011112222"
    /// The day the card answer starts from, as it was asked.
    private(set) var cardFrom = ""
    /// Offers statements in general, but not for the accounts.
    private let hidesDocuments: Bool
    /// Refuses the order when the account does not list it, and ends the conversation.
    private let refusesHidden: Bool
    /// Admits that the list of orders per account is incomplete.
    private let isVague: Bool
    /// 1 sends the PDF alone, 2 also its days and number.
    private let documentVersion: Int

    /// How the bank handles transfers. nil: it offers none.
    public struct Paying: Sendable {
        /// The answer about the name, like "RCVC" for a match. nil: the bank does not check.
        public var check: String?
        public var name = ""
        /// How often the check is not ready yet.
        public var slow = 0
        /// Asks for the approval together with the answer about the name.
        public var isShort = false
        /// Carries out small amounts without an approval.
        public var isFree = false
        /// The connection breaks after this step: "order", "confirm", or "approval".
        public var breaks = ""
        /// Breaks only once.
        public var recovers = false
        /// The person refuses in the bank's app.
        public var refuses = false
        /// The state of an instant payment, as a digit. 7 means arrived.
        public var state = "7"
        public init(check: String? = "RCVC") { self.check = check }
    }
    private var paying: Paying?
    /// The orders that were carried out, as XML.
    public private(set) var transfers: [String] = []
    /// What kind of order each of them was, with its extra parts.
    public private(set) var kinds: [String] = []
    private var order: String?, kind = ""
    public func pay(_ new: Paying?) { paying = new }
    /// Orders of an account, as `kind` and XML, made somewhere else.
    public func plan(_ payment: Payment, from: BankAccount) {
        let version = payment.kind == .instant ? 2 : 1
        transfers.append(String(decoding: payment.xml(.v9, from: from, at: .now), as: UTF8.self))
        kinds.append(([payment.kind.order.code] + payment.kind.extra(version).map { $0.map(\.text).joined(separator: ":") }).joined(separator: "+"))
    }

    /// `statement` is MT 940 text, see `mt940`. `card` is what follows the card
    /// number in a DIKKU answer, see `cards`. Empty means: the bank refuses.
    public init(statement: String, balance: Int, openChecks: Int = 1, asksForStatements: Bool = false, card: String? = nil, documents: [Data]? = nil, pending: String = "", hidesDocuments: Bool = false, refusesHidden: Bool = false, isVague: Bool = false, documentVersion: Int = 2) {
        self.statement = statement; self.balance = balance; self.openChecks = openChecks; self.asksForStatements = asksForStatements; self.card = card; self.documents = documents; self.pending = pending; self.hidesDocuments = hidesDocuments; self.refusesHidden = refusesHidden; self.isVague = isVague; self.documentVersion = documentVersion
    }

    /// Card transactions as a savings bank writes them.
    public static func cards(_ list: [ImportedBooking], balance: Int) -> String {
        func part(_ cents: Int) -> String { "\(Money.plain(Int(cents.magnitude)).replacingOccurrences(of: ".", with: "")):EUR:\(cents < 0 ? "D" : "C")" }
        return "++\(balance < 0 ? "D" : "C"):\(Money.plain(Int(balance.magnitude)).replacingOccurrences(of: ".", with: "")):EUR:\(BankClient.day(.now))++" + list.map { b in
            "+\(cardNumber):\(BankClient.day(b.date)):\(BankClient.day(b.date))::\(part(b.cents)):1,:\(part(b.cents)):\(Wire.escape(b.payee)):\(Wire.escape(b.purpose)):::::::::J:1:5411"
        }.joined()
    }

    /// Bookings as a bank writes them.
    public static func mt940(_ list: [ImportedBooking], opening: Int) -> String {
        func amount(_ cents: Int) -> String { Money.plain(Int(cents.magnitude)) }
        func side(_ cents: Int) -> String { cents < 0 ? "D" : "C" }
        func day(_ date: Date) -> String { String(BankClient.day(date).dropFirst(2)) }
        guard let first = list.map(\.date).min(), let last = list.map(\.date).max() else { return "" }
        var out = "\r\n:20:STARTUMSE\r\n:25:\(bankCode)/1234\r\n:28C:00000/001\r\n:60F:\(side(opening))\(day(first))EUR\(amount(opening))"
        for b in list {
            out += "\r\n:61:\(day(b.date))\(day(b.date).dropFirst(2))\(side(b.cents))R\(amount(b.cents))N033NONREF\r\n:86:177?00BUCHUNG?109310"
            var text = "SVWZ+" + b.purpose, field = 20
            while !text.isEmpty, field < 30 { out += "?\(field)\(text.prefix(27))"; text = String(text.dropFirst(27)); field += 1 }
            out += "?32\(b.payee.prefix(27))"
        }
        let end = opening + list.map(\.cents).reduce(0, +)
        return out + "\r\n:62F:\(side(end))\(day(last))EUR\(amount(end))\r\n-"
    }

    /// Announced transactions, the way banks write them (MT 942).
    public static func mt942(_ list: [ImportedBooking]) -> String {
        guard !list.isEmpty else { return "" }
        return "\r\n:20:STARTDISPE\r\n:25:\(bankCode)/1234\r\n:28C:00000/001\r\n:34F:EURD0,\r\n:13D:2612241200+0100" + list.map { b in
            "\r\n:61:\(BankClient.day(b.date).dropFirst(2))\(BankClient.day(b.date).dropFirst(4))\(b.cents < 0 ? "D" : "C")R\(Money.plain(Int(b.cents.magnitude)))NMSCNONREF\r\n:86:105?00VORMERKUNG?20\(b.purpose.prefix(27))?32\(b.payee.prefix(27))"
        }.joined() + "\r\n:90D:\(list.count)EUR0,\r\n-"
    }

    private func answer(_ data: Data) throws -> Data {
        let outer = try Wire.parse(data), inner = try outer.first { $0.name == "HNVSD" }?.value(1).data.map(Wire.parse)
        let request = (inner ?? outer).filter { $0.name.hasPrefix("HK") || $0.name.hasPrefix("DK") }
        let names = request.map(\.name)
        orders += names
        func ok(_ text: String = "Auftrag ausgeführt.", _ code: String = "0020") -> String { "HIRMS:0:2:3+\(code)::\(text)'" }
        let global = "HIRMG:0:2+0010::Nachricht entgegengenommen.'"
        if names.contains("HKEND") { return reply("HIRMG:0:2+0100::Dialog beendet.'", named: inner != nil) }
        guard let inner else { return reply("HIRMG:0:2+0100::Dialog beendet.'" + Self.parameters + (card == nil ? "" : "DIKKUS:0:2:3+1+1+0+90:N:J'")
            + (paying == nil ? "" : "HICCSS:0:1:3+1+1+1'HIIPZS:0:2:3+1+1+1+N::urn?:iso?:std?:iso?:20022?:tech?:xsd?:pain.001.001.09'HICSES:0:1:3+1+1+1+1:90'HICDES:0:1:3+1+1+1+1:2:60:010203060912:0115293031:01:12345'HICDBS:0:1:3+1+1+1+N'HICSBS:0:1:3+1+1+1+N:N'" + (paying?.check == nil ? "" : "HIVPPS:0:1:3+1+1+1+1:N:V:N:N:urn?:iso?:std?:iso?:20022?:tech?:xsd?:pain.002.001.10:HKCCS:HKIPZ:HKCSE:HKCDE'"))
            + (documents == nil ? "" : "HIEKPS:0:\(documentVersion):3+1+1+0+J:J:N:N'HIQTGS:0:1:3+1+1+0'"), named: false) }
        guard inner.last?.text(3) == Self.pin else {
            return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9942::PIN ungültig.'", named: true)
        }
        if let tan = request.first(where: { $0.name == "HKTAN" }), tan.text(1) == "S" {
            if openChecks > 0 {
                openChecks -= 1
                return reply(global + ok("Starke Kundenauthentifizierung noch ausstehend.", "3956") + "HITAN:0:7:3+S++\(tan.text(5))'", named: true)
            }
            if order != nil {
                if paying?.refuses == true { order = nil; return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9941::Auftrag in der App abgelehnt.'", named: true) }
                try execute("approval")
                return reply(global + ok("Auftrag entgegengenommen.", "0010") + "HITAN:0:7:3+S++\(tan.text(5))'" + state, named: true)
            }
            if paying != nil, waiting == nil { return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9210::Auftragsreferenz unbekannt.'", named: true) }
            defer { waiting = nil }
            return reply(global + ok() + "HITAN:0:7:3+S++\(tan.text(5))'" + (waiting ?? ""), named: true)
        }
        var body = global
        if names.contains("HKSYN") { return reply(body + ok("Zugelassene Verfahren", "3920").replacingOccurrences(of: "'", with: ":922'") + "HISYN:0:4:5+UEBUNG123'", named: true) }
        if names.contains("HKTAB") { return reply(body + ok() + "HITAB:0:4:3+0+A:1:::::::::::iPhone::::::::'", named: true) }
        let free = "HIRMS:0:2:4+3076::Starke Kundenauthentifizierung nicht notwendig.'HITAN:0:7:4+4++noref+nochallenge'"
        let wish = "HIRMS:0:2:4+3955::Sicherheitsfreigabe erfolgt über anderen Kanal.'HITAN:0:7:4+4++auftrag-1+Bitte gib den Zugriff in der S-pushTAN-App frei.+++iPhone'"
        if names.contains("HKIDN") {
            // A new conversation: an order that still waited is dropped.
            order = nil
            if request.contains(where: { $0.name == "HKTAN" && $0.text(2) == "HKTAB" }) { return reply(body + ok() + free, named: true) }
            waiting = (isVague ? "HIUPA:0:4:3+user+1+1'" : "") + (documents == nil || hidesDocuments ? Self.holders : Self.holders.replacingOccurrences(of: "Girokonto++", with: "Girokonto++HKEKP:1+HKQTG:1+")) + (card == nil ? "" : "HIUPD:0:6:3+\(Self.cardNumber)::280:\(Self.bankCode)++user+50+EUR+Muster+Erika+Visa Karte++DKKKU:1'")
            return reply(body + ok() + wish, named: true)
        }
        if names.contains(where: BankClient.paying.contains) { return try pay(request, global, wish) }
        if names.contains("HKSPA") {
            body += "HISPA:0:1:3+J:\(Self.iban):UEBUDE99XXX:1234::280:\(Self.bankCode)+J:\(Self.savings):UEBUDE99XXX:5678::280:\(Self.bankCode)'"
        } else if let order = request.first(where: { $0.name == "HKKAZ" }) {
            guard order.text(1) == "1234", !statement.isEmpty else { return reply(body + ok("Keine Umsätze vorhanden.", "3010") + free, named: true) }
            let data = Wire.latin1(statement), segment = "HIKAZ:0:5:3+@\(data.count)@" + String(data: data, encoding: .isoLatin1)! + (pending.isEmpty ? "" : "+@\(Wire.latin1(pending).count)@" + pending) + "'"
            if asksForStatements, waiting == nil {
                (waiting, openChecks) = (segment, 1)
                return reply(body + ok() + wish, named: true)
            }
            body += ok() + free + segment
        } else if let order = request.first(where: { $0.name == "DKKKU" }) {
            cardFrom = order.text(4)
            guard let card, !card.isEmpty, order.text(2) == Self.cardNumber else { return reply("HIRMG:0:2+9800::Dialog abgebrochen.'HIRMS:0:2:3+9210::Auftrag abgelehnt.'", named: true) }
            body += ok() + "DIKKU:0:2:3+\(Self.cardNumber)\(card)'"
        } else if let order = request.first(where: { $0.name == "HKCDB" || $0.name == "HKCSB" }) {
            let isStanding = order.name == "HKCDB", mine = kinds.indices.filter { kinds[$0].hasPrefix(isStanding ? "HKCDE" : "HKCSE") && transfers[$0].contains("<DbtrAcct><Id><IBAN>\(order.text(1))<") }
            guard !mine.isEmpty else { return reply(body + ok("Keine Aufträge vorhanden.", "3010") + free, named: true) }
            body += ok() + free
            for i in mine {
                body += "\(isStanding ? "HICDB" : "HICSB"):0:1:3+\(order.text(1)):UEBUDE99XXX+urn?:iso?:std?:iso?:20022?:tech?:xsd?:pain.001.001.09+@\(transfers[i].utf8.count)@\(transfers[i])+auftrag-\(i)" + (isStanding ? "+" + (kinds[i].split(separator: "+").last ?? "") + "++J:J:J'" : "+J:J'")
            }
        } else if names.contains("HKEKP") {
            if hidesDocuments, refusesHidden { return reply("HIRMG:0:2+9800::Dialog abgebrochen.'HIRMS:0:2:3+9010::Auftrag für dieses Konto nicht zugelassen.'", named: true) }
            guard let next = documents?.first, let left = documents?.count else { return reply(body + ok("Keine Auszüge vorhanden.", "3010") + free, named: true) }
            let proof = "Q\(left)", month = String(format: "%02d", max(1, 13 - left))
            body += ok() + free + "HIEKP:0:\(documentVersion):3+@\(next.count)@" + String(data: next, encoding: .isoLatin1)!
                + (documentVersion == 1 ? "+@\(proof.count)@\(proof)'" : "+2026\(month)01:2026\(month)28+2026\(month)28+2026+\(13 - left)+\(Self.iban)+UEBUDE99XXX+Muster Erika+++Auszug.pdf+@\(proof.count)@\(proof)'")
        } else if let order = request.first(where: { $0.name == "HKQTG" }) {
            guard let count = documents?.count, order.value(1).data == Data("Q\(count)".utf8) else { return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9210::Quittung unbekannt.'", named: true) }
            documents?.removeFirst()
            body += ok()
        } else if let order = request.first(where: { $0.name == "HKSAL" }) {
            let cents = order.text(1) == "1234" ? balance : 250_000
            body += ok() + free + "HISAL:0:5:3+\(order.text(1))::280:\(Self.bankCode)+Giro+EUR+\(cents < 0 ? "D" : "C"):\(Money.plain(Int(cents.magnitude))):EUR:\(BankClient.day(.now))'"
        }
        return reply(body, named: true)
    }

    private func pay(_ request: [Segment], _ global: String, _ wish: String) throws -> Data {
        guard var rules = paying else { return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9010::Auftrag nicht zugelassen.'", named: true) }
        let xml = request.first { $0.value(3).data != nil && $0.name != "HKVPP" }?.value(3).data.map { String(decoding: $0, as: UTF8.self) }
        if let new = request.first(where: { $0.value(3).data != nil && $0.name != "HKVPP" }) { kind = ([new.name] + new.elements.dropFirst(3).map { $0.map(\.text).joined(separator: ":") }).joined(separator: "+") }
        let proof = request.first { $0.name == "HKVPA" }?.value(1).data
        if rules.breaks == "order", proof == nil, xml != nil { throw BankError.offline("Verbindung unterbrochen") }
        if let check = rules.check, proof == nil {
            if rules.slow > 0 {
                rules.slow -= 1
                paying = rules
                return reply(global + "HIRMS:0:2:5+3040::Weitere Informationen folgen.:WEITER'" + "HIVPP:0:1:5+++@4@POLL+++++2'", named: true)
            }
            let text = check == "RCVC" ? "" : "Der Name passt nicht zur IBAN.<br>Das Geld kann bei jemand anderem ankommen."
            let answer = "HIRMS:0:2:5+3090::Ergebnis des Namensabgleichs prüfen.'HIVPP:0:1:5+@5@CHECK+++++DE00::\(Wire.escape(rules.name))::\(check)+\(Wire.escape(text))'"
            if rules.isShort { order = xml; return reply(global + wish + answer, named: true) }
            return reply(global + "HIRMS:0:2:3+3945::Freigabe ohne Bestätigung nicht möglich.'" + answer, named: true)
        }
        guard rules.check == nil || proof == Data("CHECK".utf8), let xml else { return reply("HIRMG:0:2+9050::Teilweise fehlerhaft.'HIRMS:0:2:3+9210::Prüfung unbekannt.'", named: true) }
        order = xml
        if rules.isFree {
            try execute("confirm")
            return reply(global + "HIRMS:0:2:3+0020::Auftrag ausgeführt.'HIRMS:0:2:4+3076::Starke Kundenauthentifizierung nicht notwendig.'HITAN:0:7:4+4++noref+nochallenge'" + state, named: true)
        }
        if rules.breaks == "confirm" { throw BankError.offline("Verbindung unterbrochen") }
        return reply(global + wish, named: true)
    }

    private var state: String { kind.hasPrefix("HKIPZ") ? "HIIPZ:0:2:3+auftrag-9++\(paying?.state ?? "")'" : "" }

    /// The money is gone, whether the program hears about it or not.
    private func execute(_ step: String) throws {
        if let order { transfers.append(order); kinds.append(kind) }
        order = nil
        guard paying?.breaks == step else { return }
        if paying?.recovers == true { paying?.breaks = "" }
        throw BankError.offline("Verbindung unterbrochen")
    }

    private func reply(_ body: String, named: Bool) -> Data {
        let text = Wire.latin1(body)
        let head = Data("HNHBK:1:3+000000000000+300+uebung=1+1+uebung=1:1'".utf8), end = Data("HNHBS:9:1+1'".utf8)
        guard named else { return head + text + end }
        return head + Data("HNVSK:998:3+PIN:2+998+1+2::0+1+2:2:13:@8@00000000:5:1+280:\(Self.bankCode):x:V:0:0+0'HNVSD:999:1+@\(text.count)@".utf8) + text + Data("'".utf8) + end
    }

    private static let holders = [(iban, "1234", "Girokonto"), (savings, "5678", "Sparkonto")].map { iban, number, name in
        "HIUPD:0:6:3+\(number)::280:\(bankCode)+\(iban)+user+1+EUR+Muster+Erika+\(name)++HKSAL:1+HKKAZ:1+HKCCS:1+HKIPZ:1+HKCSE:1+HKCDE:1+HKCDB:1+HKCSB:1'"
    }.joined()

    private static let parameters = "HIBPA:0:3:3+1+280:\(bankCode)+Übungssparkasse+3+1+300'HIKAZS:0:5:3+1+1+360:J:N'HISALS:0:5:3+1+1'HISPAS:0:1:3+1+1+1+J:N:N:urn?:iso?:std?:iso?:20022?:tech?:xsd?:pain.001.001.03:urn?:iso?:std?:iso?:20022?:tech?:xsd?:pain.001.001.09_GBIC_4'HITABS:0:4:3+1+1+1'"
        + "HITANS:0:7:3+1+1+1+N:N:0:922:2:pushTAN-dec:Decoupled::pushTAN 2.0:::Aufforderung:2048:J:2:N:0:0:N:N:00:2:N:2:180:1:1:J:J'"
        + "HIPINS:0:1:3+1+1+0+5:38:6:USERID:CUSTID:HKKAZ:J:HKSAL:J:HKCCS:J:HKIPZ:J:HKCSE:J:HKCDE:J:HKSPA:N:HKTAB:N'"
}

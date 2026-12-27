import Foundation
import Testing
@testable import FinanzVaultKit

@Suite struct FinTSTests {
    static func login(_ code: String) -> BankLogin {
        var l = BankLogin()
        (l.product, l.address, l.bankCode, l.user) = ("123456789ABCDEF0123456789", "https://bank.example/fints30", code, "test@user")
        return l
    }
    static let questions = BankQuestions(mode: { $0[0] }, medium: { $0[0] }, approve: { _ in "777666" })

    /// Answers in this order and keeps what was sent.
    actor Script {
        var replies: [Data], sent: [String] = []
        init(_ replies: [String]) { self.replies = replies.map(Wire.latin1) }
        func next(_ data: Data) throws -> Data {
            sent.append(String(data: data, encoding: .isoLatin1)!)
            guard !replies.isEmpty else { throw BankError.offline("Ende") }
            return replies.removeFirst()
        }
    }
    static var clock: Date { ISO8601DateFormatter().date(from: "2019-01-02T03:04:05Z")! }

    @Test func parserAndWriterAgree() throws {
        let raw = Wire.latin1("HNXYZ:1:3:7+a?+b:c++@5@'+:?@+ä?''HNEND:2:1'")
        let list = try Wire.parse(raw)
        #expect(list.count == 2 && list[0].reference == 7 && list[0].text(1) == "a+b" && list[0].text(1, 1) == "c")
        #expect(list[0].value(3).data == Data("'+:?@".utf8) && list[0].text(4) == "ä'" && list[0].text(9, 9).isEmpty)
        #expect(list.reduce(Data()) { $0 + $1.encoded() } == raw)
    }

    @Test(arguments: ["", "HNHBK:1:3", "HNHBK:x:3'", "A:1:1+@999@abc'", "A:1:1+@-1@abc'", "A:1:1+@99999999999999999999@x'", "'", "<html>Fehler</html>"])
    func damagedRepliesAreRefused(_ text: String) { #expect(throws: BankError.self) { try BankReply(Data(text.utf8)) } }

    @Test func readsASavingsBank() throws {
        let reply = try BankReply(Wire.latin1(Samples.savingsBank))
        let modes = BankClient.modes(reply.segments)
        let push = try #require(modes.first { $0.id == 922 })
        #expect(push.isDecoupled && push.polls && push.needsMedium && push.version == 7 && push.maximumChecks == 180 && push.firstWait == 1)
        #expect(modes.first { $0.id == 913 }?.name == "chipTAN-QR" && modes.first { $0.id == 913 }?.needsMedium == false)
    }

    /// Byte for byte what another program sends that works with real banks.
    @Test func requestsMatchAKnownProgram() async throws {
        let script = Script([Samples.savingsBank.replacingOccurrences(of: "HIBPA:4:3:3+8+", with: "HIBPA:4:3:3+6+"), Samples.syncReply])
        let client = BankClient(login: Self.login("71152570"), pin: "12345", version: "1.0", questions: Self.questions) { _, d in try await script.next(d) }
        await client.forTests(now: Self.clock, control: 9_999_999)
        _ = try? await client.open()
        let sent = await script.sent
        try #require(sent.count >= 3)
        #expect(sent[0] == Samples.anonymousRequest)
        #expect(sent[1] == Samples.syncRequest)
        #expect(sent[2] == Samples.endRequest)
    }

    @Test func tanRequestMatches() async throws {
        var login = Self.login("12030000")
        (login.system) = "FAKEKUNDENSYSTEMIDabcdefghij"
        let mode = TanMode(id: 921, name: "TAN2go", isDecoupled: false, version: 6, needsMedium: false, maximumChecks: 0, firstWait: 0, nextWait: 0, polls: false)
        let client = BankClient(login: login, pin: "12345", version: "1.0", questions: Self.questions) { _, _ in Data() }
        await client.forTests(now: Self.clock, control: 9_999_999)
        let data = try await client.encode([Segment("HKTAN", 6, ["2", "", "", "", "4567-11-30-17.17.09.654321", "N"])], mode: mode, tan: "777666")
        // The dialog and message number differ, the order itself must not.
        let ours = try Wire.parse(data).first { $0.name == "HNVSD" }, known = try Wire.parse(Wire.latin1(Samples.tanRequest)).first { $0.name == "HNVSD" }
        #expect(ours == known && ours != nil)
    }

    @Test func onlyReads() async throws {
        let client = BankClient(login: Self.login("12030000"), pin: "x", version: "1", questions: Self.questions) { _, _ in Data() }
        for name in ["HKCCS", "HKIPZ", "HKDSE", "HKCME", "HKAUB", "HKPAE"] {
            await #expect(throws: BankError.forbidden(name)) { try await client.encode([Segment(name, 1, [])], mode: nil) }
        }
    }

    @Test func practiceBankRunsThrough() async throws {
        let day = Day.parse("23.12.2026")!
        let list = [ImportedBooking(date: day, payee: "Bäckerei Übung", purpose: "Zwei Brote und ein sehr langer Verwendungszweck", cents: -1_250),
                    ImportedBooking(date: day, payee: "Arbeit AG", purpose: "Gehalt", cents: 200_000)]
        let bank = PracticeBank(statement: PracticeBank.mt940(list, opening: -5_000), balance: 193_750, openChecks: 2, asksForStatements: true)
        let asked = Script([])
        let questions = BankQuestions(mode: { $0[0] }, medium: { $0[0] }, approve: { c in _ = try? await asked.next(Data(c.text.utf8)); return "" })
        var login = Self.login(PracticeBank.bankCode)
        login.user = "erika"
        let client = BankClient(login: login, pin: PracticeBank.pin, version: "1", questions: questions, send: await bank.send)
        await client.forTests()
        let accounts = try await client.open()
        #expect(accounts.map(\.iban) == [PracticeBank.iban, PracticeBank.savings] && accounts[0].owner == "Muster Erika" && accounts[0].product == "Girokonto")
        let statement = try await client.statement(of: accounts[0], from: day)
        #expect(statement.plain == BankStatement(bookings: list))
        #expect(try await client.balance(of: accounts[0])?.cents == 193_750)
        #expect(try await client.statement(of: accounts[1], from: day).bookings.isEmpty)
        await client.close()
        let known = await client.login
        #expect(known.system == "UEBUNG123" && known.mode?.id == 922 && known.medium == "iPhone")
        #expect(await asked.sent.count == 2)
        #expect(Set(await bank.orders).isSubset(of: BankClient.readOnly))
    }

    /// Two published answers with changed data: a shop abroad, and the monthly payment.
    @Test func cardAnswers() throws {
        let text = "DIKKU:4:2:3+5555000011112222++C:0,:EUR:20260922+20260904++5555000011112222:20260827:20260831::27,99:EUR:D:1,:27,99:EUR:D:EXAMPLE SHOP IRELAND:::::::::J:20262430027631940001:3246:20260904+"
            + "5555000011112222:20251209:20251210::75,:CAD:D:1,608206:47,53:EUR:D:EXAMPLE SHOP CANADA:75,00 CAD, EURO-KURS  1,608206::::::::J:20253440012930940001:9399:20260104::inkl. 1,90% Einsatz Fremdw. EUR   0,89-+"
            + "5555000011112222:20260904:20260904::27,99:EUR:C:1,:27,99:EUR:C:Einzug des Rechnungsbetrages:::::::::J:26247000001130310001::20260904'"
        let own = CardStatement.read(try Wire.parse(Wire.latin1(text))[0])
        #expect(own.balance == 0 && own.unreadable == 0 && own.bookings.map(\.cents) == [-2_799, -4_753, 2_799])
        #expect(own.bookings[1].payee == "EXAMPLE SHOP CANADA" && own.bookings[1].purpose == "75,00 CAD, EURO-KURS 1,608206" && Day.text(own.bookings[1].date) == "09.12.2025")
        let standard = "HIKKU:4:1:3+0000000000000001++D:44,:EUR:20261002+20260930+20261031+0000:20261001:20261002:20261031:20261003:12,34:USD:D:1,2:10,:EUR:D:A:B:C:D:E:F:G:H:280:Shop:T42:N:Ref+0000:20261001:20261002:::::2,5:EUR:C'"
        let other = CardStatement.read(try Wire.parse(Wire.latin1(standard))[0])
        #expect(other.balance == -4_400 && other.bookings.map(\.cents) == [-1_000, 250] && other.bookings.map(\.payee) == ["Shop", "Kartenumsatz"])
        #expect(other.bookings[0].purpose == "A, B, C, D, E, F, G, H, 12,34 USD")
    }

    @Test func practiceCardRunsThrough() async throws {
        let day = Day.parse("23.12.2026")!, list = [ImportedBooking(date: day, payee: "Hotel: Übung", purpose: "Wien", cents: -123_456)]
        let bank = PracticeBank(statement: "", balance: 0, card: PracticeBank.cards(list, balance: -123_456))
        let client = BankClient(login: Self.login(PracticeBank.bankCode), pin: PracticeBank.pin, version: "1", questions: Self.questions, send: await bank.send)
        await client.forTests(now: Day.parse("24.12.2026")!)
        let accounts = try await client.open(), card = try #require(accounts.last)
        #expect(accounts.map(\.isCard) == [false, false, true] && card.product == "Visa Karte" && card.shortNumber == "•••• 2222")
        let statement = try await client.statement(of: card, from: Day.parse("01.01.2026")!)
        #expect(statement.bookings == list && statement.balance == -123_456)
        // Never further back than the bank allows, here 90 days.
        #expect(await bank.cardFrom == "20260925")
        #expect(Set(await bank.orders).isSubset(of: BankClient.readOnly))
    }

    /// Announced transactions stay apart from the booked ones, whatever form they come in.
    @Test func pendingStaysApart() async throws {
        let day = Day.parse("23.12.2026")!
        let booked = [ImportedBooking(date: day, payee: "Laden", purpose: "Eins", cents: -100)], open = [ImportedBooking(date: day, payee: "Tankstelle", purpose: "Karte", cents: -5_000), ImportedBooking(date: day, payee: "Chef", purpose: "Lohn", cents: 9_900)]
        let bank = PracticeBank(statement: PracticeBank.mt940(booked, opening: 0), balance: -100, pending: PracticeBank.mt942(open))
        let client = BankClient(login: Self.login(PracticeBank.bankCode), pin: PracticeBank.pin, version: "1", questions: Self.questions, send: await bank.send)
        await client.forTests()
        let account = try await client.open()[0], statement = try await client.statement(of: account, from: day)
        #expect(statement.plain.bookings == booked && statement.plain.pending == open && statement.addsUp && statement.unreadable == 0)

        func entry(_ state: String, _ cents: String) -> String { "<Ntry><Amt Ccy=\"EUR\">\(cents)</Amt><CdtDbtInd>DBIT</CdtDbtInd><Sts><Cd>\(state)</Cd></Sts><BookgDt><Dt>2026-12-23</Dt></BookgDt><AddtlNtryInf>Karte</AddtlNtryInf></Ntry>" }
        let camt = try Camt.read(Data("<Document><BkToCstmrAcctRpt><Rpt>\(entry("BOOK", "1.00"))\(entry("PDNG", "2.00"))\(entry("INFO", "3.00"))</Rpt></BkToCstmrAcctRpt></Document>".utf8))
        #expect(camt.bookings.map(\.cents) == [-100] && camt.pending.map(\.cents) == [-200] && camt.asPending.pending.count == 2 && camt.asPending.bookings.isEmpty)
    }

    /// N in a card answer means "not on a bill yet". Such payments are booked.
    @Test func openCardBillIsNotPending() throws {
        func read(_ row: String) throws -> BankStatement { CardStatement.read(try Wire.parse(Wire.latin1("DIKKU:4:2:3+1++D:5,:EUR:20261224+++" + row + "'"))[0]) }
        let open = try read("1:20261220:20261221::5,:EUR:D:1,:5,:EUR:D:LADEN:::::::::N:1:5411")
        #expect(open.bookings.count == 1 && open.pending.isEmpty)
        let early = try read("1:20261220:::5,:EUR:D:1,:5,:EUR:D:LADEN:::::::::N:1:5411"), named = try read("1:20261220:20261221::5,:EUR:D:1,:5,:EUR:D:LADEN:Umsatz vorgemerkt::::::::N:1:5411")
        #expect(early.bookings.isEmpty && early.pending.map(\.cents) == [-500] && named.pending.count == 1 && named.bookings.isEmpty)
    }

    /// One wrong PIN must cost exactly one try at the bank.
    @Test func wrongPINStopsAtOnce() async throws {
        let bank = PracticeBank(statement: "", balance: 0)
        let client = BankClient(login: Self.login(PracticeBank.bankCode), pin: "falsch", version: "1", questions: Self.questions, send: await bank.send)
        await client.forTests()
        do { _ = try await client.open(); Issue.record("opened") } catch let error as BankError {
            #expect(error.concernsAccess && error.errorDescription == "PIN ungültig. (9942)")
        }
        #expect(await bank.orders.filter { $0 == "HKIDN" }.count == 2)
    }

    @Test func approvalCanTimeOut() async throws {
        let bank = PracticeBank(statement: "", balance: 0, openChecks: 1_000)
        let client = BankClient(login: Self.login(PracticeBank.bankCode), pin: PracticeBank.pin, version: "1", questions: Self.questions, send: await bank.send)
        await client.forTests()
        await #expect(throws: BankError.timedOut) { try await client.open() }
    }

    @Test func plainAddressIsRefused() async throws {
        var login = Self.login("12030000")
        for text in ["http://bank.example/fints", "bank.example", "https://", "https://a:b@bank.example", "ftp://x.de"] {
            login.address = text
            #expect(login.url == nil && !login.isComplete)
        }
    }

    @Test func registrationNumbers() {
        let good = "0123456789ABCDEF012345678"
        #expect(BankLogin.cleanProduct(" 0123456789abcdef\u{200B}0123\u{A0}45678\n") == good && BankLogin.productProblem(good) == nil && BankLogin.productProblem("") == nil)
        #expect(BankLogin.productProblem("FinanzVault")?.contains("11") == true && BankLogin.productProblem("O" + good.dropFirst()) != nil)
        let refused = BankError.rejected([.init(code: 9078, text: "Banking-Programm ist nicht registriert")])
        #expect(refused.concernsProduct && !refused.concernsAccess && refused.errorDescription?.contains("Zeichen für Zeichen") == true)
    }

    @Test func textsAndPictures() {
        #expect(BankClient.plain("Bitte<br>freigeben <b>jetzt</b>") == "Bitte\nfreigeben jetzt")
        let kind = Data("image/png".utf8), shot = Data([1, 2, 3])
        #expect(BankClient.picture(Data([0, UInt8(kind.count)]) + kind + Data([0, 3]) + shot) == shot)
        #expect(BankClient.picture(Data("12345678".utf8)) == nil && BankClient.picture(Data([0, 9])) == nil)
    }
}

@Suite struct StatementTests {
    @Test func readsARealStatement() {
        let s = MT940.read(Wire.latin1(Samples.statement))
        #expect(s.bookings.count == 2 && s.unreadable == 0)
        // One digit in this sample was changed to hide the real balance, and that shows.
        #expect(!s.addsUp)
        #expect(s.bookings[0].plain == .init(date: Day.parse("04.09.2019")!, payee: "EMPFAENGER ABCDE", purpose: "32301000-P111111-33333333 DATUM 02.09.2019, 22.19 UHR1.TAN 012345", cents: -1_200))
        #expect(s.bookings[1].plain == .init(date: Day.parse("14.09.2019")!, payee: "Sender Name1", purpose: "Irgendein Käse", cents: 12_345))
    }

    @Test func reversalsAndTheTurnOfTheYear() {
        let s = MT940.read(Data(":60F:C261230EUR100,00\r\n:61:2701021231RD5,N033NONREF\r\n:86:Freitext ohne Felder\r\n:61:2612310102RCR7,5N033NONREF\r\n:62F:C270102EUR97,50\r\n-".utf8))
        #expect(s.addsUp && s.bookings.map(\.cents) == [500, -750])
        #expect(s.bookings.map { Day.text($0.date) } == ["31.12.2026", "02.01.2027"] && s.bookings[0].purpose == "Freitext ohne Felder")
    }

    @Test func missingBookingsAreNoticed() {
        let s = MT940.read(Data(":60F:C261230EUR100,00\r\n:61:2612301230D5,00N033NONREF\r\n:86:x\r\n:62F:C261230EUR90,00\r\n-".utf8))
        #expect(!s.addsUp && s.bookings.count == 1)
    }

    @Test func camt() throws {
        func entry(_ amount: String, _ currency: String, _ side: String, _ status: String, _ details: String) -> String {
            "<Ntry><Amt Ccy=\"\(currency)\">\(amount)</Amt><CdtDbtInd>\(side)</CdtDbtInd>\(status)<BookgDt><Dt>2026-12-23</Dt></BookgDt><NtryDtls><TxDtls>\(details)</TxDtls></NtryDtls><AddtlNtryInf>Lastschrift</AddtlNtryInf></Ntry>"
        }
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><n:Document xmlns:n=\"urn:iso:std:iso:20022:tech:xsd:camt.052.001.08\"><n:BkToCstmrAcctRpt><n:Rpt>".replacingOccurrences(of: "n:", with: "")
            .replacingOccurrences(of: "xmlns=", with: "xmlns=")
            + "<Bal><Tp><CdOrPrtry><Cd>PRCD</Cd></CdOrPrtry></Tp><Amt Ccy=\"EUR\">10.00</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal><Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy=\"EUR\">2.50</Amt><CdtDbtInd>DBIT</CdtDbtInd></Bal>"
            + entry("12.50", "EUR", "DBIT", "<Sts><Cd>BOOK</Cd></Sts>", "<RltdPties><Dbtr><Pty><Nm>Ich</Nm></Pty></Dbtr><Cdtr><Pty><Nm>Käse &amp; Co</Nm></Pty></Cdtr></RltdPties><RmtInf><Ustrd>Teil 1 </Ustrd><Ustrd>Teil 2</Ustrd></RmtInf>")
            + entry("99.00", "EUR", "DBIT", "<Sts>PDNG</Sts>", "") + "</Rpt></BkToCstmrAcctRpt></Document>"
        let s = try Camt.read(Data(xml.utf8))
        #expect(s.plain.bookings == [.init(date: Day.parse("23.12.2026")!, payee: "Käse & Co", purpose: "Teil 1 Teil 2", cents: -1_250)] && s.addsUp && s.unreadable == 0)
        #expect(s.pending.map(\.cents) == [-9_900])
        #expect(throws: BankError.self) { try Camt.read(Data("<Document><Rpt>".utf8)) }
    }

    @Test(arguments: [("12,", 1_200), ("0,5", 50), ("1234,56", 123_456), ("7", 700), ("1.500", 150), ("1,234", nil), ("1.234,56", nil), ("", nil), ("-5,00", nil)] as [(String, Int?)])
    func amounts(_ text: String, _ cents: Int?) { #expect(BankStatement.cents(text) == cents) }
}

@Suite struct BankMatchTests {
    let a = ImportedBooking(date: Day.parse("10.12.2026")!, payee: "Café", purpose: "Kaffee", cents: -350)
    func known(_ key: String, _ day: String, _ cents: Int) -> BankMatch.Known { .init(key: key, date: Day.parse(day)!, cents: cents) }

    @Test func eachBookingCountsOnce() {
        #expect(BankMatch.fresh([a, a], known: []).count == 2)
        #expect(BankMatch.fresh([a, a], known: [known(a.key, "10.12.2026", -350)]).count == 1)
        #expect(BankMatch.fresh([a, a], known: [known(a.key, "10.12.2026", -350), known("anders", "10.12.2026", -350)]).isEmpty)
    }

    @Test func otherTextOnTheSameDay() {
        #expect(BankMatch.fresh([a], known: [known("10.12.2026|-350|CAFE|x", "10.12.2026", -350)]).isEmpty)
        #expect(BankMatch.fresh([a], known: [known("x", "11.12.2026", -350)]).count == 1)
        #expect(BankMatch.fresh([a], known: [known("x", "10.12.2026", 350)]).count == 1)
    }

    @Test func typedByHandMayBeOff() {
        #expect(BankMatch.fresh([a], known: [known("", "07.12.2026", -350)]).isEmpty)
        #expect(BankMatch.fresh([a], known: [known("", "06.12.2026", -350)]).count == 1)
    }
}

@Suite struct BankListTests {
    static let text = "Nr.;BLZ;BIC;Institut;Ort;HBCI- Zugang     IP-Adresse;PIN/TAN-Zugang URL;Version\r\n"
        + "4;11111111;AAAADEFF;Große Bank AG;Berlin;;https://hbci.example.de/bank;FinTS V3.0\r\n"
        + "5;11111111;AAAADEFF;Große Bank AG;Kleinmachnow;;https://hbci.example.de/bank;FinTS V3.0\r\n"
        + "9;22222222;BBBBDEFF;Alte Bank;Berlin;;;FinTS V2.2\r\n"
        + "10;33333333;CCCCDEFF;Unsichere Bank;Berlin;;http://hbci.example.de;FinTS V3.0\r\n"
        + "16;44444444;DDDDDEFF;Sparkasse Münsterland;Münster;;https://banking-x.example.de/fints30;FinTS V3.0\r\n"
        + "17;55555555;EEEEDEFF;Kreissparkasse Berlin;Berlin;;https://banking-y.example.de/fints30;FinTS V3.0\r\n"
        + "18;55555555;EEEEDEFF;Kreissparkasse Berlin;Berlin;;https://banking-z.example.de/fints30;FinTS V3.0\r\n"
    static var list: BankList { get throws { try BankList(text.data(using: .isoLatin1)!) } }

    @Test func readsTheFile() throws {
        let banks = try Self.list.banks
        #expect(banks.map(\.code) == ["11111111", "44444444", "55555555", "55555555"])
        #expect(banks[0].places == ["Berlin", "Kleinmachnow"] && banks[1].name == "Sparkasse Münsterland")
    }

    @Test func findsBanks() throws {
        let list = try Self.list
        #expect(list.search("sparkasse").map(\.code) == ["44444444", "55555555", "55555555"])
        #expect(list.search("munster SPAR").map(\.code) == ["44444444"] && list.search("grosse kleinm").map(\.code) == ["11111111"])
        #expect(list.search("4444 4").map(\.code) == ["44444444"] && list.search("s").isEmpty && list.search("xyz").isEmpty)
        #expect(list.bank(code: "44444444")?.address == "https://banking-x.example.de/fints30" && list.bank(code: "55555555") == nil)
        #expect(BankList.code(iban: "DE00 4444 4444 0000 0012 34") == "44444444" && BankList.code(iban: "AT001234") == nil)
    }

    @Test(arguments: ["", "Datum;Betrag\r\n1;2", "PK\u{3}\u{4}abc", "BLZ;Institut;PIN/TAN-Zugang URL\r\n"])
    func otherFilesAreRefused(_ text: String) { #expect(throws: BankList.Problem.self) { try BankList(Data(text.utf8)) } }
}

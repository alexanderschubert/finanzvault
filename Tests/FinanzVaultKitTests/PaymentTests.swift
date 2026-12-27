import Foundation
import Testing
@testable import FinanzVaultKit

@Suite struct PaymentTests {
    actor Log {
        var events: [String] = [], checks: [PayeeCheck] = []
        func add(_ e: String) { events.append(e) }
        func add(_ c: PayeeCheck) { checks.append(c); events.append("name") }
    }
    static let payment = Payment(payee: "Bäckerei Übung & Söhne", iban: PracticeBank.savings, cents: 1_205, purpose: "Rechnung 47/11 – Brötchen", id: "FV1")

    /// One transfer against the practice bank. Returns what came out and what the bank did.
    func run(_ rules: PracticeBank.Paying?, checks: Int = 1, accept: Bool = true, payment: Payment = payment, stop: Bool = false) async -> (Result<TransferReceipt, any Error>, PracticeBank, Log) {
        let bank = PracticeBank(statement: "", balance: 0, openChecks: 0), log = Log()
        await bank.pay(rules)
        var login = FinTSTests.login(PracticeBank.bankCode)
        login.user = "erika"
        let questions = BankQuestions(mode: { $0[0] }, medium: { $0[0] }, approve: { _ in
            await log.add("approve")
            if stop, await log.events.contains("send") { throw CancellationError() }
            return ""
        })
        let client = BankClient(login: login, pin: PracticeBank.pin, version: "1", questions: questions, send: await bank.send)
        await client.forTests()
        let steps = TransferSteps(willSend: { await log.add("send") }, confirm: { await log.add($0); return accept }, matched: { await log.add("match") })
        do {
            let accounts = try await client.open()
            await bank.setOpenChecks(checks)
            return (.success(try await client.transfer(payment, from: accounts[0], steps: steps)), bank, log)
        } catch { return (.failure(error), bank, log) }
    }
    func isUnclear(_ r: Result<TransferReceipt, any Error>) -> Bool { if case .failure(let e) = r { e is TransferUnclear } else { false } }
    func isDone(_ r: Result<TransferReceipt, any Error>) -> Bool { if case .success = r { true } else { false } }

    @Test func aMatchingNameGoesStraightToTheApproval() async throws {
        let (result, bank, log) = await run(.init(), checks: 3)
        #expect(isDone(result))
        #expect(await log.events == ["approve", "send", "match", "approve"])
        let sent = await bank.transfers
        #expect(sent.count == 1)
        let xml = try #require(sent.first)
        #expect(xml.contains("xsd:pain.001.001.09\"") && xml.contains("<InstdAmt Ccy=\"EUR\">12.05</InstdAmt>") && xml.contains("<IBAN>\(PracticeBank.savings)</IBAN>") && xml.contains("<IBAN>\(PracticeBank.iban)</IBAN>"))
        #expect(xml.contains("<Nm>Baeckerei Uebung + Soehne</Nm>") && xml.contains("<Ustrd>Rechnung 47/11 - Broetchen</Ustrd>") && xml.contains("<ReqdExctnDt><Dt>1999-01-01</Dt></ReqdExctnDt>"))
        #expect(XMLParser(data: Data(xml.utf8)).parse())
        let orders = await bank.orders
        #expect(orders.filter { $0 == "HKCCS" }.count == 2 && orders.contains("HKVPA"))
    }

    @Test func otherWaysOfTheBank() async {
        var slow = PracticeBank.Paying(), short = PracticeBank.Paying(), free = PracticeBank.Paying()
        (slow.slow, short.isShort, free.isFree) = (3, true, true)
        for rules in [slow, short, free, PracticeBank.Paying(check: nil)] {
            let (result, bank, _) = await run(rules)
            #expect(isDone(result))
            #expect(await bank.transfers.count == 1)
        }
    }

    @Test(arguments: [("RVMC", PayeeCheck.Result.close), ("RVNM", .different), ("RVNA", .unknown), ("XXXX", .unknown)])
    func anotherNameNeedsAYes(_ code: String, _ kind: PayeeCheck.Result) async {
        var rules = PracticeBank.Paying(check: code)
        rules.name = "Bäckerei Übung GmbH"
        let (yes, bank, log) = await run(rules)
        #expect(isDone(yes))
        #expect(await bank.transfers.count == 1)
        let check = await log.checks.first
        #expect(check?.result == kind && check?.name == "Bäckerei Übung GmbH" && check?.text == "Der Name passt nicht zur IBAN.\nDas Geld kann bei jemand anderem ankommen.")
        let (no, other, _) = await run(rules, accept: false)
        if case .failure(let error) = no { #expect(error is TransferStopped) } else { Issue.record("sent without a yes") }
        #expect(await other.transfers.isEmpty)
        // The approval is already waiting: a no here is not the end of it.
        rules.isShort = true
        #expect(isUnclear(await run(rules, accept: false).0))
    }

    /// Whatever breaks, the order leaves once and the person hears the truth.
    @Test func aBrokenConnectionNeverSendsTwice() async {
        for (step, free, paid) in [("order", false, 0), ("confirm", false, 0), ("confirm", true, 1), ("approval", false, 1)] {
            var rules = PracticeBank.Paying()
            (rules.breaks, rules.isFree) = (step, free)
            let (result, bank, _) = await run(rules)
            #expect(isUnclear(result), "\(step)")
            #expect(await bank.transfers.count == paid, "\(step)")
            #expect(await bank.orders.filter { $0 == "HKCCS" }.count <= 2)
        }
        // The last answer was lost, and then the bank no longer knows the order. The money is gone.
        var rules = PracticeBank.Paying()
        (rules.breaks, rules.recovers) = ("approval", true)
        let (result, bank, _) = await run(rules)
        #expect(isUnclear(result))
        #expect(await bank.transfers.count == 1)
    }

    @Test func refusedStoppedAndNotOffered() async {
        var rules = PracticeBank.Paying()
        rules.refuses = true
        let (no, bank, _) = await run(rules)
        if case .failure(let error) = no { #expect((error as? BankError)?.isClearNo == true) } else { Issue.record("refused but done") }
        #expect(await bank.transfers.isEmpty)
        #expect(isUnclear(await run(.init(), stop: true).0))
        let (none, quiet, log) = await run(nil)
        if case .failure(let error) = none { #expect(error is TransferRefused) } else { Issue.record("not offered but done") }
        #expect(await !quiet.orders.contains("HKCCS"))
        #expect(await !log.events.contains("send"))
        let (bad, clean, _) = await run(.init(), payment: Payment(payee: "X", iban: "DE00", cents: 1, purpose: ""))
        #expect(!isDone(bad))
        #expect(await !clean.orders.contains("HKCCS"))
    }

    @Test func readsAReportAndAPendingCheck() throws {
        let xml = "<ns:TxSts>RVMC</ns:TxSts><GrpSts>RVCM</GrpSts>"
        let segment = try Wire.parse(Wire.latin1("HIVPP:4:1:5+@2@ID++++@\(xml.utf8.count)@\(xml)'"))[0]
        #expect(PayeeCheck(segment)?.result == .close && PayeeCheck(segment)?.id == Data("ID".utf8))
        #expect(PayeeCheck(try Wire.parse(Wire.latin1("HIVPP:4:1:5+++@4@POLL+++++2'"))[0]) == nil)
    }

    @Test func textsAndNumbers() {
        #expect(Payment.clean("  Ærø <b>Žluťoučký</b>\n😀 «Test»_1 ", 70).allSatisfy { $0.isASCII && !"<>&\"".contains($0) })
        #expect(Payment.clean("Café Müßig", 70) == "Cafe Muessig" && Payment.clean(String(repeating: "ä", count: 100), 70).count == 70)
        #expect(IBAN.isValid("de89 3704 0044 0532 0130 00") && !IBAN.isValid("DE89370400440532013001") && !IBAN.isValid("DE8937040044053201300") && !IBAN.isValid(""))
        #expect(IBAN.isValid("AT611904300234573201") && IBAN.isValid(PracticeBank.iban) && IBAN.isValid(PracticeBank.savings))
        func problems(_ p: String, _ i: String, _ c: Int) -> [Payment.Problem] { Payment(payee: p, iban: i, cents: c, purpose: "").problems }
        #expect(problems("", "DE1", 0) == [.payee, .iban, .amount] && problems("A", "CH9300762011623852957", 1) == [.country] && problems("A", PracticeBank.iban, -5) == [.amount])
    }

    /// Outside of a transfer, the client refuses, even after one.
    @Test func onlyATransferMayPay() async {
        let client = BankClient(login: FinTSTests.login("12030000"), pin: "x", version: "1", questions: FinTSTests.questions) { _, _ in Data() }
        for name in BankClient.paying { await #expect(throws: BankError.forbidden(name)) { try await client.encode([Segment(name, 1, [])], mode: nil) } }
        #expect(BankClient.paying.isDisjoint(with: BankClient.readOnly))
    }

    static func day(_ n: Int) -> Date { Day.calendar.date(byAdding: .day, value: n, to: Day.calendar.startOfDay(for: .now))! }
    static func payment(_ kind: PaymentKind) -> Payment { Payment(payee: "Bäckerei", iban: PracticeBank.savings, cents: 500, purpose: "Test", kind: kind, id: "FV2") }

    @Test func otherKindsOfOrders() async throws {
        let first = Day.calendar.nextDate(after: Self.day(2), matching: DateComponents(day: 15), matchingPolicy: .nextTime)!
        let end = Day.calendar.date(byAdding: .year, value: 1, to: first)!
        let cases: [(PaymentKind, String, String)] = [
            (.instant, "HKIPZ+N", "<LclInstrm><Cd>INST</Cd></LclInstrm>"),
            (.on(Self.day(10)), "HKCSE", "<ReqdExctnDt><Dt>\(Day.text(Self.day(10)).split(separator: ".").reversed().joined(separator: "-"))</Dt>"),
            (.standing(.init(first: first, rhythm: .monthly)), "HKCDE+\(BankClient.day(first)):M:1:15", "1999-01-01"),
            (.standing(.init(first: first, rhythm: .quarterly, last: end)), "HKCDE+\(BankClient.day(first)):M:3:15:\(BankClient.day(end))", "1999-01-01"),
        ]
        for (kind, order, part) in cases {
            let (result, bank, _) = await run(.init(), payment: Self.payment(kind))
            #expect(isDone(result), "\(order) \(result)")
            #expect(await bank.kinds == [order])
            #expect(await bank.transfers.first?.contains(part) == true)
        }
    }

    /// Accepted is not arrived.
    @Test func instantPaymentsTellTheirState() async throws {
        for (state, arrived, fails) in [("7", true, false), ("3", false, false), ("9", false, true), ("", false, false)] {
            var rules = PracticeBank.Paying()
            rules.state = state
            switch await run(rules, payment: Self.payment(.instant)).0 {
            case .success(let receipt): #expect(!fails && receipt.hasArrived == arrived && receipt.notes.isEmpty == arrived)
            case .failure(let error): #expect(fails && error is TransferRefused)
            }
        }
        var rules = PracticeBank.Paying()
        rules.breaks = "approval"
        #expect(isUnclear(await run(rules, payment: Self.payment(.instant)).0))
    }

    @Test func limitsAreKeptBeforeSending() async {
        for kind in [PaymentKind.on(Self.day(0)), .on(Self.day(91)), .standing(.init(first: Self.day(1), rhythm: .monthly)), .standing(.init(first: Self.day(10), rhythm: .twoWeeks))] {
            let (result, bank, log) = await run(.init(), payment: Self.payment(kind))
            if case .failure(let error) = result { #expect(error is TransferRefused) } else { Issue.record("sent \(kind)") }
            #expect(await bank.transfers.isEmpty)
            #expect(await !log.events.contains("send"))
        }
        let day = Day.parse("31.01.2027")!, now = Day.parse("24.12.2026")!
        #expect(StandingOrder(first: day, rhythm: .monthly).day == 99 && StandingOrder(first: Day.parse("30.01.2027")!, rhythm: .monthly).day == 30 && StandingOrder(first: day, rhythm: .weekly).day == 7)
        var offer = PaymentOffer.unknown
        #expect(offer.rhythms == [.monthly, .twoMonths, .quarterly, .halfYear, .yearly])
        #expect(offer.problem(with: .standing(.init(first: day, rhythm: .monthly, last: day)), at: now)?.contains("Ende") == true)
        #expect(offer.problem(with: .standing(.init(first: day, rhythm: .monthly)), at: now) == nil)
        offer.monthDays = [1, 15]
        #expect(offer.problem(with: .standing(.init(first: day, rhythm: .monthly)), at: now)?.contains("15.") == true)
        #expect(PaymentOffer().problem(with: .instant, at: now) != nil)
    }

    @Test func oldNotesAndTwins() throws {
        let old = Data(#"{"payee":"A","iban":"DE1","cents":1,"purpose":"","id":"FV"}"#.utf8)
        #expect(try JSONDecoder().decode(Payment.self, from: old).kind == .now)
        let all: [PaymentKind] = [.now, .instant, .on(Self.day(3)), .standing(.init(first: Self.day(3), rhythm: .weekly, last: Self.day(30)))]
        for kind in all { #expect(try JSONDecoder().decode(Payment.self, from: JSONEncoder().encode(Self.payment(kind))) == Self.payment(kind)) }
        #expect(Self.payment(.now).isTwin(of: Self.payment(.instant)) && !Self.payment(.now).isTwin(of: Self.payment(all[2])) && !Self.payment(.on(Self.day(4))).isTwin(of: Self.payment(all[2])))
    }

    @Test func plannedOrdersComeBack() async throws {
        let bank = PracticeBank(statement: "", balance: 0, openChecks: 0)
        await bank.pay(.init())
        var login = FinTSTests.login(PracticeBank.bankCode)
        login.user = "erika"
        let client = BankClient(login: login, pin: PracticeBank.pin, version: "1", questions: BankQuestions(mode: { $0[0] }, medium: { $0[0] }, approve: { _ in "" }), send: await bank.send)
        await client.forTests()
        let account = try await client.open()[0]
        #expect(try await client.planned(of: account).isEmpty)
        let first = Self.day(20), end = Self.day(400)
        await bank.plan(Payment(payee: "Vermieter & Co", iban: PracticeBank.savings, cents: 85_000, purpose: "Miete", kind: .standing(.init(first: first, rhythm: .quarterly, last: end))), from: account)
        await bank.plan(Payment(payee: "Finanzamt", iban: PracticeBank.savings, cents: 12_345, purpose: "Steuer", kind: .on(Self.day(5))), from: account)
        await bank.plan(Self.payment(.now), from: account)
        let list = try await client.planned(of: account)
        #expect(list.map(\.payee) == ["Vermieter + Co", "Finanzamt"] && list.map(\.cents) == [85_000, 12_345] && list.map(\.purpose) == ["Miete", "Steuer"])
        #expect(list[0].first == first && list[0].last == end && list[0].rhythm == "Vierteljährlich" && list[1].first == Self.day(5) && !list[1].isStanding)
        #expect(Set(await bank.orders).isSubset(of: BankClient.readOnly))
    }

    @Test func nextDays() throws {
        func order(_ kind: PaymentKind) -> PlannedOrder { PlannedOrder(Self.payment(kind), from: PracticeBank.iban)! }
        func next(_ o: PlannedOrder, _ day: String) -> String? { o.next(after: Day.parse(day)!).map(Day.text) }
        let ultimo = order(.standing(.init(first: Day.parse("31.01.2027")!, rhythm: .monthly, last: Day.parse("30.04.2027")!)))
        #expect(next(ultimo, "01.01.2027") == "31.01.2027" && next(ultimo, "01.02.2027") == "28.02.2027" && next(ultimo, "01.03.2027") == "31.03.2027" && next(ultimo, "01.05.2027") == nil)
        let week = order(.standing(.init(first: Day.parse("04.01.2027")!, rhythm: .twoWeeks)))
        #expect(next(week, "05.01.2027") == "18.01.2027" && week.rhythm == "Alle 2 Wochen")
        let once = order(.on(Day.parse("10.01.2027")!))
        #expect(next(once, "10.01.2027") == "10.01.2027" && next(once, "11.01.2027") == nil && PlannedOrder(Self.payment(.now), from: "") == nil)
        var weekly = order(.standing(.init(first: Day.parse("01.01.2027")!, rhythm: .monthly)))
        weekly.cents = 1_200
        #expect(once.perMonth == 0 && weekly.perMonth == 1_200)
        (weekly.unit, weekly.count) = ("W", 2)
        #expect(weekly.perMonth == 2_600)
        #expect(PlannedOrder(xml: Data("<x/>".utf8), id: "", from: "", details: nil) == nil)
    }
}

import Foundation
import Testing
@testable import FinanzVaultKit

private let pdfs = ["eins", "zwei", "drei"].map { Data("%PDF-1.4 \($0) '+:?@ äö".utf8) }

private actor Box {
    var documents: [BankDocument] = [], requests: [URLRequest] = []
    func add(_ d: BankDocument) { documents.append(d) }
    func add(_ r: URLRequest) { requests.append(r) }
}

struct StatementShelfTests {
    private func shelf() -> StatementShelf { StatementShelf(folder: URL.temporaryDirectory.appending(path: "FinanzVault-\(UUID().uuidString)/Kontoauszüge")) }

    @Test func shelfKeepsFilesEncrypted() throws {
        let shelf = shelf(), vault = try Vault(newPassword: "ein langes Passwort"), other = try Vault(newPassword: "ein anderes Passwort")
        defer { try? FileManager.default.removeItem(at: shelf.folder.deletingLastPathComponent()) }
        var info = StatementInfo()
        (info.accountName, info.year, info.number, info.to) = ("Giro/Konto", 2026, 12, Day.parse("31.12.2026"))
        let file = StatementFile(info: info, pdf: pdfs[0])
        try shelf.write(file, with: vault)
        #expect(shelf.open(with: vault).files == [file.info])
        #expect(try shelf.pdf(info.id, with: vault) == pdfs[0])
        #expect(info.title == "Kontoauszug 12/2026" && info.exportName == "2026-12-31 Kontoauszug Nr. 12 Giro-Konto.pdf")
        #expect(shelf.open(with: other).foreign == 1 && shelf.open(with: other).files.isEmpty)
        let raw = try FileManager.default.contentsOfDirectory(at: shelf.folder, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
        #expect(raw.count == 1 && raw[0].range(of: Data("%PDF".utf8)) == nil && raw[0].range(of: Data("Giro".utf8)) == nil)
        // A new password, stopped before and after the database got it.
        try shelf.prepareRekey(from: vault, to: other)
        #expect(shelf.open(with: vault).files.count == 1 && shelf.open(with: other).files.isEmpty)
        try shelf.prepareRekey(from: vault, to: other)
        #expect(shelf.open(with: other).files == [file.info] && shelf.open(with: other).foreign == 0)
        try shelf.remove(info.id, with: other)
        #expect(shelf.open(with: other).files.isEmpty)
    }

    @Test(arguments: [("Konto_0123456789-Auszug_2026_0011.PDF", true), ("Kontoauszug Dezember.pdf", true), ("Kontoauszu\u{308}ge_2026.pdf", true), ("Kreditkartenabrechnung_12.pdf", true),
                      ("Handelsregisterauszug.pdf", false), ("Rechnung.pdf", false), ("Kontoauszug.csv", false)])
    func names(name: String, fits: Bool) { #expect(StatementGuess.isStatement(name: name) == fits) }

    @Test func guessesFromNameAndText() {
        var info = StatementInfo()
        let id = UUID(), now = Day.parse("24.12.2026")!
        StatementGuess.fill(&info, name: "Konto_0123456789-Auszug_2026_0011.PDF", text: "Kontostand am 31.10.2026 1,00\nKontostand am 30.11.2026 2,00\nWert 02.01.2027\nIBAN DE73 9999 9999 0000 0012 34",
                            accounts: [(UUID(), "Andere", "DE74999999990000005678"), (id, "Giro", PracticeBank.iban)], now: now)
        #expect(info.year == 2026 && info.number == 11 && info.to == Day.parse("30.11.2026") && info.from == Day.parse("31.10.2026") && info.account == id)
        var other = StatementInfo()
        StatementGuess.fill(&other, name: "scan.pdf", text: "Kontoauszug Nr. 3 / 2025, erstellt 31.03.2025", accounts: [], now: now)
        #expect(other.number == 3 && other.year == 2025 && other.to == Day.parse("31.03.2025") && other.account == nil)
    }

    /// Two devices and the shared folder between them.
    @Test func devicesStayInStep() throws {
        let place = URL.temporaryDirectory.appending(path: "FinanzVault-\(UUID().uuidString)"), shared = place.appending(path: "iCloud")
        defer { try? FileManager.default.removeItem(at: place) }
        let vault = try Vault(newPassword: "ein langes Passwort"), mac = StatementShelf(folder: place.appending(path: "mac/a")), phone = StatementShelf(folder: place.appending(path: "phone/a"))
        let one = StatementSync(), two = StatementSync()
        func both(_ v: Vault) throws { _ = try one.run(mac, with: v, folder: shared); _ = try two.run(phone, with: v, folder: shared); _ = try one.run(mac, with: v, folder: shared) }
        func ids(_ s: StatementShelf, _ v: Vault) -> Set<UUID> { Set(s.open(with: v).files.map(\.id)) }
        let files = pdfs.map { StatementFile(info: StatementInfo(), pdf: $0) }
        try mac.write(files[0], with: vault); try phone.write(files[1], with: vault)
        try both(vault)
        #expect(ids(mac, vault) == [files[0].info.id, files[1].info.id] && ids(phone, vault) == ids(mac, vault))
        #expect(try phone.pdf(files[0].info.id, with: vault) == pdfs[0])
        #expect(try one.run(mac, with: vault, folder: shared) == StatementSync.Outcome())
        for url in try FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil) { #expect(try Data(contentsOf: url).range(of: Data("%PDF".utf8)) == nil) }

        // The later edit wins, and "sent" survives.
        var edit = files[0]
        (edit.info.accountName, edit.info.changed) = ("Giro", .now.addingTimeInterval(5)); try mac.write(edit, with: vault)
        var sent = files[0]
        (sent.info.sent, sent.info.changed) = (.now, .now.addingTimeInterval(2)); try phone.write(sent, with: vault)
        try both(vault)
        for shelf in [mac, phone] { let info = try shelf.file(edit.info.id, with: vault).info; #expect(info.accountName == "Giro" && info.sent != nil) }

        // Deleted on one, gone on both, and it does not come back.
        try phone.remove(files[1].info.id, with: vault)
        _ = try two.run(phone, with: vault, folder: shared)
        try both(vault)
        #expect(ids(mac, vault) == [files[0].info.id] && ids(phone, vault) == ids(mac, vault) && mac.isGone(files[1].info.id))

        // A note that is not sealed with the key deletes nothing.
        try Data("weg".utf8).write(to: shared.appending(path: files[0].info.id.uuidString + StatementShelf.goneEnding))
        try both(vault)
        #expect(ids(mac, vault).count == 1)
        try FileManager.default.removeItem(at: shared.appending(path: files[0].info.id.uuidString + StatementShelf.goneEnding))

        // A new password: the shared files follow the device that has it.
        let new = try Vault(newPassword: "noch ein Passwort")
        try mac.prepareRekey(from: vault, to: new); try mac.finishRekey()
        _ = try one.run(mac, with: new, folder: shared)
        #expect(ids(phone, vault).count == 1)
        try phone.prepareRekey(from: vault, to: new); try phone.finishRekey()
        try phone.write(files[2], with: new)
        _ = try two.run(phone, with: new, folder: shared); try both(new)
        #expect(ids(mac, new) == [files[0].info.id, files[2].info.id] && ids(phone, new) == ids(mac, new) && phone.isGone(files[1].info.id))
    }

    private func client(_ bank: PracticeBank) async -> BankClient {
        let client = BankClient(login: FinTSTests.login(PracticeBank.bankCode), pin: PracticeBank.pin, version: "1", questions: FinTSTests.questions, send: await bank.send)
        await client.forTests()
        return client
    }

    @Test func bankHandsOutEveryStatementOnce() async throws {
        let bank = PracticeBank(statement: "", balance: 0, documents: pdfs), client = await client(bank), box = Box()
        let accounts = try await client.open()
        let report = try await client.documents(of: accounts[0]) { await box.add($0) }
        let got = await box.documents
        #expect(got.map(\.pdf) == pdfs && got.map(\.number) == [10, 11, 12] && got.last?.year == 2026 && got.last?.to == Day.parse("28.12.2026"))
        #expect(report == DocumentReport(received: 3))
        #expect(await bank.documents?.isEmpty == true)
        await #expect(throws: BankError.unsupported("Kontoauszüge als PDF")) { _ = try await client.documents(of: accounts[1]) { _ in } }
        #expect(Set(await bank.orders).isSubset(of: BankClient.readOnly))
    }

    @Test func saysWhyThereAreNoStatements() async throws {
        let closed = PracticeBank(statement: "", balance: 0, documents: pdfs, hidesDocuments: true), client = await client(closed), account = try await client.open()[0]
        await #expect(throws: BankError.unsupported("Kontoauszüge als PDF")) { _ = try await client.documents(of: account) { _ in } }
        let advice = await client.documentAdvice(for: account)
        #expect(advice.contains("nicht freigeschaltet") && advice.contains("HKEKP Bank ja (Version 2), Konto nein") && !advice.contains("1234"))
        // Asked all the same, some banks answer.
        #expect(await client.mayAskForDocuments(of: account))
        #expect(await closed.orders.contains("HKEKP") == false)
        let asked = try await client.documents(of: account, asking: true) { _ in }
        #expect(asked.received == 3 && !asked.answers.isEmpty && asked.unconfirmed == 0)
        // Others refuse. That is neither a wrong PIN nor a reason to confirm anything.
        let strict = PracticeBank(statement: "", balance: 0, documents: pdfs, hidesDocuments: true, refusesHidden: true), second = await self.client(strict), giro = try await second.open()[0]
        do {
            _ = try await second.documents(of: giro, asking: true) { _ in }
            Issue.record("The bank should refuse")
        } catch let error as BankError { #expect(!error.concernsAccess && error.localizedDescription.contains("nicht zugelassen")) }
        #expect(await strict.documents?.count == 3)
        // A bank that admits an incomplete list is simply asked.
        let vague = await self.client(PracticeBank(statement: "", balance: 0, documents: pdfs, hidesDocuments: true, isVague: true))
        let other = try await vague.open()[0]
        #expect(try await vague.documents(of: other) { _ in }.received == 3)
        let none = await self.client(PracticeBank(statement: "", balance: 0)), last = try await none.open()[0]
        #expect(await none.mayAskForDocuments(of: last) == false)
        #expect(await none.documentAdvice(for: last).hasPrefix("Deine Bank bietet Programmen keine Kontoauszüge an."))
    }

    /// When saving fails, the bank must not think that the statement arrived.
    @Test func nothingIsConfirmedBeforeItIsSaved() async throws {
        let bank = PracticeBank(statement: "", balance: 0, documents: pdfs), client = await client(bank)
        let account = try await client.open()[0]
        await #expect(throws: VaultError.damaged) { _ = try await client.documents(of: account) { _ in throw VaultError.damaged } }
        #expect(await bank.documents?.count == 3)
        #expect(await bank.orders.contains("HKQTG") == false)
    }

    @Test func readsEveryForm() throws {
        let base = pdfs[1].base64EncodedString()
        func read(_ text: String) throws -> BankDocument? { BankDocument(try Wire.parse(Data(text.utf8))[0]) }
        #expect(try read("HIEKP:3:1:3+@\(base.utf8.count)@\(base)+@2@Q1'") .map { $0.pdf == pdfs[1] && $0.receipt == Data("Q1".utf8) } == true)
        #expect(try read("HIEKA:3:5:3+3+20260101:20260131+20260201+2026+1+@9@%PDF-1.4 ++++DE1+BIC++++@1@Q'").map { $0.number == 1 && $0.year == 2026 && $0.receipt != nil } == true)
        #expect(try read("HIEKA:3:4:3+3+20260101:20260131+@9@%PDF-1.4 ++++DE1+BIC++++@1@Q'").map { $0.to == Day.parse("31.01.2026") && $0.receipt != nil } == true)
        #expect(try read("HIEKA:3:4:3+1+20260101:20260131+@5@:20:X'") == nil)
    }

    @Test func lettersAndStatementsAreToldApart() {
        func notice(_ name: String, _ subject: String, _ text: String = "") -> Bool { StatementGuess.isNotice(name: name, subject: subject, text: text) }
        #expect(!notice("Konto_1-Auszug_2026_0012.PDF", "") && !notice("dokument.pdf", "Kontoauszug 12/2026") && !notice("x.pdf", "Kreditkartenabrechnung Dezember") && !notice("x.pdf", "Dokument", "Sparkasse Kontoauszug 12/2026 IBAN"))
        #expect(notice("Bedingungen.pdf", "Neue Fassung der Geschäftsbedingungen") && notice("x.pdf", "Information zum Kontoauszug") && notice("x.pdf", "Preise", "Den nächsten Kontoauszug bekommst du im Januar"))
        #expect(StatementGuess.subject("22.12.2026, 14:05 Uhr Ungelesen Preisinformation zum Girokonto PDF") == "Preisinformation zum Girokonto")
        var info = StatementInfo()
        (info.notice, info.subject, info.to) = (true, "Preise: 2027/28", Day.parse("22.12.2026"))
        #expect(info.title == "Preise: 2027/28" && info.exportName == "2026-12-22 Mitteilung Preise- 2027-28.pdf")
    }

    @Test func savingsBanksHaveTheirPostbox() {
        func box(_ text: String) -> String? { StatementPlan.postbox(of: URL(string: text)!)?.absoluteString }
        #expect(box("https://www.sparkasse-hannover.de/de/home.html") == "https://www.sparkasse-hannover.de/de/home/onlinebanking/e_postfach.html" && box("https://www.haspa.de") != nil && box("https://www.ksk-tuebingen.de") != nil)
        #expect(box("https://www.americanexpress.com") == nil && box("https://www.meinhaspa.de.example.com") == nil)
    }

    // MARK: Paperless

    @Test(arguments: [("http://192.168.1.20:8000/", true), ("http://nas:8010", true), ("http://nas.local", true), ("https://paper.example.de/dms/api/", true), ("http://100.80.1.2", true),
                      ("http://paper.example.de", false), ("http://8.8.8.8", false), ("http://172.40.0.1", false), ("nas:8000", false), ("ftp://nas", false), ("", false), ("https://a:b@nas", false)])
    func addresses(text: String, works: Bool) {
        var paper = Paperless()
        (paper.address, paper.token) = (text, "abc")
        #expect(paper.isReady == works)
    }

    @Test func uploadsAndFollowsTheJob() async throws {
        var paper = Paperless()
        (paper.address, paper.token, paper.type, paper.tag) = ("http://nas:8000/", " abc ", 4, 7)
        var info = StatementInfo()
        (info.accountName, info.year, info.number, info.to) = ("Giro", 2026, 12, Day.parse("31.12.2026"))
        let box = Box(), file = StatementFile(info: info, pdf: pdfs[2])
        func answer(_ text: String, _ code: Int = 200) -> Paperless.Send {
            { r in await box.add(r); return (Data(text.utf8), HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: nil)!) }
        }
        #expect(try await paper.upload(file, send: answer("\"job-1\"")) == "job-1")
        let request = try #require(await box.requests.first), body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(request.url?.absoluteString == "http://nas:8000/api/documents/post_document/" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token abc")
        for part in ["name=\"title\"\r\n\r\nKontoauszug 12/2026 Giro\r\n", "name=\"created\"\r\n\r\n2026-12-31\r\n", "name=\"document_type\"\r\n\r\n4\r\n", "name=\"tags\"\r\n\r\n7\r\n", "filename=\"2026-12-31 Kontoauszug Nr. 12 Giro.pdf\"", String(decoding: pdfs[2], as: UTF8.self)] { #expect(body.contains(part)) }
        #expect(!body.contains("correspondent"))
        #expect(try await paper.outcome("job-1", send: answer(#"[{"status":"STARTED"}]"#)) == .working)
        #expect(try await paper.outcome("job-1", send: answer(#"{"count":1,"results":[{"status":"success"}]}"#)) == .done)
        #expect(try await paper.outcome("job-1", send: answer(#"[{"status":"FAILURE","result":"Not consuming x.pdf: It is a duplicate of y (#3)"}]"#)) == .duplicate)
        await #expect(throws: PaperlessError.refused("kaputt")) { _ = try await paper.outcome("job-1", send: answer(#"[{"status":"FAILURE","result":"kaputt"}]"#)) }
        await #expect(throws: PaperlessError.token) { _ = try await paper.list(.tags, send: answer("", 401)) }
        await #expect(throws: PaperlessError.moved) { _ = try await paper.list(.tags, send: answer("", 301)) }
        await #expect(throws: PaperlessError.unreadable) { _ = try await paper.list(.tags, send: answer("<html>")) }
        #expect(try await paper.list(.types, send: answer(#"{"count":1,"results":[{"id":4,"name":"Kontoauszug","match":""}]}"#)) == [.init(id: 4, name: "Kontoauszug")])
    }

    /// Many at once: the count goes down to nothing, and an ended run writes nothing more.
    @Test func aRunReportsAndCanBeEnded() throws {
        let place = URL.temporaryDirectory.appending(path: "FinanzVault-\(UUID().uuidString)"), shared = place.appending(path: "iCloud")
        defer { try? FileManager.default.removeItem(at: place) }
        let vault = try Vault(newPassword: "ein langes Passwort"), mac = StatementShelf(folder: place.appending(path: "mac/a")), phone = StatementShelf(folder: place.appending(path: "phone/a"))
        for i in 0..<150 { try mac.write(StatementFile(info: StatementInfo(), pdf: Data("%PDF-1.4 \(i)".utf8)), with: vault) }
        _ = try StatementSync().run(mac, with: vault, folder: shared)
        let sync = StatementSync(), old = sync.ticket
        var steps: [Int] = []
        _ = try sync.run(phone, with: vault, folder: shared) { left in
            steps.append(left)
            if left == 100 { sync.forget() }
        }
        #expect(steps.first == 150 && phone.names().count == 50)
        #expect(try sync.run(phone, with: vault, folder: shared, ticket: old) == StatementSync.Outcome() && phone.names().count == 50)
        steps = []
        _ = try sync.run(phone, with: vault, folder: shared) { steps.append($0) }
        #expect(steps == Array((0...100).reversed()) && phone.open(with: vault).files.count == 150)
    }

    @Test func plansKnowWhenToLook() {
        var plan = StatementPlan()
        let now = Day.parse("24.12.2026")!
        #expect(!plan.isDue(at: now))
        (plan.isOn, plan.address) = (true, "www.bank.example")
        #expect(plan.url?.absoluteString == "https://www.bank.example" && plan.isDue(at: now))
        for (rhythm, day, due) in [(StatementPlan.Rhythm.daily, "24.12.2026", false), (.daily, "23.12.2026", true), (.weekly, "18.12.2026", false), (.weekly, "17.12.2026", true), (.monthly, "25.11.2026", false), (.monthly, "24.11.2026", true), (.never, "01.01.2020", false)] {
            (plan.rhythm, plan.looked) = (rhythm, Day.parse(day))
            #expect(plan.isDue(at: now) == due, "\(rhythm) \(day)")
        }
        for bad in ["", "http://bank.example", "https://", "https://nur ein text", "javascript:alert(1)", "https://user:pw@bank.example", "file:///etc/passwd", "bank"] { #expect(StatementPlan.url(bad) == nil, "\(bad)") }
        #expect(StatementPlan.suggestion(for: "Berliner Sparkasse Giro").contains("berliner-sparkasse") && StatementPlan.suggestion(for: "Irgendeine Bank").isEmpty)
    }

    /// Read on one device, sent on the other: both marks stay, and old files open.
    @Test func readingTravels() throws {
        let place = URL.temporaryDirectory.appending(path: "FinanzVault-\(UUID().uuidString)"), shared = place.appending(path: "iCloud")
        defer { try? FileManager.default.removeItem(at: place) }
        let vault = try Vault(newPassword: "ein langes Passwort"), mac = StatementShelf(folder: place.appending(path: "mac/a")), phone = StatementShelf(folder: place.appending(path: "phone/a"))
        let one = StatementSync(), two = StatementSync()
        var file = StatementFile(info: StatementInfo(), pdf: Data("%PDF-1.4 x".utf8))
        try mac.write(file, with: vault)
        _ = try one.run(mac, with: vault, folder: shared); _ = try two.run(phone, with: vault, folder: shared)
        let read = Date(timeIntervalSince1970: 1_800_000_000)
        (file.info.seen, file.info.changed) = (read, .now)
        try phone.write(file, with: vault)
        (file.info.seen, file.info.sent, file.info.changed) = (nil, .now, .now.addingTimeInterval(5))
        try mac.write(file, with: vault)
        for _ in 0..<2 { _ = try one.run(mac, with: vault, folder: shared); _ = try two.run(phone, with: vault, folder: shared) }
        for shelf in [mac, phone] { let info = shelf.open(with: vault).files[0]; #expect(info.seen == read && info.sent != nil) }
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(file.info)) as? [String: Any])
        old["seen"] = nil
        #expect(try JSONDecoder().decode(StatementInfo.self, from: JSONSerialization.data(withJSONObject: old)).seen == nil)
    }
}

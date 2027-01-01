import Foundation

/// How to reach the bank. The PIN is not part of it.
public struct BankLogin: Codable, Equatable, Sendable {
    /// The FinTS registration number of the program.
    public var product = ""
    public var address = ""
    public var bankCode = ""
    public var user = ""
    /// Given by the bank on the first contact, so it recognizes this device.
    public var system: String?
    public var mode: TanMode?
    public var medium: String?

    public init() {}

    public var url: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespaces)), url.scheme?.lowercased() == "https", url.host() != nil,
              url.user() == nil, url.password() == nil else { return nil }
        return url
    }
    public var isComplete: Bool { !product.isEmpty && url != nil && bankCode.count == 8 && bankCode.allSatisfy { $0.isASCII && $0.isNumber } && !user.isEmpty }

    /// Registration numbers have 25 characters, 0-9 and A-F.
    public static let productLength = 25

    /// Copied text often brings spaces, line breaks, or invisible characters along.
    public static func cleanProduct(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil) }.map(Character.init)).uppercased()
    }

    /// What looks wrong about the number, nil when nothing does.
    public static func productProblem(_ text: String) -> String? {
        let number = cleanProduct(text)
        if number.isEmpty { return nil }
        if number.count != productLength { return loc("Registrierungsnummern haben \(productLength) Zeichen, hier sind es \(number.count).") }
        return number.allSatisfy(\.isHexDigit) ? nil : loc("Registrierungsnummern bestehen nur aus den Ziffern 0 bis 9 und den Buchstaben A bis F. Ist ein O statt einer 0 dabei?")
    }

    /// A new bank or user is a new customer system with its own TAN modes.
    public mutating func forget() { (system, mode, medium) = (nil, nil, nil) }
}

/// One way to approve, like pushTAN 2.0.
public struct TanMode: Codable, Hashable, Identifiable, Sendable {
    public let id: Int, name: String
    /// Approved in the bank's app, nothing to type.
    public let isDecoupled: Bool
    let version: Int, needsMedium: Bool
    let maximumChecks: Int, firstWait: Int, nextWait: Int
    /// The bank allows asking by itself. Otherwise the person says when it is done.
    let polls: Bool
}

/// What the person has to approve.
public struct BankChallenge: Equatable, Sendable {
    public let text: String, medium: String
    public let isDecoupled: Bool
    /// Decoupled, and the bank wants a click instead of regular questions.
    public let needsClick: Bool
    /// A QR code or photoTAN picture.
    public let image: Data?
}

public struct BankAccount: Equatable, Sendable, Identifiable {
    public var iban = "", bic = "", number = "", sub = "", bankCode = "", owner = "", product = "", currency = ""
    /// A credit card. `number` is then mostly the card number, so only show `shortNumber`.
    public var isCard = false
    public var shortNumber: String { number.count > 4 ? "•••• \(number.suffix(4))" : number }
    public var id: String { iban.isEmpty ? "\(bankCode)-\(number)-\(sub)" : iban }
}

public struct BankBalance: Equatable, Sendable { public let cents: Int, date: Date? }

/// What the client asks the person. All of them may throw to stop.
public struct BankQuestions: Sendable {
    var mode: @Sendable ([TanMode]) async throws -> TanMode
    var medium: @Sendable ([String]) async throws -> String
    /// Returns the TAN. For decoupled modes the answer is ignored.
    var approve: @Sendable (BankChallenge) async throws -> String

    public init(mode: @escaping @Sendable ([TanMode]) async throws -> TanMode, medium: @escaping @Sendable ([String]) async throws -> String,
                approve: @escaping @Sendable (BankChallenge) async throws -> String) {
        self.mode = mode; self.medium = medium; self.approve = approve
    }
}

/// Talks to one bank over FinTS 3.0 with PIN and TAN. It reads: `readOnly` lists
/// every request it sends. Only `transfer` (Payment.swift) may send those in `paying`.
public actor BankClient {
    public typealias Send = @Sendable (URL, Data) async throws -> Data

    static let readOnly: Set<String> = ["HKIDN", "HKVVB", "HKSYN", "HKTAN", "HKTAB", "HKSPA", "HKSAL", "HKKAZ", "HKCAZ", "HKEND",
                                         // Credit card transactions, in the two forms banks use.
                                         "DKKKU", "HKKKU", "HKKKS",
                                         // Statements as PDF, and the note that they arrived.
                                         "HKEKP", "HKEKA", "HKQTG",
                                         // Lists of standing orders and dated transfers.
                                         "HKCDB", "HKCSB"]

    public private(set) var login: BankLogin
    private let pin: String, version: String
    let ask: BankQuestions
    private let send: Send
    /// Only true while `transfer` runs.
    var isPaying = false
    private var dialog = "0", message = 1
    /// Whether the last order needed an approval by the person.
    private var wasApproved = false
    var parameters: [Segment] = []
    private var allowed: [Int] = []
    private var holders: [Segment] = []
    /// False when the bank says that its list of orders per account may be incomplete.
    var listsEverything = true
    // Fixed in tests.
    var now: @Sendable () -> Date = { .now }
    var control: @Sendable () -> Int = { .random(in: 1_000_000...9_999_999) }
    var pause: @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    public init(login: BankLogin, pin: String, version: String, questions: BankQuestions, send: @escaping Send = BankClient.https) {
        self.login = login; self.pin = pin; self.version = version; self.ask = questions; self.send = send
    }

    func forTests(now: Date? = nil, control: Int? = nil, noPause: Bool = true) {
        if let now { self.now = { now } }
        if let control { self.control = { control } }
        if noPause { pause = { _ in try Task.checkCancellation() } }
    }

    // MARK: What the app calls

    /// Signs in, asks for an approval where the bank wants one, and returns the accounts.
    public func open() async throws -> [BankAccount] {
        guard login.url != nil else { throw BankError.address }
        if parameters.isEmpty { try await loadParameters() }
        if login.system == nil || login.mode == nil { try await introduce() }
        try await start(login.mode, for: "HKIDN")
        return try await accounts()
    }

    /// Booked transactions from this day on. Uses the format that the bank and the account allow.
    public func statement(of account: BankAccount, from: Date) async throws -> BankStatement {
        if account.isCard { return try await cardStatement(of: account, from: from) }
        let days = [Self.day(from), Self.day(now())]
        if let version = version(of: "HIKAZS", in: [7, 6, 5]), allows("HKKAZ", account) {
            var raw = Data(), open = Data()
            try await pages("HKKAZ", version, [address(account, international: version == 7), "N"] + days) { reply in
                for part in reply.all("HIKAZ") { raw += part.value(1).data ?? Wire.latin1(part.text(1)) }
                for part in reply.all("HIKAZ") { open += part.value(2).data ?? Wire.latin1(part.text(2)) }
            }
            return MT940.read(raw) + MT940.read(open).asPending
        }
        if version(of: "HICAZS", in: [1]) != nil, allows("HKCAZ", account), let info = parameters.first(where: { $0.name == "HICAZS" && $0.version == 1 }) {
            let formats = info.group(4).dropFirst(3).map(\.text).filter { $0.contains("camt.052") }
            guard !formats.isEmpty else { throw BankError.unsupported(loc("Umsätze")) }
            var out = BankStatement()
            try await pages("HKCAZ", 1, [address(account, international: true), formats.map(Wire.escape).joined(separator: ":"), "N"] + days) { reply in
                for value in reply.all("HICAZ").flatMap({ $0.group(3) }) { if let data = value.data, !data.isEmpty { out = out + (try Camt.read(data)) } }
                // A broken list of pending ones must not cost the booked ones.
                for value in reply.all("HICAZ").flatMap({ $0.group(4) }) { if let data = value.data, !data.isEmpty, let open = try? Camt.read(data) { out = out + open.asPending } }
            }
            return out
        }
        throw BankError.unsupported(loc("Umsätze"))
    }

    private func cardStatement(of account: BankAccount, from: Date) async throws -> BankStatement {
        guard let form = Self.cardForms.first(where: { can($0, account) }) else { throw BankError.unsupported(loc("Kreditkartenumsätze")) }
        // The longest time back in days, and whether a period may be given at all.
        let rules = parameters.first { $0.name == form.parameter && $0.version == form.version }?.group(4).map(\.text) ?? []
        var start = from
        if let most = rules.first.flatMap({ Int($0) }), most > 0, let limit = Day.calendar.date(byAdding: .day, value: -most, to: now()) { start = max(start, limit) }
        let days = rules.count > 2 && rules[2] == "N" ? ["", ""] : [Self.day(start), Self.day(now())]
        // Cards have no IBAN, so the standard form leaves its two places empty.
        let place = (form.order == "HKKKU" ? "::" : "") + address(account, international: false)
        var out = BankStatement()
        try await pages(form.order, form.version, [place, Wire.escape(account.number), ""] + days) { reply in
            for part in reply.all(form.answer) { out = out + CardStatement.read(part) }
        }
        // Without a period the bank sends everything it has.
        out.bookings.removeAll { $0.date < Day.calendar.startOfDay(for: from) }
        if out.pending.isEmpty, let cents = await openCardPayments(place, account) {
            out.pending = [ImportedBooking(date: now(), payee: loc("Vorgemerkte Kartenzahlungen"), purpose: loc("Summe laut Bank, ohne Einzelheiten"), cents: -cents)]
        }
        return out
    }

    /// Some banks tell the sum of approved payments with the card balance, but not which ones.
    private func openCardPayments(_ place: String, _ account: BankAccount) async -> Int? {
        let orders = holder(account).map(Self.orders) ?? []
        guard version(of: "HIKKSS", in: [1]) != nil, orders.contains("HKKKS"),
              let reply = try? await order(Segment("HKKKS", 1, [place.hasPrefix("::") ? place : "::" + place, Wire.escape(account.number)])),
              let answer = reply.first("HIKKS"), answer.text(5, 1) == "EUR", let cents = BankStatement.cents(answer.text(5)), cents > 0 else { return nil }
        return cents
    }

    private struct CardForm { let order: String, answer: String, parameter: String, version: Int }
    private static let cardForms = [CardForm(order: "DKKKU", answer: "DIKKU", parameter: "DIKKUS", version: 2),
                                    CardForm(order: "HKKKU", answer: "HIKKU", parameter: "HIKKUS", version: 1)]

    /// Some banks name this only for the account, some only for the whole bank.
    private func can(_ form: CardForm, _ account: BankAccount) -> Bool {
        let orders = holder(account).map(Self.orders) ?? []
        return orders.isEmpty ? version(of: form.parameter, in: [form.version]) != nil : orders.contains(form.order)
    }

    /// An account of type 50 to 59, or one that can only list card transactions.
    static func isCard(_ holder: Segment) -> Bool {
        let list = orders(holder)
        return (50...59).contains(Int(holder.text(4)) ?? 0) || cardForms.contains { list.contains($0.order) } && !list.contains("HKKAZ") && !list.contains("HKCAZ")
    }

    private static func orders(_ holder: Segment) -> [String] {
        holder.elements.dropFirst(9).compactMap { $0.first?.text }.filter { $0.hasPrefix("HK") || $0.hasPrefix("DK") }
    }

    /// Why `documents` finds no way to get PDFs, for the person and for asking the bank. Holds no numbers of the account.
    public func documentAdvice(for account: BankAccount) -> String {
        let orders = holder(account).map(Self.orders) ?? []
        let bankPDF = parameters.contains { $0.name == "HIEKPS" }, mine = orders.contains("HKEKP")
        let forms = parameters.filter { $0.name == "HIEKAS" }.flatMap { $0.group(4).dropFirst(3).map(\.text) }.filter { !$0.isEmpty }
        let text: String
        if bankPDF, !mine {
            text = loc("Deine Bank kann PDF-Auszüge an Programme liefern, für dieses Konto ist das aber nicht freigeschaltet. Bitte sie, den Geschäftsvorfall „HKEKP, elektronischer Kontoauszug“ zu aktivieren.")
        } else if !forms.isEmpty || orders.contains("HKEKA") {
            text = loc("Deine Bank liefert Auszüge an Programme nur als Datentext, nicht als PDF. Frage sie, ob sie „HKEKP, elektronischer Kontoauszug“ anbietet.")
        } else {
            text = loc("Deine Bank bietet Programmen keine Kontoauszüge an.")
        }
        func yes(_ value: Bool) -> String { value ? loc("ja") : loc("nein") }
        let versions = parameters.filter { $0.name == "HIEKPS" }.map { "\($0.version)" }.sorted().joined(separator: ", ")
        return text + loc("\n\nTechnisch: HKEKP Bank \(bankPDF ? loc("ja (Version \(versions))") : loc("nein")), Konto \(yes(mine)). HKEKA Bank \(forms.isEmpty ? loc("nein") : loc("ja (Format \(Set(forms).sorted().joined(separator: ", ")))")), Konto \(yes(orders.contains("HKEKA"))).")
    }

    /// The bank offers PDFs in general and only leaves them out in its list for this account.
    /// Some banks answer all the same, so the person may ask with `asking`.
    public func mayAskForDocuments(of account: BankAccount) -> Bool {
        let orders = holder(account).map(Self.orders) ?? []
        return !account.isCard && listsEverything && !orders.isEmpty && !orders.contains("HKEKP") && version(of: "HIEKPS", in: [2, 1]) != nil
    }

    /// The statements that wait at the bank. Some banks give out each one only
    /// once, so `save` must have stored it for good when it returns. Only then
    /// the bank hears that it arrived. `asking` sends the order although the
    /// list of the account does not have it.
    public func documents(of account: BankAccount, asking: Bool = false, save: @Sendable (BankDocument) async throws -> Void) async throws -> DocumentReport {
        let orders = holder(account).map(Self.orders) ?? []
        func can(_ order: String) -> Bool { asking || orders.isEmpty || orders.contains(order) || !listsEverything }
        let place = address(account, international: true)
        let form: (order: String, answer: String, version: Int, parts: [String])
        if let version = version(of: "HIEKPS", in: [2, 1]), can("HKEKP") {
            form = ("HKEKP", "HIEKP", version, [place, "", ""])
        } else if let version = [5, 4, 3].first(where: { v in
            // Format 3 is PDF. The others are texts for programs.
            parameters.contains { $0.name == "HIEKAS" && $0.version == v && $0.group(4).dropFirst(3).contains { $0.text == "3" } }
        }), can("HKEKA") {
            form = ("HKEKA", "HIEKA", version, [version == 3 ? address(account, international: false) : place, "3", "", ""])
        } else { throw BankError.unsupported(loc("Kontoauszüge als PDF")) }

        var report = DocumentReport(), seen: Set<String> = []
        // Banks send all at once, or the oldest one until it is confirmed.
        for round in 0..<60 {
            var receipts: [Data] = [], isNew = false
            wasApproved = false
            do {
                try await pages(form.order, form.version, form.parts) { reply in
                    if asking {
                        for f in reply.feedback where !f.text.isEmpty {
                            let text = "\(f.text) (\(f.code))"
                            if !report.answers.contains(text) { report.answers.append(text) }
                        }
                    }
                    for part in reply.all(form.answer) {
                        guard let document = BankDocument(part) else { report.unreadable += 1; continue }
                        if seen.insert(StatementFile.hash(document.pdf)).inserted {
                            try await save(document)
                            report.received += 1
                            isNew = true
                            if let proof = document.receipt { receipts.append(proof) }
                        }
                    }
                }
            } catch let error as BankError where round > 0 && !error.endsDialog {
                // "No more statements" may come as an error.
                break
            }
            for proof in receipts {
                do {
                    guard version(of: "HIQTGS", in: [1]) != nil else { throw BankError.unsupported(loc("Empfangsbestätigungen")) }
                    _ = try await order(Segment(name: "HKQTG", version: 1, elements: [[.data(proof)]]))
                } catch let error as BankError where !error.endsDialog { report.unconfirmed += 1 }
            }
            // Without a confirmation the same ones would come again.
            guard isNew, !receipts.isEmpty, report.unconfirmed == 0 else { break }
            if wasApproved { report.mayHaveMore = true; break }
        }
        return report
    }

    public func balance(of account: BankAccount) async throws -> BankBalance? {
        guard let version = version(of: "HISALS", in: [7, 6, 5]), allows("HKSAL", account) else { throw BankError.unsupported(loc("Den Kontostand")) }
        let reply = try await order(Segment("HKSAL", version, [address(account, international: version == 7), "N"]))
        guard let answer = reply.first("HISAL"), answer.text(4, 2) == "EUR", let cents = BankStatement.cents(answer.text(4, 1)) else { return nil }
        let day = answer.text(4, 3)
        let date = day.count == 8 ? Day.parse("\(day.suffix(2)).\(day.dropFirst(4).prefix(2)).\(day.prefix(4))") : nil
        return BankBalance(cents: answer.text(4, 0) == "D" ? -cents : cents, date: date)
    }

    /// Signing off is polite, not necessary.
    public func close() async {
        guard dialog != "0" else { return }
        _ = try? await exchange([Segment("HKEND", 1, [Wire.escape(dialog)])], mode: login.mode)
        dialog = "0"
    }

    // MARK: Getting to know the bank

    /// What the bank offers, asked without a name.
    private func loadParameters() async throws {
        let first = [Segment("HKIDN", 2, ["280:\(login.bankCode)", "9999999999", "0", "0"]), prepare(bank: 0), Segment("HKTAN", 6, ["4", "HKIDN"])]
        (dialog, message) = ("0", 1)
        let reply = try await exchange(first, mode: nil, named: false)
        try learn(reply)
        guard !parameters.isEmpty else { throw BankError.unreadable }
        dialog = reply.dialog
        if !reply.has(100) { _ = try? await exchange([Segment("HKEND", 1, [Wire.escape(dialog)])], mode: nil, named: false) }
        dialog = "0"
    }

    /// The first contact with a name: a customer system and the TAN modes of this user.
    private func introduce() async throws {
        login.system = nil
        try await start(nil, for: nil)
        await end(nil)
        let modes = Self.modes(parameters)
        let mine = allowed.compactMap { id in modes.first { $0.id == id } }
        guard let first = mine.first else { throw BankError.noModes }
        let mode = mine.count == 1 ? first : try await ask.mode(mine)
        if mode.needsMedium {
            let names = try await media(mode)
            login.medium = names.count > 1 ? try await ask.medium(names) : names.first
        } else { login.medium = nil }
        login.mode = mode
    }

    private func media(_ mode: TanMode) async throws -> [String] {
        guard let version = version(of: "HITABS", in: [5, 4]) else { return [] }
        try await start(mode, for: "HKTAB")
        let reply = try await exchange([Segment("HKTAB", version, ["0", "A"])], mode: mode)
        await end(mode)
        // Version 5 has one more group, the security function.
        let index = version == 5 ? 13 : 12
        let names = reply.all("HITAB").flatMap { $0.elements.dropFirst() }.filter { $0.count > index }.map { $0[index].text }.filter { !$0.isEmpty }
        return names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Opens a dialog. Without a TAN mode, the bank only recognizes the user.
    private func start(_ mode: TanMode?, for order: String?) async throws {
        (dialog, message) = ("0", 1)
        var request = [Segment("HKIDN", 2, ["280:\(login.bankCode)", Wire.escape(login.user), Wire.escape(login.system ?? "0"), "1"]),
                       prepare(bank: Int(parameters.first { $0.name == "HIBPA" }?.text(1) ?? "") ?? 0)]
        if let mode, let order { request.append(tan(mode, for: order)) }
        if login.system == nil { request.append(Segment("HKSYN", 3, ["0"])) }
        let reply = try await approved(request, mode: mode)
        if login.system == nil {
            guard let system = reply.first("HISYN")?.text(1), !system.isEmpty else { throw BankError.unreadable }
            login.system = system
        }
        if !reply.all("HIUPD").isEmpty { holders = reply.all("HIUPD").filter { $0.version == 6 } }
        if let user = reply.first("HIUPA") { listsEverything = user.text(3) != "1" }
    }

    private func end(_ mode: TanMode?) async {
        _ = try? await exchange([Segment("HKEND", 1, [Wire.escape(dialog)])], mode: mode)
        dialog = "0"
    }

    private func accounts() async throws -> [BankAccount] {
        var list: [BankAccount] = []
        if let version = version(of: "HISPAS", in: [3, 2, 1]) {
            let reply = try await order(Segment("HKSPA", version, []))
            list = reply.all("HISPA").flatMap(\.elements).filter { $0.count >= 7 }.map { g in
                BankAccount(iban: g[1].text, bic: g[2].text, number: g[3].text, sub: g[4].text, bankCode: g[6].text)
            }
        }
        // The list by IBAN has no credit cards. They come last, so nothing they answer stops the others.
        let known = list
        for h in holders where known.isEmpty || Self.isCard(h) && !known.contains(where: { $0.number == h.text(1) || !$0.iban.isEmpty && $0.iban == h.text(2) }) {
            let new = BankAccount(iban: h.text(2), number: h.text(1, 0), sub: h.text(1, 1), bankCode: h.text(1, 3))
            if new.id != "--" { list.append(new) }
        }
        return list.map { account in
            guard let h = holder(account) else { return account }
            var new = account
            (new.owner, new.product, new.currency) = ([h.text(6), h.text(7)].filter { !$0.isEmpty }.joined(separator: " "), h.text(8), h.text(5))
            new.isCard = Self.isCard(h)
            return new
        }
        .sorted { !$0.isCard && $1.isCard }
    }

    private func holder(_ account: BankAccount) -> Segment? {
        holders.first { $0.text(2).isEmpty ? !$0.text(1).isEmpty && $0.text(1) == account.number : $0.text(2) == account.iban }
    }

    /// The bank lists what each account can do. Without a list, just try.
    func allows(_ order: String, _ account: BankAccount) -> Bool {
        guard let holder = holder(account) else { return true }
        let orders = Self.orders(holder)
        return orders.isEmpty || orders.contains(order)
    }

    func address(_ a: BankAccount, international: Bool) -> String {
        let national = [a.number, a.sub, "280", a.bankCode].map(Wire.escape).joined(separator: ":")
        guard international else { return national }
        let isAllowed = parameters.filter { $0.name == "HISPAS" }.max { $0.version < $1.version }?.text(4, 1) == "J"
        let own = [a.iban, a.bic].map(Wire.escape).joined(separator: ":")
        return isAllowed || a.iban.isEmpty ? "\(own):\(national)" : own
    }

    private func prepare(bank: Int) -> Segment { Segment("HKVVB", 3, ["\(bank)", "0", "0", Wire.escape(login.product), Wire.escape(version)]) }

    func version(of parameter: String, in known: [Int]) -> Int? {
        known.first { v in parameters.contains { $0.name == parameter && $0.version == v } }
    }

    private func learn(_ reply: BankReply) throws {
        if let modes = reply.feedback.first(where: { $0.code == 3920 }) { allowed = modes.values.compactMap { Int($0) } }
        if reply.first("HIBPA") != nil { parameters = reply.segments.filter { $0.name == "HIBPA" || $0.name.count == 6 && $0.name.hasSuffix("S") } }
    }

    static func modes(_ parameters: [Segment]) -> [TanMode] {
        var out: [TanMode] = []
        for (version, size) in [(7, 26), (6, 21)] {
            for list in parameters where list.name == "HITANS" && list.version == version {
                var rest = list.group(4).dropFirst(3).map(\.text)[...]
                while rest.count >= 7 {
                    let f = Array(rest.prefix(size)) + Array(repeating: "", count: max(0, size - rest.count))
                    rest = rest.dropFirst(size)
                    // Process 2 is the only one in use. A separate account for text messages is not supported.
                    guard let id = Int(f[0]), f[1] == "2", f[13] != "2", !out.contains(where: { $0.id == id }) else { continue }
                    out.append(TanMode(id: id, name: f[5], isDecoupled: version == 7 && f[3].hasPrefix("Decoupled"), version: version,
                                       needsMedium: f[18] == "2" && (Int(f[20]) ?? 0) > 0, maximumChecks: version == 7 ? Int(f[21]) ?? 0 : 0,
                                       firstWait: version == 7 ? Int(f[22]) ?? 5 : 0, nextWait: version == 7 ? Int(f[23]) ?? 2 : 0,
                                       polls: version == 7 && f[25] == "J"))
                }
            }
        }
        return out
    }

    // MARK: Requests

    /// Reads all pages of a request.
    func pages(_ name: String, _ version: Int, _ parts: [String], _ take: (BankReply) async throws -> Void) async throws {
        var next: String?
        for _ in 0..<200 {
            let reply = try await order(Segment(name, version, parts + (next.map { ["", Wire.escape($0)] } ?? [])))
            try await take(reply)
            guard let more = reply.feedback.first(where: { $0.code == 3040 })?.values.first, !more.isEmpty, more != next else { return }
            next = more
        }
        throw BankError.unreadable
    }

    private func order(_ segment: Segment) async throws -> BankReply {
        let list = parameters.first { $0.name == "HIPINS" }?.group(4).dropFirst(5).map(\.text) ?? []
        let needsTan = stride(from: 0, to: list.count - 1, by: 2).contains { list[$0] == segment.name && list[$0 + 1] == "J" }
        var request = [segment]
        if needsTan, let mode = login.mode { request.append(tan(mode, for: segment.name)) }
        return try await approved(request, mode: login.mode)
    }

    func tan(_ mode: TanMode, for order: String) -> Segment {
        var parts = ["4", order, "", "", "", "", "", "", "", "", ""]
        if mode.needsMedium { parts[10] = Wire.escape(login.medium ?? "") }
        return Segment("HKTAN", mode.version, parts)
    }

    /// Sends a request and, when the bank wants it, waits for the approval.
    private func approved(_ request: [Segment], mode: TanMode?) async throws -> BankReply {
        let reply = try await exchange(request, mode: mode)
        dialog = reply.dialog
        guard let mode, let wish = reply.first("HITAN"), !reply.has(3076), !wish.text(3).isEmpty, wish.text(3) != "noref" else { return reply }
        let id = Wire.escape(wish.text(3))
        wasApproved = true
        guard mode.isDecoupled else {
            let tan = try await ask.approve(challenge(wish, mode))
            return try await exchange([Segment("HKTAN", mode.version, ["2", "", "", "", id, "N"])], mode: mode, tan: tan)
        }
        _ = try await ask.approve(challenge(wish, mode))
        if mode.polls { try await pause(max(1, mode.firstWait)) }
        // 0 means no limit. Five minutes are enough for anyone.
        let began = ContinuousClock.now
        var checks = 0
        while began.duration(to: .now) < .seconds(300), mode.maximumChecks == 0 || checks < mode.maximumChecks {
            checks += 1
            let answer = try await exchange([Segment("HKTAN", mode.version, ["S", "", "", "", id, "N"])], mode: mode)
            guard answer.has(3956) else { return answer }
            if mode.polls { try await pause(max(1, mode.nextWait)) } else { _ = try await ask.approve(challenge(wish, mode)) }
        }
        throw BankError.timedOut
    }

    func challenge(_ s: Segment, _ mode: TanMode) -> BankChallenge {
        BankChallenge(text: s.text(4) == "nochallenge" ? "" : Self.plain(s.text(4)), medium: s.text(7), isDecoupled: mode.isDecoupled,
                      needsClick: mode.isDecoupled && !mode.polls, image: s.value(5).data.flatMap(Self.picture))
    }

    /// Banks may use simple HTML in their text.
    static func plain(_ text: String) -> String {
        text.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n").replacing(/<\/?[a-zA-Z][^>]{0,40}>/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Two bytes length and the kind, then two bytes length and the picture.
    static func picture(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 4 else { return nil }
        let kind = Int(b[0]) << 8 | Int(b[1])
        guard b.count > kind + 4, String(decoding: b[2..<(2 + kind)], as: UTF8.self).hasPrefix("image/") else { return nil }
        let size = Int(b[2 + kind]) << 8 | Int(b[3 + kind]), start = 4 + kind
        return size > 0 && b.count >= start + size ? Data(b[start..<(start + size)]) : nil
    }

    func exchange(_ request: [Segment], mode: TanMode?, tan: String? = nil, named: Bool = true) async throws -> BankReply {
        try Task.checkCancellation()
        guard let url = login.url else { throw BankError.address }
        let data = try encode(request, mode: mode, tan: tan, named: named)
        message += 1
        let reply = try BankReply(await send(url, data))
        try reply.check()
        try learn(reply)
        return reply
    }

    func encode(_ request: [Segment], mode: TanMode?, tan: String? = nil, named: Bool = true) throws -> Data {
        // The promise that fetching only reads is kept here.
        if let bad = request.first(where: { !Self.readOnly.contains($0.name) && !(isPaying && Self.paying.contains($0.name)) }) { throw BankError.forbidden(bad.name) }
        var body = Data()
        let start = named ? 3 : 2
        for (i, segment) in request.enumerated() {
            var s = segment
            s.number = start + i
            body += s.encoded()
        }
        let next = start + request.count
        var last = Segment("HNHBS", 1, ["\(message)"])
        if named {
            let c = Self.utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now())
            let stamp = String(format: "1:%04d%02d%02d:%02d%02d%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
            let system = Wire.escape(login.system ?? "0"), profile = "PIN:\(mode == nil ? 1 : 2)", code = "\(control())"
            func key(_ kind: String) -> String { "280:\(login.bankCode):\(Wire.escape(login.user)):\(kind):0:0" }
            var signature = Segment("HNSHK", 4, [profile, "\(mode?.id ?? 999)", code, "1", "1", "1::\(system)", "1", stamp, "1:999:1", "6:10:19", key("S")])
            signature.number = 2
            var seal = Segment("HNSHA", 2, [code, "", Wire.escape(pin) + (tan.map { ":" + Wire.escape($0) } ?? "")])
            seal.number = next
            var frame = Segment("HNVSK", 3, [profile, "998", "1", "1::\(system)", stamp, "", key("V"), "0"])
            frame.number = 998
            frame.elements[5] = [.text("2"), .text("2"), .text("13"), .data(Data("00000000".utf8)), .text("5"), .text("1")]
            let content = Segment(name: "HNVSD", number: 999, version: 1, elements: [[.data(signature.encoded() + body + seal.encoded())]])
            body = frame.encoded() + content.encoded()
            last.number = next + 1
        } else { last.number = next }
        body += last.encoded()
        // The size counts the header itself, which always has the same length.
        func head(_ size: Int) -> Data {
            var h = Segment("HNHBK", 3, [String(format: "%012d", size), "300", Wire.escape(dialog), "\(message)"])
            h.number = 1
            return h.encoded()
        }
        return head(head(0).count + body.count) + body
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c
    }()

    static func day(_ date: Date) -> String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
    }

    // MARK: Network

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        // PIN and account data go to the address the person entered and nowhere else.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    public static let https: Send = { url, data in
        guard url.scheme?.lowercased() == "https" else { throw BankError.address }
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 60
        settings.httpShouldSetCookies = false
        let session = URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.httpBody = data.base64EncodedData()
        let answer: (Data, URLResponse)
        do { answer = try await session.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw BankError.offline(error.localizedDescription)
        }
        let code = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw BankError.status(code) }
        guard let reply = Data(base64Encoded: answer.0, options: .ignoreUnknownCharacters), !reply.isEmpty else { throw BankError.unreadable }
        return reply
    }
}

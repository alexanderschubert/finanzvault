import Foundation

/// One SEPA credit transfer in euros, or the pattern for a standing order. `id` stays the same for as long as this
/// payment exists, so the bank can recognize it when it arrives twice.
public struct Payment: Codable, Equatable, Sendable {
    public var payee: String, iban: String, cents: Int, purpose: String
    public var kind: PaymentKind
    public let id: String

    public init(payee: String, iban: String, cents: Int, purpose: String, kind: PaymentKind = .now, id: String = Payment.newID()) {
        (self.payee, self.iban, self.cents, self.purpose, self.kind, self.id) = (Self.clean(payee, 70), IBAN.clean(iban), cents, Self.clean(purpose, 140), kind, id)
    }

    /// Version 2.4 noted its payments without a kind.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (payee, iban, cents) = (try c.decode(String.self, forKey: .payee), try c.decode(String.self, forKey: .iban), try c.decode(Int.self, forKey: .cents))
        (purpose, id, kind) = (try c.decode(String.self, forKey: .purpose), try c.decode(String.self, forKey: .id), try c.decodeIfPresent(PaymentKind.self, forKey: .kind) ?? .now)
    }

    /// Would move the same money a second time.
    public func isTwin(of other: Payment) -> Bool {
        guard iban == other.iban, cents == other.cents else { return false }
        return switch (kind, other.kind) {
        case (.now, .now), (.now, .instant), (.instant, .now), (.instant, .instant), (.standing, .standing): true
        case (.on(let a), .on(let b)): Day.calendar.isDate(a, inSameDayAs: b)
        default: false
        }
    }

    public static func newID() -> String { "FV" + UUID().uuidString.replacingOccurrences(of: "-", with: "") }

    /// Only the characters that every bank accepts. What the person sees before
    /// sending is this text, not the typed one.
    public static func clean(_ text: String, _ limit: Int) -> String {
        let swaps: [Character: String] = ["ä": "ae", "ö": "oe", "ü": "ue", "Ä": "Ae", "Ö": "Oe", "Ü": "Ue", "ß": "ss", "ẞ": "SS", "&": "+", "_": "-", "–": "-", "—": "-", "’": "'", "€": "EUR"]
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/-?:().,'+ ")
        let plain = text.precomposedStringWithCanonicalMapping.map { swaps[$0] ?? String($0) }.joined()
        // "é" becomes "e". Everything still unknown becomes a space.
        let folded = plain.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).map { allowed.contains($0) ? $0 : " " }
        return String(String(folded).split(separator: " ").joined(separator: " ").prefix(limit)).trimmingCharacters(in: .whitespaces)
    }

    public enum Problem: Equatable, Sendable { case payee, iban, country, amount }

    public var problems: [Problem] {
        var out: [Problem] = []
        if payee.isEmpty { out.append(.payee) }
        if !IBAN.isValid(iban) { out.append(.iban) } else if !IBAN.isSimple(iban) { out.append(.country) }
        if !(1...99_999_999_999).contains(cents) { out.append(.amount) }
        return out
    }

    /// The forms of the order that FinanzVault can write, the newest first.
    enum Form: String, CaseIterable {
        case v9 = "pain.001.001.09", v3 = "pain.001.001.03", german = "pain.001.003.03"
        var name: String { "urn:iso:std:iso:20022:tech:xsd:" + rawValue }
        static func best(of formats: [String]) -> Form? { allCases.first { form in formats.contains { $0.contains(form.rawValue) } } }
    }

    func xml(_ form: Form, from account: BankAccount, at now: Date) -> Data {
        let owner = Self.clean(account.owner, 70), amount = "\(cents / 100)." + String(format: "%02d", cents % 100)
        let c = Day.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let stamp = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
        let name = Self.escape(owner.isEmpty ? "Kontoinhaber" : owner)
        let bic = account.bic.isEmpty ? "<Othr><Id>NOTPROVIDED</Id></Othr>" : form == .v9 ? "<BICFI>\(Self.escape(account.bic))</BICFI>" : "<BIC>\(Self.escape(account.bic))</BIC>"
        // 1999 means: as soon as possible, or as the standing order says.
        var date = "1999-01-01"
        if case .on(let wish) = kind { let d = BankClient.day(wish); date = "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))" }
        let day = form == .v9 ? "<Dt>\(date)</Dt>" : date
        let speed = kind == .instant ? "<LclInstrm><Cd>INST</Cd></LclInstrm>" : ""
        let text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Document xmlns=\"\(form.name)\"><CstmrCdtTrfInitn>"
            + "<GrpHdr><MsgId>\(id)</MsgId><CreDtTm>\(stamp)</CreDtTm><NbOfTxs>1</NbOfTxs><CtrlSum>\(amount)</CtrlSum><InitgPty><Nm>\(name)</Nm></InitgPty></GrpHdr>"
            + "<PmtInf><PmtInfId>\(id)</PmtInfId><PmtMtd>TRF</PmtMtd><NbOfTxs>1</NbOfTxs><CtrlSum>\(amount)</CtrlSum><PmtTpInf><SvcLvl><Cd>SEPA</Cd></SvcLvl>\(speed)</PmtTpInf>"
            + "<ReqdExctnDt>\(day)</ReqdExctnDt><Dbtr><Nm>\(name)</Nm></Dbtr><DbtrAcct><Id><IBAN>\(IBAN.clean(account.iban))</IBAN></Id></DbtrAcct>"
            + "<DbtrAgt><FinInstnId>\(bic)</FinInstnId></DbtrAgt><ChrgBr>SLEV</ChrgBr>"
            + "<CdtTrfTxInf><PmtId><EndToEndId>\(id)</EndToEndId></PmtId><Amt><InstdAmt Ccy=\"EUR\">\(amount)</InstdAmt></Amt>"
            + "<Cdtr><Nm>\(Self.escape(payee))</Nm></Cdtr><CdtrAcct><Id><IBAN>\(iban)</IBAN></Id></CdtrAcct>"
            + (purpose.isEmpty ? "" : "<RmtInf><Ustrd>\(Self.escape(purpose))</Ustrd></RmtInf>")
            + "</CdtTrfTxInf></PmtInf></CstmrCdtTrfInitn></Document>"
        return Data(text.utf8)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension IBAN {
    /// Countries of the European Economic Area, where the IBAN alone is enough, with the length of their numbers.
    private static let lengths = ["AT": 20, "BE": 16, "BG": 22, "HR": 21, "CY": 28, "CZ": 24, "DK": 18, "EE": 20, "FI": 18, "FR": 27, "DE": 22, "GR": 27, "HU": 28, "IS": 26, "IE": 22,
                                  "IT": 27, "LV": 21, "LI": 21, "LT": 20, "LU": 20, "MT": 31, "NL": 18, "NO": 15, "PL": 28, "PT": 25, "RO": 24, "SK": 24, "SI": 19, "ES": 24, "SE": 24]

    /// The check digits fit, so no digit is wrong or swapped.
    public static func isValid(_ text: String) -> Bool {
        let iban = clean(text)
        guard (15...34).contains(iban.count), iban.allSatisfy({ $0.isASCII }), iban.prefix(2).allSatisfy(\.isLetter), iban.dropFirst(2).prefix(2).allSatisfy(\.isNumber),
              lengths[String(iban.prefix(2))].map({ $0 == iban.count }) ?? true else { return false }
        var rest = 0
        for c in iban.dropFirst(4) + iban.prefix(4) {
            guard let value = c.wholeNumberValue ?? c.asciiValue.map({ Int($0) - 55 }) else { return false }
            rest = (rest * (value > 9 ? 100 : 10) + value) % 97
        }
        return rest == 1
    }

    static func length(of country: String) -> Int? { lengths[country] }
    static func isSimple(_ iban: String) -> Bool { lengths[String(iban.prefix(2))] != nil }
}

/// What the payee's bank says about the name.
public struct PayeeCheck: Equatable, Sendable {
    public enum Result: Equatable, Sendable { case match, close, different, unknown }
    public let result: Result
    /// The real name, which banks only tell when the typed one is close.
    public let name: String
    /// What the bank wants the person to read before going on.
    public let text: String
    let id: Data?

    /// nil when the answer is not final yet.
    init?(_ s: Segment) {
        id = s.value(1).data
        let report = s.value(5).data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        func tag(_ name: String) -> String? {
            guard let regex = try? Regex("<(?:[A-Za-z0-9]+:)?\(name)>\\s*([^<]*?)\\s*</", as: (Substring, Substring).self) else { return nil }
            return report.firstMatch(of: regex).map { String($0.output.1) }
        }
        let code = [s.text(6, 4), tag("TxSts") ?? "", tag("GrpSts") ?? ""].first { !$0.isEmpty } ?? ""
        guard id != nil || !code.isEmpty, code != "PDNG" else { return nil }
        result = switch code { case "RCVC": .match; case "RVMC": .close; case "RVNM", "RVCM": .different; default: .unknown }
        name = s.text(6, 2)
        text = BankClient.plain([s.text(7), s.text(6, 5)].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

public struct TransferReceipt: Equatable, Sendable {
    /// Remarks of the bank, like a later booking day.
    public var notes: [String] = []
    /// An instant payment is on the other account.
    public var hasArrived = false
    public init(notes: [String] = []) { self.notes = notes }
}

/// The bank may or may not have carried out the order. Never send it again by itself.
public struct TransferUnclear: LocalizedError, Equatable {
    public let reason: String
    public var errorDescription: String? { reason }
}

/// A clear no, with the reason in words. Nothing was carried out.
public struct TransferRefused: LocalizedError, Equatable {
    public let reason: String
    public var errorDescription: String? { reason }
}

/// The person stopped before the order could count.
public struct TransferStopped: Error, Equatable {}

public struct TransferSteps: Sendable {
    /// Right before the order leaves for the first time. When it throws, nothing is sent.
    var willSend: @Sendable () async throws -> Void
    /// The name does not fit. True sends anyway.
    var confirm: @Sendable (PayeeCheck) async throws -> Bool
    /// The bank found that the name fits.
    var matched: @Sendable () async -> Void

    public init(willSend: @escaping @Sendable () async throws -> Void, confirm: @escaping @Sendable (PayeeCheck) async throws -> Bool, matched: @escaping @Sendable () async -> Void) {
        (self.willSend, self.confirm, self.matched) = (willSend, confirm, matched)
    }
}

extension BankClient {
    /// The only orders beyond reading, and only while `transfer` runs.
    static let paying: Set<String> = ["HKCCS", "HKIPZ", "HKCSE", "HKCDE", "HKVPP", "HKVPA"]

    /// Sends one transfer. Returning means the bank has accepted it.
    /// `TransferUnclear` means nobody knows. Any other error means it was not carried out.
    public func transfer(_ payment: Payment, from account: BankAccount, steps: TransferSteps) async throws -> TransferReceipt {
        let rules = payment.kind.order, payeeCheck = payeeCheck(for: rules.code)
        if let text = offer(for: account).problem(with: payment.kind, at: now()) { throw TransferRefused(reason: text) }
        guard payment.problems.isEmpty, let mode = login.mode, let form = form(payment.kind), let version = version(of: rules.parameter, in: rules.versions) else { throw BankError.unsupported(loc("Überweisungen")) }
        let order = Segment(name: rules.code, version: version, elements: [Wire.groups(address(account, international: true)), [.text(form.name)], [.data(payment.xml(form, from: account, at: now()))]] + payment.kind.extra(version))
        let approval = tan(mode, for: rules.code)
        isPaying = true
        defer { isPaying = false }

        try Task.checkCancellation()
        try await steps.willSend()
        try Task.checkCancellation()
        /// From here on, an error may hide an order that the bank has carried out.
        var mayCount = true, lostAnswer = false
        do {
            var reply = try await exchange([order, approval] + (payeeCheck.map { [$0] } ?? []), mode: mode)
            var rounds = 0
            while payeeCheck != nil, Self.wish(reply) == nil, let next = reply.feedback.first(where: { $0.code == 3040 })?.values.first, !next.isEmpty {
                rounds += 1
                guard rounds <= 60 else { throw BankError.timedOut }
                let answer = reply.first("HIVPP")
                try await pause(min(max(Int(answer?.text(8) ?? "") ?? 2, 1), 10))
                var again = payeeCheck!
                again.elements += [answer?.value(3).data.map { [.data($0)] } ?? [], [], [.text(next)]]
                reply = try await exchange([again], mode: mode)
            }
            if let check = reply.first("HIVPP").flatMap(PayeeCheck.init) {
                let isWaiting = Self.wish(reply) != nil
                if check.result == .match || reply.has(3091) || reply.has(25) { await steps.matched() } else {
                    // Without a request for approval, the bank only waits for our answer.
                    mayCount = isWaiting
                    guard try await steps.confirm(check) else { throw TransferStopped() }
                    mayCount = true
                }
                if !isWaiting, !reply.has(3091), let id = check.id {
                    // The bank wants the same order again, now with the number of the check. Unless it says that it is done.
                    guard !reply.codes(for: 3).contains(20) else { throw TransferUnclear(reason: loc("Die Bank hat den Auftrag nicht eindeutig bestätigt.")) }
                    try Task.checkCancellation()
                    reply = try await exchange([order, Segment(name: "HKVPA", version: 1, elements: [[.data(id)]]), approval], mode: mode)
                }
            }
            if let wish = Self.wish(reply) {
                let id = Wire.escape(wish.text(3)), shown = challenge(wish, mode)
                if !mode.isDecoupled {
                    // Without the TAN the order does not count.
                    mayCount = false
                    let code = try await ask.approve(shown)
                    try Task.checkCancellation()
                    mayCount = true
                    reply = try await exchange([Segment("HKTAN", mode.version, ["2", "", "", "", id, "N"])], mode: mode, tan: code)
                } else {
                    _ = try await ask.approve(shown)
                    if mode.polls { try await pause(max(1, mode.firstWait)) }
                    let began = ContinuousClock.now
                    var checks = 0, failures = 0
                    while true {
                        guard began.duration(to: .now) < .seconds(300), mode.maximumChecks == 0 || checks < mode.maximumChecks else { throw BankError.timedOut }
                        checks += 1
                        do {
                            // Only a question about the order, so asking twice does no harm.
                            reply = try await exchange([Segment("HKTAN", mode.version, ["S", "", "", "", id, "N"])], mode: mode)
                            if !reply.has(3956) { break }
                        } catch let error as BankError where error.isConnection && failures < 5 {
                            (failures, lostAnswer) = (failures + 1, true)
                            try await pause(3)
                            continue
                        }
                        if mode.polls { try await pause(max(1, mode.nextWait)) } else { _ = try await ask.approve(shown) }
                    }
                }
            }
            guard !reply.codes(for: nil).isDisjoint(with: [10, 20]) else { throw TransferUnclear(reason: loc("Die Bank hat den Auftrag nicht eindeutig bestätigt.")) }
            var receipt = TransferReceipt()
            if payment.kind == .instant {
                // Accepted is not arrived: the bank tells the state of an instant payment in the same answer.
                switch reply.first("HIIPZ")?.text(3) ?? "" {
                case "2", "6", "8", "9": throw TransferRefused(reason: loc("Die Echtzeitüberweisung wurde abgelehnt. Es wurde nichts überwiesen."))
                case "4", "7": receipt.hasArrived = true
                default: receipt.notes.append(loc("Die Bank bearbeitet den Auftrag noch. Ob das Geld angekommen ist, siehst du beim nächsten Abruf."))
                }
            }
            let usual: Set<Int> = [3040, 3076, 3920, 3955, 3956]
            receipt.notes += reply.feedback.filter { (3000...3999).contains($0.code) && !usual.contains($0.code) && !(3090...3094).contains($0.code) }.map(\.text).filter { !$0.isEmpty }
            return receipt
        } catch {
            guard mayCount, !(error is TransferUnclear), !(error is TransferRefused) else { throw error }
            // A clear no. After a lost answer even that may only mean "I am done with this order".
            if !lostAnswer, let bank = error as? BankError, bank.isClearNo { throw error }
            throw TransferUnclear(reason: error is CancellationError ? loc("Du hast abgebrochen, als der Auftrag schon bei der Bank war.") : error is TransferStopped ? loc("Du hast abgebrochen, der Auftrag wartet bei der Bank aber noch auf eine Freigabe.") : error.localizedDescription)
        }
    }

    /// Asks the bank to compare name and IBAN, where it wants that for transfers.
    private func payeeCheck(for code: String) -> Segment? {
        guard let rules = parameters.first(where: { $0.name == "HIVPPS" && $0.version == 1 })?.group(4).map(\.text), rules.dropFirst(6).contains(code) else { return nil }
        return Segment(name: "HKVPP", version: 1, elements: [rules[5].split(separator: ";").map { .text(String($0)) }])
    }

    /// The bank wants an approval for the order.
    private static func wish(_ reply: BankReply) -> Segment? {
        guard !reply.has(3076), let wish = reply.first("HITAN"), !wish.text(3).isEmpty, wish.text(3) != "noref" else { return nil }
        return wish
    }
}

extension BankReply {
    /// What the bank says about one segment of the request, or about all of them. Not about the message as a whole.
    func codes(for segment: Int?) -> Set<Int> {
        Set(segments.filter { $0.name == "HIRMS" && (segment == nil || $0.reference == segment) }.flatMap(\.elements).compactMap { $0.first.flatMap { Int($0.text) } })
    }
}

extension BankError {
    var isConnection: Bool { switch self { case .offline, .status: true; default: false } }
    /// The bank refused the order itself. 9800 only says that the conversation is over.
    var isClearNo: Bool {
        guard case .rejected(let reasons) = self else { return false }
        return reasons.contains { ![9050, 9800].contains($0.code) }
    }
}

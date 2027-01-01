import FinanzVaultKit
import SwiftData
import SwiftUI

/// What happened to a transfer. Kept in the keychain of this device, like the
/// access itself: it must survive a crash, so nothing is paid twice.
struct PaymentEntry: Codable, Identifiable, Equatable {
    /// `sending` is written before the order leaves. Found later, it means the same as `unclear`.
    enum State: String, Codable { case sending, sent, unclear, refused }
    let payment: Payment
    let from: String, date: Date
    var state: State
    /// When its record went to Paperless.
    var filed: Date?
    var id: String { payment.id }
}

enum PaymentLog {
    static var entries: [PaymentEntry] { BankSafe.payments }

    /// Fails when the keychain does not keep the entry. Then nothing may be sent.
    static func begin(_ payment: Payment, from: String) throws {
        let new = PaymentEntry(payment: payment, from: from, date: .now, state: .sending)
        BankSafe.payments = Array(([new] + entries).prefix(200))
        guard entries.first?.id == new.id else { throw Problem.keychain }
    }

    static func set(_ id: String, _ state: PaymentEntry.State) {
        var list = entries
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].state = state
        BankSafe.payments = list
    }

    static func setFiled(_ id: String) {
        var list = entries
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].filed = .now
        BankSafe.payments = list
    }

    static var unclear: [PaymentEntry] { entries.filter { $0.state == .unclear || $0.state == .sending } }

    /// The same amount to the same account, of which nobody knows the end, or from the last days.
    static func twin(of payment: Payment) -> PaymentEntry? {
        entries.first { e in
            e.payment.isTwin(of: payment)
                && (e.state == .unclear || e.state == .sending || e.state == .sent && e.date > Date.now.addingTimeInterval(-3 * 86_400))
        }
    }

    /// The access is removed: only keep what protects from paying twice.
    static func tidy() {
        BankSafe.drop("planned")
        BankSafe.payments = entries.filter { $0.state == .unclear || $0.state == .sending || $0.date > Date.now.addingTimeInterval(-7 * 86_400) }
    }

    /// Everyone who got money before, the latest first.
    static var payees: [Payment] {
        var seen: Set<String> = []
        return entries.filter { $0.state == .sent }.map(\.payment).filter { seen.insert($0.iban).inserted }
    }

    enum Problem: LocalizedError {
        case keychain, account, notKept
        var errorDescription: String? {
            switch self {
            case .keychain: loc("Der Schlüsselbund speichert gerade nichts. Ohne Vermerk sendet FinanzVault keine Überweisung, damit nichts doppelt geht.")
            case .notKept: loc("Der Schlüsselbund hat das nicht gespeichert. Versuche es noch einmal.")
            case .account: loc("Die Bank nennt dieses Konto nicht mehr. Rufe zuerst die Kontoumsätze ab.")
            }
        }
    }
}

/// One transfer, from the form to the answer of the bank.
@Observable
final class PaymentRun {
    enum Step {
        case form, review(Payment), working(String)
        case mode([TanMode]), medium([String]), approve(BankChallenge), payee(PayeeCheck)
        case done(TransferReceipt), unclear(String), refused(String)
    }

    static weak var current: PaymentRun?

    struct Draft {
        enum Action: String, CaseIterable, Identifiable {
            case transfer = "Überweisung", instant = "Echtzeitüberweisung", standing = "Dauerauftrag"
            var id: String { rawValue }
        }
        var from = "", payee = "", iban = "", amount = "", purpose = ""
        var action = Action.transfer
        /// A normal transfer on a later day.
        var isLater = false
        var date = Day.calendar.date(byAdding: .day, value: 1, to: Day.calendar.startOfDay(for: .now)) ?? .now
        var rhythm = StandingOrder.Rhythm.monthly
        var ends = false, last = Day.calendar.date(byAdding: .year, value: 1, to: Day.calendar.startOfDay(for: .now)) ?? .now

        var kind: PaymentKind {
            switch action {
            case .transfer: isLater ? .on(date) : .now
            case .instant: .instant
            case .standing: .standing(StandingOrder(first: date, rhythm: rhythm, last: ends ? last : nil))
            }
        }
        var payment: Payment { Payment(payee: payee, iban: iban, cents: Money.parse(amount) ?? 0, purpose: purpose, kind: kind) }
    }
    var draft = Draft()

    var step = Step.form
    /// The entry in the outbox this one came from.
    @ObservationIgnored var outbox: UUID?
    var problem: String?
    private(set) var payment: Payment?
    /// The name fits the IBAN.
    private(set) var isMatch = false
    /// The order may be on its way. Stopping no longer means that nothing happens.
    private(set) var isSending = false
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var access: BankAccess
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<String, any Error>?

    init(model: AppModel) {
        self.model = model
        access = BankSafe.access ?? BankAccess()
        // Left over from a crash or from quitting in the middle.
        for entry in PaymentLog.entries where entry.state == .sending { PaymentLog.set(entry.id, .unclear) }
        Self.current = self
    }

    var isBusy: Bool { task != nil }
    var isReady: Bool { access.login.isComplete }
    var login: BankLogin { access.login }

    /// Everything, as long as the bank was never asked.
    var offer: PaymentOffer { access.offers?[draft.from] ?? .unknown }
    var approval: String { [access.login.mode?.name, access.login.medium].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

    /// The accounts that the bank knows and the person fetches.
    func sources(_ accounts: [Account]) -> [(iban: String, account: Account)] {
        accounts.compactMap { account in
            access.links.first { $0.value.account == account.uid && IBAN.isValid($0.key) }.map { ($0.key, account) }
        }
    }

    /// The account that is open, when money can go out of it, else the first one.
    func source(_ accounts: [Account], open: UUID?) -> String {
        let all = sources(accounts)
        return (all.first { $0.account.uid == open } ?? all.first)?.iban ?? ""
    }

    func start(_ payment: Payment, from iban: String, pin: String) {
        guard task == nil, payment.problems.isEmpty else { return }
        (self.payment, problem, isMatch, isSending) = (payment, nil, false, false)
        step = .working(loc("Verbindung zur Bank …"))
        // Holds on to itself: the end is noted even when the window is gone.
        task = Task {
            await run(payment, iban, pin)
            (task, isSending) = (nil, false)
        }
    }

    func cancel() {
        task?.cancel()
        reply(nil)
    }

    func reply(_ text: String?) {
        let waiting = answer
        answer = nil
        if let text { waiting?.resume(returning: text) } else { waiting?.resume(throwing: CancellationError()) }
    }

    private func question(_ step: Step) async throws -> String {
        try Task.checkCancellation()
        self.step = step
        defer { self.step = .working(loc("Die Bank arbeitet …")) }
        return try await withCheckedThrowingContinuation { answer = $0 }
    }

    private func run(_ payment: Payment, _ iban: String, _ pin: String) async {
        let questions = BankQuestions(
            mode: { [self] modes in
                let text = try await question(.mode(modes))
                guard let mode = modes.first(where: { "\($0.id)" == text }) else { throw CancellationError() }
                return mode
            },
            medium: { [self] in try await question(.medium($0)) },
            approve: { [self] in try await approve($0) })
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let client = BankClient(login: access.login, pin: pin, version: version, questions: questions, send: BankLine.send)
        let steps = TransferSteps(
            willSend: { [self] in try await begin(payment, iban) },
            confirm: { [self] in try await question(.payee($0)) == "yes" },
            matched: { [self] in await MainActor.run { isMatch = true } })
        do {
            let accounts = try await client.open()
            access.login = await client.login
            access.offers = await BankAccess.offers(accounts, client)
            BankSafe.access = access
            guard let account = accounts.first(where: { $0.iban == iban }) else { throw PaymentLog.Problem.account }
            step = .working(loc("Der Auftrag geht an die Bank …"))
            let receipt = try await client.transfer(payment, from: account, steps: steps)
            PaymentLog.set(payment.id, .sent)
            step = .done(receipt)
            if payment.kind == .now || payment.kind == .instant { announce(payment, iban) }
            if let order = PlannedOrder(payment, from: iban), model?.phase == .unlocked { model?.desk.add(order) }
            leaveOutbox()
        } catch let error as TransferUnclear {
            PaymentLog.set(payment.id, .unclear)
            step = .unclear(error.reason)
            // Not a second time from there. The page shows it as unclear instead.
            leaveOutbox()
        } catch {
            PaymentLog.set(payment.id, .refused)
            if (error as? BankError)?.concernsAccess == true { BankSafe.pin = nil }
            if error is CancellationError || error is TransferStopped { step = .review(payment) } else {
                problem = error.localizedDescription
                step = .refused(error.localizedDescription)
            }
        }
        // In a task of its own, because a stopped one sends nothing more.
        Task { await client.close() }
    }

    private func leaveOutbox() {
        guard let model, model.phase == .unlocked else { return }
        if let outbox { try? model.desk.remove(outbox: outbox) }
        model.desk.load()
    }

    private func begin(_ payment: Payment, _ iban: String) throws {
        guard model?.phase == .unlocked else { throw CancellationError() }
        try PaymentLog.begin(payment, from: iban)
        isSending = true
    }

    private func approve(_ challenge: BankChallenge) async throws -> String {
        // The client asks the bank by itself, so only show what to do.
        if challenge.isDecoupled, !challenge.needsClick { step = .approve(challenge); return "" }
        return try await question(.approve(challenge))
    }

    /// Shown as pending until the next fetch brings what the bank says.
    private func announce(_ payment: Payment, _ iban: String) {
        guard let model, model.phase == .unlocked, let id = access.links[iban]?.account, model.fetch(Account.self).contains(where: { $0.uid == id }) else { return }
        model.context.insert(Pending(ImportedBooking(date: .now, payee: payment.payee, purpose: payment.purpose, cents: -payment.cents), account: id, fetched: .now))
        model.save()
    }
}

extension AppModel {
    func pay() { if sheet == nil { sheet = .payment } }

    /// Money can go out of a bank account, but not out of a card, a purse, or points.
    var canPayHere: Bool {
        guard let id = accountID else { return true }
        guard let account = fetch(Account.self).first(where: { $0.uid == id }) else { return false }
        return [AccountKind.giro.rawValue, AccountKind.savings.rawValue].contains(account.kind) && openWebAccount == nil
    }
}

struct PayButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.pay() } label: { Label("Überweisen", systemImage: BankSymbol.pay).toolLabel() }
            .help("Geld überweisen (⌥⌘U)")
    }
}

/// Makes the run once, because that reads the keychain.
struct PaymentWindow: View {
    @Environment(AppModel.self) private var model
    @State private var run: PaymentRun?
    var body: some View {
        if let run { PaymentSheet(run: run) } else { Color.clear.sheetWidth(480).frame(minHeight: 200).onAppear {
            let new = PaymentRun(model: model)
            if let next = model.nextPayment { (new.draft, new.outbox, model.nextPayment) = (next.draft, next.outbox, nil) }
            run = new
        } }
    }
}

/// A round check, a round X, or a round exclamation mark for "nobody knows".
struct ResultMark: View {
    let symbol: String, color: Color
    @State private var isThere = false
    static let good = ResultMark(symbol: "checkmark.circle.fill", color: Tone.incomeBar)
    static let bad = ResultMark(symbol: "xmark.circle.fill", color: Tone.expenseBar)
    static let unsure = ResultMark(symbol: "exclamationmark.circle.fill", color: Tone.unsure)

    init(symbol: String, color: Color) { (self.symbol, self.color) = (symbol, color) }

    var body: some View {
        Image(systemName: symbol).resizable().scaledToFit().frame(width: 64, height: 64)
            .symbolRenderingMode(.palette).foregroundStyle(.white, color)
            .symbolEffect(.bounce, value: isThere)
            .onAppear { isThere = true }
            // The title below says it.
            .accessibilityHidden(true)
    }
}

struct PaymentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Bindable var run: PaymentRun
    @State private var pin = BankSafe.pin ?? ""
    @State private var typed = ""
    /// The person knows about the earlier transfer and wants this one, too.
    @State private var isSecondOne = false
    @State private var unclear = PaymentLog.unclear
    @State private var payees = PaymentLog.payees
    @State private var scan = SlipScan()

    var body: some View {
        page
        .noInitialFocus()
        .interactiveDismissDisabled()
        .onAppear { if run.draft.from.isEmpty { run.draft.from = run.source(accounts, open: model.accountID) }; fit() }
        .onChange(of: run.draft.from, fit)
        .onChange(of: run.draft.action, fit)
        .onDisappear { run.cancel() }
        // A refused PIN must not go out again with the next click: three wrong ones lock the access.
        .onChange(of: run.problem) { if run.problem != nil, BankSafe.pin == nil { pin = "" } }
    }

    private var isForm: Bool { if case .form = run.step { isUsable } else { false } }

    #if os(iOS)
    private var page: some View {
        BankPage(title: isForm ? loc(key: run.draft.action.rawValue) : mark == nil ? title : "") {
            if let mark {
                Section {
                    VStack(spacing: Space.md) { mark; Text(title).font(.app(.title2).weight(.semibold)) }
                        .frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
            if isForm {
                if !unclear.isEmpty { open }
                Section { SlipButtons(scan: scan, run: run) }
                form
            } else { content }
        } buttons: { buttons }
    }

    /// The same fields as on the Mac, in the groups of a phone.
    @ViewBuilder private var form: some View {
        Section {
            Picker(loc("Von"), selection: $run.draft.from) {
                ForEach(run.sources(accounts), id: \.iban) { source in Text("\(source.account.name), \(Money.format(model.ledger.balance(of: source.account)))").tag(source.iban) }
            }
            Picker(loc("Aktion"), selection: $run.draft.action) { ForEach(actions) { Text(loc(key: $0.rawValue)).tag($0) } }
        } footer: { if run.draft.action == .instant { note(loc("Kommt in Sekunden an und lässt sich nicht zurückholen.")) } }
        Section {
            HStack(spacing: Space.sm) {
                Field(loc("Empfänger"), text: $run.draft.payee, prompt: Text("Name"))
                star
                known
            }
            Field("IBAN", text: $run.draft.iban, prompt: Text("DE…")).monospacedDigit()
            if let problem = ibanProblem { warning(problem) } else if let name = bankName { note(name) }
            Field(loc("Betrag in €"), text: $run.draft.amount, prompt: Text("0,00")).monospacedDigit()
            if !run.draft.amount.isEmpty, run.draft.payment.problems.contains(.amount) { warning(loc("Das ist kein Betrag.")) }
            TextField(loc("Verwendungszweck"), text: $run.draft.purpose, prompt: Text(loc("Verwendungszweck, freiwillig")), axis: .vertical).lineLimit(2...4)
        }
        Section {
            timing
            if let problem = run.offer.problem(with: run.draft.kind, at: .now) { warning(problem) }
            if !run.approval.isEmpty { LabeledContent(loc("Bestätigen mit")) { Text(run.approval) } }
        }
    }
    #else
    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .form = run.step, isUsable {
                Text(loc(key: run.draft.action.rawValue)).font(.app(.headline)).frame(maxWidth: .infinity).padding(.top, Space.margin)
                if !unclear.isEmpty { Form { open }.formStyle(.grouped).fitsContent(max: 200) }
                SlipButtons(scan: scan, run: run).padding([.top, .horizontal], Space.margin)
                form.padding(Space.margin)
                Divider().padding(.bottom, Space.margin)
            } else {
                if let mark {
                    VStack(spacing: Space.md) { mark; Text(title).font(.app(.title2).weight(.semibold)) }
                        .frame(maxWidth: .infinity).padding(.top, Space.xl)
                } else { Text(title).font(.app(.title2).weight(.semibold)).padding([.top, .horizontal], Space.margin) }
                Form { content }.formStyle(.grouped).fitsContent(max: 560)
            }
            HStack { buttons }.padding([.bottom, .horizontal], Space.margin)
        }
        .frame(width: Space.text(480))
    }
    #endif

    private var title: String {
        switch run.step {
        case .form, .working: loc("Überweisen")
        case .review(let payment): isStanding(payment) ? loc("Dauerauftrag prüfen") : loc("Überweisung prüfen")
        case .mode, .medium: loc("Freigabe wählen")
        case .approve: loc("Freigabe nötig")
        case .payee(let check): check.result == .unknown ? loc("Name nicht geprüft") : loc("Name passt nicht")
        case .done(let receipt): receipt.hasArrived ? loc("Geld ist angekommen") : run.payment.map(isStanding) == true ? loc("Dauerauftrag angelegt") : loc("Überweisung angenommen")
        case .unclear: loc("Ausgang unklar")
        case .refused: run.payment.map(isStanding) == true ? loc("Dauerauftrag nicht angelegt") : loc("Nicht überwiesen")
        }
    }

    /// The big sign on top once the bank has answered.
    private var mark: ResultMark? {
        switch run.step {
        case .done: .good
        case .refused: .bad
        case .unclear: .unsure
        default: nil
        }
    }

    @ViewBuilder private var content: some View {
        switch run.step {
        case .form: missing
        case .review(let payment): review(payment)
        case .working(let text): Section { HStack(spacing: Space.md) { ProgressView().controlSize(.small); Text(text) } }
        case .mode(let modes): Section { ForEach(modes) { mode in Button(mode.name) { run.reply("\(mode.id)") } } }
        case .medium(let names): Section { ForEach(names, id: \.self) { name in Button(name) { run.reply(name) } } } footer: { note(loc("Auf welchem Gerät gibst du frei?")) }
        case .approve(let challenge):
            if run.isSending, let payment = run.payment {
                Section {
                    summary(payment)
                    if run.isMatch { Label("Name und IBAN passen zusammen", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                } footer: { note(loc("Vergleiche Betrag und IBAN mit der Anzeige in der App deiner Bank.")) }
            }
            ApprovalSection(challenge: challenge, typed: $typed, hint: run.isSending ? loc("Gib die Überweisung in der App deiner Bank frei. \(ApprovalSection.back)") : loc("Zuerst gibst du die Anmeldung frei, danach die Überweisung. \(ApprovalSection.back)"))
        case .payee(let check): payee(check)
        case .done(let receipt): done(receipt)
        case .refused(let reason):
            Section { Text(reason).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) } footer: { note(loc("Es ist kein Geld geflossen.")) }
            if let payment = run.payment { Section { summary(payment) } }
        case .unclear(let reason):
            if let payment = run.payment { Section { summary(payment) } }
            Section {
                warning(reason)
                Text("Die Überweisung kann ausgeführt sein oder nicht. Sieh im Online-Banking nach, bevor du sie noch einmal sendest. Wartet in der App deiner Bank noch eine Freigabe, lehne sie dort ab.")
                    .fixedSize(horizontal: false, vertical: true)
            } footer: { note(loc("FinanzVault merkt sich das und zeigt es beim nächsten Überweisen.")) }
        }
    }

    private func note(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func warning(_ text: String) -> some View { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true) }

    // MARK: Form

    private var isUsable: Bool { run.isReady && !run.sources(accounts).isEmpty }

    @ViewBuilder private var missing: some View {
        Section {
            Text(run.isReady ? "Rufe zuerst einmal die Kontoumsätze ab, damit FinanzVault dein Konto bei der Bank kennt." : "Zum Überweisen braucht FinanzVault deinen Bankzugang.")
                .fixedSize(horizontal: false, vertical: true)
            Button(run.isReady ? "Kontoumsätze abrufen …" : "Bankzugang einrichten …") { model.sheet = .bank }
        }
    }

    /// Only what the bank offers for this account.
    private var actions: [PaymentRun.Draft.Action] {
        let offer = run.offer
        return PaymentRun.Draft.Action.allCases.filter { switch $0 { case .transfer: offer.now || offer.dated != nil; case .instant: offer.instant; case .standing: offer.standing != nil } }
    }

    /// Another account or action may allow less.
    private func fit() {
        let offer = run.offer
        if !actions.contains(run.draft.action), let first = actions.first { run.draft.action = first }
        if offer.dated == nil { run.draft.isLater = false } else if !offer.now, run.draft.action == .transfer { run.draft.isLater = true }
        if !offer.rhythms.contains(run.draft.rhythm), let first = offer.rhythms.first { run.draft.rhythm = first }
        if let days { run.draft.date = min(max(run.draft.date, days.lowerBound), days.upperBound) }
    }

    private var days: ClosedRange<Date>? {
        (run.draft.action == .standing ? run.offer.standing : run.offer.dated).map { PaymentOffer.range($0, at: .now) }
    }

    #if os(macOS)
    /// Labels on the left, like the transfer slips people know. The person asked for this look.
    private var form: some View {
        Form {
            Picker("Von", selection: $run.draft.from) {
                ForEach(run.sources(accounts), id: \.iban) { source in Text("\(source.account.name), \(Money.format(model.ledger.balance(of: source.account)))").tag(source.iban) }
            }
            .buttonSizing(.flexible)
            Picker("Aktion", selection: $run.draft.action) { ForEach(actions) { Text(loc(key: $0.rawValue)).tag($0) } }.buttonSizing(.flexible)
            if run.draft.action == .instant { note(loc("Kommt in Sekunden an und lässt sich nicht zurückholen.")) }
            Spacer().frame(height: Space.sm)
            LabeledContent("Empfänger") {
                HStack(spacing: Space.sm) {
                    TextField("Empfänger", text: $run.draft.payee, prompt: Text("Name wie auf der Rechnung")).labelsHidden()
                    star
                    known
                }
            }
            TextField("IBAN", text: $run.draft.iban, prompt: Text("DE…")).monospacedDigit()
            if let problem = ibanProblem { warning(problem) } else if let name = bankName { note(name) }
            LabeledContent("Betrag") {
                HStack(spacing: Space.sm) {
                    TextField("Betrag in Euro", text: $run.draft.amount, prompt: Text("0,00")).labelsHidden()
                        .font(.app(.title2)).multilineTextAlignment(.trailing).monospacedDigit().frame(width: Space.text(140))
                    Text("€").font(.app(.title2)).foregroundStyle(.secondary)
                }
            }
            if !run.draft.amount.isEmpty, run.draft.payment.problems.contains(.amount) { warning(loc("Das ist kein Betrag.")) }
            TextField("Verwendungszweck", text: $run.draft.purpose, prompt: Text("Freiwillig, höchstens 140 Zeichen"), axis: .vertical).lineLimit(3, reservesSpace: true)
            Spacer().frame(height: Space.sm)
            timing
            if let problem = run.offer.problem(with: run.draft.kind, at: .now) { warning(problem) }
            if !run.approval.isEmpty {
                Spacer().frame(height: Space.sm)
                LabeledContent("Bestätigen mit") { Text(run.approval) }
            }
        }
        .formStyle(.columns)
        .controlSize(.large)
    }
    #endif

    @ViewBuilder private var timing: some View {
        switch run.draft.action {
        case .instant: EmptyView()
        case .transfer:
            if run.offer.dated != nil {
                Picker("Ausführung", selection: $run.draft.isLater) {
                    if run.offer.now { Text("Sofort").tag(false) }
                    Text("Termin").tag(true)
                }
                .twoChoices()
                if run.draft.isLater, let days { DatePicker("Am", selection: $run.draft.date, in: days, displayedComponents: .date) }
            }
        case .standing:
            if let days { DatePicker("Zum ersten Mal", selection: $run.draft.date, in: days, displayedComponents: .date) }
            Picker("Wiederholen", selection: $run.draft.rhythm) { ForEach(run.offer.rhythms, id: \.self) { Text($0.title).tag($0) } }.buttonSizing(.flexible)
            Picker("Endet", selection: $run.draft.ends) { Text("Nie").tag(false); Text("Am").tag(true) }.twoChoices()
            if run.draft.ends { DatePicker("Zum letzten Mal", selection: $run.draft.last, in: run.draft.date..., displayedComponents: .date) }
            note(loc("Deine Bank führt ihn aus, auch wenn FinanzVault nicht läuft. Ändern oder löschen kannst du ihn im Online-Banking."))
        }
    }

    /// The person's own words and account stay where the template says nothing.
    private func fill(_ t: PaymentTemplate) {
        (run.draft.payee, run.draft.iban) = (t.payee, IBAN.format(t.iban))
        if !t.purpose.isEmpty { run.draft.purpose = t.purpose }
        if let cents = t.cents { run.draft.amount = Money.plain(cents) }
    }

    private var isComplete: Bool {
        run.draft.payment.problems.isEmpty && isUsable && run.offer.problem(with: run.draft.kind, at: .now) == nil && !run.draft.from.isEmpty && IBAN.clean(run.draft.iban) != run.draft.from
    }

    /// For later: into the outbox, or as a template.
    private var later: some View {
        Menu("Sichern", systemImage: "tray.and.arrow.down") {
            Button(run.outbox == nil ? "In den Ausgangskorb legen" : "Im Ausgangskorb sichern") {
                model.attempt { try model.desk.save(OutboxItem(id: run.outbox ?? UUID(), payment: run.draft.payment, from: run.draft.from)) }
                dismiss()
            }
            .disabled(!isComplete)
            Button("Als Vorlage sichern") {
                model.attempt { try model.desk.save(PaymentTemplate(payee: run.draft.payee.trimmingCharacters(in: .whitespaces), iban: IBAN.clean(run.draft.iban), purpose: run.draft.purpose, cents: Money.parse(run.draft.amount))) }
            }
            .disabled(run.draft.payee.isEmpty || !IBAN.isValid(run.draft.iban))
        }
        #if os(iOS)
        .labelStyle(.iconOnly)
        #endif
        .fixedSize().help("In den Ausgangskorb legen oder als Vorlage sichern")
    }

    /// Saves name and IBAN for the next time, or takes them out again.
    private var star: some View {
        let saved = model.desk.savedPayee(run.draft.iban)
        return Button(saved == nil ? "Empfänger speichern" : "Empfänger ist gespeichert", systemImage: saved == nil ? "star" : "star.fill") {
            model.attempt { if let saved { try model.desk.remove(template: saved.id) } else { try model.desk.savePayee(run.draft.payee, run.draft.iban) } }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless).fixedSize()
        .disabled(saved == nil && (run.draft.payee.trimmingCharacters(in: .whitespaces).isEmpty || !IBAN.isValid(run.draft.iban)))
        .help(saved == nil ? "Empfänger speichern" : "Gespeichert. Ein Klick nimmt ihn wieder heraus")
    }

    @ViewBuilder private var known: some View {
        let others = accounts.filter { IBAN.isValid($0.iban) && IBAN.clean($0.iban) != run.draft.from }
        let saved = model.desk.payees, templates = model.desk.templates.filter { !$0.isPayee }, payees = payees.filter { p in !saved.contains { $0.iban == IBAN.clean(p.iban) } }
        if !payees.isEmpty || !others.isEmpty || !templates.isEmpty || !saved.isEmpty {
            Menu("Empfänger wählen", systemImage: "person.2") {
                if !saved.isEmpty { Section("Gespeichert") { ForEach(saved) { t in Button("\(t.payee), \(IBAN.format(t.iban))") { fill(t) } } } }
                if !templates.isEmpty { Section("Vorlagen") { ForEach(templates) { t in Button(t.payee) { fill(t) } } } }
                if !payees.isEmpty { Section("Zuletzt") { ForEach(payees.prefix(15), id: \.iban) { p in Button("\(p.payee), \(IBAN.format(p.iban))") { (run.draft.payee, run.draft.iban) = (p.payee, IBAN.format(p.iban)) } } } }
                if !others.isEmpty { Section("Eigene Konten") { ForEach(others) { a in Button(a.name) { run.draft.iban = IBAN.format(a.iban) } } } }
            }
            .labelStyle(.iconOnly).fixedSize().help("Bekannten Empfänger wählen")
        }
    }

    /// Transfers without a known end. Only the person can find out.
    private var open: some View {
        Section("Bitte klären") {
            ForEach(unclear) { entry in
                LabeledContent {
                    Menu("Klären") {
                        Button("Wurde ausgeführt") { settle(entry, .sent) }
                        Button("Wurde nicht ausgeführt") { settle(entry, .refused) }
                    }
                    .fixedSize()
                } label: {
                    Text("\(Money.format(entry.payment.cents)) an \(entry.payment.payee)")
                    Text("Vom \(Day.text(entry.date)). Sieh im Online-Banking nach.")
                }
            }
        }
    }

    private func settle(_ entry: PaymentEntry, _ state: PaymentEntry.State) {
        PaymentLog.set(entry.id, state)
        model.desk.load()
        (unclear, payees) = (PaymentLog.unclear, PaymentLog.payees)
    }

    private var ibanProblem: String? {
        let iban = IBAN.clean(run.draft.iban)
        // Not while typing: a German number has 22 characters.
        guard iban.count >= (iban.hasPrefix("DE") ? 22 : 15) else { return nil }
        if iban == run.draft.from { return loc("Das ist das Konto, von dem du überweist.") }
        if run.draft.payment.problems.contains(.iban) { return iban.hasPrefix("DE") || iban.count > 20 ? loc("Die IBAN stimmt nicht. Ist eine Ziffer falsch oder vertauscht?") : nil }
        return run.draft.payment.problems.contains(.country) ? loc("In dieses Land kann FinanzVault noch nicht überweisen.") : nil
    }

    private var bankName: String? {
        guard let code = BankList.code(iban: IBAN.clean(run.draft.iban)), IBAN.isValid(run.draft.iban) else { return nil }
        return BankBook.shared.list?.banks.first { $0.code == code }?.name
    }

    // MARK: Check and result

    private func isStanding(_ payment: Payment) -> Bool { if case .standing = payment.kind { true } else { false } }

    @ViewBuilder private func summary(_ payment: Payment) -> some View {
        LabeledContent("Betrag") { Text(Money.format(payment.cents)).font(.app(.title2).weight(.semibold)).monospacedDigit() }
        LabeledContent("An", value: payment.payee)
        LabeledContent("IBAN") { Text(IBAN.format(payment.iban)).monospacedDigit().textSelection(.enabled) }
        if !payment.purpose.isEmpty { LabeledContent("Verwendungszweck", value: payment.purpose) }
        switch payment.kind {
        case .now: EmptyView()
        case .instant: LabeledContent("Ausführung", value: loc("Echtzeit"))
        case .on(let date): LabeledContent("Ausführung", value: loc("Am \(Day.text(date))"))
        case .standing(let order):
            LabeledContent("Wiederholen", value: order.rhythm.title)
            LabeledContent("Zum ersten Mal", value: Day.text(order.first))
            LabeledContent("Endet", value: order.last.map { loc("Am \(Day.text($0))") } ?? loc("Nie"))
        }
    }

    @ViewBuilder private func review(_ payment: Payment) -> some View {
        let source = run.sources(accounts).first { $0.iban == run.draft.from }?.account
        Section {
            summary(payment)
            if let source {
                LabeledContent("Von", value: source.name)
                if payment.kind == .now || payment.kind == .instant, model.ledger.balance(of: source) < payment.cents { warning(loc("Der Betrag ist höher als der Kontostand in FinanzVault.")) }
            }
        } footer: { note(loc("So geht der Text an die Bank. Umlaute und einige Zeichen werden ersetzt, weil nicht jede Bank sie annimmt.")) }
        if let twin = PaymentLog.twin(of: payment) {
            Section {
                warning(twin.state == .sent ? loc("Denselben Betrag hast du am \(Day.text(twin.date)) schon an diese IBAN überwiesen.")
                        : loc("Denselben Betrag an diese IBAN wolltest du am \(Day.text(twin.date)) schon überweisen. Ob es geklappt hat, ist unklar. Sieh zuerst im Online-Banking nach."))
                Toggle("Trotzdem noch einmal überweisen", isOn: $isSecondOne)
            }
        }
        Section {
            SecureField("PIN", text: $pin, prompt: Text("Online-Banking-PIN"))
        } footer: { note(payment.kind == .instant ? loc("Nach deiner Freigabe ist das Geld in Sekunden weg und lässt sich nicht zurückholen.") : loc("Danach gibst du den Auftrag in der App deiner Bank frei.")) }
    }

    @ViewBuilder private func payee(_ check: PayeeCheck) -> some View {
        Section {
            switch check.result {
            case .close: warning(loc("Der Name ist ähnlich, passt aber nicht genau zur IBAN."))
            case .unknown: warning(loc("Die Bank konnte nicht prüfen, ob Name und IBAN zusammenpassen."))
            default: warning(loc("Der Name gehört nicht zu dieser IBAN. Das kann ein Betrugsversuch sein."))
            }
            if let payment = run.payment {
                LabeledContent("Eingegeben", value: payment.payee)
                if !check.name.isEmpty { LabeledContent("Laut Bank", value: check.name) }
                LabeledContent("IBAN") { Text(IBAN.format(payment.iban)).monospacedDigit() }
                LabeledContent("Betrag", value: Money.format(payment.cents))
            }
        }
        Section {
            if !check.text.isEmpty { Text(check.text).fixedSize(horizontal: false, vertical: true) }
            Text("Überweist du trotzdem, kann das Geld bei jemand anderem ankommen, und die Bank haftet dafür nicht.").fixedSize(horizontal: false, vertical: true)
        }
    }

    private var after: String {
        switch run.payment?.kind {
        case .on(let date): loc("Die Bank bucht am \(Day.text(date)). Absagen kannst du vorher im Online-Banking.")
        case .standing: loc("Ändern oder löschen kannst du ihn im Online-Banking.")
        default: loc("Bis zum nächsten Abruf steht die Überweisung unter „Vorgemerkt“.")
        }
    }

    @ViewBuilder private func done(_ receipt: TransferReceipt) -> some View {
        Section {
            if let payment = run.payment { summary(payment) }
            ForEach(receipt.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        } footer: { note(after) }
        if let payment = run.payment, model.desk.savedPayee(payment.iban) == nil {
            // The name as the person typed it, not as it went to the bank.
            Section { Button("Empfänger speichern", systemImage: "star") { model.attempt { try model.desk.savePayee(run.draft.payee.isEmpty ? payment.payee : run.draft.payee, payment.iban) } } }
        }
        if let id = run.payment?.id, let entry = PaymentLog.entries.first(where: { $0.id == id }) { RecordSection(entry: entry) }
    }

    @ViewBuilder private var buttons: some View {
        if case .form = run.step, isUsable { later }
        Spacer()
        switch run.step {
        case .form:
            Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Weiter") { isSecondOne = false; run.step = .review(run.draft.payment) }.mainButton()
                .disabled(!isComplete)
        case .review(let payment):
            #if os(macOS)
            Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            #endif
            Button("Zurück") { run.problem = nil; run.step = .form }
            // No default key: sending money needs a click.
            Button(isStanding(payment) ? "Dauerauftrag anlegen" : "Überweisen") { send(payment) }.buttonStyle(.borderedProminent)
                .disabled(pin.isEmpty || PaymentLog.twin(of: payment) != nil && !isSecondOne)
        case .payee:
            Button("Trotzdem überweisen") { run.reply("yes") }
            Button("Nicht überweisen", role: .cancel) { run.reply("no") }.keyboardShortcut(.cancelAction)
        case .refused:
            Button("Schließen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Ändern") { if let payment = run.payment { run.problem = nil; run.step = .review(payment) } }.mainButton()
        case .done, .unclear: Button("Fertig") { dismiss() }.mainButton()
        default:
            // Once the order is out, stopping leads to the page that says so.
            Button("Abbrechen", role: .cancel) { if run.isSending { run.cancel() } else { dismiss() } }.keyboardShortcut(.cancelAction)
            if case .approve(let challenge) = run.step {
                if !challenge.isDecoupled {
                    Button("Bestätigen") { run.reply(typed.trimmingCharacters(in: .whitespaces)); typed = "" }.mainButton().disabled(typed.isEmpty)
                } else if challenge.needsClick { Button("Ich habe freigegeben") { run.reply("") }.mainButton() }
            }
        }
    }

    private func send(_ payment: Payment) {
        // Every try gets a number of its own.
        run.start(Payment(payee: payment.payee, iban: payment.iban, cents: payment.cents, purpose: payment.purpose, kind: payment.kind), from: run.draft.from, pin: pin)
        isSecondOne = false
        if BankSafe.pin == nil { pin = "" }
    }
}

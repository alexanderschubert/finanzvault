import Charts
import FinanzVaultKit
import SwiftData
import SwiftUI

/// All loans, or the one that is open. Nothing opens in a window of its own.
struct LoansPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.loanDraft != nil { LoanPage() } else { LoanList() }
    }
}

private struct LoanList: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Loan.name) private var loans: [Loan]
    @Query private var extras: [LoanExtra]
    @State private var doomed: Loan?
    @Environment(\.isNarrow) private var narrow

    var body: some View {
        let sums = Dictionary(loans.map { ($0.uid, model.sum(of: $0, extras)) }) { a, _ in a }
        let debt = sums.values.reduce(0) { $0 + $1.left }
        Group {
            if loans.isEmpty {
                ContentUnavailableView {
                    Label("Keine Kredite", systemImage: "percent")
                } description: {
                    Text("Lege einen Kredit oder einen Ratenkauf an, zum Beispiel bei PayPal, Klarna oder Amazon. FinanzVault zeigt, was noch offen ist und wann du fertig bist.")
                } actions: {
                    Button("Kredit anlegen") { model.openLoan(nil) }.buttonStyle(.borderedProminent)
                    Button("Kleinkredit anlegen") { model.newSmallLoan() }
                }
            } else {
                let banks = loans.filter { !$0.isSmall }, points = DebtChart.points(banks.map { ($0.terms(extras), sums[$0.uid]?.schedule ?? [], sums[$0.uid]?.left ?? 0) })
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.section) {
                        section(loc("Kredite"), "percent", banks, sums, points, empty: loc("Noch kein Bankkredit.")) { model.openLoan(nil) }
                        section(loc("Kleinkredite und Ratenkäufe"), "cart", loans.filter(\.isSmall), sums, empty: loc("Noch keine Ratenkäufe, zum Beispiel bei PayPal, Klarna oder Amazon.")) { model.newSmallLoan() }
                    }
                    .padding(Space.margin)
                    .gridArea("loans")
                }
            }
        }
        .navigationTitle("Kredite")
        .navigationSubtitle(loans.isEmpty ? "" : "Zusammen \(Money.format(debt)) offen")
        .toolbar {
            ToolbarItem {
                Menu("Hinzufügen", systemImage: "plus") {
                    Button("Neuer Kredit …", systemImage: "percent") { model.openLoan(nil) }
                    Section("Kleinkredit oder Ratenkauf") {
                        ForEach(SmallLoans.providers.prefix(4), id: \.self) { name in Button("\(name) …") { model.newSmallLoan(name) } }
                        Button("Anderer Anbieter …") { model.newSmallLoan() }
                    }
                }
                .help("Kredit oder Ratenkauf anlegen (⌥⌘K)")
            }
        }
        .confirmationDialog("„\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button("Kredit löschen", role: .destructive) { if let doomed { model.deleteLoan(doomed.uid) }; doomed = nil }
        } message: { Text("Die Sondertilgungen dieses Kredits werden mit gelöscht. Umsätze bleiben erhalten.") }
    }

    /// One kind of loans under its own title, with its own sum.
    private func section(_ title: String, _ symbol: String, _ list: [Loan], _ sums: [UUID: LoanSum], _ points: [DebtChart.Point] = [], empty: String, add: @escaping () -> Void) -> some View {
        let open = list.isEmpty ? nil : Text("\(Money.format(list.reduce(0) { $0 + (sums[$1.uid]?.left ?? 0) })) offen").foregroundStyle(.secondary).monospacedDigit()
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(title).font(.app(.title3).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Button("Hinzufügen", systemImage: "plus", action: add).labelStyle(.iconOnly).buttonStyle(.borderless).help("\(title) hinzufügen")
                Spacer(minLength: Space.sm)
                if !narrow { open }
            }
            if narrow { open }
            Divider()
            if points.count > 1 { Card(title: "", name: "debt", area: "loans") { DebtChart(points: points) } }
            if list.isEmpty { Text(empty).foregroundStyle(.secondary) } else {
                // What is paid off moves to the end.
                let sorted = list.filter { sums[$0.uid]?.left != 0 } + list.filter { sums[$0.uid]?.left == 0 }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Space.lg, alignment: .top)], spacing: Space.lg) {
                    ForEach(sorted) { loan in
                        Button { model.openLoan(loan.uid) } label: { if let sum = sums[loan.uid] { card(loan, sum) } }
                            .buttonStyle(.plain)
                            .help("Übersicht öffnen und bearbeiten")
                            .contextMenu {
                                Button("Öffnen und bearbeiten", systemImage: "pencil") { model.openLoan(loan.uid) }
                                Divider()
                                Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = loan }
                            }
                    }
                }
            }
        }
    }

    private func card(_ loan: Loan, _ sum: LoanSum) -> some View {
        let left = sum.left, paid = sum.whole - left, schedule = sum.schedule
        let next = schedule.first { sum.states[$0.number]?.isSettled == false }
        return Card(title: "", name: loan.uid.uuidString, area: "loans") {
            HStack(spacing: Space.md) {
                if let bank = Provider.find(in: loan.lender, loan.name) { BankTile(provider: bank, size: 32) } else { IconTile(symbol: loan.isSmall ? "cart" : "percent", color: Tone.debt) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(loan.name).font(.app(.headline)).lineLimit(1)
                    Text(loan.isSmall && !loan.shop.isEmpty && loan.shop != loan.lender ? [loan.lender, loan.shop].filter { !$0.isEmpty }.joined(separator: " · ") : loan.lender.isEmpty ? " " : loan.lender).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Amount(cents: left, flow: .out).font(.app(.title3).weight(.semibold))
                    Text(loan.isSmall ? "noch offen" : "Restschuld").foregroundStyle(.secondary)
                }
            }
            GeometryReader { proxy in
                Capsule().fill(.quaternary)
                Capsule().fill(Palette.accent.gradient).frame(width: proxy.size.width * Double(paid) / Double(max(1, sum.whole)))
            }
            .frame(height: 8)
            .accessibilityElement()
            .accessibilityLabel("Getilgt")
            .accessibilityValue("\(Money.format(paid)) von \(Money.format(sum.whole))")
            HStack {
                if loan.isSmall {
                    Text("\(schedule.count { sum.states[$0.number]?.isSettled == true }) von \(schedule.count) Raten")
                    Spacer()
                    if let next { Text("\(Money.format(next.amount)) \(sum.states[next.number] == .open ? loc("offen seit") : loc("am")) \(Day.text(next.date))").foregroundStyle(sum.states[next.number] == .open ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)) } else { Text("abbezahlt") }
                } else {
                Text("\(Money.format(loan.installmentCents)) im Monat")
                Spacer()
                if let last = schedule.last { Text(left == 0 ? "abbezahlt" : "bis \(last.date.formatted(.dateTime.month(.wide).year().locale(german)))") }
                }
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .contentShape(.rect)
    }
}

/// What is typed about a loan. It lives in the model, so a look at another
/// page loses nothing.
struct LoanDraft: Equatable {
    struct Fields: Equatable {
        var name = "", lender = "", principal = "", rate = "0", installment = ""
        var first = Date.now
        var reference = "", customer = "", contact = "", note = "", account: UUID?
        // Only for purchases in payments.
        var isSmall = false, count = "3", step = 0, fee = "", shop = "", boughtOn: Date?

        /// The purchase needs no name of its own.
        var title: String { [name, isSmall ? shop : "", isSmall ? lender : ""].map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "" }
    }
    /// Nil for a new loan.
    var id: UUID?
    var fields = Fields()
    private var saved = Fields()

    init() { saved = fields }

    /// A purchase in payments, first due in 30 days.
    init(small provider: String) {
        (fields.isSmall, fields.lender, fields.rate, fields.boughtOn) = (true, provider, "", Day.calendar.startOfDay(for: .now))
        fields.count = SmallLoans.count(provider)
        fields.first = Day.calendar.date(byAdding: .day, value: 30, to: Day.calendar.startOfDay(for: .now))!
        saved = fields
    }

    init(_ loan: Loan) {
        id = loan.uid
        fields.name = loan.name
        fields.lender = loan.lender
        fields.first = loan.first
        fields.principal = Money.plain(loan.principalCents)
        fields.installment = Money.plain(loan.installmentCents)
        (fields.reference, fields.customer, fields.contact, fields.note, fields.account) = (loan.reference, loan.customer, loan.contact, loan.note, loan.accountID)
        if loan.isSmall {
            (fields.isSmall, fields.count, fields.step, fields.shop, fields.boughtOn) = (true, String(loan.count), loan.stepDays, loan.shop, loan.boughtOn)
            fields.fee = loan.feeCents.map(Money.plain) ?? ""
            if loan.installmentCents == 0 { fields.installment = "" }
        }
        fields.rate = loan.isSmall && loan.yearlyRate == 0 ? "" : loan.yearlyRate.formatted(.number.grouping(.never).precision(.fractionLength(0...3)).locale(german))
        saved = fields
    }

    var isDirty: Bool { fields != saved }
    mutating func discard() { fields = saved }

    /// The typed values as terms, nil while something is missing.
    func terms(_ extras: [LoanExtra]) -> LoanTerms? {
        if fields.isSmall {
            func isEmpty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
            let rate = isEmpty(fields.rate) ? 0 : Double(fields.rate.replacingOccurrences(of: ",", with: "."))
            guard let price = Money.parse(fields.principal), price > 0, let count = Int(fields.count.trimmingCharacters(in: .whitespaces)), (1...600).contains(count),
                  let each = isEmpty(fields.installment) ? 0 : Money.parse(fields.installment), each >= 0, let rate, (0...100).contains(rate) else { return nil }
            let fee = isEmpty(fields.fee) ? nil : Money.parse(fields.fee)
            if !isEmpty(fields.fee), (fee ?? -1) < 0 { return nil }
            return LoanTerms(principal: price, yearlyRate: rate, installment: each, first: fields.first, extras: extras.map { .init(date: $0.date, cents: $0.cents) },
                             plan: .init(count: count, stepDays: fields.step, fee: fee))
        }
        guard let p = Money.parse(fields.principal), p > 0, let i = Money.parse(fields.installment), i > 0,
              let r = Double(fields.rate.replacingOccurrences(of: ",", with: ".")), (0...100).contains(r) else { return nil }
        return LoanTerms(principal: p, yearlyRate: r, installment: i, first: fields.first, extras: extras.map { .init(date: $0.date, cents: $0.cents) })
    }

    var isValid: Bool { !fields.title.isEmpty && terms([])?.schedule() != nil }
}

extension AppModel {
    /// Opens a loan on the loans page, or an empty form for a new one.
    func openLoan(_ id: UUID?) {
        if let draft = loanDraft, draft.isDirty, draft.id != id {
            place = .page(.loans)
            let name = draft.fields.title.isEmpty ? loc("dem neuen Kredit") : "„\(draft.fields.title)“"
            message = loc("Sichere oder verwirf zuerst die Änderungen an \(name).")
            return
        }
        // An empty form for a purchase makes room for one for a loan.
        if loanDraft == nil || loanDraft?.id != id || (id == nil && loanDraft?.isDirty == false) {
            if let id {
                guard let loan = fetch(Loan.self).first(where: { $0.uid == id }) else { return }
                loanDraft = LoanDraft(loan)
            } else { loanDraft = LoanDraft() }
        }
        place = .page(.loans)
    }

    /// An empty form for a purchase in payments.
    func newSmallLoan(_ provider: String = "") {
        openLoan(nil)
        // What is typed already stays.
        if let draft = loanDraft, draft.id == nil, !draft.isDirty { loanDraft = LoanDraft(small: provider) }
    }

    func saveLoan() {
        guard let draft = loanDraft, draft.isValid, let terms = draft.terms([]) else { return }
        let loan = fetch(Loan.self).first { $0.uid == draft.id } ?? {
            let new = Loan(name: "", lender: "", principalCents: 0, yearlyRate: 0, installmentCents: 0, first: .now)
            context.insert(new)
            return new
        }()
        let f = draft.fields
        loan.name = f.title
        (loan.reference, loan.customer, loan.contact, loan.note, loan.accountID) = (f.reference, f.customer, f.contact, f.note, f.account)
        loan.isSmall = f.isSmall
        if let plan = terms.plan { (loan.count, loan.stepDays, loan.feeCents, loan.shop, loan.boughtOn) = (plan.count, plan.stepDays, plan.fee, f.shop, f.boughtOn) }
        loan.lender = f.lender.trimmingCharacters(in: .whitespaces)
        loan.principalCents = terms.principal
        loan.yearlyRate = terms.yearlyRate
        loan.installmentCents = terms.installment
        loan.first = draft.fields.first
        save()
        loanDraft = LoanDraft(loan)
    }
}

/// One loan: the numbers, what paying more would change, the extra repayments,
/// and the schedule by year. "Bearbeiten" opens the details in the page, and
/// the numbers follow while typing.
private struct LoanPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var narrow
    @Query(sort: \LoanExtra.date) private var extras: [LoanExtra]
    @Query private var loans: [Loan]
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var width: CGFloat = 900
    @State private var amount = ""
    @State private var date = Date.now
    @State private var leaving = false
    @State private var deleting = false
    @State private var editing = false
    /// Euros on top of every installment, only to try out.
    @State private var more = 50.0
    /// The years that show their months. nil: the one with the next installment.
    @State private var openYears: Set<Int>?
    /// The installment that gets a booking.
    @State private var linking: Installment?

    var body: some View {
        let draft = model.loanDraft ?? LoanDraft()
        let own = draft.id.map { id in extras.filter { $0.loanID == id } } ?? []
        let terms = draft.terms(own), schedule = terms?.schedule(), plain = draft.terms([])?.schedule()
        let loan = loans.first { $0.uid == draft.id }, states = loan.flatMap { loan in schedule.map { model.loanStates(loan, $0) } } ?? [:]
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                head(draft)
                if isEditing(draft) { details(draft, schedule) }
                if let terms, let schedule {
                    overview(draft.fields.isSmall, terms, schedule, plain ?? [], states)
                    let columns = width >= Space.text(840) && draft.id != nil ? 2 : 1
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.lg, alignment: .top), count: columns), spacing: Space.lg) {
                        if draft.fields.isSmall { if !isEditing(draft) { LoanFacts(fields: draft.fields) } } else { calculator(terms, schedule) }
                        if draft.id != nil { repayments(own, isSmall: draft.fields.isSmall) }
                    }
                    if !draft.fields.isSmall, !isEditing(draft), LoanFacts.hasMore(draft.fields) { LoanFacts(fields: draft.fields) }
                    course(schedule, loan, states, isSmall: draft.fields.isSmall).id(draft.id)
                }
            }
            .padding(Space.margin)
            .gridArea("loan")
        }
        // Pictures of the schedule start at the end of the page.
        .defaultScrollAnchor(ProcessInfo.processInfo.environment["APP_PAGE"] ?? "" == "loanplan" || ProcessInfo.processInfo.environment["APP_PAGE"] == "smallplan" ? .bottom : nil)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            guard ProcessInfo.processInfo.environment["APP_PAGE"] == "loanlink", let id = model.loanDraft?.id, let loan = loans.first(where: { $0.uid == id }) else { return }
            linking = loan.terms(extras).schedule()?.first { $0.number == 8 }
        }
        .sheet(item: $linking) { row in if let loan { LoanBookingSheet(loan: loan, row: row, states: states).environment(model).themed() } }
        .onChange(of: draft.id) { (editing, openYears) = (false, nil) }
        .navigationTitle(draft.id == nil ? (draft.fields.isSmall ? loc("Neuer Kleinkredit") : loc("Neuer Kredit")) : draft.fields.title)
        .navigationSubtitle(draft.isDirty ? "Noch nicht gesichert" : "")
        #if os(iOS)
        .navigationBarBackButtonHidden()
        #endif
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Alle Kredite", systemImage: "chevron.left", action: leave).help("Zurück zu allen Krediten")
            }
        }
        .confirmationDialog("Änderungen sichern?", isPresented: $leaving, titleVisibility: .visible) {
            if draft.isValid { Button("Sichern") { model.saveLoan(); model.loanDraft = nil } }
            Button("Verwerfen", role: .destructive) { model.loanDraft = nil }
        } message: {
            if !draft.isValid { Text("Zum Sichern fehlen noch Angaben.") }
        }
        .confirmationDialog("„\(draft.fields.name)“ löschen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Kredit löschen", role: .destructive) { if let id = draft.id { model.deleteLoan(id) } }
        } message: { Text("Die Sondertilgungen dieses Kredits werden mit gelöscht. Umsätze bleiben erhalten.") }
    }

    private func isEditing(_ draft: LoanDraft) -> Bool { editing || draft.id == nil || draft.isDirty }

    private func leave() { if model.loanDraft?.isDirty == true { leaving = true } else { model.loanDraft = nil } }

    private func head(_ draft: LoanDraft) -> some View {
        HStack(spacing: Space.md) {
            if let bank = Provider.find(in: draft.fields.lender, draft.fields.name) { BankTile(provider: bank, size: 40) } else { IconTile(symbol: draft.fields.isSmall ? "cart" : "percent", color: Tone.debt) }
            VStack(alignment: .leading, spacing: 0) {
                Text(draft.fields.title.isEmpty ? (draft.fields.isSmall ? loc("Neuer Kleinkredit") : loc("Neuer Kredit")) : draft.fields.title).font(.app(.title).weight(.semibold)).lineLimit(1)
                if let terms = draft.terms([]), let plan = terms.plan {
                    Text([draft.fields.lender, draft.fields.shop == draft.fields.lender ? "" : draft.fields.shop, plan.count == 1 ? loc("1 Zahlung") : loc("\(plan.count) Raten, \(SmallLoans.step(plan.stepDays))")].filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                } else if let terms = draft.terms([]) {
                    Text([draft.fields.lender, terms.yearlyRate > 0 ? loc("\(draft.fields.rate) % Sollzins") : loc("ohne Zinsen"), loc("\(Money.format(terms.installment)) im Monat")]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if draft.id != nil {
                if !isEditing(draft) {
                    Button("Bearbeiten", systemImage: "pencil") { editing = true }
                        .labelStyle(FlexibleLabel(iconOnly: narrow)).help("Kreditdaten ändern")
                }
                Button("Löschen …", systemImage: "trash", role: .destructive) { deleting = true }
                    .labelStyle(.iconOnly).help("Kredit löschen")
            }
        }
    }

    // MARK: Overview

    private func overview(_ isSmall: Bool, _ terms: LoanTerms, _ schedule: [Installment], _ plain: [Installment], _ states: [Int: LoanPayments.State]) -> some View {
        let sum = LoanSum(terms, schedule, states), whole = sum.whole, left = sum.left, paid = max(0, whole - left), so = sum.progress
        let interest = schedule.reduce(0) { $0 + $1.interest }, saved = plain.reduce(0) { $0 + $1.interest } - interest
        // A new loan has no bookings yet, so the day decides.
        func settled(_ row: Installment) -> Bool { states[row.number]?.isSettled ?? (row.date <= .now) }
        let next = schedule.first { !settled($0) }
        return Card(title: "", name: "loan-overview", area: "loan") {
            HStack(alignment: .top, spacing: Space.lg) {
                fact(isSmall ? loc("Noch offen") : loc("Restschuld"), Money.format(left), loc("von \(Money.format(whole))"), .leading)
                Spacer(minLength: 0)
                fact(isSmall ? loc("Abbezahlt") : loc("Schuldenfrei"), left == 0 ? loc("Geschafft") : schedule.last.map { Self.month($0.date) } ?? "–",
                     schedule.last.map { loc("letzte Rate \(Day.text($0.date))") } ?? "", .trailing)
            }
            SplitBar(parts: [(paid, Palette.accent), (left, .clear)])
                .accessibilityElement()
                .accessibilityLabel("Getilgt")
                .accessibilityValue("\(Money.format(paid)) von \(Money.format(whole))")
            Flex(spacing: Space.lg, lines: Space.xs) {
                Text(loc("\(so.count) von \(schedule.count) Raten bezahlt") + (so.paid > 0 ? loc(", zusammen \(Money.format(so.paid))") : ""))
                if !narrow { Spacer(minLength: 0) }
                if let next { Text("\(states[next.number] == .open ? loc("Offene Rate") : loc("Nächste Rate")) \(Money.format(next.amount)) \(states[next.number] == .open ? loc("vom") : loc("am")) \(Day.text(next.date))") }
            }
            .foregroundStyle(.secondary).monospacedDigit()
            if so.extra > 0 || !isSmall && so.interest > 0 { Text(Self.split(so, isSmall)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
            if !isSmall || interest > 0 {
            Divider().padding(.vertical, Space.xs)
            HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                Text(isSmall ? "Was kostet der Kauf?" : "Was kostet der Kredit?").font(.app(.headline))
                Spacer(minLength: 0)
                Text("\(Money.format(terms.principal + interest)) insgesamt").fontWeight(.medium).monospacedDigit()
            }
            SplitBar(parts: [(terms.principal, Tone.debt), (interest, Tone.expenseBar)]).accessibilityHidden(true)
            Flex(spacing: Space.lg, lines: Space.xs) {
                key("\(isSmall ? loc("Kaufbetrag") : loc("Kreditsumme")) \(Money.format(terms.principal))", Tone.debt)
                if !narrow { Spacer(minLength: 0) }
                key("\(isSmall ? loc("Zinsen und Gebühren") : loc("Zinsen")) \(Money.format(interest))" + (saved > 0 ? loc(" (\(Money.format(saved)) durch Sondertilgungen gespart)") : ""), Tone.expenseBar)
            }
            }
        }
    }

    /// Interest pays off nothing, so the installments add up to more than what is repaid.
    private static func split(_ so: LoanProgress, _ isSmall: Bool) -> String {
        let extra = so.extra > 0 ? loc("\(Money.format(so.extra)) Sondertilgung") : ""
        if isSmall { return loc("Dazu \(extra)") }
        let parts = so.interest > 0 ? loc("Davon \(Money.format(so.principal)) Tilgung und \(Money.format(so.interest)) Zinsen") : ""
        return [parts, extra.isEmpty ? "" : parts.isEmpty ? loc("Dazu \(extra)") : loc("dazu \(extra)")].filter { !$0.isEmpty }.joined(separator: ", ") + (extra.isEmpty ? "" : loc(", zusammen \(Money.format(so.repaid)) getilgt"))
    }

    private static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).year().locale(german)) }

    private func fact(_ title: String, _ value: String, _ detail: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.display(24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    /// A colored dot and what it stands for.
    private func key(_ text: String, _ color: Color) -> some View {
        HStack(spacing: Space.sm) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    // MARK: Paying more

    /// Tries out a higher installment from now on. Changes nothing.
    @ViewBuilder
    private func calculator(_ terms: LoanTerms, _ schedule: [Installment]) -> some View {
        // Up to twice the installment, in steps of 10 €.
        let top = max(50, (Double(terms.installment) / 1000).rounded(.up) * 10), plus = Int(min(more, top))
        if schedule.contains(where: { $0.date > .now }) {
            let tried = terms.schedule(more: plus * 100, after: .now) ?? schedule
            let months = schedule.count - tried.count
            let saved = schedule.reduce(0) { $0 + $1.interest } - tried.reduce(0) { $0 + $1.interest }
            Card(title: loc("Was wäre, wenn du mehr zahlst?"), name: "loan-more", area: "loan") {
                HStack(spacing: Space.md) {
                    Slider(value: .init(get: { Double(plus) }, set: { more = ($0 / 10).rounded() * 10 }), in: 0...top) { Text("Mehr im Monat") }
                        .labelsHidden()
                        .accessibilityValue("\(plus) Euro mehr im Monat")
                    Text("+\(plus) € im Monat").fontWeight(.medium).monospacedDigit().lineLimit(1)
                        .frame(width: Space.text(128), alignment: .trailing)
                }
                chart(terms, schedule, plus > 0 ? tried : nil)
                Flex(spacing: Space.lg, lines: Space.xs) {
                    Text("Schuldenfrei \(tried.last.map { Self.month($0.date) } ?? "–")").fontWeight(.medium)
                    if !narrow { Spacer(minLength: 0) }
                    if plus == 0 { Text("Wie bisher").foregroundStyle(.secondary) } else {
                        Text(Self.gain(months, saved)).fontWeight(.medium).foregroundStyle(Tone.income).multilineTextAlignment(narrow ? .leading : .trailing)
                    }
                }
                .monospacedDigit()
                Text("Nur zum Ausprobieren, am Kredit ändert sich nichts. Wie viel du extra zahlen darfst, steht in deinem Vertrag.")
                    .font(.app(.callout)).foregroundStyle(.secondary)
            }
        } else {
            Card(title: loc("Verlauf"), name: "loan-more", area: "loan") { chart(terms, schedule, nil) }
        }
    }

    private static func gain(_ months: Int, _ saved: Int) -> String {
        let time = months == 0 ? nil : months == 1 ? loc("1 Monat früher") : loc("\(months) Monate früher")
        return [time, saved > 0 ? loc("\(Money.format(saved)) Zinsen gespart") : nil].compactMap(\.self).joined(separator: ", ")
    }

    private struct Point: Identifiable {
        let date: Date, euros: Double
        var id: Date { date }
    }

    /// The debt from the start on. Long loans keep every second or third month.
    private static func points(_ terms: LoanTerms, _ schedule: [Installment]) -> [Point] {
        let start = Day.calendar.date(byAdding: .month, value: -1, to: Day.calendar.startOfDay(for: terms.first))!
        let step = schedule.count / 120 + 1
        return [Point(date: start, euros: Double(terms.principal) / 100)]
            + schedule.filter { $0.number % step == 0 || $0.remaining == 0 }.map { Point(date: $0.date, euros: Double($0.remaining) / 100) }
    }

    /// `tried` is the course with a higher installment. The old one is then dashed.
    private func chart(_ terms: LoanTerms, _ schedule: [Installment], _ tried: [Installment]?) -> some View {
        let color = tried == nil ? Tone.debt : Tone.incomeBar
        return Chart {
            ForEach(Self.points(terms, tried ?? schedule)) { point in
                AreaMark(x: .value("Datum", point.date), y: .value("Restschuld", point.euros))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Datum", point.date), y: .value("Restschuld", point.euros), series: .value("Verlauf", loc("Neu")))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).foregroundStyle(color)
            }
            if tried != nil {
                ForEach(Self.points(terms, schedule)) { point in
                    LineMark(x: .value("Datum", point.date), y: .value("Restschuld", point.euros), series: .value("Verlauf", loc("Bisher")))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 4])).foregroundStyle(Color.secondary)
                }
            }
            if let first = schedule.first, let last = schedule.last, first.date < .now, last.date > .now {
                RuleMark(x: .value("Heute", Date.now)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) { Text("Heute").font(.app(.caption)).foregroundStyle(.secondary) }
            }
        }
        // The curve fills the height, whatever round number comes next.
        .chartYScale(domain: 0...max(1, Double(terms.principal) / 100))
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine(); AxisValueLabel(format: euros).font(.app(.caption)) } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: .dateTime.month(.abbreviated).year().locale(german)).font(.app(.caption)) } }
        .frame(height: 160)
        // Room for "Heute" above the chart.
        .padding(.top, Space.lg)
        .accessibilityLabel("Verlauf der Restschuld")
    }

    // MARK: Editing

    private func details(_ draft: LoanDraft, _ schedule: [Installment]?) -> some View {
        Card(title: draft.id == nil ? loc("Angaben") : loc("Bearbeiten"), name: "loan-details", area: "loan") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.section), count: width >= Space.text(720) ? 2 : 1), spacing: Space.sm) {
                if draft.fields.isSmall { smallInputs(draft) } else {
                input("Name", \.name, loc("z. B. Autokredit"))
                input(loc("Kreditgeber"), \.lender, loc("Optional"))
                input(loc("Kreditsumme in €"), \.principal, "0,00")
                input(loc("Sollzins pro Jahr in %"), \.rate, "0")
                input(loc("Monatsrate in €"), \.installment, "0,00")
                HStack {
                    Text("Erste Rate")
                    Spacer()
                    DatePicker("Erste Rate", selection: field(\.first), displayedComponents: .date).labelsHidden()
                }
                }
            }
            Divider()
            Text("Weitere Angaben").foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.section), count: width >= Space.text(720) ? 2 : 1), spacing: Space.sm) { moreInputs(draft) }
            TextField("Notiz", text: field(\.note), prompt: Text(draft.fields.isSmall ? "Notiz, zum Beispiel Rückgabe bis 14.01." : "Notiz"), axis: .vertical).labelsHidden().textFieldStyle(.roundedBorder).lineLimit(2...6)
            if draft.terms([]) != nil, schedule == nil {
                Label(draft.fields.isSmall ? "Die Raten passen nicht zu Kaufbetrag und Gebühren." : "Mit dieser Rate wird der Kredit nie abbezahlt.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning)
            }
            HStack(spacing: Space.sm) {
                if draft.isDirty { Text("Die Übersicht zeigt schon die neuen Werte.").font(.app(.callout)).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if draft.id != nil || draft.isDirty {
                    Button(draft.isDirty ? "Verwerfen" : "Schließen") {
                        if draft.id == nil { model.loanDraft = nil } else { model.loanDraft?.discard() }
                        editing = false
                    }
                }
                Button(draft.id == nil ? "Anlegen" : "Sichern") { model.saveLoan(); editing = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!draft.isDirty || !draft.isValid)
            }
        }
    }

    @ViewBuilder private func smallInputs(_ draft: LoanDraft) -> some View {
        HStack(spacing: Space.sm) {
            input(loc("Anbieter"), \.lender, loc("z. B. PayPal"))
            Menu("Anbieter wählen", systemImage: "chevron.up.chevron.down") {
                ForEach(SmallLoans.providers, id: \.self) { name in Button(name) {
                    // A number the person typed stays.
                    if draft.id == nil, draft.fields.count == SmallLoans.count(draft.fields.lender) { model.loanDraft?.fields.count = SmallLoans.count(name) }
                    model.loanDraft?.fields.lender = name
                } }
            }
            .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
        }
        input(loc("Was hast du gekauft?"), \.name, loc("z. B. Kopfhörer"))
        input(loc("Händler"), \.shop, loc("Optional"))
        input(loc("Kaufbetrag in €"), \.principal, "0,00")
        input(loc("Anzahl der Raten"), \.count, "3")
        HStack {
            Text("Abstand")
            Spacer()
            Picker("Abstand", selection: field(\.step)) { ForEach(SmallLoans.steps, id: \.self) { Text(SmallLoans.step($0)).tag($0) } }.labelsHidden().fixedSize()
        }
        input(loc("Rate in €"), \.installment, loc("Gleichmäßig"))
        input(loc("Zinsen und Gebühren in €"), \.fee, loc("Aus den Raten"))
        HStack {
            Text("Erste Rate")
            Spacer()
            DatePicker("Erste Rate", selection: field(\.first), displayedComponents: .date).labelsHidden()
        }
        HStack {
            Text("Gekauft am")
            Spacer()
            if let day = draft.fields.boughtOn {
                DatePicker("Gekauft am", selection: .init(get: { day }, set: { model.loanDraft?.fields.boughtOn = $0 }), displayedComponents: .date).labelsHidden()
                Button("Kaufdatum entfernen", systemImage: "xmark.circle") { model.loanDraft?.fields.boughtOn = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
            } else { Button("Eintragen") { model.loanDraft?.fields.boughtOn = Day.calendar.startOfDay(for: .now) } }
        }
    }

    @ViewBuilder private func moreInputs(_ draft: LoanDraft) -> some View {
        input(draft.fields.isSmall ? loc("Bestellnummer") : loc("Vertragsnummer"), \.reference, loc("Optional"))
        input(loc("Kundennummer"), \.customer, loc("Optional"))
        if draft.fields.isSmall { input(loc("Effektiver Jahreszins in %"), \.rate, loc("Optional")) }
        input(loc("Kontakt oder Webseite"), \.contact, loc("Optional"))
        HStack {
            Text("Abbuchung von")
            Spacer()
            Picker("Abbuchung von", selection: field(\.account)) {
                Text("Beliebiges Konto").tag(UUID?.none)
                Divider()
                ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private func field<T>(_ path: WritableKeyPath<LoanDraft.Fields, T>) -> Binding<T> {
        .init(get: { (model.loanDraft?.fields ?? .init())[keyPath: path] }, set: { model.loanDraft?.fields[keyPath: path] = $0 })
    }

    private func input(_ title: String, _ path: WritableKeyPath<LoanDraft.Fields, String>, _ prompt: String) -> some View {
        HStack(spacing: Space.md) {
            Text(title).lineLimit(narrow ? 2 : 1).frame(maxWidth: .infinity, alignment: .leading)
            TextField(title, text: field(path), prompt: Text(prompt))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .frame(maxWidth: Space.text(200))
                #if os(iOS)
                .keyboardType(title.contains("€") || title.contains("%") || title == loc("Anzahl der Raten") ? .numbersAndPunctuation : .default)
                #endif
        }
    }

    private func repayments(_ own: [LoanExtra], isSmall: Bool) -> some View {
        Card(title: loc("Sondertilgungen"), name: "loan-extras", area: "loan") {
            if own.isEmpty { Text(isSmall ? "Noch keine. Zahlst du früher mehr zurück, entfallen die letzten Raten." : "Noch keine. Jede Sondertilgung verkürzt die Laufzeit und spart Zinsen.").foregroundStyle(.secondary) }
            ForEach(own) { extra in
                HStack {
                    Text(Day.text(extra.date)).monospacedDigit()
                    Spacer()
                    Amount(cents: extra.cents, flow: .plain)
                    Button("Entfernen", systemImage: "minus.circle") { model.context.delete(extra); model.save() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Sondertilgung entfernen")
                }
            }
            HStack {
                DatePicker("Datum", selection: $date, displayedComponents: .date).labelsHidden()
                TextField("Betrag in €", text: $amount, prompt: Text("Betrag in €")).labelsHidden().textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                Button("Hinzufügen") {
                    guard let id = model.loanDraft?.id else { return }
                    model.context.insert(LoanExtra(loanID: id, date: Day.calendar.startOfDay(for: date), cents: Money.parse(amount) ?? 0))
                    model.save()
                    amount = ""
                }
                .fixedSize()
                .disabled((Money.parse(amount) ?? 0) <= 0)
            }
        }
    }

    // MARK: Schedule

    private func course(_ schedule: [Installment], _ loan: Loan?, _ states: [Int: LoanPayments.State], isSmall: Bool) -> some View {
        let years = LoanYear.split(schedule), extra = schedule.contains { $0.extra > 0 }
        let first = years.first { $0.rows.contains { states[$0.number] == .open || $0.date > .now } } ?? years.last
        // A short plan shows all of its payments.
        let open = openYears ?? (isSmall && schedule.count <= 24 ? Set(years.map(\.year)) : Set([first?.year].compactMap(\.self)))
        // What is left after each payment, with fees.
        var rest: [Int: Int] = [:], after = 0
        for row in schedule.reversed() { rest[row.number] = after; after += row.amount + row.extra }
        let hasFee = isSmall && !narrow && schedule.contains { $0.interest > 0 }
        func line(_ rows: [Installment], _ last: Int) -> [String] {
            let amount = rows.reduce(0) { $0 + $1.amount }, interest = rows.reduce(0) { $0 + $1.interest }, more = rows.reduce(0) { $0 + $1.extra }
            if !isSmall { return cells(interest, rows.reduce(0) { $0 + $1.principal }, more, last, extra) }
            return [Money.format(amount)] + (hasFee ? [Money.format(interest)] : []) + (extra && !narrow ? [more > 0 ? Money.format(more) : "–"] : []) + [Money.format(rest[rows.last?.number ?? 0] ?? 0)]
        }
        let titles = isSmall ? [loc("Rate")] + (hasFee ? [loc("davon Gebühren")] : []) + (extra && !narrow ? [loc("Sondertilgung")] : []) + [loc("Noch offen")]
            : [loc("Zinsen"), loc("Tilgung")] + (extra && !narrow ? [loc("Sondertilgung")] : []) + [narrow ? loc("Rest") : loc("Restschuld")]
        return Card(title: isSmall ? loc("Zahlungsplan") : loc("Tilgungsplan"), name: "loan-plan", area: "loan") {
            if let loan { LoanBookingsBar(loan: loan, schedule: schedule, states: states) }
            // Not lazy: a lazy stack keeps rows by their number and then shows those of the loan before.
            VStack(spacing: 0) {
                PlanLine(cells: titles) { Text("Jahr") }
                    .foregroundStyle(.secondary).padding(.bottom, Space.sm)
                ForEach(years) { year in
                    let isOpen = open.contains(year.year)
                    Divider()
                    Button {
                        openYears = isOpen ? open.subtracting([year.year]) : open.union([year.year])
                    } label: {
                        PlanLine(cells: line(year.rows, year.remaining)) {
                            HStack(spacing: narrow ? Space.xs : Space.sm) {
                                Image(systemName: "chevron.right").font(.app(.caption)).foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 12)
                                Text(String(year.year)).fixedSize()
                                if !narrow { Text(year.rows.count == 1 ? "1 Rate" : "\(year.rows.count) Raten").fontWeight(.regular).foregroundStyle(.secondary) }
                                yearMark(year, states)
                            }
                        }
                        .fontWeight(.medium)
                        .padding(.vertical, Space.sm)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(isOpen ? "Monate ausblenden" : "Monate anzeigen")
                    .accessibilityValue(isOpen ? "Monate sichtbar" : "Monate ausgeblendet")
                    if isOpen {
                        ForEach(year.rows) { row in
                            PlanLine(cells: line([row], row.remaining)) {
                                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(narrow ? row.date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).locale(germanDays)) : Day.text(row.date))
                                    if narrow, row.extra > 0 { Text("+ \(Money.format(row.extra)) extra").font(.app(.caption)).foregroundStyle(Tone.income).fixedSize() }
                                }
                                // The marks alone are enough on a phone.
                                if width >= Space.text(840), case .paid(let payment) = states[row.number] { Text("bezahlt \(payment.date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).locale(germanDays)))").fixedSize().font(.app(.callout)).foregroundStyle(.secondary) }
                                }
                                .padding(.leading, Space.xl)
                            }
                            .foregroundStyle(row.date <= .now ? .secondary : .primary)
                            // On top, so the columns stay in line with those of the year.
                            .overlay(alignment: .leading) {
                                if let loan, let state = states[row.number] { InstallmentMark(loan: loan, row: row, state: state) { linking = row } }
                            }
                            .padding(.vertical, Space.xs)
                        }
                        Color.clear.frame(height: Space.sm)
                    }
                }
            }
            .font(narrow ? .app(.callout) : .app(.body))
        }
    }

    /// A tick when all of the year is paid, a warning when something is open.
    @ViewBuilder private func yearMark(_ year: LoanYear, _ states: [Int: LoanPayments.State]) -> some View {
        let own = year.rows.compactMap { states[$0.number] }
        if own.contains(.open) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Tone.warning).help("In diesem Jahr ist eine Rate offen").accessibilityLabel("Rate offen")
        } else if !own.isEmpty, own.allSatisfy(\.isSettled) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Tone.income).help("Alle Raten bezahlt").accessibilityLabel("Alle Raten bezahlt")
        }
    }

    /// The extra repayments have a column only where there are some, and room.
    private func cells(_ interest: Int, _ principal: Int, _ extra: Int, _ remaining: Int, _ hasExtra: Bool) -> [String] {
        [Money.format(interest), Money.format(principal)] + (hasExtra && !narrow ? [extra > 0 ? Money.format(extra) : "–"] : []) + [Money.format(remaining)]
    }
}

/// One line of the schedule: columns of the same width, numbers on the right.
private struct PlanLine<Head: View>: View {
    @Environment(\.isNarrow) private var narrow
    let cells: [String]
    @ViewBuilder var head: Head
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            head.lineLimit(1).frame(maxWidth: narrow ? Space.text(64) : .infinity, alignment: .leading)
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Parts of a whole beside each other.
private struct SplitBar: View {
    let parts: [(cents: Int, color: Color)]
    var body: some View {
        let shown = parts.filter { $0.cents > 0 }, sum = Double(max(1, shown.reduce(0) { $0 + $1.cents }))
        GeometryReader { proxy in
            let room = proxy.size.width - 2 * CGFloat(max(0, shown.count - 1))
            HStack(spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    Rectangle().fill(part.color).frame(width: max(0, room * Double(part.cents) / sum))
                }
            }
        }
        .background(.quaternary)
        .clipShape(.capsule)
        .frame(height: 8)
    }
}

/// Icon and text, or only the icon where there is little room.
private struct FlexibleLabel: LabelStyle {
    let iconOnly: Bool
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly { configuration.icon } else { HStack(spacing: Space.xs) { configuration.icon; configuration.title } }
    }
}

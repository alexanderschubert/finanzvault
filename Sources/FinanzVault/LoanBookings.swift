import FinanzVaultKit
import SwiftData
import SwiftUI

extension Loan {
    var payMarks: LoanMarks { get { LoanMarks(marks, daily: isSmall && stepDays > 0) } set { marks = newValue.text } }
}

/// What a loan costs and what is still to pay. For a loan that is the debt, for a purchase all payments.
struct LoanSum {
    let schedule: [Installment], states: [Int: LoanPayments.State], progress: LoanProgress, left: Int, whole: Int

    init(_ terms: LoanTerms, _ schedule: [Installment], _ states: [Int: LoanPayments.State]) {
        (self.schedule, self.states) = (schedule, states)
        // A new loan has no bookings yet, so the day decides.
        progress = LoanProgress(terms, schedule) { states[$0.number]?.isSettled ?? ($0.date <= .now) }
        left = terms.plan == nil ? progress.debt : progress.toPay
        whole = terms.plan == nil ? terms.principal : schedule.reduce(0) { $0 + $1.amount + $1.extra }
    }
}

extension AppModel {
    /// Which booking paid which installment, by number.
    func loanStates(_ loan: Loan, _ schedule: [Installment], now: Date = .now) -> [Int: LoanPayments.State] {
        let loans = fetch(Loan.self)
        // What was given to another loan by hand is gone.
        var taken = loans.filter { $0.uid != loan.uid }.reduce(into: Set<UUID>()) { $0.formUnion($1.payMarks.bookings) }
        if loan.isSmall {
            // Two purchases with the same payments must not share a booking: the older one chooses first.
            let extras = fetch(LoanExtra.self)
            for other in loans.filter(\.isSmall).sorted(by: { ($0.first, $0.uid.uuidString) < ($1.first, $1.uid.uuidString) }) {
                if other.uid == loan.uid { break }
                for case .paid(let payment) in find(other, other.terms(extras).schedule() ?? [], taken, now).values { taken.insert(payment.id) }
            }
        }
        return find(loan, schedule, taken, now)
    }

    private func find(_ loan: Loan, _ schedule: [Installment], _ taken: Set<UUID>, _ now: Date) -> [Int: LoanPayments.State] {
        let marks = loan.payMarks, own = marks.bookings
        let payments = !loan.usesBookings ? nil : loan.accountID == nil ? expenses.value : expenses.value.filter { $0.account == loan.accountID || own.contains($0.id) }
        return LoanPayments.find(schedule, payments, names: [loan.name, loan.lender, loan.shop, loan.reference, loan.customer] + (loan.isSmall ? Provider.find(in: loan.lender)?.otherNames ?? [] : []),
                                 categories: loan.categoryID.map { ledger.tree.family(of: $0) }, marks: marks, taken: taken.subtracting(own), isExact: loan.isSmall, now: now)
    }

    /// For the month plan: the states of all loans.
    func allLoanStates(_ loans: [Loan], _ extras: [LoanExtra]) -> [UUID: [Int: LoanPayments.State]] {
        Dictionary(loans.map { ($0.uid, loanStates($0, $0.terms(extras).schedule() ?? [])) }) { a, _ in a }
    }

    /// Only what is paid counts as repaid, so the sum always fits the number of installments.
    func sum(of loan: Loan, _ extras: [LoanExtra]) -> LoanSum {
        let terms = loan.terms(extras), schedule = terms.schedule() ?? []
        return LoanSum(terms, schedule, loanStates(loan, schedule))
    }

    /// nil: the bookings decide again.
    func mark(_ loan: Loan, _ date: Date, _ mark: LoanMarks.Mark?) {
        if case .booking(let id) = mark {
            // A booking pays one installment of one loan.
            for other in fetch(Loan.self) where other.uid != loan.uid && other.payMarks.bookings.contains(id) { other.payMarks.free(id) }
        }
        var marks = loan.payMarks
        marks[date] = mark
        loan.payMarks = marks
        save()
    }
}

extension LoanPayments.State {
    var symbol: String {
        switch self {
        case .paid, .ticked: "checkmark.circle.fill"
        case .assumed: "checkmark.circle"
        case .open: "exclamationmark.circle"
        case .due, .upcoming: "circle"
        }
    }

    var color: AnyShapeStyle {
        switch self {
        case .paid, .ticked: AnyShapeStyle(Tone.income)
        case .open: AnyShapeStyle(Tone.warning)
        case .assumed, .due: AnyShapeStyle(.secondary)
        case .upcoming: AnyShapeStyle(.tertiary)
        }
    }

    func text(_ row: Installment) -> String {
        switch self {
        case .paid(let p): loc("bezahlt am \(Day.text(p.date))") + (p.cents == row.amount ? "" : loc(" mit \(Money.format(p.cents))"))
        case .ticked: loc("von Hand abgehakt")
        case .assumed: loc("gilt als bezahlt, ohne Buchung")
        case .due: loc("gerade fällig, noch keine Buchung")
        case .open: loc("offen, keine Buchung gefunden")
        case .upcoming: loc("kommt noch")
        }
    }
}

/// The mark in front of an installment, with everything that can be done about it.
struct InstallmentMark: View {
    @Environment(AppModel.self) private var model
    let loan: Loan
    let row: Installment
    let state: LoanPayments.State
    let choose: () -> Void

    var body: some View {
        Menu {
            Section("Rate \(row.number): \(state.text(row))") {
                if case .paid(let payment) = state {
                    Button("Umsatz zeigen", systemImage: "list.bullet") { model.show(.all); model.selection = [payment.id] }
                }
                Button(isPaid ? "Andere Buchung wählen …" : "Buchung wählen …", systemImage: "link", action: choose)
                if state != .ticked, !isPaid { Button("Als bezahlt abhaken", systemImage: "checkmark.circle") { model.mark(loan, row.date, .paid) } }
                if state.isSettled { Button("Als offen markieren", systemImage: "circle") { model.mark(loan, row.date, .open) } }
                if loan.payMarks[row.date] != nil { Button("Wieder automatisch erkennen", systemImage: "wand.and.stars") { model.mark(loan, row.date, nil) } }
            }
        } label: {
            Label("Rate \(row.number), \(state.text(row))", systemImage: state.symbol).labelStyle(.iconOnly).foregroundStyle(state.color)
                .contentShape(.rect.inset(by: -Space.sm))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Rate \(row.number): \(state.text(row))")
    }

    private var isPaid: Bool { if case .paid = state { true } else { false } }
}

/// Switch, category, and what was found, above the schedule.
struct LoanBookingsBar: View {
    @Environment(AppModel.self) private var model
    @Query private var categories: [SpendCategory]
    @Bindable var loan: Loan
    let schedule: [Installment]
    let states: [Int: LoanPayments.State]

    var body: some View {
        let found = states.values.count { if case .paid = $0 { true } else { false } }, open = states.values.count { $0 == .open }
        VStack(alignment: .leading, spacing: Space.sm) {
            Flex(spacing: Space.lg, lines: Space.sm) {
                Toggle("Mit Umsätzen abgleichen", isOn: .init(get: { loan.usesBookings }, set: { loan.usesBookings = $0; model.save() }))
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                    .fixedSize()
                if loan.usesBookings {
                    HStack(spacing: Space.sm) {
                    Text("Kategorie")
                    Picker("Kategorie", selection: .init(get: { loan.categoryID }, set: { loan.categoryID = $0; model.save() })) {
                        Text("Alle Umsätze").tag(UUID?.none)
                        Divider()
                        CategoryOptions(categories: categories)
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize().help("Nur Umsätze dieser Kategorie zählen als Rate")
                    }
                }
            }
            if loan.usesBookings {
                Text(found == 0 ? loc("Noch keine passende Buchung gefunden. Wähle eine Kategorie oder tippe vor einer Rate auf den Kreis.")
                     : (found == 1 ? loc("1 Rate hat eine Buchung") : loc("\(found) Raten haben eine Buchung")) + (open > 0 ? ", \(open == 1 ? loc("1 ist offen") : loc("\(open) sind offen")).\(loan.isSmall ? "" : loc(" Offene Raten zählen nicht als getilgt."))" : "."))
                    .font(.app(.callout)).foregroundStyle(open > 0 ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Chooses the booking that paid one installment. The nearest ones come first.
struct LoanBookingSheet: View {
    @Environment(AppModel.self) private var model
    let loan: Loan
    let row: Installment
    let states: [Int: LoanPayments.State]
    @State private var search = ""
    @State private var chosen: UUID?

    var body: some View {
        let used = Dictionary(states.compactMap { number, state in if case .paid(let p) = state { (p.id, number) } else { nil } }) { a, _ in a }
        let words = search.lowercased().split(separator: " ")
        let list = model.expenses.value.filter { p in
            let text = "\(p.text) \(Money.plain(p.cents)) \(Day.text(p.date))".lowercased()
            return words.isEmpty ? abs(p.date.timeIntervalSince(row.date)) < 62 * 86_400 : words.allSatisfy { text.contains($0) }
        }
        .sorted { rank($0) < rank($1) }
        FormSheet(title: loc("Rate \(row.number) zuordnen"), confirm: loc("Zuordnen"), valid: chosen != nil, action: { if let chosen { model.mark(loan, row.date, .booking(chosen)) } }, width: 520) {
            Section {
                LabeledContent("Fällig", value: Day.text(row.date))
                LabeledContent("Betrag", value: Money.format(row.amount))
                Field(loc("Suchen"), text: $search, prompt: Text("Name, Zweck, Betrag"))
            }
            Section(words.isEmpty ? "Ausgaben rund um diesen Tag" : "Gefundene Ausgaben") {
                if list.isEmpty { Text("Keine passende Ausgabe.").foregroundStyle(.secondary) }
                ForEach(list.prefix(12), id: \.id) { payment in
                    Button { chosen = payment.id } label: {
                        HStack(spacing: Space.md) {
                            Image(systemName: chosen == payment.id ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen == payment.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(payment.text).lineLimit(1)
                                Text(Day.text(payment.date) + (used[payment.id].map { loc(", gehört zu Rate \($0)") } ?? "")).font(.app(.callout)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: Space.sm)
                            Text(Money.format(payment.cents)).monospacedDigit()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen == payment.id ? .isSelected : [])
                }
            }
        }
        .onAppear { if case .paid(let p) = states[row.number] { chosen = p.id } }
    }

    /// The right amount first, then the nearest day.
    private func rank(_ p: LoanPayments.Payment) -> (Int, Double) { (p.cents == row.amount ? 0 : 1, abs(p.date.timeIntervalSince(row.date))) }
}

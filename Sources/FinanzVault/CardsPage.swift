import Charts
import FinanzVaultKit
import SwiftData
import SwiftUI

/// When a card bills, and everything that says so.
struct CardPlan {
    let terms: CardTerms?, entries: [CardTerms.Entry]
    /// Read from the bookings, because nobody entered the day.
    let isDetected: Bool
}

extension Account {
    @MainActor func plan(_ ledger: Ledger) -> CardPlan {
        if let known = ledger.cards[uid] { return known }
        let place = place, own = ledger.list(of: uid)
        var entries = own.map { item in
            let isMarked = item.entry.category.map(ledger.transfers.contains) ?? false
            return CardTerms.Entry(id: item.id, date: item.entry.date, cents: item.entry.cents,
                                   isTransfer: isMarked || item.entry.cents > 0 && OwnTransfers.isCardPayment("\(item.booking.payee) \(item.booking.purpose) \(item.booking.bankKind)"))
        }
        // Some cards do not show that the bill was paid. Then the debit on the giro account says it.
        if !entries.contains(where: { $0.isTransfer && $0.cents > 0 }), !own.isEmpty {
            let since = Day.calendar.date(byAdding: .month, value: -14, to: .now)!
            for (booking, entry) in zip(ledger.bookings, ledger.all) {
                if entry.date < since { break }
                guard entry.cents < 0, booking.accountID != uid else { continue }
                let text = "\(booking.payee) \(booking.purpose)"
                guard OwnTransfers.names(place, text) || payFrom == booking.accountID && text.lowercased().contains(/kreditkarte|kartenabrechnung/) else { continue }
                entries.append(.init(id: booking.uid, date: entry.date, cents: -entry.cents, isTransfer: true, isDebit: true))
            }
        }
        let typed = kind == AccountKind.card.rawValue ? CardTerms(billingDay: billingDay, dueDay: dueDay) : nil
        let found = kind == AccountKind.card.rawValue && (typed == nil || dueDay == 0) ? CardTerms.detect(entries) : nil
        // What the person entered counts. Only what is missing comes from the bookings.
        let terms = typed.map { dueDay == 0 ? CardTerms(billingDay: billingDay, dueDay: found?.dueDay ?? 0) ?? $0 : $0 } ?? found.map { dueDay == 0 ? $0 : CardTerms(billingDay: $0.billingDay, dueDay: dueDay) ?? $0 }
        let plan = CardPlan(terms: terms, entries: entries, isDetected: typed == nil && found != nil)
        ledger.cards[uid] = plan
        return plan
    }

    /// The running bill and the ones before it, newest first.
    @MainActor func statements(_ ledger: Ledger, count: Int) -> [CardTerms.Statement] {
        let plan = plan(ledger)
        return plan.terms?.statements(plan.entries, count: count) ?? []
    }
}

/// Something that will leave or reach an account soon.
struct ComingPayment: Identifiable {
    let id: UUID, name: String, date: Date, cents: Int, category: UUID?, place: Place

    /// Recurring bookings and card bills, soonest first.
    static func list(_ recurring: [Recurring], _ accounts: [Account], _ ledger: Ledger, _ categories: [SpendCategory]) -> [ComingPayment] {
        let regular = recurring.filter(\.isActive).map {
            ComingPayment(id: $0.uid, name: $0.name, date: $0.next, cents: $0.cents, category: $0.categoryID, place: .page(.recurring))
        }
        return (regular + bills(accounts, ledger, categories)).sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    static func bills(_ accounts: [Account], _ ledger: Ledger, _ categories: [SpendCategory]) -> [ComingPayment] {
        let transfer = categories.first(where: \.isTransfer)?.uid
        return accounts.compactMap { account in
            guard let next = CardTerms.next(account.statements(ledger, count: 2)), let due = next.period.due else { return nil }
            return ComingPayment(id: account.uid, name: loc("Abrechnung \(account.name)"), date: due, cents: -next.cents, category: transfer, place: .page(.cards))
        }
    }
}

private struct IconWhenNarrow: ViewModifier {
    @Environment(\.isNarrow) private var narrow
    func body(content: Content) -> some View {
        if narrow { content.labelStyle(.iconOnly) } else { content.labelStyle(.titleOnly) }
    }
}

struct CardsPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    private var bookings: [Booking] { model.ledger.bookings }
    @Query private var categories: [SpendCategory]

    var body: some View {
        let cards = accounts.filter { $0.kind == AccountKind.card.rawValue }
        let ledger = model.ledger
        Group {
            if cards.isEmpty {
                ContentUnavailableView {
                    Label("Keine Kreditkarten", systemImage: "creditcard")
                } description: {
                    Text("Lege ein Konto mit der Art „Kreditkarte“ an, oder ändere die Art bei einem vorhandenen Konto.")
                } actions: {
                    Button("Konto anlegen") { model.addAccount(.hand(.card)) }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        ForEach(cards) { card($0, ledger) }
                    }
                    .padding(Space.margin)
                    .gridArea("cards")
                }
            }
        }
        .navigationTitle("Kreditkarten")
        .navigationSubtitle(cards.isEmpty ? "" : "Offen \(Money.format(cards.reduce(0) { $0 + max(0, -ledger.balance(of: $1)) }))")
    }

    private func card(_ account: Account, _ ledger: Ledger) -> some View {
        let balance = ledger.balance(of: account), used = max(0, -balance)
        let plan = account.plan(ledger), statements = account.statements(ledger, count: 6)
        return Card(title: "", name: account.uid.uuidString, area: "cards") {
            Flex(vertical: .top, spacing: Space.xl, lines: Space.lg) {
                Button { model.place = .account(account.uid) } label: { BankCard(account: account, cents: balance) }
                    .buttonStyle(.plain)
                    .frame(width: narrow ? nil : Space.text(224))
                    .help("Umsätze dieser Karte zeigen")
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.lg) {
                        if account.limitCents > 0 {
                            let ratio = Double(used) / Double(account.limitCents)
                            Ring(ratio: ratio, color: ratio >= 0.9 ? Tone.warning : ratio >= 0.7 ? Tone.expenseBar : Palette.accent) {
                                Text("\(Int((ratio * 100).rounded())) %").font(.app(.headline)).monospacedDigit()
                            }
                            .frame(width: Space.text(76), height: Space.text(76))
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Verfügbar").foregroundStyle(.secondary)
                                Amount(cents: account.limitCents - used).font(.display(20))
                                Text("von \(Money.format(account.limitCents)) Limit").font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        Spacer(minLength: 0)
                        Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .account(account.uid) }
                            .modifier(IconWhenNarrow())
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(balance > 0 ? "Guthaben" : "Aktuell offen").foregroundStyle(.secondary)
                        Amount(cents: balance).font(.display(20))
                        Text(account.bankText ?? loc("Aus deinen Umsätzen berechnet")).font(.app(.callout)).foregroundStyle(.secondary)
                    }
                    if let points = account.pointsText { Label(points, systemImage: "star.circle").foregroundStyle(.secondary) }
                    if statements.isEmpty {
                        Text("Noch keine Abrechnung erkannt. Dafür braucht FinanzVault die Umsätze eines ganzen Monats und die Zahlung dazu. Den Abrechnungstag kannst du unter „Bearbeiten“ auch selbst eintragen.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Divider()
                        line(loc("Laufende Abrechnung"), statements[0], account)
                        line(loc("Letzte Abrechnung"), statements[1], account)
                        if plan.isDetected, let day = plan.terms?.billingDay {
                            Label("Abrechnungstag \(day). aus deinen Umsätzen erkannt", systemImage: "sparkle.magnifyingglass").font(.app(.callout)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if statements.contains(where: { $0.cents > 0 }) {
                Divider()
                Text("Abrechnungen").font(.app(.headline))
                chart(statements.reversed())
            }
        }
    }

    private func line(_ title: String, _ statement: CardTerms.Statement, _ account: Account) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).fontWeight(.medium)
                Text("\(short(statement.period.start)) bis \(short(statement.period.end))").font(.app(.callout)).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Amount(cents: statement.cents, flow: .out).fontWeight(.medium)
                Text(status(statement, account)).font(.app(.callout)).foregroundStyle(.secondary)
            }
        }
    }

    private func status(_ statement: CardTerms.Statement, _ account: Account) -> String {
        if let day = statement.paidOn { return statement.paid == statement.cents ? loc("bezahlt am \(short(day))") : loc("\(Money.format(statement.paid)) bezahlt am \(short(day))") }
        if statement.isClosed, statement.cents <= 0 { return loc("nichts zu zahlen") }
        guard let due = statement.period.due else { return statement.isClosed ? loc("noch keine Zahlung gefunden") : loc("bisher") }
        if statement.isClosed, due < Day.calendar.startOfDay(for: .now) { return loc("war fällig am \(short(due)), keine Zahlung gefunden") }
        let from = accounts.first { $0.uid == account.payFrom }.map { loc(" von \($0.name)") } ?? ""
        return loc("wird am \(short(due))\(from) abgebucht")
    }

    private func short(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).locale(german)) }

    private func chart(_ statements: [CardTerms.Statement]) -> some View {
        Chart(statements) { statement in
            BarMark(x: .value("Ende", short(statement.period.end)), y: .value("Betrag", Double(max(0, statement.cents)) / 100), width: .fixed(32))
                .cornerRadius(4)
                .foregroundStyle(Palette.accent.opacity(statement.isClosed ? 1 : 0.4))
                .annotation(position: .top) { Text(narrow ? (Double(statement.cents) / 100).formatted(euros) : Money.format(statement.cents)).font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit() }
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks { AxisValueLabel().font(.app(.caption)) } }
        .frame(height: 140)
        .accessibilityLabel("Beträge der letzten Abrechnungen, die laufende ist blasser")
    }
}

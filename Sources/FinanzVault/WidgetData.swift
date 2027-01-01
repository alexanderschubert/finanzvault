import FinanzVaultKit
import SwiftData
import SwiftUI
import WidgetKit

/// Hands the numbers for the widgets over, when the person allows it.
enum WidgetFeed {
    /// Test runs share the settings of the real app, so they use their own switch.
    static var key: String { Store.isOverridden ? "widgets.test" : "widgets.on" }
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Tests write next to their own database.
    static var url: URL? { Store.isOverridden ? Store.url.deletingLastPathComponent().appending(path: "Widget.json") : WidgetStore.url }

    /// What the person took out of the widgets. New loans and budgets show by themselves.
    static var hiddenKey: String { Store.isOverridden ? "widgets.test.hidden" : "widgets.hidden" }
    static var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: hiddenKey) }
    }

    static func write(_ snapshot: WidgetSnapshot?) {
        // Every refresh costs the system time, so only when something changed.
        if let snapshot, snapshot.sameContent(as: WidgetStore.read(url)) { return }
        try? WidgetStore.write(snapshot, to: url)
        if !Store.isOverridden { WidgetCenter.shared.reloadAllTimelines() }
    }
}

extension AppModel {
    var widgetSnapshot: WidgetSnapshot {
        let accounts = fetch(Account.self).sorted { $0.createdAt < $1.createdAt }, bookings = fetch(Booking.self), categories = fetch(SpendCategory.self)
        let ledger = Ledger(bookings, categories), month = Analysis.startOfMonth(.now), now = Analysis.months(ledger.flow, count: 1)[0]
        let posts = fetch(PlanPost.self), loans = fetch(Loan.self), extras = fetch(LoanExtra.self)
        let plan = posts.isEmpty && loans.isEmpty ? nil
            : PlanMonth(month: month, posts: posts, loans: loans, extras: extras, bookings: bookings, ledger: ledger, loanStates: allLoanStates(loans, extras))
        let hidden = WidgetFeed.hidden, spent = ledger.spentThisMonth
        let debts = widgetLoans.filter { !hidden.contains($0.uid.uuidString) }.map { loan in
            let sum = sum(of: loan, extras)
            return WidgetSnapshot.Meter(name: loan.name, cents: sum.left, whole: sum.whole, end: sum.schedule.last?.date)
        }
        let budgets = widgetBudgets.filter { !hidden.contains($0.uid.uuidString) }.map {
            WidgetSnapshot.Meter(name: $0.name, cents: ledger.spentOfBudget($0, month: spent), whole: $0.budgetCents)
        }
        let lines = accounts.filter { !$0.isPoints }.map { WidgetSnapshot.Line(name: $0.name, cents: ledger.balance(of: $0)) }
        return WidgetSnapshot(month: month, total: lines.reduce(0) { $0 + $1.cents }, accounts: lines, income: now.income, expense: -now.expense,
                              planFree: plan.map { $0.income - $0.expense },
                              bookings: bookings.filter { $0.date <= .now }.sorted { $0.date > $1.date }.lazy.filter { !$0.isFunding }.prefix(10).map { .init(name: $0.title, cents: $0.cents, date: $0.date) },
                              loans: debts, budgets: budgets)
    }

    /// What can stand in the widgets, in the order of the app.
    var widgetLoans: [Loan] { fetch(Loan.self).sorted { ($0.name, $0.uid.uuidString) < ($1.name, $1.uid.uuidString) } }
    var widgetBudgets: [SpendCategory] {
        let categories = fetch(SpendCategory.self).filter { $0.budgetCents > 0 }, order = CategoryTree(fetch(SpendCategory.self)).ordered
        return order.compactMap { id in categories.first { $0.uid == id } }
    }

    func setWidget(_ id: UUID, shown: Bool) {
        if shown { WidgetFeed.hidden.remove(id.uuidString) } else { WidgetFeed.hidden.insert(id.uuidString) }
        updateWidgets()
    }

    func updateWidgets() {
        guard phase == .unlocked, WidgetFeed.isOn else { return }
        WidgetFeed.write(widgetSnapshot)
    }

    /// A moment after the last change.
    func updateWidgetsSoon() {
        guard WidgetFeed.isOn else { return }
        pendingWidgets?.cancel()
        pendingWidgets = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { updateWidgets() }
        }
    }

    func setWidgets(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: WidgetFeed.key)
        if on { updateWidgets() } else { pendingWidgets?.cancel(); WidgetFeed.write(nil) }
    }
}

struct WidgetSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(WidgetFeed.key) private var isOn = false
    @State private var hidden = WidgetFeed.hidden

    @ViewBuilder private func choices(_ title: String, _ list: [(id: UUID, name: String)]) -> some View {
        if !list.isEmpty {
            DisclosureGroup {
                ForEach(list, id: \.id) { item in
                    Toggle(item.name, isOn: .init(get: { !hidden.contains(item.id.uuidString) }, set: { model.setWidget(item.id, shown: $0); hidden = WidgetFeed.hidden }))
                }
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text("\(list.count { !hidden.contains($0.id.uuidString) }) von \(list.count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    var body: some View {
        Section {
            Toggle("Widgets dürfen Beträge zeigen", isOn: .init(get: { isOn }, set: { model.setWidgets($0) })).disabled(model.phase != .unlocked)
            if isOn, model.phase == .unlocked {
                choices(loc("Kredite im Widget"), model.widgetLoans.map { ($0.uid, $0.name) })
                choices(loc("Budgets im Widget"), model.widgetBudgets.map { ($0.uid, $0.name) })
            }
        } footer: {
            Text("Widgets sind auch sichtbar, wenn FinanzVault gesperrt ist. Dafür liegen Kontostände, Monatssummen, die letzten 10 Umsätze und die gewählten Kredite und Budgets unverschlüsselt auf \(ThisDevice.name). Schaltest du es aus, werden sie gelöscht.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

import FinanzVaultKit
import SwiftData
import SwiftUI

extension AppModel {
    /// How many entries a page has. Nil where a number says nothing.
    func entries(on page: SidebarItem) -> Int? {
        switch page {
        case .overview, .reports: nil
        case .outbox: desk.outbox.count + desk.unclear.count
        case .planned: desk.next.count
        case .templates: desk.templates.count
        case .statements: statements.list.count
        case .tags: tags.value.count
        case .bookings, .plan, .recurring, .loans, .cards, .categories, .rules, .contracts: counts.value[page]
        }
    }

    /// What waits for the person there. It stands in color instead of the number of entries.
    func calls(on page: SidebarItem) -> Int {
        switch page {
        case .outbox: return desk.outbox.count + desk.unclear.count
        case .contracts: return counts.value[page] == 0 ? 0 : contractsToDecide().count
        #if os(macOS)
        case .statements: return statements.waiting.count + dueStatements.count + statements.newCount
        #else
        case .statements: return statements.newCount
        #endif
        default: return 0
        }
    }

    func makeCounts() -> [SidebarItem: Int] {
        func number<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? 0 }
        return [.bookings: number(Booking.self), .plan: number(PlanPost.self), .recurring: number(Recurring.self), .loans: number(Loan.self),
                .cards: fetch(Account.self).count { $0.kind == AccountKind.card.rawValue }, .categories: number(SpendCategory.self), .rules: number(Rule.self),
                .contracts: fetch(Contract.self).count { !$0.isIgnored }]
    }
}

/// A number in a round field at the end of a row.
struct CountPill: View {
    @Environment(\.backgroundProminence) private var prominence
    let count: Int
    /// Something waits: filled with the color of the app.
    var isCalling = false

    var body: some View {
        if count > 0 {
            Text(count.formatted(.number.locale(german))).font(.app(.caption).weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(isCalling ? AnyShapeStyle(Palette.onAccent) : AnyShapeStyle(.primary.opacity(0.75)))
                .padding(.horizontal, Space.sm).frame(minWidth: 24, minHeight: 20)
                .background(isCalling ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary.opacity(prominence == .increased ? 0.22 : 0.13)), in: .capsule)
                .accessibilityLabel(isCalling ? "\(count) neu oder fällig" : count == 1 ? "1 Eintrag" : "\(count) Einträge")
        }
    }
}

struct PagePill: View {
    @Environment(AppModel.self) private var model
    let page: SidebarItem
    var body: some View {
        let calls = SidebarCounts.shared.shows(page.rawValue) ? model.calls(on: page) : 0
        if SidebarCounts.shared.shows(page.rawValue) { CountPill(count: calls > 0 ? calls : model.entries(on: page) ?? 0, isCalling: calls > 0) }
    }
}

/// Where the sidebar shows a number. Kept on this device, like the other looks.
@Observable
final class SidebarCounts {
    static let shared = SidebarCounts()
    static let key = "sidebar.hiddenCounts", loose = "uncategorized"
    /// Every row that can have one, in the order of the sidebar.
    static let pages: [SidebarItem] = (SidebarItem.main + SidebarItem.payments + SidebarItem.documents + SidebarItem.planning + SidebarItem.managing).filter { $0 != .overview && $0 != .reports }

    private(set) var hidden: Set<String>
    init() { hidden = Set((Store.isOverridden ? "" : UserDefaults.standard.string(forKey: Self.key) ?? "").split(separator: ",").map(String.init)) }

    func shows(_ row: String) -> Bool { !hidden.contains(row) }

    func set(_ rows: [String], _ shown: Bool) {
        if shown { hidden.subtract(rows) } else { hidden.formUnion(rows) }
        // Test runs share the settings of the person.
        if !Store.isOverridden { UserDefaults.standard.set(hidden.sorted().joined(separator: ","), forKey: Self.key) }
    }
}

struct CountSettings: View {
    var body: some View {
        let counts = SidebarCounts.shared, rows = SidebarCounts.pages.map { ($0.rawValue, $0.title) } + [(SidebarCounts.loose, loc("Ohne Kategorie"))]
        let on = rows.count { counts.shows($0.0) }
        Section {
            DisclosureGroup {
                ForEach(rows, id: \.0) { row, title in
                    Toggle(title, isOn: .init(get: { counts.shows(row) }, set: { counts.set([row], $0) }))
                }
                HStack {
                    Button("Alle an") { counts.set(rows.map(\.0), true) }.disabled(on == rows.count)
                    Button("Alle aus") { counts.set(rows.map(\.0), false) }.disabled(on == 0)
                }
            } label: {
                HStack {
                    Text("Zähler in der Leiste")
                    Spacer()
                    Text(on == rows.count ? "Überall" : on == 0 ? "Aus" : "\(on) von \(rows.count)").foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Wähle, bei welchen Punkten rechts eine Zahl steht. Ohne Zähler siehst du dort auch nicht, ob etwas neu ist oder wartet.").foregroundStyle(.secondary)
        }
    }
}

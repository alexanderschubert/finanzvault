import FinanzVaultKit
import SwiftData
import SwiftUI

struct CategoriesPage: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \SpendCategory.name) private var categories: [SpendCategory]
    private var bookings: [Booking] { model.ledger.bookings }
    @Environment(\.undoManager) private var undo
    @Environment(\.isNarrow) private var narrow
    @State private var doomed: SpendCategory?

    var body: some View {
        let ledger = model.ledger
        let month = ledger.spentThisMonth
        // Categories with a total budget show what was paid altogether.
        let spent = month.merging(categories.map { ($0.uid, ledger.spentOfBudget($0, month: month)) }) { _, budget in budget }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Space.lg, alignment: .top)], spacing: Space.lg) {
                ForEach(ledger.tree.roots, id: \.self) { id in
                    if let category = ledger.categories[id] {
                        tile(category, spent, ledger.tree.children(of: id).compactMap { ledger.categories[$0] })
                    }
                }
            }
            .padding(Space.margin)
            .gridArea("categories")
        }
        .navigationTitle("Kategorien")
        .navigationSubtitle("Ausgaben und Budgets in diesem Monat")
        .toolbar {
            ToolbarItem {
                Button("Umsätze zuordnen", systemImage: "tag") { model.sheet = .assign }
                    .help("Umsätze ohne Kategorie nach Empfänger zuordnen (⌥⌘Z)")
            }
            ToolbarItem {
                Menu("Hinzufügen", systemImage: "plus") {
                    Button("Neue Kategorie …", systemImage: "tag") { model.sheet = .category(nil) }
                    Button("Neue Gruppe …", systemImage: "folder") { model.sheet = .group(nil) }
                    Divider()
                    Button("Alle Kategorien von Umsätzen entfernen …", systemImage: "tag.slash") { model.clearing = .all }
                }
                .help("Kategorie oder Gruppe anlegen")
            }
        }
        .deletesCategory($doomed)
    }

    /// The same choices behind the three dots and the right click.
    @ViewBuilder
    private func actions(_ category: SpendCategory) -> some View {
        Button("Bearbeiten …", systemImage: "pencil") { model.sheet = .category(category.uid) }
        if category.parentID == nil {
            Button("Unterkategorie hinzufügen …", systemImage: "plus") { model.sheet = .subcategory(category.uid) }
            if !category.isTransfer { Button("Als Gruppe bearbeiten …", systemImage: "folder") { model.sheet = .group(category.uid) } }
        }
        Button("Umsätze zeigen", systemImage: "list.bullet") { model.show(.category(category.uid)) }
        if !narrow {
            Button(category.isHidden ? "In der Leiste zeigen" : "Aus der Leiste entfernen", systemImage: category.isHidden ? "eye" : "eye.slash") {
                model.setHidden([category.uid], !category.isHidden, undo: undo)
            }
        }
        Divider()
        Button("Von allen Umsätzen entfernen …", systemImage: "tag.slash") { model.clearing = .one(category.uid) }
        Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = category }
    }

    private func more(_ category: SpendCategory) -> some View {
        Menu("Mehr zu \(category.name)", systemImage: "ellipsis") { actions(category) }
            .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden)
            #if os(iOS)
            // Big enough for a finger, without making the rows taller.
            .frame(width: 32, height: 24).contentShape(.rect.inset(by: -8))
            #else
            .fixedSize()
            #endif
            .foregroundStyle(.secondary)
    }

    private func tile(_ category: SpendCategory, _ spent: [UUID?: Int], _ children: [SpendCategory]) -> some View {
        Card(title: "", name: category.name, area: "categories") {
            HStack(alignment: .top, spacing: Space.sm) {
            entry(category) {
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        CategoryTile(category: category)
                        Text(category.name).font(.app(.headline)).lineLimit(1).layoutPriority(1)
                        if category.isHidden && !narrow {
                            Image(systemName: "eye.slash").foregroundStyle(.secondary).help("In der Leiste ausgeblendet").accessibilityLabel("In der Leiste ausgeblendet")
                        }
                        Spacer(minLength: Space.xs)
                        if !category.isTransfer { Amount(cents: spent[category.uid] ?? 0, flow: .plain).foregroundStyle(.secondary).fixedSize() }
                    }
                    if category.budgetCents > 0 {
                        budget(category, spent[category.uid] ?? 0)
                    } else {
                        Text(category.isTransfer ? "Zählt nicht in der Auswertung" : "Kein Budget").foregroundStyle(.secondary)
                    }
                }
            }
            more(category).frame(height: 32)
            }
            if !children.isEmpty {
                Divider()
                ForEach(children) { child in
                    HStack(alignment: child.budgetCents > 0 ? .top : .center, spacing: Space.sm) {
                    entry(child) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            AmountLine(title: child.name, cents: spent[child.uid] ?? 0, flow: .plain)
                            if child.budgetCents > 0 { budget(child, spent[child.uid] ?? 0) }
                        }
                    }
                    more(child)
                    }
                }
            }
        }
    }

    private func entry(_ category: SpendCategory, @ViewBuilder label: () -> some View) -> some View {
        Button { model.sheet = .category(category.uid) } label: { label().contentShape(.rect) }
            .buttonStyle(.plain)
            .help("Kategorie bearbeiten")
            .contextMenu { actions(category) }
    }

    @ViewBuilder
    private func budget(_ category: SpendCategory, _ spent: Int) -> some View {
        BudgetBar(spent: spent, budget: category.budgetCents, color: CategoryColor.color(category.colorSlot))
        Text(category.isTotalBudget ? "von \(Money.format(category.budgetCents)) gesamt, \(spent > category.budgetCents ? loc("\(Money.format(spent - category.budgetCents)) darüber") : loc("noch \(Money.format(category.budgetCents - spent))"))"
             : spent > category.budgetCents ? "\(Money.format(spent - category.budgetCents)) über dem Budget"
             : "noch \(Money.format(category.budgetCents - spent)) von \(Money.format(category.budgetCents))")
            .foregroundStyle(spent > category.budgetCents ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary))
    }
}

/// Asks before a category goes for good. Used wherever that is possible.
private struct DeletesCategory: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var doomed: SpendCategory?
    let done: () -> Void

    func body(content: Content) -> some View {
        let children = doomed.map { d in model.fetch(SpendCategory.self).filter { $0.parentID == d.uid }.count } ?? 0
        content.confirmationDialog("„\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), titleVisibility: .visible) {
            Button(children > 0 ? "Nur diese Kategorie löschen" : "Kategorie löschen", role: .destructive) { delete(withChildren: false) }
            if children > 0 { Button("Mit \(children == 1 ? loc("1 Unterkategorie") : loc("\(children) Unterkategorien")) löschen", role: .destructive) { delete(withChildren: true) } }
        } message: {
            Text("Die Umsätze bleiben erhalten und haben danach keine Kategorie mehr. Budget und Stichwörter gehen verloren, Regeln für sie ruhen.\(children > 0 ? loc(" Löschst du nur diese, werden ihre Unterkategorien zu Hauptkategorien.") : "")")
        }
    }

    private func delete(withChildren: Bool) {
        guard let id = doomed?.uid else { return }
        doomed = nil
        done()
        model.deleteCategory(id, withChildren: withChildren)
    }
}

extension View {
    func deletesCategory(_ doomed: Binding<SpendCategory?>, done: @escaping () -> Void = {}) -> some View {
        modifier(DeletesCategory(doomed: doomed, done: done))
    }
}

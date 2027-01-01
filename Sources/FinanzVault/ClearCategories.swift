import FinanzVaultKit
import SwiftUI

/// Whose bookings lose their category. The categories themselves stay.
enum CategoryClearing: Equatable { case one(UUID), all }

extension AppModel {
    /// Bookings that carry one of these categories, or any with nil.
    /// The counter bookings of PayPal stay as they are: without a category they would count as income.
    func bookings(carrying categories: Set<UUID>?) -> Set<UUID> {
        Set(fetch(Booking.self).filter { b in !b.isFunding && b.categoryID.map { categories?.contains($0) ?? true } == true }.map(\.uid))
    }
}

/// Asks before many bookings lose their category at once.
private struct ClearsCategories: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo

    func body(content: Content) -> some View {
        let all = model.fetchCategories(for: model.clearing), one = all.first, children = all.dropFirst()
        let own = one.map { model.bookings(carrying: [$0.uid]) } ?? []
        let family = children.isEmpty ? own : model.bookings(carrying: Set(all.map(\.uid)))
        let every = model.clearing == .all ? model.bookings(carrying: nil) : []
        let none = model.clearing == .all ? every.isEmpty : family.isEmpty
        content.confirmationDialog(model.clearing == .all ? "Alle Kategorien von allen Umsätzen entfernen?" : "„\(one?.name ?? "")“ von allen Umsätzen entfernen?",
                                   isPresented: .init(get: { model.clearing != nil }, set: { if !$0 { model.clearing = nil } }), titleVisibility: .visible) {
            if !every.isEmpty { remove(loc("Von \(count(every)) entfernen"), every) }
            if !own.isEmpty { remove(children.isEmpty ? loc("Von \(count(own)) entfernen") : loc("Nur „\(one?.name ?? "")“ von \(count(own))"), own) }
            if family.count > own.count { remove(loc("Mit Unterkategorien von \(count(family))"), family) }
        } message: {
            Text(none ? loc("Kein Umsatz hat diese Kategorie.") : loc("Die Umsätze bleiben erhalten und stehen danach unter „Ohne Kategorie“. Kategorien, Budgets und Regeln bleiben auch.")
                 + (model.clearing == .all ? loc(" Umbuchungen zählen dann als Einnahmen und Ausgaben, bis du sie neu zuordnest.") : "") + undoText)
        }
    }

    private var undoText: String {
        #if os(macOS)
        loc(" Mit ⌘Z machst du es rückgängig.")
        #else
        loc(" Das lässt sich hier nicht rückgängig machen.")
        #endif
    }

    private func count(_ ids: Set<UUID>) -> String { ids.count == 1 ? loc("einem Umsatz") : loc("\(ids.count.formatted(.number.locale(german))) Umsätzen") }

    private func remove(_ title: String, _ ids: Set<UUID>) -> some View {
        Button(title, role: .destructive) { model.setCategory(ids, nil, undo: undo); model.clearing = nil }
    }
}

extension AppModel {
    /// The category and then its subcategories.
    func fetchCategories(for clearing: CategoryClearing?) -> [SpendCategory] {
        guard case .one(let id) = clearing else { return [] }
        let list = fetch(SpendCategory.self)
        return list.filter { $0.uid == id } + list.filter { $0.parentID == id }
    }
}

extension View {
    func clearsCategories() -> some View { modifier(ClearsCategories()) }
}

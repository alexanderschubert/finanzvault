import Foundation
import Testing
@testable import FinanzVaultKit

struct CategoryTreeTests {
    private let food = UUID(), market = UUID(), baker = UUID(), home = UUID(), lost = UUID()
    private var list: [CategoryTree.Node] {
        [.init(id: market, name: "Supermarkt", parent: food), .init(id: home, name: "Wohnen", parent: nil), .init(id: baker, name: "Bäcker", parent: food),
         .init(id: food, name: "Lebensmittel", parent: nil), .init(id: lost, name: "Verwaist", parent: UUID())]
    }

    @Test func orderAndPaths() {
        let tree = CategoryTree(list)
        #expect(tree.ordered.map(tree.path) == ["Lebensmittel", "Lebensmittel › Bäcker", "Lebensmittel › Supermarkt", "Verwaist", "Wohnen"])
        #expect(tree.family(of: food) == [food, market, baker] && tree.family(of: market) == [market])
        #expect(tree.root(of: baker) == food && tree.root(of: lost) == lost && tree.path(of: UUID()).isEmpty)
    }

    /// The tree after a move, as the app would save it.
    private func names(_ nodes: [CategoryTree.Node], _ ids: Set<UUID>, _ spot: CategoryTree.Spot) -> [String]? {
        guard let moves = CategoryTree(nodes).moving(ids, to: spot) else { return nil }
        let new = Dictionary(uniqueKeysWithValues: moves.map { ($0.id, $0) })
        let tree = CategoryTree(nodes.map { n in new[n.id].map { .init(id: n.id, name: n.name, parent: $0.parent, rank: $0.rank) } ?? n })
        return tree.ordered.map(tree.path)
    }

    @Test func movesKeepWhatBelongsTogether() {
        #expect(names(list, [home], .before(food)) == ["Wohnen", "Lebensmittel", "Lebensmittel › Bäcker", "Lebensmittel › Supermarkt", "Verwaist"])
        #expect(names(list, [market], .before(baker)) == ["Lebensmittel", "Lebensmittel › Supermarkt", "Lebensmittel › Bäcker", "Verwaist", "Wohnen"])
        // Several at once keep their order, also into another group.
        #expect(names(list, [market, baker], .into(home)) == ["Lebensmittel", "Verwaist", "Wohnen", "Wohnen › Bäcker", "Wohnen › Supermarkt"])
        #expect(names(list, [lost, home], .before(baker)) == ["Lebensmittel", "Lebensmittel › Verwaist", "Lebensmittel › Wohnen", "Lebensmittel › Bäcker", "Lebensmittel › Supermarkt"])
        #expect(names(list, [baker], .after(food)) == ["Lebensmittel", "Lebensmittel › Supermarkt", "Bäcker", "Verwaist", "Wohnen"])
        // A marked group takes its own along, marked or not.
        #expect(names(list, [food, market], .after(home)) == ["Verwaist", "Wohnen", "Lebensmittel", "Lebensmittel › Bäcker", "Lebensmittel › Supermarkt"])
        #expect(names(list, [market], .top)?.last == "Supermarkt")
    }

    @Test func impossibleMoves() {
        let tree = CategoryTree(list)
        #expect(tree.moving([food], to: .into(home)) == nil)
        #expect(tree.moving([food], to: .after(baker)) == nil)
        #expect(tree.moving([home], to: .into(home)) == nil)
        #expect(tree.moving([home], to: .into(baker)) == nil)
        #expect(tree.moving([home, lost], to: .before(lost)) == nil)
        #expect(tree.moving([UUID()], to: .top) == nil)
    }

    @Test func stepsAndNewCategories() {
        let tree = CategoryTree(list)
        #expect(tree.step([lost, home], by: -1) { _ in true } == .before(food))
        #expect(tree.step([lost], by: 1) { _ in true } == .after(home))
        #expect(tree.step([home], by: -1) { $0 != lost } == .before(food))
        #expect(tree.step([food], by: -1) { _ in true } == nil)
        #expect(tree.step([food, baker], by: 1) { _ in true } == nil)
        // New ones come last, by name.
        let mixed: [CategoryTree.Node] = [.init(id: food, name: "A", parent: nil), .init(id: home, name: "Z", parent: nil, rank: 1), .init(id: lost, name: "B", parent: nil)]
        #expect(CategoryTree(mixed).roots == [home, food, lost])
    }

    @Test func refundsLowerTheMainCategory() {
        let day = Day.parse("10.01.2027")!, entries = [Entry(date: day, cents: -5000, category: market), Entry(date: day, cents: 1000, category: baker), Entry(date: day, cents: -100)]
        let spent = Analysis.spending(CategoryTree(list).rolledUp(entries), from: day, to: day.addingTimeInterval(60))
        #expect(spent == [food: 4000, nil: 100])
    }

    @Test func oldNamesBecomeSubcategories() {
        let old: [CategoryTree.Node] = [.init(id: market, name: "lebensmittel › Supermarkt", parent: nil), .init(id: food, name: "Lebensmittel", parent: nil),
                                        .init(id: lost, name: "Weg › Rest", parent: nil)]
        let new = CategoryTree.split(old)
        #expect(new.map(\.name) == ["Supermarkt", "Lebensmittel", "Weg › Rest"])
        #expect(new.map(\.parent) == [food, nil, nil])
        #expect(CategoryTree.split(new) == new)
    }
}

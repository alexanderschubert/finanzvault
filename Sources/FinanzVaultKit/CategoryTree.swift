import Foundation

/// Main categories with one level below them.
public struct CategoryTree: Sendable {
    public struct Node: Equatable, Sendable {
        public let id: UUID, name: String, parent: UUID?
        /// The place among its neighbors, from 1. 0 means nobody chose one: such categories follow, by name.
        public let rank: Int
        public init(id: UUID, name: String, parent: UUID?, rank: Int = 0) { self.id = id; self.name = name; self.parent = parent; self.rank = rank }
        fileprivate var order: Int { rank == 0 ? .max : rank }
    }

    public static let separator = " › "
    private let nodes: [UUID: Node]
    private let below: [UUID: [Node]]
    /// Main categories in their order.
    public let roots: [UUID]

    public init(_ list: [Node]) {
        let known = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func parent(_ node: Node) -> UUID? { node.parent.flatMap { $0 != node.id && known[$0] != nil ? $0 : nil } }
        func sorted(_ nodes: [Node]) -> [Node] { 
            nodes.sorted { a, b in a.order == b.order ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.order < b.order }
        }
        nodes = known
        below = Dictionary(grouping: known.values.filter { parent($0) != nil }, by: { parent($0)! }).mapValues(sorted)
        roots = sorted(known.values.filter { parent($0) == nil }).map(\.id)
    }

    public func children(of id: UUID) -> [UUID] { (below[id] ?? []).map(\.id) }
    public func root(of id: UUID) -> UUID { nodes[id]?.parent.flatMap { $0 != id && nodes[$0] != nil ? $0 : nil } ?? id }
    /// The category and everything below it.
    public func family(of id: UUID) -> Set<UUID> { Set([id] + children(of: id)) }

    /// "Lebensmittel › Supermarkt", or only the name of a main category.
    public func path(of id: UUID) -> String {
        guard let node = nodes[id] else { return "" }
        let top = root(of: id)
        return top == id ? node.name : (nodes[top]?.name ?? "") + Self.separator + node.name
    }

    /// Every category, each main one followed by its own.
    public var ordered: [UUID] { roots.flatMap { [$0] + children(of: $0) } }

    public enum Spot: Equatable, Sendable { case before(UUID), after(UUID), into(UUID), top }
    public struct Move: Equatable, Sendable {
        public let id: UUID, parent: UUID?, rank: Int
        public init(id: UUID, parent: UUID?, rank: Int) { self.id = id; self.parent = parent; self.rank = rank }
    }

    /// Where everything stands after moving these categories, nil when it is not
    /// possible. Subcategories go along with their main category. What has some
    /// itself stays a main category, since there is only one level below.
    public func moving(_ ids: Set<UUID>, to spot: Spot) -> [Move]? {
        func parent(_ id: UUID) -> UUID? { root(of: id) == id ? nil : root(of: id) }
        let moved = ordered.filter { ids.contains($0) && !(parent($0).map(ids.contains) ?? false) }
        guard !moved.isEmpty else { return nil }
        let target: UUID?, next: UUID?
        switch spot {
        case .into(let id):
            guard nodes[id] != nil, parent(id) == nil else { return nil }
            (target, next) = (id, nil)
        case .top: (target, next) = (nil, nil)
        case .before(let id), .after(let id):
            // Between the moved ones is where they already are.
            guard nodes[id] != nil, !moved.contains(id) else { return nil }
            target = parent(id)
            let list = siblings(target).filter { $0 == id || !moved.contains($0) }
            let index = list.firstIndex(of: id)! + (spot == .after(id) ? 1 : 0)
            next = index < list.count ? list[index] : nil
        }
        if let target, moved.contains(target) || moved.contains(where: { !children(of: $0).isEmpty }) { return nil }
        var list = siblings(target).filter { !moved.contains($0) }
        list.insert(contentsOf: moved, at: next.flatMap(list.firstIndex(of:)) ?? list.count)
        return list.enumerated().map { Move(id: $1, parent: target, rank: $0 + 1) }
    }

    private func siblings(_ parent: UUID?) -> [UUID] { parent.map(children) ?? roots }

    /// The spot one step up (-1) or down (1) for neighbors, among those that `shown` keeps.
    public func step(_ ids: Set<UUID>, by step: Int, shown: (UUID) -> Bool) -> Spot? {
        guard let first = ids.first, Set(ids.map { root(of: $0) == $0 ? nil : root(of: $0) }).count == 1 else { return nil }
        let list = siblings(root(of: first) == first ? nil : root(of: first)).filter { shown($0) || ids.contains($0) }
        let places = list.indices.filter { ids.contains(list[$0]) }
        guard let top = places.first, let bottom = places.last else { return nil }
        if step < 0 { return top > 0 ? .before(list[top - 1]) : nil }
        return bottom + 1 < list.count ? .after(list[bottom + 1]) : nil
    }

    /// Entries counted for the main category.
    public func rolledUp(_ entries: [Entry]) -> [Entry] {
        entries.map { Entry(date: $0.date, cents: $0.cents, category: $0.category.map(root)) }
    }

    /// Turns names like "Lebensmittel › Supermarkt" into real subcategories,
    /// where the main category exists.
    public static func split(_ list: [Node]) -> [Node] {
        let tops = Dictionary(list.filter { !$0.name.contains(separator) }.map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { a, _ in a })
        return list.map { node in
            guard node.parent == nil, let range = node.name.range(of: separator),
                  let top = tops[node.name[..<range.lowerBound].lowercased()] else { return node }
            let name = String(node.name[range.upperBound...])
            return name.isEmpty ? node : Node(id: node.id, name: name, parent: top, rank: node.rank)
        }
    }
}

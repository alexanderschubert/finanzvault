import FinanzVaultKit
import Foundation

/// The statements of one account, newest first.
struct StatementGroup: Identifiable {
    let id: String
    let title: String
    let account: Account?
    let items: [StatementInfo]

    /// In the order of the accounts. Deleted accounts keep their name and come after them, statements without one last.
    static func make(_ list: [StatementInfo], accounts: [Account]) -> [StatementGroup] {
        var ranks: [UUID: Int] = [:]
        for (rank, account) in accounts.enumerated() { ranks[account.uid] = rank }
        let parts = Dictionary(grouping: list) { item -> String in
            if let id = item.account, ranks[id] != nil { return id.uuidString }
            return "name:\(item.accountName)"
        }
        var out: [(rank: Int, group: StatementGroup)] = []
        for (key, items) in parts {
            let rank = items[0].account.flatMap { ranks[$0] }, account = rank.map { accounts[$0] }
            let name = account?.name ?? items[0].accountName
            let sorted = items.sorted { a, b in a.day == b.day ? (a.number ?? 0) > (b.number ?? 0) : a.day > b.day }
            out.append((rank ?? (name.isEmpty ? .max : .max - 1), StatementGroup(id: key, title: name.isEmpty ? "Ohne Konto" : name, account: account, items: sorted)))
        }
        out.sort { a, b in a.rank == b.rank ? a.group.title.localizedStandardCompare(b.group.title) == .orderedAscending : a.rank < b.rank }
        return out.map(\.group)
    }

    /// Where an arrow key leads. Up and down keep the column, also into the next box.
    static func next(from id: UUID?, in groups: [StatementGroup], columns: Int, across: Int, down: Int) -> UUID? {
        guard let g = groups.firstIndex(where: { $0.items.contains { $0.id == id } }), let i = groups[g].items.firstIndex(where: { $0.id == id }) else { return groups.first?.items.first?.id }
        if across != 0 {
            let flat = groups.flatMap(\.items), now = flat.firstIndex { $0.id == id }! + across
            return flat.indices.contains(now) ? flat[now].id : nil
        }
        let items = groups[g].items, column = i % columns, row = i / columns + down
        if row >= 0, row <= (items.count - 1) / columns { return items[min(row * columns + column, items.count - 1)].id }
        guard groups.indices.contains(g + down) else { return nil }
        let other = groups[g + down].items
        return other[min(down > 0 ? column : (other.count - 1) / columns * columns + column, other.count - 1)].id
    }
}

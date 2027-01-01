import FinanzVaultKit
import Foundation

/// The statements of one account, newest first.
struct StatementGroup: Identifiable {
    let id: String
    let title: String
    let account: Account?
    let items: [StatementInfo]
    /// Statements first, then other letters of the bank.
    var parts: [Part] {
        let split = Dictionary(grouping: items, by: \.isNotice)
        return [false, true].compactMap { kind in split[kind].map { Part(id: id + (kind ? ".notices" : ""), isNotice: kind, items: $0) } }
    }
    struct Part: Identifiable {
        let id: String, isNotice: Bool, items: [StatementInfo]
        var title: String { isNotice ? loc("Mitteilungen") : loc("Kontoauszüge") }
    }
    /// Without the split, for one part of it.
    func only(_ part: Part) -> StatementGroup { StatementGroup(id: part.id, title: title, account: account, items: part.items) }

    /// "3 Auszüge, 2 Mitteilungen"
    static func count(_ items: [StatementInfo]) -> String {
        let notices = items.count(where: \.isNotice), statements = items.count - notices
        var out: [String] = []
        if statements > 0 || notices == 0 { out.append(statements == 1 ? loc("1 Auszug") : loc("\(statements) Auszüge")) }
        if notices > 0 { out.append(notices == 1 ? loc("1 Mitteilung") : loc("\(notices) Mitteilungen")) }
        return out.joined(separator: ", ")
    }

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
            out.append((rank ?? (name.isEmpty ? .max : .max - 1), StatementGroup(id: key, title: name.isEmpty ? loc("Ohne Konto") : name, account: account, items: sorted)))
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

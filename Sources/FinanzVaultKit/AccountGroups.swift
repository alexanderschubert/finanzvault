import Foundation

/// Accounts sorted into groups by the name each account carries. A group
/// exists as long as an account is in it, so none can be left over empty.
public struct AccountGroups: Equatable, Sendable {
    public struct Group: Equatable, Sendable, Identifiable {
        public let name: String
        public var accounts: [UUID]
        public var id: String { name }
    }
    public private(set) var loose: [UUID] = []
    /// In the order of their first accounts.
    public private(set) var groups: [Group] = []

    public init(_ accounts: [(id: UUID, group: String)]) {
        for account in accounts {
            if account.group.isEmpty { loose.append(account.id) }
            else if let i = groups.firstIndex(where: { $0.name == account.group }) { groups[i].accounts.append(account.id) }
            else { groups.append(.init(name: account.group, accounts: [account.id])) }
        }
    }

    /// Accounts without a group, together by bank. Two of one bank are needed for a part of their own,
    /// the others stay in `rest`. Every account appears once, in its order.
    public static func byBank(_ accounts: [(id: UUID, bank: String)]) -> (banks: [Group], rest: [UUID]) {
        var banks: [(key: String, group: Group)] = []
        for account in accounts {
            let key = Provider.find(in: account.bank)?.id ?? CategoryRule.fold(account.bank).trimmingCharacters(in: .whitespaces)
            if key.isEmpty { continue }
            if let i = banks.firstIndex(where: { $0.key == key }) { banks[i].group.accounts.append(account.id) } else { banks.append((key, Group(name: account.bank.trimmingCharacters(in: .whitespaces), accounts: [account.id]))) }
        }
        let big = banks.map(\.group).filter { $0.accounts.count > 1 }, taken = Set(big.flatMap(\.accounts))
        return (big, accounts.map(\.id).filter { !taken.contains($0) })
    }

    /// Every account from top to bottom, as the sidebar shows them.
    public var order: [UUID] { loose + groups.flatMap(\.accounts) }

    /// The accounts beside this one: its group, or those without one.
    public func siblings(of id: UUID) -> [UUID] { groups.first { $0.accounts.contains(id) }?.accounts ?? loose }

    /// The new order after moving within the same list.
    public func moving(_ id: UUID, by step: Int) -> [UUID]? {
        let list = siblings(of: id)
        guard let i = list.firstIndex(of: id), list.indices.contains(i + step) else { return nil }
        var all = order
        all.swapAt(all.firstIndex(of: id)!, all.firstIndex(of: list[i + step])!)
        return all
    }

    /// The new order after moving a whole group.
    public func moving(group name: String, by step: Int) -> [UUID]? {
        guard let i = groups.firstIndex(where: { $0.name == name }), groups.indices.contains(i + step) else { return nil }
        var copy = self
        copy.groups.swapAt(i, i + step)
        return copy.order
    }

    /// The new order after dragging rows within one list.
    public func replacing(_ old: [UUID], with new: [UUID]) -> [UUID] {
        var rest = new[...]
        let members = Set(old)
        return order.map { members.contains($0) ? rest.popFirst() ?? $0 : $0 }
    }

    // MARK: Moving between the parts of the sidebar

    public struct Member: Equatable, Sendable {
        public var id: UUID, group: String, bank: String
        public init(id: UUID, group: String, bank: String) { (self.id, self.group, self.bank) = (id, group, bank) }
    }
    /// A group the person made, or one that is there only because of the bank.
    public struct Part: Equatable, Sendable {
        public var name: String, isGroup: Bool, accounts: [UUID]
    }

    /// What the sidebar shows from top to bottom. `rest` is the name for the accounts that stand alone.
    public static func parts(_ all: [Member], byBank isByBank: Bool, rest: String) -> [Part] {
        let made = AccountGroups(all.map { ($0.id, $0.group) }), groups = made.groups.map { Part(name: $0.name, isGroup: true, accounts: $0.accounts) }
        let loose = Set(made.loose)
        guard isByBank else { return [Part(name: rest, isGroup: false, accounts: made.loose)].filter { !$0.accounts.isEmpty } + groups }
        let banks = self.byBank(all.filter { loose.contains($0.id) }.map { ($0.id, $0.bank) })
        return groups + banks.banks.map { Part(name: $0.name, isGroup: false, accounts: $0.accounts) } + (banks.rest.isEmpty ? [] : [Part(name: rest, isGroup: false, accounts: banks.rest)])
    }

    /// The order and the groups after an account was dropped beside another one, or at the end of a part.
    /// Parts that exist only because of the bank cannot hold any account: where that is needed, all parts
    /// become groups with the names they already have. So everything else stays where it is.
    public static func dropping(_ id: UUID, at spot: Spot, _ all: [Member], byBank: Bool, rest: String) -> [Member]? {
        var parts = parts(all, byBank: byBank, rest: rest)
        guard let from = parts.firstIndex(where: { $0.accounts.contains(id) }), let to = parts.firstIndex(where: { part in
            switch spot {
            case .before(let other), .after(let other): part.accounts.contains(other)
            case .end(let name): part.name == name
            }
        }) else { return nil }
        if case .before(id) = spot { return nil }
        if case .after(id) = spot { return nil }
        let old = parts
        parts[from].accounts.removeAll { $0 == id }
        let list = parts[to].accounts
        let index = switch spot {
        case .before(let other): list.firstIndex(of: other) ?? 0
        case .after(let other): (list.firstIndex(of: other) ?? list.count - 1) + 1
        case .end: list.count
        }
        parts[to].accounts.insert(id, at: index)
        if parts == old { return nil }
        func members(_ name: (Part, UUID) -> String) -> [Member] {
            parts.flatMap { part in part.accounts.compactMap { one in all.first { $0.id == one }.map { Member(id: one, group: name(part, one), bank: $0.bank) } } }
        }
        let simple = members { part, _ in part.isGroup ? part.name : "" }
        let want = parts.filter { !$0.accounts.isEmpty }
        return Self.parts(simple, byBank: byBank, rest: rest) == want ? simple : members { part, _ in part.name }
    }
    public enum Spot: Equatable, Sendable { case before(UUID), after(UUID), end(String) }

    /// A whole part one step up (-1) or down (1).
    public static func moving(part name: String, by step: Int, _ all: [Member], byBank: Bool, rest: String) -> [Member]? {
        var parts = parts(all, byBank: byBank, rest: rest)
        guard let i = parts.firstIndex(where: { $0.name == name }), parts.indices.contains(i + step) else { return nil }
        parts.swapAt(i, i + step)
        return parts.flatMap { part in part.accounts.compactMap { one in all.first { $0.id == one }.map { Member(id: one, group: part.name, bank: $0.bank) } } }
    }
}

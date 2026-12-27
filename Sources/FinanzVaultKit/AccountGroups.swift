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
}

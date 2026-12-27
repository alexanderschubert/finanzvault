import Foundation

/// Gives categories without a chosen color one of a few fixed colors.
public enum ColorSpread {
    /// The biggest categories choose first, so they get different colors.
    /// `taken` holds the slots of categories that keep theirs.
    public static func assign(_ list: [(id: UUID, spent: Int)], taken: [Int], slots: Int) -> [UUID: Int] {
        var load = [Int](repeating: 0, count: slots)
        for slot in taken { load[slot % slots] += 1 }
        var result: [UUID: Int] = [:]
        for item in list.sorted(by: { ($1.spent, $0.id.uuidString) < ($0.spent, $1.id.uuidString) }) {
            let slot = load.indices.min { (load[$0], $0) < (load[$1], $1) } ?? 0
            load[slot] += 1
            result[item.id] = slot
        }
        return result
    }
}

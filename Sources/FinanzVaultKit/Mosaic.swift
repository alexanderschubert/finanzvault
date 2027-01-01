import Foundation

/// Tiles of different widths in rows without gaps.
public enum Mosaic {
    /// How many sixths of a row a tile wants. A row that is not full stretches its tiles.
    public static let full = 6

    /// The tiles of each row, in their order. A tile that no longer fits begins the next row.
    public static func rows(_ units: [Int]) -> [[Int]] {
        var out: [[Int]] = [], used = 0
        for (i, unit) in units.enumerated() {
            let unit = min(max(1, unit), full)
            if out.isEmpty || used + unit > full { out.append([]); used = 0 }
            out[out.count - 1].append(i)
            used += unit
        }
        return out
    }
}

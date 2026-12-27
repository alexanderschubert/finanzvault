import Foundation
import Testing
@testable import FinanzVaultKit

struct ColorSpreadTests {
    @Test func biggestGetDifferentColors() {
        let list = (0..<20).map { (id: UUID(), spent: $0 * 100) }
        let slots = ColorSpread.assign(list, taken: [], slots: 8)
        #expect(Set(list.suffix(8).map { slots[$0.id]! }).count == 8)
        #expect(slots.count == 20 && slots.values.allSatisfy { (0..<8).contains($0) })
        #expect(slots == ColorSpread.assign(list.reversed(), taken: [], slots: 8))
    }

    @Test func takenColorsComeLast() {
        let list = (0..<3).map { (id: UUID(), spent: 10 - $0) }
        let slots = ColorSpread.assign(list, taken: [0, 1, 2, 3, 4], slots: 8)
        #expect(list.map { slots[$0.id]! } == [5, 6, 7])
    }
}

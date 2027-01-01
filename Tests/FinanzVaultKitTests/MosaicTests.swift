@testable import FinanzVaultKit
import Testing

struct MosaicTests {
    @Test func tilesFillRowsInTheirOrder() {
        #expect(Mosaic.rows([6, 3, 3, 6, 2, 2, 2]) == [[0], [1, 2], [3], [4, 5, 6]])
        // What does not fit begins a new row, and nothing gets lost.
        #expect(Mosaic.rows([3, 6, 2]) == [[0], [1], [2]] && Mosaic.rows([2, 3, 3]) == [[0, 1], [2]])
        #expect(Mosaic.rows([]).isEmpty && Mosaic.rows([99, 0]) == [[0], [1]])
        #expect(Mosaic.rows(Array(repeating: 2, count: 7)).flatMap(\.self) == Array(0..<7))
    }
}

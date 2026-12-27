@testable import FinanzVaultKit
import Foundation
import Testing

struct TotalBudgetTests {
    let trip = UUID(), hotel = UUID(), other = UUID()
    func day(_ text: String) -> Date { Day.parse(text)! }

    @Test func countsTheWholeFamilyOverYears() {
        let list = [Entry(date: day("01.03.2025"), cents: -10_000, category: trip), Entry(date: day("01.06.2026"), cents: -20_000, category: hotel),
                    Entry(date: day("02.06.2026"), cents: -5_000, category: other), Entry(date: day("03.06.2026"), cents: -700)]
        #expect(Analysis.paid(list, in: [trip, hotel], since: nil, now: day("01.07.2026")) == 30_000)
        #expect(Analysis.paid(list, in: [trip, hotel], since: day("01.01.2026"), now: day("01.07.2026")) == 20_000)
        #expect(Analysis.paid(list, in: [trip, hotel], since: day("01.06.2026"), now: day("01.07.2026")) == 20_000)
    }

    @Test func futureBookingsAreNotPaidYet() {
        let list = [Entry(date: day("01.06.2026"), cents: -100, category: trip), Entry(date: day("01.08.2026"), cents: -900, category: trip)]
        #expect(Analysis.paid(list, in: [trip], since: nil, now: day("01.07.2026")) == 100)
    }

    @Test func refundsLowerIt() {
        let list = [Entry(date: day("01.06.2026"), cents: -1_000, category: trip), Entry(date: day("02.06.2026"), cents: 400, category: trip)]
        #expect(Analysis.paid(list, in: [trip], since: nil, now: day("01.07.2026")) == 600)
        #expect(Analysis.paid([list[1]], in: [trip], since: nil, now: day("01.07.2026")) == 0)
    }
}

import Foundation
import Testing
@testable import FinanzVaultKit

struct BookingPeriodTests {
    private func d(_ s: String) -> Date { Day.parse(s)! }

    @Test func ranges() {
        let now = d("23.12.2026").addingTimeInterval(3600 * 20)
        #expect(BookingPeriod.all.range(now: now) == nil)
        #expect(BookingPeriod.lastDays(30).range(now: now) == d("24.11.2026")..<d("24.12.2026"))
        #expect(BookingPeriod.month(d("15.02.2027")).range() == d("01.02.2027")..<d("01.03.2027"))
        #expect(BookingPeriod.year(now).range() == d("01.01.2026")..<d("01.01.2027"))
        #expect(BookingPeriod.day(now).range()?.contains(d("23.12.2026")) == true)
        #expect(BookingPeriod.day(now).range()?.contains(d("24.12.2026")) == false)
    }

    private var entries: [Entry] {
        [("10.10.2026", 5000), ("10.10.2026", -1000), ("05.12.2026", -7000), ("20.01.2027", 900)].map { Entry(date: d($0.0), cents: $0.1) }
    }

    @Test func monthsWithoutBookingsKeepTheBalance() {
        let ends = Analysis.monthEnds(entries, opening: 100, now: d("23.12.2026"))
        #expect(ends.map { Day.text($0.day) } == ["01.10.2026", "01.11.2026", "01.12.2026"])
        // The booking in January lies ahead and does not count yet.
        #expect(ends.map(\.cents) == [4100, 4100, -2900])
        #expect(Analysis.monthSums(entries, now: d("23.12.2026")).map(\.cents) == [4000, 0, -7000])
        #expect(Analysis.monthEnds([], opening: 100).isEmpty)
    }

    @Test func dayEnds() {
        let ends = Analysis.dayEnds(entries, opening: 100)
        #expect(ends == [d("10.10.2026"): 4100, d("05.12.2026"): -2900, d("20.01.2027"): -2000])
    }

    @Test func iban() {
        #expect(IBAN.format("de00 1234567890 12345678") == "DE00 1234 5678 9012 3456 78")
        #expect(IBAN.format("").isEmpty)
    }
}

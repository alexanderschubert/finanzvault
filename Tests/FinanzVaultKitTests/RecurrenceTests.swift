import Foundation
import Testing
@testable import FinanzVaultKit

struct RecurrenceTests {
    private func d(_ s: String) -> Date { Day.parse(s)! }

    @Test func monthEndDoesNotDrift() {
        let r = Recurrence(months: 1, anchor: 31)
        #expect(r.due(from: d("31.01.2027"), today: d("30.04.2027")).dates.map(Day.text)
                == ["31.01.2027", "28.02.2027", "31.03.2027", "30.04.2027"])
    }

    @Test(arguments: [(0, "08.01.2027"), (1, "01.02.2027"), (3, "01.04.2027"), (6, "01.07.2027"), (12, "01.01.2028")])
    func steps(months: Int, expected: String) {
        #expect(Day.text(Recurrence(months: months, anchor: 1).next(after: d("01.01.2027"))) == expected)
    }

    @Test func leapYear() {
        let r = Recurrence(months: 12, anchor: 29)
        #expect(Day.text(r.next(after: d("29.02.2028"))) == "28.02.2029")
        #expect(Day.text(r.next(after: d("28.02.2031"))) == "29.02.2032")
    }

    @Test func weeklyAcrossSummerTime() {
        let r = Recurrence(months: 0, anchor: 1)
        #expect(r.due(from: d("22.03.2027"), today: d("05.04.2027")).dates.map(Day.text) == ["22.03.2027", "29.03.2027", "05.04.2027"])
    }

    @Test func endIsIncluded() {
        let r = Recurrence(months: 1, anchor: 1, end: d("01.02.2027"))
        let due = r.due(from: d("01.01.2027"), today: d("01.06.2027"))
        #expect(due.dates.count == 2)
        #expect(r.isOver(at: due.next))
        #expect(Recurrence(months: 1, anchor: 1).due(from: d("02.01.2027"), today: d("01.01.2027")).dates.isEmpty)
    }

    @Test func perMonth() {
        #expect(Recurrence(months: 0, anchor: 1).perMonth(-1200) == -5200)
        #expect(Recurrence(months: 12, anchor: 1).perMonth(-12000) == -1000)
    }

    @Test func matchTakesTheClosest() {
        let a = UUID(), b = UUID(), c = UUID()
        let list = [(id: a, date: d("05.01.2027"), cents: -999), (id: b, date: d("02.01.2027"), cents: -999), (id: c, date: d("01.01.2027"), cents: -998)]
        #expect(Recurrence.match(-999, on: d("01.01.2027"), days: 5, in: list) == b)
        #expect(Recurrence.match(-999, on: d("12.01.2027"), days: 5, in: list) == nil)
    }
}

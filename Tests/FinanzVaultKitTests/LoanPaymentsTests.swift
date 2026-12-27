import Foundation
import Testing
@testable import FinanzVaultKit

struct LoanPaymentsTests {
    let schedule = LoanTerms(principal: 120_000, yearlyRate: 0, installment: 10_000, first: Day.parse("01.01.2026")!).schedule()!
    let now = Day.parse("20.06.2026")!, car = UUID()

    func pay(_ day: String, _ cents: Int, _ text: String = "Radhaus Rate", _ category: UUID? = nil) -> LoanPayments.Payment {
        .init(id: UUID(), text: text, cents: cents, date: Day.parse(day)!, category: category)
    }
    func find(_ list: [LoanPayments.Payment]?, categories: Set<UUID>? = nil, marks: LoanMarks = .init("")) -> [Int: LoanPayments.State] {
        LoanPayments.find(schedule, list, names: ["Fahrrad", "Radhaus"], categories: categories, marks: marks, now: now)
    }

    @Test func bookingsTickTheirInstallments() {
        let march = pay("02.03.2026", 10_000), april = pay("31.03.2026", 10_000), june = pay("10.06.2026", 10_500)
        let found = find([june, march, april])
        #expect(found[3] == .paid(march) && found[4] == .paid(april) && found[6] == .paid(june))
        // Before the first booking nobody knows, after it one is missing.
        #expect(found[1] == .assumed && found[2] == .assumed && found[5] == .open && found[7] == .upcoming)
    }

    @Test func onlyFittingBookingsCount() {
        #expect(find([pay("20.03.2026", 10_000)])[3] == .assumed)
        #expect(find([pay("02.03.2026", 13_000)])[3] == .assumed)
        let bare = pay("03.03.2026", 10_000, "Irgendwer"), far = pay("09.04.2026", 10_000, "Irgendwer")
        let found = find([bare, far])
        #expect(found[3] == .paid(bare) && found[4] == .open)
        // A common word is no name.
        let wrong = LoanPayments.find(schedule, [pay("02.03.2026", 9_500, "Sparkasse Entgelt")], names: ["Kredit", "Sparkasse"], now: now)
        #expect(wrong[3] == .assumed)
    }

    @Test func aCategoryDecides() {
        let own = pay("03.03.2026", 9_000, "Irgendwer", car), other = pay("01.04.2026", 10_000)
        let found = find([own, other], categories: [car])
        #expect(found[3] == .paid(own) && found[4] == .open)
    }

    @Test func thePersonHasTheLastWord() {
        let march = pay("02.03.2026", 10_000), odd = pay("25.04.2026", 4_200, "Bar", nil)
        var marks = LoanMarks("")
        marks[schedule[2].date] = .open
        marks[schedule[3].date] = .booking(odd.id)
        marks[schedule[4].date] = .paid
        #expect(LoanMarks(marks.text) == marks)
        let found = find([march, odd], marks: marks)
        #expect(found[3] == .open && found[4] == .paid(odd) && found[5] == .ticked)
        // Every booking pays one installment.
        marks[schedule[5].date] = .booking(odd.id)
        #expect(marks[schedule[3].date] == nil && marks.bookings == [odd.id])
        marks[schedule[5].date] = nil
        #expect(marks[schedule[5].date] == nil)
        // Its booking was deleted: the search goes on.
        marks[schedule[2].date] = .booking(UUID())
        #expect(find([march], marks: marks)[3] == .paid(march))
    }

    @Test func withoutBookingsTheDateDecides() {
        let found = find(nil)
        #expect((1...6).allSatisfy { found[$0] == .assumed } && found[7] == .upcoming)
        // A few days are not late yet.
        let early = LoanPayments.find(schedule, [pay("01.05.2026", 10_000)], names: ["Radhaus"], now: Day.parse("04.06.2026")!)
        #expect(early[6] == .due && early[6]?.isSettled == false)
    }
}

struct SmallCreditTests {
    private func plan(_ price: Int, _ count: Int, step: Int = 0, fee: Int? = nil, rate: Int = 0, extras: [LoanTerms.Extra] = []) -> [Installment]? {
        LoanTerms(principal: price, yearlyRate: 0, installment: rate, first: Day.parse("31.01.2026")!, extras: extras, plan: .init(count: count, stepDays: step, fee: fee)).schedule()
    }

    @Test func evenPayments() throws {
        let rows = try #require(plan(100_00, 3))
        #expect(rows.map(\.amount) == [33_33, 33_33, 33_34] && rows.map(\.interest) == [0, 0, 0] && rows.last?.remaining == 0)
        #expect(rows.map { Day.text($0.date) } == ["31.01.2026", "28.02.2026", "31.03.2026"])
        #expect(try #require(plan(60_00, 3, step: 14)).map { Day.text($0.date) } == ["31.01.2026", "14.02.2026", "28.02.2026"])
        // Pay in 30 days: one payment.
        #expect(plan(49_99, 1)?.map(\.amount) == [49_99])
    }

    @Test func feesAreSpread() throws {
        let rows = try #require(plan(1_000_00, 12, fee: 59_48))
        #expect(rows.reduce(0) { $0 + $1.amount } == 1_059_48 && rows.reduce(0) { $0 + $1.interest } == 59_48 && rows.reduce(0) { $0 + $1.principal } == 1_000_00)
        // Only the payment is known: the rest is fees.
        let known = try #require(plan(1_000_00, 12, rate: 88_29))
        #expect(known.allSatisfy { $0.amount == 88_29 } && known.reduce(0) { $0 + $1.interest } == 59_48)
        // Both are known: the last payment evens it out.
        #expect(plan(1_000_00, 12, fee: 59_48, rate: 88_30)?.map(\.amount).last == 88_18)
    }

    @Test func payingEarlyEndsThePlan() throws {
        let rows = try #require(plan(100_00, 4, extras: [.init(date: Day.parse("10.02.2026")!, cents: 50_00)]))
        #expect(rows.map(\.amount) == [25_00, 25_00] && rows[1].extra == 50_00 && rows[1].remaining == 0)
    }

    @Test func nonsenseHasNoPlan() {
        #expect(plan(0, 3) == nil && plan(100_00, 0) == nil && plan(100_00, 3, rate: 60_00)?.count == 3 && plan(100_00, 3, fee: 0, rate: 60_00) == nil && plan(100_00, 3, fee: -1) == nil)
    }

    @Test func marksOfShortStepsNeedTheDay() throws {
        let rows = try #require(plan(60_00, 3, step: 14))
        var marks = LoanMarks("", daily: true)
        marks[rows[1].date] = .paid
        #expect(marks[rows[2].date] == nil && LoanMarks(marks.text, daily: true)[rows[1].date] == .paid)
    }

    @Test func onlyTheExactAmountCounts() throws {
        let rows = try #require(plan(75_00, 3)), now = Day.parse("05.04.2026")!
        func pay(_ day: String, _ cents: Int, _ text: String) -> LoanPayments.Payment { .init(id: UUID(), text: text, cents: cents, date: Day.parse(day)!, category: nil) }
        let right = pay("02.02.2026", 25_00, "PayPal Europe"), near = pay("28.02.2026", 24_00, "PayPal Europe"), nameless = pay("31.03.2026", 25_00, "Bäcker")
        let found = LoanPayments.find(rows, [right, near, nameless], names: ["Kopfhörer", "PayPal"], isExact: true, now: now)
        #expect(found[1] == .paid(right) && found[2] == .open && found[3] == .due)
    }
}

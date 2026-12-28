import Foundation
import Testing
@testable import FinanzVaultKit

struct CardTermsTests {
    private func d(_ s: String) -> Date { Day.parse(s)! }
    private func e(_ day: String, _ cents: Int, transfer: Bool = false) -> CardTerms.Entry { .init(id: UUID(), date: d(day), cents: cents, isTransfer: transfer) }
    private func text(_ p: CardTerms.Period) -> [String] { [p.start, p.end].map(Day.text) + [p.due.map(Day.text) ?? "-"] }

    @Test func periods() throws {
        let card = try #require(CardTerms(billingDay: 15, dueDay: 28))
        #expect(text(card.period(for: d("20.08.2026"))) == ["16.08.2026", "15.09.2026", "28.09.2026"])
        #expect(text(card.period(for: d("15.09.2026"))) == ["16.08.2026", "15.09.2026", "28.09.2026"])
        #expect(text(try #require(CardTerms(billingDay: 20, dueDay: 5)).period(for: d("21.12.2026"))) == ["21.12.2026", "20.01.2027", "05.02.2027"])
        #expect(CardTerms(billingDay: 0, dueDay: 5) == nil)
    }

    @Test func shortMonthsLeaveNoGap() throws {
        let card = try #require(CardTerms(billingDay: 31, dueDay: 0))
        #expect(text(card.period(for: d("10.02.2027"))) == ["01.02.2027", "28.02.2027", "-"])
        #expect(text(card.period(for: d("01.03.2027"))) == ["01.03.2027", "31.03.2027", "-"])
        var day = d("01.01.2027")
        for _ in 0..<800 {
            #expect(card.period(for: day).contains(day))
            day = Day.calendar.date(byAdding: .day, value: 1, to: day)!
        }
    }

    @Test func statementsAndPayment() throws {
        let card = try #require(CardTerms(billingDay: 20, dueDay: 5))
        let entries = [e("01.11.2026", -5000), e("20.11.2026", -2500), e("25.11.2026", 500), e("05.12.2026", 7500), e("10.12.2026", -3000), e("22.12.2026", -1000)]
        let list = card.statements(entries, count: 3, now: d("23.12.2026"))
        // The payment on 5 December is not marked as a transfer and still no refund.
        #expect(list.map(\.cents) == [1000, 2500, 7500])
        #expect(list.map(\.isClosed) == [false, true, true])
        #expect(list[2].paidOn == d("05.12.2026") && list[1].paidOn == nil)
        #expect(CardTerms.next(list, now: d("23.12.2026"))?.cents == 2500)
        #expect(CardTerms.next(list, now: d("06.01.2027"))?.cents == 1000)
    }

    @Test func transfersAndFutureDoNotCount() throws {
        let card = try #require(CardTerms(billingDay: 20, dueDay: 5))
        let list = card.statements([e("21.12.2026", -100), e("22.12.2026", 900, transfer: true), e("30.12.2026", -700)], count: 2, now: d("23.12.2026"))
        #expect(list[0].cents == 100)
        #expect(list[1].isSettled && list[1].cents == 0)
        #expect(CardTerms.next(card.statements([], count: 2, now: d("23.12.2026"))) == nil)
    }

    /// Closed on the 6th, paid on the 20th, as many cards do.
    private var year: [CardTerms.Entry] {
        [e("02.09.2026", -1_000), e("06.09.2026", -2_000), e("07.09.2026", -300), e("20.09.2026", 3_000, transfer: true), e("28.09.2026", -4_000), e("06.10.2026", -50),
         e("07.10.2026", -700), e("20.10.2026", 4_350, transfer: true), e("01.11.2026", -80), e("08.11.2026", -900), e("20.11.2026", 780, transfer: true), e("03.12.2026", -60)]
    }

    @Test func theBookingsTellTheDay() throws {
        let year = year
        let card = try #require(CardTerms.detect(year, now: d("10.12.2026")))
        #expect(card.billingDay == 6 && card.dueDay == 20)
        let list = card.statements(year, count: 4, now: d("10.12.2026"))
        #expect(list.map(\.cents) == [0, 960, 780, 4_350] && list.map(\.isSettled) == [false, false, true, true])
        #expect(list[2].payment == year[10].id && CardTerms.next(list, now: d("10.12.2026"))?.period.due == d("20.12.2026"))
        #expect(CardTerms.detect([e("01.11.2026", -80), e("20.11.2026", 80, transfer: true)], now: d("10.12.2026")) == nil)
        #expect(CardTerms.detect(year.filter { !$0.isTransfer }, now: d("10.12.2026")) == nil)
    }

    @Test func aBillThatClosedOnAnotherDay() throws {
        let card = try #require(CardTerms(billingDay: 20, dueDay: 5))
        // In November the bill closed on the 18th: what came on the 19th is on the next one.
        let entries = [e("10.11.2026", -5_000), e("19.11.2026", -700), e("05.12.2026", 5_000, transfer: true), e("10.12.2026", -300)]
        let list = card.statements(entries, count: 3, now: d("23.12.2026"))
        #expect(list.map(\.cents) == [0, 1_000, 5_000] && list[2].paidOn == d("05.12.2026") && list[1].period.start == d("19.11.2026"))
    }

    @Test func anotherAmountWasPaid() throws {
        let card = try #require(CardTerms(billingDay: 20, dueDay: 5))
        let list = card.statements([e("10.11.2026", -5_000), e("05.12.2026", 2_000, transfer: true)], count: 2, now: d("10.12.2026"))
        #expect(list[1].cents == 5_000 && list[1].paid == 2_000 && list[1].paidOn == d("05.12.2026") && !list[1].isSettled)
    }
}

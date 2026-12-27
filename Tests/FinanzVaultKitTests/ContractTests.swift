import Foundation
import Testing
@testable import FinanzVaultKit

struct ContractTests {
    private let giro = UUID(), wallet = UUID(), now = Day.parse("26.12.2026")!
    private func pay(_ day: String, _ cents: Int, _ payee: String, _ purpose: String = "", _ account: UUID? = nil) -> ContractFinder.Item {
        .init(id: UUID(), date: Day.parse(day)!, cents: cents, payee: payee, purpose: purpose, key: ContractFinder.key(payee: payee, purpose: purpose), account: account ?? giro, category: nil)
    }
    private func monthly(_ months: ClosedRange<Int>, _ day: Int, _ cents: Int, _ payee: String, _ purpose: String = "", _ account: UUID? = nil) -> [ContractFinder.Item] {
        months.map { pay("\(day).\($0 < 10 ? "0" : "")\($0).2026", cents, payee, purpose, account) }
    }
    private func find(_ items: [ContractFinder.Item]) -> [ContractFinder.Found] { ContractFinder.find(items, now: now) }

    @Test func monthlyPaymentsAreFound() {
        let found = find(monthly(3...12, 15, 1_299, "Videodienst GmbH", "Abo"))
        #expect(found.count == 1 && found[0].months == 1 && found[0].cents == 1_299 && found[0].payments.count == 10 && found[0].kind == .subscription)
    }

    @Test func aNewPriceStaysOneContract() {
        let found = find(monthly(3...7, 15, 999, "Musikdienst") + monthly(8...12, 15, 1_199, "Musikdienst"))
        #expect(found.count == 1 && found[0].cents == 1_199 && found[0].payments.count == 10)
    }

    @Test func onePayeeTwoContracts() {
        let found = find(monthly(5...12, 10, 3_999, "Telekom Deutschland", "Internet") + monthly(5...12, 20, 1_500, "Telekom Deutschland", "Mobilfunk"))
        #expect(found.map(\.cents) == [3_999, 1_500] && found.allSatisfy { $0.kind == .phone })
    }

    @Test func longerRhythms() {
        let year = [pay("02.01.2024", 8_900, "HUK Haftpflicht"), pay("02.01.2025", 8_900, "HUK Haftpflicht"), pay("02.01.2026", 9_300, "HUK Haftpflicht")]
        let quarter = ["15.02.2026", "15.05.2026", "15.08.2026", "16.11.2026"].map { pay($0, 5_508, "Rundfunk ARD ZDF") }
        let found = find(year + quarter)
        #expect(Set(found.map(\.months)) == [3, 12] && found.first { $0.months == 12 }?.kind == .insurance && found.first { $0.months == 3 }?.kind == .fees)
    }

    @Test func shoppingIsNoContract() {
        #expect(find([pay("03.09.2026", 5_460, "Rewe"), pay("05.10.2026", 1_230, "Rewe"), pay("04.11.2026", 8_800, "Rewe"), pay("03.12.2026", 3_100, "Rewe")]).isEmpty)
        #expect(find((1...20).map { pay("\($0 < 10 ? "0" : "")\($0).12.2026", 350, "Bäckerei") }).isEmpty)
        #expect(find([pay("01.11.2026", 1_000, "Kino"), pay("01.12.2026", 1_000, "Kino")]).isEmpty)
    }

    @Test func chanceInAShopIsNoContract() {
        // Every third visit costs about the same.
        let visits = zip(1...12, [5_200, 4_100, 6_100, 5_210, 3_700, 6_800, 5_190, 4_450, 5_900, 5_205, 3_950, 7_100]).map { pay("22.\($0 < 10 ? "0" : "")\($0).2026", $1, "Tankstelle Süd") }
        #expect(find(visits).isEmpty)
        // But a subscription beside purchases is one.
        let shop = [2_310, 8_990, 1_250, 4_400, 6_120].enumerated().map { pay("\(10 + $0.offset * 3).1\($0.offset % 3).2026", $0.element, "Versandhaus") }
        let found = find(monthly(5...12, 4, 899, "Versandhaus", "Mitgliedschaft") + shop)
        #expect(found.map(\.cents) == [899] && found[0].payments.count == 8)
    }

    @Test func whatEndedIsLeftOut() { #expect(find(monthly(2...8, 15, 1_299, "Videodienst")).isEmpty) }

    @Test func aMissingMonthIsForgiven() {
        #expect(find(monthly(2...6, 15, 1_299, "Videodienst") + monthly(8...12, 15, 1_299, "Videodienst")).first?.payments.count == 10)
    }

    @Test func payPalCountsOnce() {
        let bank = monthly(6...12, 16, 1_099, "PayPal Europe S.a.r.l.", "Ihr Einkauf bei Musikdienst"), own = monthly(6...12, 15, 1_099, "Musikdienst", "", wallet)
        let found = find(bank + own)
        #expect(found.count == 1 && found[0].payments.count == 7)
    }

    private func d(_ s: String) -> Date { Day.parse(s)! }

    @Test func termsExtend() {
        let term = ContractTerm(end: d("31.03.2025"), after: .extends(12), notice: 3, unit: .month)
        #expect(term.currentEnd(now) == d("31.03.2027"))
        // Three months before the end of March is the end of December.
        #expect(term.nextChance(now)?.by == d("31.12.2026") && term.nextChance(now)?.to == d("31.03.2027"))
        #expect(term.nextChance(d("01.01.2027"))?.to == d("31.03.2028") && term.nextChance(d("01.01.2027"))?.by == d("31.12.2027"))
        #expect(!term.isOver(now))
    }

    @Test func termsWithoutExtension() {
        let open = ContractTerm(end: d("30.06.2026"), after: .open, notice: 1, unit: .month)
        #expect(open.currentEnd(now) == nil && open.nextChance(now)?.to == d("26.01.2027") && !open.isOver(now))
        let fixed = ContractTerm(end: d("30.06.2026"), after: .ends)
        #expect(fixed.isOver(now) && fixed.nextChance(now) == nil && !ContractTerm(end: now, after: .ends).isOver(now))
        let gone = ContractTerm(end: d("31.03.2027"), after: .extends(12), notice: 3, cancelled: d("31.03.2027"))
        #expect(gone.currentEnd(now) == d("31.03.2027") && gone.nextChance(now) == nil && !gone.isOver(now) && gone.isOver(d("01.04.2027")))
        #expect(ContractTerm(end: nil).nextChance(now) == nil && ContractTerm(end: nil, notice: 2, unit: .week).nextChance(now)?.to == d("09.01.2027"))
    }

    @Test func monthsKeepTheirLastDay() {
        #expect(ContractTerm(end: d("28.02.2025"), after: .extends(1)).currentEnd(d("15.03.2025")) == d("31.03.2025"))
        #expect(ContractTerm(end: d("15.02.2025"), after: .extends(1)).currentEnd(d("16.02.2025")) == d("15.03.2025"))
    }
}

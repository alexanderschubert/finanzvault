import Foundation
import Testing
@testable import FinanzVaultKit

private func day(_ s: String) -> Date { Day.parse(s)! }

@Test func rhythm() {
    let r = PlanRhythm(every: 3, start: day("15.11.2026"), end: day("01.05.2027"))
    #expect(r.state(in: day("01.10.2026")) == .upcoming)
    #expect(r.state(in: day("01.11.2026")) == .due)
    #expect(r.state(in: day("01.01.2027")) == .off)
    #expect(r.state(in: day("28.02.2027")) == .due)
    #expect(r.state(in: day("01.06.2027")) == .ended)
}

@Test func loanWithoutInterest() throws {
    let plan = try #require(LoanTerms(principal: 100_00, yearlyRate: 0, installment: 30_00, first: day("31.01.2026")).schedule())
    #expect(plan.map(\.amount) == [3000, 3000, 3000, 1000])
    #expect(plan[1].date == day("28.02.2026"))
    #expect(plan[2].date == day("31.03.2026"))
}

@Test func loanWithInterestAndExtra() throws {
    let plain = LoanTerms(principal: 10_000_00, yearlyRate: 6, installment: 500_00, first: day("01.01.2026"))
    let plan = try #require(plain.schedule())
    #expect(plan[0].interest == 5000 && plan[0].principal == 45000 && plan[0].remaining == 955_000)
    #expect(plan.reduce(0) { $0 + $1.principal } == 1_000_000)
    let terms = LoanTerms(principal: 10_000_00, yearlyRate: 6, installment: 500_00, first: day("01.01.2026"),
                          extras: [.init(date: day("10.01.2026"), cents: 2_000_00)])
    let shorter = try #require(terms.schedule())
    #expect(shorter.count < plan.count)
    #expect(shorter.reduce(0) { $0 + $1.principal + $1.extra } == 1_000_000)
    #expect(terms.remaining(on: day("09.01.2026"), in: shorter) == 955_000)
    #expect(terms.remaining(on: day("11.01.2026"), in: shorter) == 755_000)
}

@Test func loanThatNeverEnds() {
    #expect(LoanTerms(principal: 100_000_00, yearlyRate: 12, installment: 1_000_00, first: .now).schedule() == nil)
}

@Test func transfers() {
    let giro = UUID(), card = UUID()
    let out = TransferPair.Side(id: UUID(), account: giro, date: day("28.11.2026"), cents: -5000)
    let far = TransferPair.Side(id: UUID(), account: card, date: day("20.12.2026"), cents: 5000)
    let near = TransferPair.Side(id: UUID(), account: card, date: day("01.12.2026"), cents: 5000)
    let same = TransferPair.Side(id: UUID(), account: giro, date: day("28.11.2026"), cents: 5000)
    #expect(TransferPair.find([far, same, near, out]) == [TransferPair(out: out, into: near)])
}

@Test func report() {
    let food = UUID()
    func row(_ d: String, _ cents: Int, _ title: String, _ c: UUID? = nil) -> MonthReport.Row {
        .init(entry: Entry(date: day(d), cents: cents, category: c), title: title)
    }
    let rows = [row("01.09.2026", 200_000, "Firma"), row("05.09.2026", -10_000, "Markt 12", food),
                row("01.10.2026", 200_000, "Firma"), row("05.10.2026", -10_000, "Markt 12", food),
                row("01.11.2026", 200_000, "Firma"), row("05.11.2026", -20_000, "MARKT 99", food), row("06.11.2026", -500, "Kiosk")]
    let r = MonthReport(rows, month: day("15.11.2026"), now: day("10.12.2026"))
    #expect(r.usual?.expense == 10_000)
    #expect(r.notable == [.init(category: food, cents: 20_000, usual: 10_000)])
    #expect(r.newPayees == ["Kiosk"])
    #expect(r.largest.map(\.entry.cents) == [-20_000, -500])
    #expect(abs((r.savingsRate ?? 0) - 89.75) < 0.001)
    // December has just begun: nothing spent yet is not worth a remark.
    #expect(MonthReport(rows, month: day("01.12.2026"), now: day("02.12.2026")).notable.isEmpty)
    #expect(MonthReport(rows, month: day("01.12.2026"), now: day("02.01.2027")).notable.count == 1)
}

@Test func tags() { #expect(Tags.split(" Urlaub, auto,,urlaub ") == ["Urlaub", "auto"]) }

@Test func payingMoreEndsTheLoanEarlier() throws {
    let start = Day.calendar.date(from: DateComponents(year: 2027, month: 1, day: 17))!
    let terms = LoanTerms(principal: 1_154_530, yearlyRate: 10.7, installment: 40_700, first: start)
    let base = try #require(terms.schedule()), before = start.addingTimeInterval(-86_400)
    let more = try #require(terms.schedule(more: 5_000, after: before))
    #expect(base.count == 33 && base.reduce(0) { $0 + $1.interest } == 182_453)
    #expect(more.count == 29 && more.reduce(0) { $0 + $1.interest } == 159_463)
    #expect(more.last?.remaining == 0 && terms.schedule(more: 0, after: before) == base)
    // Installments up to that day stay as they were.
    let later = try #require(terms.schedule(more: 5_000, after: base[5].date))
    #expect(later.prefix(6) == base.prefix(6) && later[6].amount == 45_700 && later.count < base.count)
}

@Test func whatIsPaidAddsUp() throws {
    let first = day("15.02.2026"), now = day("20.12.2026")
    let terms = LoanTerms(principal: 1_000_000, yearlyRate: 9.9, installment: 19_560, first: first, extras: [.init(date: day("01.06.2026"), cents: 50_000), .init(date: day("01.03.2027"), cents: 20_000)])
    let plan = try #require(terms.schedule()), all = LoanProgress(terms, plan, now: now) { $0.date <= now }
    #expect(all.count == 11 && all.paid == 11 * 19_560 && all.paid == all.interest + all.principal && all.extra == 50_000)
    #expect(all.debt == terms.remaining(on: now, in: plan) && all.debt == 1_000_000 - all.repaid)
    // One installment is open: count, sum, and debt follow together.
    let open = LoanProgress(terms, plan, now: now) { $0.date <= now && $0.number != 11 }
    #expect(open.count == 10 && open.paid == 10 * 19_560 && open.debt == all.debt + plan[10].principal)
    // A purchase: an extra repayment that is only planned is not paid yet.
    let small = LoanTerms(principal: 30_000, yearlyRate: 0, installment: 5_000, first: first, extras: [.init(date: day("01.05.2026"), cents: 4_000)], plan: .init(count: 6))
    let rows = try #require(small.schedule()), early = LoanProgress(small, rows, now: day("20.03.2026")) { $0.number <= 2 }
    #expect(early.paid == 10_000 && early.extra == 0 && early.toPay == 20_000)
    #expect(LoanProgress(small, rows, now: day("02.05.2026")) { $0.number <= 3 }.toPay == 11_000)
}

@Test func yearsAddUpToTheSchedule() throws {
    let start = Day.calendar.date(from: DateComponents(year: 2027, month: 1, day: 17))!
    let schedule = try #require(LoanTerms(principal: 1_154_530, yearlyRate: 10.7, installment: 40_700, first: start).schedule())
    let years = LoanYear.split(schedule)
    #expect(years.map(\.year) == [2027, 2028, 2029] && years.map(\.rows.count) == [12, 12, 9])
    #expect(years.map(\.interest) == [105_100, 62_012, 15_341] && years.map(\.remaining) == [771_230, 344_842, 0])
    #expect(years.reduce(0) { $0 + $1.principal } == 1_154_530)
}

@Test func tagsAreSetOneByOne() {
    #expect(Tags.setting("#Auto", true, in: "Urlaub") == "Urlaub, Auto")
    #expect(Tags.setting("auto", true, in: "Urlaub, Auto") == "Urlaub, Auto")
    #expect(Tags.setting("AUTO", false, in: "Urlaub, Auto") == "Urlaub")
    #expect(Tags.setting("a, b", true, in: "") == "a, b" && Tags.setting(" ", true, in: "x") == "x")
    #expect(Tags.has("auto", in: "Urlaub, Auto") && !Tags.has("aut", in: "Urlaub, Auto"))
}

struct TagRenamingTests {
    @Test func renaming() {
        #expect(Tags.renaming("reise", to: "#Urlaub", in: "Auto, Reise, Haus") == "Auto, Urlaub, Haus")
        #expect(Tags.renaming("Reise", to: "auto", in: "Auto, Reise") == "Auto")
        #expect(Tags.renaming("Reise", to: " # ", in: "Auto, Reise") == "Auto, Reise")
    }
}

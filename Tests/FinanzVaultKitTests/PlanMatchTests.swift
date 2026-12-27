import Foundation
import Testing
@testable import FinanzVaultKit

struct PlanMatchTests {
    private let month = Day.parse("01.12.2026")!
    private func post(_ name: String, _ cents: Int, _ day: Int = 0) -> PlanMatch.Post {
        .init(id: UUID(), name: name, cents: cents, date: PlanMatch.date(day: day, in: month))
    }
    private func pay(_ text: String, _ cents: Int, _ day: String) -> PlanMatch.Payment { .init(id: UUID(), text: text, cents: cents, date: Day.parse(day)!) }

    @Test func nameBeatsNearness() {
        let a = post("Internet", -2000, 10), b = post("Handy", -2000, 10)
        let x = pay("Funknetz Handy Dezember", -2000, "10.12.2026"), y = pay("Kabel Internet GmbH", -2000, "14.12.2026")
        #expect(PlanMatch.find([a, b], [x, y], month: month) == [a.id: y.id, b.id: x.id])
    }

    @Test func rentPaidBeforeTheMonth() {
        let rent = post("Miete", -89000, 1), early = pay("Hausverwaltung", -89000, "30.11.2026"), next = pay("Hausverwaltung", -89000, "30.12.2026")
        #expect(PlanMatch.find([rent], [next, early], month: month) == [rent.id: early.id])
    }

    @Test func amountMayDifferWhenTheNameFits() {
        let power = post("Strom", -10000, 5)
        #expect(PlanMatch.find([power], [pay("Stadtwerke Strom", -11900, "07.12.2026")], month: month).count == 1)
        #expect(PlanMatch.find([power], [pay("Stadtwerke Strom", -12100, "07.12.2026")], month: month).isEmpty)
        #expect(PlanMatch.find([power], [pay("Bäcker", -9900, "05.12.2026")], month: month).isEmpty)
        #expect(PlanMatch.find([power], [pay("Strom Erstattung", 10000, "05.12.2026")], month: month).isEmpty)
    }

    @Test func withoutADayOnlyAClearMatchCounts() {
        let gym = post("Verein", -1000)
        #expect(PlanMatch.find([gym], [pay("A", -1000, "03.12.2026")], month: month).count == 1)
        #expect(PlanMatch.find([gym], [pay("A", -1000, "03.12.2026"), pay("B", -1000, "09.12.2026")], month: month).isEmpty)
        #expect(PlanMatch.find([gym], [pay("Verein", -1000, "03.11.2026")], month: month).isEmpty)
    }

    @Test func onePaymentCountsOnce() {
        let a = post("Rate", -5000, 15), b = post("Rate", -5000, 15)
        #expect(PlanMatch.find([a, b], [pay("Rate", -5000, "15.12.2026")], month: month).count == 1)
    }

    @Test func shortMonths() {
        #expect(PlanMatch.date(day: 31, in: Day.parse("10.02.2027")!) == Day.parse("28.02.2027"))
        #expect(PlanMatch.date(day: 0, in: month) == nil)
    }

    @Test func marks() {
        var m = PlanMarks("")
        m.set(true, in: month)
        m.set(false, in: Day.parse("01.01.2027")!)
        #expect(m.text == "2026-12,-2027-01" && m.isPaid(in: month) == true && m.isPaid(in: Day.parse("31.01.2027")!) == false)
        m.set(nil, in: month)
        #expect(m.text == "-2027-01" && m.isPaid(in: month) == nil)
    }
}

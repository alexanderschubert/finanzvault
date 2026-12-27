import Foundation
import Testing
@testable import FinanzVaultKit

@Suite struct BookingRuleTests {
    typealias Condition = BookingRule.Condition
    let giro = UUID(), card = UUID(), food = UUID(), fuel = UUID()

    func booking(_ name: String, _ purpose: String = "", _ cents: Int = -1_000, _ account: UUID? = nil) -> BookingRule.Subject {
        .init(name: name, purpose: purpose, cents: cents, account: account ?? giro)
    }
    func fits(_ c: Condition, _ b: BookingRule.Subject) -> Bool { BookingRule(category: food, needsAll: true, conditions: [c]).fits(b) }

    @Test func texts() {
        #expect(fits(.init(field: .name, text: "rewe, EDEKA"), booking("Edeka  Markt 12")))
        #expect(!fits(.init(field: .name, text: "rewe"), booking("Kiosk", "REWE Karte")) && fits(.init(field: .text, text: "rewe"), booking("Kiosk", "REWE Karte")))
        #expect(fits(.init(field: .purpose, text: "cafe"), booking("x", "Café Übung")))
        #expect(fits(.init(field: .name, test: .lacks, text: "a, b"), booking("xyz")) && !fits(.init(field: .name, test: .lacks, text: "a, y"), booking("xyz")))
        #expect(fits(.init(field: .name, test: .equals, text: "Müller, Hans"), booking("MÜLLER, HANS")) && !fits(.init(field: .name, test: .equals, text: "Müller"), booking("Müller Hans")))
        #expect(fits(.init(field: .text, test: .begins, text: "gehalt"), booking("Arbeit AG", "Gehalt Mai")) && fits(.init(field: .name, test: .ends, text: "ag"), booking("Arbeit AG")))
    }

    @Test func amountsIgnoreTheSign() {
        #expect(fits(.init(field: .amount, test: .above, low: 999), booking("x")) && !fits(.init(field: .amount, test: .above, low: 1_000), booking("x")))
        #expect(fits(.init(field: .amount, test: .below, low: 1_001), booking("x", "", 1_000)) && fits(.init(field: .amount, test: .exactly, low: 1_000), booking("x")))
        #expect(fits(.init(field: .amount, test: .between, low: 1_000, high: 1_000), booking("x")) && !fits(.init(field: .amount, test: .between, low: 1_001, high: 2_000), booking("x")))
    }

    @Test func directionAndAccount() {
        #expect(fits(.init(field: .direction, test: .expense), booking("x")) && !fits(.init(field: .direction, test: .income), booking("x")))
        #expect(!fits(.init(field: .direction, test: .expense), booking("x", "", 0)))
        #expect(fits(.init(field: .account, test: .is, account: giro), booking("x")) && fits(.init(field: .account, test: .isNot, account: card), booking("x")))
    }

    @Test(arguments: [Condition(), Condition(text: " , "), Condition(field: .amount, test: .above), Condition(field: .amount, test: .between, low: 5, high: 4),
                      Condition(field: .account, test: .is), Condition(field: .amount, test: .contains, text: "x"), Condition(field: .name, test: .lacks)])
    func unfinishedConditionsFitNothing(_ c: Condition) {
        #expect(!c.isComplete && !fits(c, booking("x")))
        #expect(!BookingRule(category: food, needsAll: false, conditions: [.init(field: .direction, test: .expense), c]).fits(booking("x")))
    }

    @Test func allOrOneAndTheOrder() {
        let two = [Condition(field: .name, text: "aral"), Condition(field: .amount, test: .above, low: 2_000)]
        let small = booking("ARAL", "", -500), big = booking("ARAL", "", -5_000)
        #expect(BookingRule(category: fuel, needsAll: true, conditions: two).fits(big) && !BookingRule(category: fuel, needsAll: true, conditions: two).fits(small))
        #expect(BookingRule(category: fuel, needsAll: false, conditions: two).fits(small) && !BookingRule(category: fuel, needsAll: true, conditions: []).fits(big))
        let rules = [BookingRule(category: fuel, needsAll: true, conditions: two), BookingRule(category: food, needsAll: true, conditions: [two[0]])]
        #expect(BookingRule.category(for: big, rules: rules) == fuel && BookingRule.category(for: small, rules: rules) == food)
        #expect(BookingRule.category(for: booking("Shell"), rules: rules) == nil)
    }

    @Test func survivesSaving() {
        let list = [Condition(field: .name, text: "a\"b, ü"), Condition(field: .account, test: .is, account: giro), Condition(field: .amount, test: .between, low: 1, high: 2)]
        #expect(BookingRule.read(BookingRule.write(list)) == list && BookingRule.write(list) == BookingRule.write(list))
        #expect(BookingRule.read("kaputt").isEmpty)
    }
}

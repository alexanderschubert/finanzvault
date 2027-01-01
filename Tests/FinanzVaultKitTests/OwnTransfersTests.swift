import Foundation
import Testing
@testable import FinanzVaultKit

struct OwnTransfersTests {
    @Test func oneBookingFromTwoSourcesStaysOne() {
        func item(_ day: String, _ cents: Int, _ payee: String = "PSD2") -> ImportedBooking { .init(date: Day.parse(day)!, payee: payee, purpose: "x", cents: cents) }
        func known(_ day: String, _ cents: Int) -> BankMatch.Known { .init(key: "fints \(day) \(cents)", date: Day.parse(day)!, cents: cents) }
        let list = [item("10.12.2026", -500), item("12.12.2026", -500), item("20.12.2026", -900)]
        // One day apart in the other source. Alone, that is another booking.
        #expect(BankMatch.fresh(list, known: [known("11.12.2026", -500), known("20.12.2026", -900)]).count == 2)
        #expect(BankMatch.fresh(list, known: [known("11.12.2026", -500), known("20.12.2026", -900)], fromTwoSources: true).count == 1)
        // Two equal ones need two known ones, and one from before the list hides nothing.
        #expect(BankMatch.fresh(list, known: [known("11.12.2026", -500), known("13.12.2026", -500)], fromTwoSources: true).map(\.cents) == [-900])
        #expect(BankMatch.fresh(list, known: [known("08.12.2026", -500)], fromTwoSources: true).count == 3)
    }

    private let giro = UUID(), savings = UUID(), card = UUID()
    private var places: [OwnTransfers.Place] {
        [.init(id: giro, iban: "DE02 1203 0000 0000 2020 51", isCard: false), .init(id: savings, iban: "DE02500105170137075030", isCard: false),
         .init(id: card, iban: "", isCard: true, words: ["American Express", "Amex"], payFrom: giro)]
    }
    private func item(_ account: UUID, _ day: String, _ cents: Int, _ text: String, iban: String = "", open: Bool = true) -> OwnTransfers.Item {
        .init(id: UUID(), account: account, date: Day.parse(day)!, cents: cents, iban: iban, text: text, isOpen: open)
    }

    @Test func theIBANOfAnOwnAccountIsEnough() {
        let out = item(giro, "01.12.2026", -5_000, "Sparen", iban: "DE02500105170137075030"), rent = item(giro, "01.12.2026", -9_000, "Miete", iban: "DE89370400440532013000")
        let into = item(savings, "02.12.2026", 5_000, "Sparen")
        #expect(OwnTransfers.find([out, rent], places) == [out.id])
        #expect(OwnTransfers.find([out, into, rent], places) == [out.id, into.id])
        // Sorted by the person, or by a rule: stays.
        #expect(OwnTransfers.find([item(giro, "01.12.2026", -5_000, "Sparen", iban: "DE02500105170137075030", open: false)], places).isEmpty)
        #expect(OwnTransfers.find([item(giro, "01.12.2026", -5_000, "Gebühr", iban: "DE02120300000000202051")], places).isEmpty)
    }

    @Test func theBillOfACard() {
        let debit = item(giro, "21.12.2026", -12_345, "AMERICAN EXPRESS EUROPE Lastschrift"), arrived = item(card, "20.12.2026", 12_345, "ZAHLUNG ERHALTEN. BESTEN DANK")
        #expect(OwnTransfers.find([debit, arrived], places) == [debit.id, arrived.id])
        let refund = item(card, "20.12.2026", 2_000, "Schuhladen Gutschrift"), other = item(giro, "20.12.2026", -2_000, "Supermarkt")
        #expect(OwnTransfers.find([refund, other], places).isEmpty)
    }

    @Test func onlyWhenItIsClear() {
        let out = item(giro, "01.12.2026", -5_000, "Irgendwas"), into = item(savings, "01.12.2026", 5_000, "Eingang")
        #expect(OwnTransfers.find([out, into], places).isEmpty)
        let move = item(giro, "01.12.2026", -5_000, "Umbuchung"), twin = item(savings, "03.12.2026", 5_000, "Eingang")
        #expect(OwnTransfers.find([move, into], places) == [move.id, into.id])
        #expect(OwnTransfers.find([move, into, twin], places).isEmpty)
        #expect(OwnTransfers.find([move, item(savings, "20.12.2026", 5_000, "Eingang")], places).isEmpty)
    }
}

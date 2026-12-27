import Foundation
import Testing
@testable import FinanzVaultKit

struct DoubtfulBookingsTests {
    private func own(_ day: String, _ cents: Int, _ name: String, key: String = "csv") -> DoubtfulBookings.Stored { .init(id: UUID(), date: Day.parse(day)!, cents: cents, name: name, key: key) }
    private func bank(_ day: String, _ cents: Int, _ name: String) -> ImportedBooking { .init(date: Day.parse(day)!, payee: name, purpose: "", cents: cents) }
    private let now = Day.parse("26.12.2026")!

    @Test func whatTheBankDoesNotKnow() {
        let extra = own("20.12.2026", -8_054, "Tankstelle"), real = own("20.12.2026", -1_000, "Markt"), typed = own("22.12.2026", -500, "Bar", key: "")
        let found = DoubtfulBookings.find([extra, real, typed], bank: [bank("10.12.2026", -1, "Alt"), bank("20.12.2026", -1_000, "MARKT"), bank("24.12.2026", -500, "Automat")], difference: -8_054, now: now)
        #expect(found.map(\.id) == [extra.id] && found[0].reason == .notAtBank && found[0].solves)
    }

    @Test func twinsOnDaysCloseBy() {
        let a = own("03.05.2024", -8_054, "Stadtwerke Muster"), b = own("05.05.2024", -8_054, "STADTWERKE"), c = own("05.06.2024", -8_054, "Stadtwerke Muster")
        let coffee = own("07.07.2024", -300, "Café Muster"), second = own("07.07.2024", -300, "Café Muster"), other = own("08.07.2024", -300, "Bäcker")
        let found = DoubtfulBookings.find([a, b, c, coffee, second, other], bank: [], difference: -8_054, now: now)
        #expect(found.count == 1 && found[0].id == b.id && found[0].reason == .twin(a.date) && found[0].solves)
    }

    @Test func theOneThatExplainsItComesFirst() {
        let list = [own("10.03.2025", -2_000, "Laden Eins"), own("11.03.2025", -2_000, "Laden Eins"), own("01.02.2024", -8_054, "Laden Zwei"), own("02.02.2024", -8_054, "Laden Zwei")]
        let found = DoubtfulBookings.find(list, bank: [], difference: -8_054, now: now)
        #expect(found.count == 2 && found[0].booking.cents == -8_054 && !found[1].solves)
    }

    @Test func aKnownBookingIsNeverOffered() {
        // The bank's own one is from the 12th. The one from the file, a day before its first day, is the double.
        let file = own("10.12.2026", -8_054, "Versicherung"), real = own("12.12.2026", -8_054, "Versicherung")
        let found = DoubtfulBookings.find([file, real], bank: [bank("11.12.2026", -1, "Alt"), bank("12.12.2026", -8_054, "Versicherung")], difference: -8_054, now: now)
        #expect(found.map(\.id) == [file.id])
        #expect(DoubtfulBookings.find([real], bank: [bank("11.12.2026", -1, "Alt"), bank("12.12.2026", -8_054, "Versicherung")], difference: 5, now: now).isEmpty)
    }
}

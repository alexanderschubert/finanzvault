import Foundation
import Testing
@testable import FinanzVaultKit

struct PageListTests {
    let today = Day.parse("24.12.2026")!
    func row(_ lines: String..., shape: String = "LI") -> PageItem { PageItem(isRow: true, lines: lines, shape: shape) }
    func head(_ line: String) -> PageItem { PageItem(isRow: false, lines: [line]) }

    @Test func amounts() {
        for (text, cents) in [("-12,99 €", -1299), ("−1.234,50 €", -123450), ("+20,00 €", 2000), ("€5.10", 510), ("12,00- EUR", -1200), ("- 8,00 €", -800), ("8,99", 899), ("-€3,00", -300), ("1 234,00\u{A0}€", 123400)] {
            let found = PageList.amount(text)
            #expect(found?.cents == cents && found?.isEuro == true, "\(text)")
        }
        for text in ["-10,00 $", "$10.00 USD", "US$4,00", "9,99 GBP", "-3.00 CHF"] { #expect(PageList.amount(text)?.isEuro == false, "\(text)") }
        for text in ["12.26", "23.12.2026", "24", "Zahlung 5,00 €", "3 Artikel", "14:20", "100 %", ""] { #expect(PageList.amount(text) == nil, "\(text)") }
    }

    @Test func days() {
        func day(_ text: String) -> String? { PageList.date(text, today: today)?.0.date(notAfter: today).map(Day.text) }
        for (text, wanted) in [("23. Dez.", "23.12.2026"), ("Mi., 23. Dezember 2025", "23.12.2025"), ("23.12.", "23.12.2026"), ("05.01.26", "05.01.2026"), ("2026-03-04", "04.03.2026"), ("Dec 3, 2026", "03.12.2026"),
                               ("28. Dez.", "28.12.2025"), ("Heute", "24.12.2026"), ("Gestern, 14:20 Uhr", "23.12.2026"), ("3. März um 9:05 Uhr", "03.03.2026"), ("29. Feb.", "29.02.2024")] { #expect(day(text) == wanted, "\(text)") }
        #expect(PageList.date("23. Dez. · Zahlung", today: today)?.1 == "Zahlung")
        #expect(PageList.date("Dezember 2026", today: today)?.0 == .init(month: 12, year: 2026))
        for text in ["Marktplatz 12", "31.31.", "Mayer 12 GmbH", "Augustiner 5"] { #expect(day(text) == nil, "\(text)") }
    }

    /// The way PayPal shows it: the month above, the year nowhere else.
    @Test func payPal() {
        let result = PageList.read([
            PageItem(isRow: true, lines: ["PayPal-Guthaben", "15,20 €"], shape: "DIV"),
            head("Ausstehend"), row("Hotel Muster", "24. Dez. · Autorisierung", "-80,00 €"),
            head("Dez. 2026"), row("MS", "Musterladen", "23. Dez. · Zahlung", "-12,99 €"), row("Musterladen", "23. Dez. · Zahlung", "-12,99 €"),
            row("Erika Beispiel", "20. Dez.", "Geld erhalten", "+20,00 €"), row("US Store", "19. Dez. · Zahlung", "-10,00 $"), row("Kiosk", "18. Dez. · Abgelehnt", "-3,00 €"),
            row("Fremd mit Euro", "17. Dez.", "-10,00 $", "-9,20 €"), row("Ohne Tag", "-1,00 €"),
        ], today: today)
        #expect(result.bookings.map(\.cents) == [-1299, -1299, 2000, -920])
        #expect(result.bookings.map(\.payee) == ["Musterladen", "Musterladen", "Erika Beispiel", "Fremd mit Euro"])
        #expect(result.bookings[0].purpose == "Zahlung" && result.bookings[2].purpose == "Geld erhalten")
        #expect(result.bookings.map { Day.text($0.date) } == ["23.12.2026", "23.12.2026", "20.12.2026", "17.12.2026"])
        // The balance on top is no booking and no lost row.
        #expect(result.pending == 2 && result.foreign == 1 && result.unreadable == 1)
    }

    @Test func yearsWithoutAYear() {
        // Newest on top, over more than a year.
        let long = PageList.read(["20. Dez.", "3. Jan.", "28. Dez.", "2. Feb.", "30. Dez."].map { row("Laden", $0, "-1,00 €") }, today: today)
        #expect(long.bookings.map { Day.text($0.date) } == ["20.12.2026", "03.01.2026", "28.12.2025", "02.02.2025", "30.12.2024"])
        // Oldest on top.
        let up = PageList.read(["3. Jan.", "2. März", "5. Juni", "20. Dez."].map { row("Laden", $0, "-1,00 €") }, today: today)
        #expect(up.bookings.map { Day.text($0.date) } == ["03.01.2026", "02.03.2026", "05.06.2026", "20.12.2026"])
        // A day as the heading.
        let days = PageList.read([head("Heute"), row("A", "-1,00 €"), head("22. Dezember 2025"), row("B", "-2,00 €")], today: today)
        #expect(days.bookings.map { Day.text($0.date) } == ["24.12.2026", "22.12.2025"])
    }

    @Test func joinsWhatScrollingShows() {
        let day = today, a = ImportedBooking(date: day, payee: "A", purpose: "", cents: -1), b = ImportedBooking(date: day, payee: "B", purpose: "", cents: -2)
        #expect(PageList.join([a, a], [a, a, b]) == [a, a, b])
        #expect(PageList.join([a], [a, a]) == [a, a])
        #expect(PageList.join([a, b], [b]) == [a, b])
    }

    @Test func maskingHidesThePerson() {
        #expect(PageList.masked("Erika Beispiel 12") == "xxxxx xxxxxxxx ##")
        #expect(PageList.masked("-1.234,50 €") == "-#.###,## €" && PageList.masked("23. Dez.", today: today) == "##. Dez.")
    }
}

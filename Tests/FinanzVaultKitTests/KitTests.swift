import Foundation
import Testing
@testable import FinanzVaultKit

@Test("Beträge lesen", arguments: [
    ("1.234,56", 123456), ("-1234.56", -123456), ("1,234.56", 123456), ("12,5 €", 1250),
    ("1.234", 123400), ("50,00-", -5000), ("+3,00 EUR", 300), ("\u{2212}7,99", -799), ("0,05", 5),
    ("1.234.567,00", 123456700),
] as [(String, Int)])
func parses(_ text: String, cents: Int) { #expect(Money.parse(text) == cents) }

@Test("Unklare Beträge ablehnen", arguments: ["", "abc", "1,2345", "12.34.5", "1,2,3", "-", "--5"])
func rejects(_ text: String) { #expect(Money.parse(text) == nil) }

@Test func plainAmounts() {
    #expect(Money.plain(-5) == "-0,05")
    #expect(Money.plain(123456) == "1234,56")
}

@Test func dates() {
    #expect(Day.parse("24.12.26") == Day.parse("2026-12-24"))
    #expect(Day.parse("31.02.2026") == nil)
    #expect(Day.parse("Summe") == nil)
}

@Test func bankFileWithPreamble() throws {
    let file = "\"Konto\";\"DE00\"\r\n\r\n\"Buchungsdatum\";\"Zahlungspflichtige*r\";\"Zahlungsempfänger*in\";\"Verwendungszweck\";\"Betrag (€)\"\r\n\"01.12.26\";\"Ich\";\"Laden \"\"Eck\"\"\";\"Brot; Milch\";\"-4,50\"\r\n\"02.12.26\";\"Firma\";\"Ich\";\"Gehalt\";\"2.000,00\"\r\n"
    let result = try CSV.read(file)
    #expect(result.bookings.map(\.payee) == ["Laden \"Eck\"", "Firma"])
    #expect(result.bookings.map(\.cents) == [-450, 200000])
    #expect(result.bookings[0].purpose == "Brot; Milch")
}

@Test func skipsForeignAndBrokenRows() throws {
    let result = try CSV.read("Datum;Name;Betrag;Währung;Kategorie\n01.12.2026;A;-1,00;EUR;Haus\\Strom\n01.12.2026;B;-1,00;USD;\nx;C;-1,00;EUR;\n")
    #expect(result.bookings.count == 1)
    #expect(result.bookings[0].category == "Haus › Strom")
    #expect(result.foreign == 1)
    #expect(result.unreadable == 1)
}

@Test func missingHeader() { #expect(throws: CSVError.self) { try CSV.read("a;b\n1;2") } }

@Test func roundTrip() throws {
    let b = ImportedBooking(date: Day.parse("05.11.2026")!, payee: "A \"B\"; C", purpose: "x", cents: -1999, category: "Essen", note: "n")
    #expect(try CSV.read(CSV.write([b])).bookings == [b])
}

@Test func duplicates() {
    let b = ImportedBooking(date: Day.parse("05.11.2026")!, payee: "Café", purpose: "", cents: -300)
    #expect(CSV.new([b, b], existingKeys: []).count == 2)
    #expect(CSV.new([b, b], existingKeys: [b.key]).count == 1)
    #expect(CSV.new([b, b], existingKeys: [b.key, b.key]).isEmpty)
}

@Test func longestKeywordWins() {
    let shop = UUID(), film = UUID()
    let rules = [CategoryRule(id: shop, keywords: "Kaufhaus, Bäcker"), CategoryRule(id: film, keywords: "kaufhaus film")]
    #expect(CategoryRule.match("KAUFHAUS Film Abo", rules: rules) == film)
    #expect(CategoryRule.match("Backer Müller", rules: rules) == shop)
    #expect(CategoryRule.match("Sonstwo", rules: rules) == nil)
}

@Test func monthsBalancesAndRefunds() {
    let now = Day.parse("15.12.2026")!, cat = UUID()
    let e = [Entry(date: Day.parse("30.11.2026")!, cents: 1000),
             Entry(date: Day.parse("14.12.2026")!, cents: -300, category: cat),
             Entry(date: now, cents: 100, category: cat)]
    let months = Analysis.months(e, count: 3, now: now)
    #expect(months.map(\.income) == [0, 1000, 100])
    #expect(months.map(\.expense) == [0, 0, 300])
    #expect(Analysis.balances(e, opening: 50, days: 3, now: now).map(\.cents) == [1050, 750, 850])
    #expect(Analysis.spending(e, from: Analysis.startOfMonth(now), to: .distantFuture) == [cat: 200])
}

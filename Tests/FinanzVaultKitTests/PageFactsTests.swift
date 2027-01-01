import Foundation
import Testing
@testable import FinanzVaultKit

struct PageFactsTests {
    @Test func spansShowEverything() {
        #expect(PointList.spans(["Letzte 30 Tage", "Letzte 12 Monate", "Letzte 90 Tage"]) == [1])
        #expect(PointList.spans(["30 Tage", "1 Jahr", "Alle"]) == [2])
        #expect(PointList.spans(["2026", "2025", "2024"]) == [0, 1, 2])
        #expect(PointList.spans(["Dezember 2026", "November 2026"]) == [0, 1])
        #expect(PointList.spans(["Alle", "Gesammelt", "Eingelöst"]).isEmpty)
    }

    @Test func looksAtAListAddUp() {
        func line(_ day: String, _ points: Int) -> PointLine { .init(date: Day.parse(day)!, title: "Markt", points: points) }
        let first = [line("02.12.2026", 5), line("02.12.2026", 5)], next = [line("02.12.2026", 5), line("01.12.2026", 7)]
        #expect(PointList.merged(first, next).map(\.points) == [5, 5, 7])
        #expect(PointList.merged(next, first).map(\.points) == [5, 7, 5])
    }

    private func box(_ parts: Any...) -> PointNode { node(parts) }
    private func node(_ part: Any) -> PointNode {
        if let n = part as? PointNode { return n }
        if let list = part as? [Any] { return .box(list.map(node)) }
        let text = part as! String
        return text.hasPrefix("img:") ? .text(String(text.dropFirst(4)), place: 0, isImage: true) : .text(text, place: 0, isImage: false)
    }
    private func lines(_ page: PointNode) -> [String] {
        PointList.read(page, today: Day.parse("31.12.2026")!).lines.map { "\(Day.text($0.date)) \($0.title) \($0.points)" }
    }

    @Test func linesOfPoints() {
        let page = box("Dezember 2026", ["28.12.", "dm Übung", "+45 °P"], ["20.12.2026", "Shop Übung", "Einlösung", "1.500 °P"], ["Coupon", "gültig bis 30.12.2026", "500 °P"], ["19.12.2026", "Aral Übung", "Einkauf", "45,20 €", "+22"])
        let list = PointList.read(page, today: Day.parse("31.12.2026")!).lines
        #expect(lines(page) == ["28.12.2026 dm Übung 45", "20.12.2026 Shop Übung -1500", "19.12.2026 Aral Übung 22"])
        #expect(list.last?.detail.contains("45,20 €") == true)
        #expect(PointList.value("12.345")?.count == nil && PointList.value("−1.234 °P")?.count == -1_234 && PointList.value("3 Punkte")?.count == 3)
        let account = UUID(), twice = PointList.named(list + [list[0]], account: account)
        #expect(Set(twice.map(\.id)).count == 4 && twice.first?.id == PointList.named([list[0]], account: account).first?.id && twice[0].id != PointList.named([list[0]], account: UUID())[0].id)
    }

    /// Words of an offer also stand in real lines.
    @Test func couponsInRealLines() {
        #expect(lines(box(["27.12.2026", "REWE Übung", "10fach Coupon eingelöst", "+450 °P"], ["26.12.2026", "Coupon-Punkte dm", "+20 °P"], ["25.12.2026", "Extra sichern", "30 °P"]))
            == ["27.12.2026 REWE Übung 450", "26.12.2026 Coupon-Punkte dm 20", "25.12.2026 Extra sichern 30"])
    }

    @Test func partnerOnlyAsPicture() {
        #expect(lines(box(["img:REWE Logo", ["27.12.2026", "Einkauf"], "+45 °P"], ["img:", "26.12.2026", "12 °P"])) == ["27.12.2026 REWE 45", "26.12.2026 PAYBACK 12"])
    }

    /// The parts of a line are no lines.
    @Test func partsBelowALine() {
        let parts: [Any] = [["Basispunkte", "15 °P"], ["10fach Coupon", "30 °P"]]
        #expect(lines(box([["27.12.2026", "REWE Übung"], "+45 °P", parts], [["26.12.2026", "dm Übung"], "+7 °P"])) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 7"])
        #expect(lines(box(["27.12.2026", "REWE Übung", parts], ["26.12.2026", "dm Übung", "7 °P"])) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 7"])
        #expect(lines(box([["27.12.2026", "REWE Übung", "+45 °P"], parts], [["26.12.2026", "dm Übung", "+7 °P"]])) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 7"])
        #expect(lines(box("27.12.2026", "REWE Übung", "45 °P", "Basispunkte", "15 °P", "Coupon", "30 °P", "26.12.2026", "dm Übung", "7 °P")) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 7"])
    }

    /// A day above several lines, also with its sum.
    @Test func linesBelowADay() {
        let want = ["27.12.2026 REWE Übung 5", "27.12.2026 dm Übung 7", "24.12.2026 Aral Übung 9"]
        #expect(lines(box(["So, 27.12.2026", ["REWE Übung", "5 °P"], ["dm Übung", "7 °P"]], ["24.12.2026", ["Aral Übung", "9 °P"]])) == want)
        #expect(lines(box(["27.12.2026", "12 °P"], ["REWE Übung", "5 °P"], ["dm Übung", "7 °P"], ["24.12.2026", "9 °P"], ["Aral Übung", "9 °P"])) == want)
        #expect(lines(box("27.12.2026", [["REWE Übung", "5 °P"], ["dm Übung", "7 °P"]], "24.12.2026", [["Aral Übung", "9 °P"]])) == want)
    }

    @Test func pointsInPieces() {
        #expect(lines(box("Dezember 2026", [["27", "Dez"], ["REWE Übung", "Filiale 12"], ["+", "45", "°P"]], [["26", "Dez"], ["dm Übung"], ["7 °P", "7 Punkte"]])) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 7"])
        // A table, whose head says what the numbers are.
        #expect(lines(box(["Datum", "Partner", "Punkte"], ["27.12.2026", "REWE Übung", "45"], ["26.12.2026", "dm Übung", "1.007"])) == ["27.12.2026 REWE Übung 45", "26.12.2026 dm Übung 1007"])
    }

    @Test func neitherStateNorOffers() {
        #expect(lines(box(["Dein Punktestand", "12.345 °P", "am 31.12.2026"], [["24.12.2026", "Aral Übung", "9 °P"]], ["Coupons", ["Drogerie", "500 °P", "gültig bis 31.01.2027"]], ["30.09.2027", "verfallen", "300 °P"])) == ["24.12.2026 Aral Übung 9"])
    }

    @Test func reportsHideThePerson() {
        let text = PointList.outline(box(["27.12.2026", "REWE Übung", "+45 °P"], "Hallo Erika")).joined(separator: "\n")
        #expect(text.contains("##.##.####") && text.contains("°P") && !text.contains("REWE") && !text.contains("Erika") && !text.contains("45"))
    }

    @Test func pointsOnTheirOwnPage() {
        func read(_ texts: String..., head: [String] = []) -> Int? { PaybackPoints.readOwnPage(texts, head: head) }
        #expect(read("Dein Punktestand 12.345 °P", "Sammle 10fach Punkte", "500 °P extra") == 12_345)
        #expect(read("Punktestand: 987", "Gesperrte Punkte 50 °P", "Punktestand 987 °P") == 987)
        #expect(read("12.345 °P verfügbar", "Bis zu 2.000 °P sichern") == 12_345)
        #expect(read("Du hast 4.200 Punkte") == 4_200)
        // Only one in the head of the page, and never one of many offers.
        #expect(read("250 °P", "500 °P", head: ["7.001 °P"]) == 7_001 && read("250 °P", "500 °P") == nil && read(head: ["1 °P", "2 °P"]) == nil)
        #expect(read("Punktestand 100", "Punktestand 200") == nil && read("Am 30.09. verfallen 300 Punkte") == nil && read("Dein Punktestand: 1.200 °P = 12,00 €", "Dein Punktestand: 1.200 °P") == 1_200)
    }

    @Test func points() {
        for (texts, value) in [(["PAYBACK Punkte 12.345"], 12_345), (["Ihr PAYBACK Punktestand: 980 °P"], 980), (["1.234 PAYBACK Punkte"], 1_234), (["PAYBACK Punkte: 0"], 0)] as [([String], Int?)] { #expect(PaybackPoints.read(texts) == value, "\(texts)") }
        for text in ["Sammeln Sie 1 PAYBACK Punkt pro 2 €", "Bis zu 4.000 PAYBACK Punkte", "PAYBACK American Express Karte 1005", "12.345 Punkte", "3.000 Extra PAYBACK Punkte"] { #expect(PaybackPoints.read([text]) == nil, "\(text)") }
        // An advert beside it does not hide the state.
        #expect(PaybackPoints.read(["3.000 Extra PAYBACK Punkte sichern", "PAYBACK Punkte 777"]) == 777)
    }

    @Test func creditAtPayPal() {
        for (texts, value) in [(["PayPal-Guthaben 15,20 €"], 1_520), (["PayPal-Guthaben 0,00 € Verfügbar"], 0), (["PayPal Guthaben Verfügbar 1.234,56 €"], 123_456), (["Dein Guthaben: −3,10 €"], -310), (["15,20 € Verfügbar"], 1_520),
                               (["PayPal-Guthaben 15,20 €", "Guthaben 15,20 €", "Cashback-Guthaben 2,00 €"], 1_520), (["PayPal balance €7,00 EUR"], 700)] as [([String], Int?)] { #expect(PageCredit.read(texts) == value, "\(texts)") }
        for texts in [["Zahlung mit PayPal-Guthaben 12,99 €"], ["Guthaben aufladen ab 10,00 €"], ["Guthaben 1,00 €", "Guthaben 2,00 €"], ["Musterladen 28. Dez. PayPal-Guthaben −12,99 €"], ["Später bezahlen 500,00 € verfügbar"], ["PayPal-Guthaben"], []] { #expect(PageCredit.read(texts) == nil, "\(texts)") }
    }

    @Test func statementsAlreadyHere() {
        var a = StatementInfo(), b = StatementInfo()
        (a.to, b.number, b.year) = (Day.parse("06.12.2026"), 3, 2026)
        #expect(StatementRow.isHere("06 Dez. 2026", in: [a, b]) && StatementRow.isHere("Kontoauszug 3/2026", in: [a, b]))
        #expect(!StatementRow.isHere("06 Nov. 2026", in: [a, b]) && !StatementRow.isHere("Kontoauszug 4/2026", in: [a, b]) && !StatementRow.isHere("Dezember 2026", in: [a, b]))
    }

    @Test func balanceOfACard() {
        for (texts, value) in [(["Gesamtsaldo 1.234,56 €"], -123_456), (["Aktueller Saldo € 87,10"], -8_710), (["Offener Betrag: 0,00 €"], 0), (["Aktueller Saldo -12,00 €"], 1_200),
                               (["Kontostand 50,00 €", "Gesamtsaldo 70,00 €"], -7_000), (["Saldo der letzten Abrechnung 300,00 € Gesamtsaldo 412,30 € Verfügbar 900,00 €"], -41_230)] as [([String], Int?)] { #expect(PageBalance.read(texts) == value, "\(texts)") }
        for texts in [["Saldo der letzten Abrechnung 300,00 €"], ["Verfügbarer Betrag 900,00 €"], ["Gesamtsaldo 10,00 €", "Gesamtsaldo 20,00 €"], ["Letzter Kontostand 5,00 €"], ["Kontostand der Abrechnung 5,00 €"], ["Gesamtsaldo 12.345 Punkte"], []] { #expect(PageBalance.read(texts) == nil, "\(texts)") }
    }
}

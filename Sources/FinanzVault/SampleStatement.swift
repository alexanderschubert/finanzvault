import CoreText
import FinanzVaultKit
import Foundation

/// A made-up bank statement as a PDF, for tests and pictures.
enum SampleStatement {
    static func pdf(number: Int, year: Int, month: Int, opening: Int, lines: [(String, String, Int)]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        context.beginPDFPage(nil)
        func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 10, bold: Bool = false, right: Bool = false) {
            let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)!
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
            context.textPosition = CGPoint(x: right ? x - CTLineGetTypographicBounds(line, nil, nil, nil) : x, y: y)
            CTLineDraw(line, context)
        }
        let days = Day.calendar.range(of: .day, in: .month, for: Day.calendar.date(from: DateComponents(year: year, month: month))!)!.count
        let last = String(format: "%02d.%02d.%04d", days, month, year), first = String(format: "01.%02d.%04d", month, year)
        write("Übungssparkasse", 56, 770, 18, bold: true)
        write("Kontoauszug \(number)/\(year)", 56, 720, 14, bold: true)
        write("Muster Erika · IBAN \(IBAN.format(PracticeBank.iban))", 56, 700)
        write("Kontostand am \(first)", 56, 660, bold: true)
        write(Money.format(opening), 539, 660, bold: true, right: true)
        var y: CGFloat = 632, sum = opening
        for (day, text, cents) in lines {
            write(day, 56, y); write(text, 130, y); write(Money.format(cents, sign: true), 539, y, right: true)
            (y, sum) = (y - 22, sum + cents)
        }
        write("Kontostand am \(last)", 56, y - 10, bold: true)
        write(Money.format(sum), 539, y - 10, bold: true, right: true)
        write("Beispiel ohne echte Daten", 56, 56, 8)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// Any other letter of the bank.
    static func letter(_ text: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        context.beginPDFPage(nil)
        for (line, y, size) in [("Übungssparkasse", 770.0, 18.0), (text, 700, 11), ("Beispiel ohne echte Daten", 56, 8)] {
            let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
            context.textPosition = CGPoint(x: 56, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, line as CFString, [kCTFontAttributeName: font] as CFDictionary)), context)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// One per month, the last one for November 2026.
    static func list(_ count: Int) -> [Data] {
        (0..<count).reversed().map { back in
            let index = 2026 * 12 + 10 - back, year = index / 12, month = index % 12 + 1
            func day(_ d: Int) -> String { String(format: "%02d.%02d.", d, month) }
            return pdf(number: month, year: year, month: month, opening: 231_788 - back * 4_100,
                       lines: [(day(1), "Hausverwaltung, Miete", -89_000), (day(4), "Supermarkt am Platz", -5_660 - back * 13), (day(12), "Stadtwerke, Abschlag", -8_900),
                               (day(18), "Bäckerei Kornblume", -1_634), (day(27), "Arbeit AG, Gehalt", 284_000)])
        }
    }
}

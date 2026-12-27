import Foundation

/// The rows of every sheet in an Excel file, as text.
enum Workbook {
    /// .xlsx
    static func sheets(_ zip: Zip) throws -> [[[String]]] {
        func tree(_ name: String) -> XMLTree.Node? { zip.file(name).flatMap(XMLTree.read) }
        let shared = tree("xl/sharedStrings.xml")?.at("sst")?.children.map { $0.all("t").map(\.text).joined() } ?? []
        // Such files count days from another start, and a number does not say whether it is a day.
        let start = tree("xl/workbook.xml")?.at("workbook/workbookPr")?.attributes["date1904"] ?? ""
        if ["1", "true"].contains(start) { throw ImportProblem.oldExcel }
        return zip.names.filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }.map { name in
            (tree(name)?.at("worksheet/sheetData")?.children ?? []).map { row in
                var cells: [String] = []
                for cell in row.children where cell.name == "c" {
                    let index = column(cell.attributes["r"] ?? "") ?? cells.count
                    guard index >= cells.count, index < 2000 else { continue }
                    while cells.count < index { cells.append("") }
                    let value = cell.value("v")
                    switch cell.attributes["t"] ?? "n" {
                    case "s": cells.append(Int(value).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "")
                    case "inlineStr": cells.append(cell.all("t").map(\.text).joined())
                    case "n": cells.append(plain(value))
                    default: cells.append(value)
                    }
                }
                return cells
            }
        }
    }

    /// The older XML spreadsheet, a single file that often ends in .xls.
    static func sheets(xml: XMLTree.Node) -> [[[String]]] {
        xml.all("Worksheet").map { sheet in
            (sheet.at("Table")?.children ?? []).filter { $0.name == "Row" }.map { row in
                var cells: [String] = []
                for cell in row.children where cell.name == "Cell" {
                    if let index = cell.attributes["ss:Index"].flatMap(Int.init), index < 2000 { while cells.count < index - 1 { cells.append("") } }
                    let data = cell.at("Data")
                    cells.append(data?.attributes["ss:Type"] == "Number" ? plain(cell.value("Data")) : data?.text ?? "")
                }
                return cells
            }
        }
    }

    /// Days since 1900, as Excel stores a date.
    static func day(_ text: String) -> Date? {
        guard let days = Double(text), (20_000..<80_000).contains(days),
              let start = Day.calendar.date(from: DateComponents(year: 1899, month: 12, day: 30)) else { return nil }
        return Day.calendar.date(byAdding: .day, value: Int(days), to: start)
    }

    /// Excel writes -12.3 as "-12.300000000000001".
    private static func plain(_ text: String) -> String {
        guard let value = Double(text), abs(value) < 1e15 else { return text }
        return value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.2f", value)
    }

    /// "AB12" is column 27.
    private static func column(_ place: String) -> Int? {
        let letters = place.utf8.prefix { (65...90).contains($0) }
        guard (1...3).contains(letters.count) else { return nil }
        return letters.reduce(0) { $0 * 26 + Int($1) - 64 } - 1
    }
}

import FinanzVaultKit
import PDFKit
import SwiftUI

/// A list of bookings on A4 pages. The Mac, iPhone, and iPad print the same PDF.
struct BookingPrint {
    struct Row {
        let date: Date, name: String, purpose: String, category: String, account: String, cents: Int
    }
    /// What stands on a page, from top to bottom.
    enum Line {
        case month(String, Int), row(Row), sum(count: Int, income: Int, expense: Int)
        var height: CGFloat { switch self { case .month: 28; case .row: 32; case .sum: 76 } }
    }

    let title: String
    /// Filter and search, so the paper says what is missing.
    let note: String
    let rows: [Row]

    static let page = CGSize(width: 595, height: 842), margin: CGFloat = 40
    private static let room = page.height - 2 * margin - 72 - 24

    var pages: [[Line]] {
        var lines: [Line] = []
        let months = Dictionary(grouping: rows) { Analysis.startOfMonth($0.date) }
        for month in months.keys.sorted(by: >) {
            let list = months[month]!.sorted { $0.date > $1.date }
            lines.append(.month(month.formatted(.dateTime.month(.wide).year().locale(german)), list.reduce(0) { $0 + $1.cents }))
            lines += list.map(Line.row)
        }
        lines.append(.sum(count: rows.count, income: rows.reduce(0) { $0 + max(0, $1.cents) }, expense: rows.reduce(0) { $0 + min(0, $1.cents) }))

        var pages: [[Line]] = [[]], used: CGFloat = 0
        for (i, line) in lines.enumerated() {
            var need = line.height
            // The name of a month never stands alone at the bottom.
            if case .month = line, lines.indices.contains(i + 1) { need += lines[i + 1].height }
            if used + need > Self.room, !pages[pages.count - 1].isEmpty { pages.append([]); used = 0 }
            pages[pages.count - 1].append(line)
            used += line.height
        }
        return pages
    }

    func pdf() -> Data {
        let pages = pages, data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.page)
        let info = [kCGPDFContextTitle: title, kCGPDFContextCreator: "FinanzVault"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }
        for (i, lines) in pages.enumerated() {
            let view = PrintedPage(title: title, note: note, lines: lines, number: i + 1, count: pages.count)
                .frame(width: Self.page.width, height: Self.page.height)
                .environment(\.colorScheme, .light)
            ImageRenderer(content: view).render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    func run() { Self.show(pdf(), title: title) }

    /// Opens the print window of the system. It can also save a PDF.
    static func show(_ data: Data, title: String) {
        #if os(macOS)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (0, 0, 0, 0)
        info.orientation = .portrait
        guard let operation = PDFDocument(data: data)?.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: false) else { return }
        operation.jobTitle = "\(title) \(Day.text(.now))"
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else { operation.run() }
        #else
        let info = UIPrintInfo(dictionary: nil)
        (info.jobName, info.outputType) = ("\(title) \(Day.text(.now))", .general)
        let controller = UIPrintInteractionController.shared
        (controller.printInfo, controller.printingItem) = (info, data)
        controller.present(animated: true)
        #endif
    }
}

/// Black on white with fixed sizes, whatever the app looks like.
private struct PrintedPage: View {
    let title: String, note: String
    let lines: [BookingPrint.Line]
    let number: Int, count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text(note.isEmpty ? " " : note).font(.system(size: 9)).foregroundStyle(grey).lineLimit(2)
            }
            .frame(height: 48, alignment: .topLeading)
            columns { Text("Datum") } name: { Text("Name und Zweck") } category: { Text("Kategorie und Konto") } amount: { Text("Betrag") }
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(grey)
                .frame(height: 24)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Group {
                    switch line {
                    case .month(let name, let cents):
                        HStack { Text(name); Spacer(); Text(Money.format(cents)).monospacedDigit() }
                            .font(.system(size: 11, weight: .bold)).padding(.horizontal, 4)
                            .frame(maxHeight: .infinity).background(Color(white: 0.93))
                    case .row(let row): entry(row)
                    case .sum(let count, let income, let expense): sum(count, income, expense)
                    }
                }
                .frame(height: line.height)
            }
            Spacer(minLength: 0)
            HStack {
                Text("FinanzVault · gedruckt am \(Day.text(.now))")
                Spacer()
                Text("Seite \(number) von \(count)")
            }
            .font(.system(size: 8)).foregroundStyle(grey).frame(height: 24, alignment: .bottom)
        }
        .padding(BookingPrint.margin)
        .foregroundStyle(.black)
        .background(.white)
    }

    private let grey = Color(white: 0.35)

    private func columns(@ViewBuilder _ date: () -> some View, @ViewBuilder name: () -> some View, @ViewBuilder category: () -> some View,
                         @ViewBuilder amount: () -> some View) -> some View {
        HStack(spacing: 8) {
            date().frame(width: 60, alignment: .leading)
            name().frame(maxWidth: .infinity, alignment: .leading)
            category().frame(width: 128, alignment: .leading)
            amount().frame(width: 76, alignment: .trailing)
        }
        .padding(.horizontal, 4)
    }

    private func entry(_ row: BookingPrint.Row) -> some View {
        columns { Text(Day.text(row.date)).monospacedDigit() } name: {
            pair(row.name, row.purpose)
        } category: {
            pair(row.category, row.account)
        } amount: { Text(Money.format(row.cents, sign: true)).monospacedDigit().fontWeight(.semibold) }
            .font(.system(size: 9.5))
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.85)).frame(height: 0.5) }
    }

    private func pair(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first).lineLimit(1)
            if !second.isEmpty { Text(second).font(.system(size: 8)).foregroundStyle(grey).lineLimit(1) }
        }
    }

    private func sum(_ count: Int, _ income: Int, _ expense: Int) -> some View {
        VStack(spacing: 4) {
            line(loc("Einnahmen"), income)
            line(loc("Ausgaben"), expense)
            line(count == 1 ? loc("Summe aus 1 Umsatz") : loc("Summe aus \(count) Umsätzen"), income + expense).fontWeight(.bold)
        }
        .font(.system(size: 10)).padding(.horizontal, 4).padding(.top, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func line(_ name: String, _ cents: Int) -> some View {
        HStack { Text(name); Spacer(); Text(Money.format(cents)).monospacedDigit() }
    }
}

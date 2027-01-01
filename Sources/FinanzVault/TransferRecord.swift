import FinanzVaultKit
import SwiftUI

/// One accepted transfer on paper. It says what was sent and when, and that it is not from the bank.
struct TransferRecord {
    let entry: PaymentEntry
    /// The name of the own account.
    let account: String

    private var payment: Payment { entry.payment }
    var kind: String {
        switch payment.kind {
        case .now: loc("Überweisung")
        case .instant: loc("Echtzeitüberweisung")
        case .on: loc("Terminüberweisung")
        case .standing: loc("Dauerauftrag")
        }
    }
    var title: String { loc("\(kind) an \(payment.payee)") }
    /// Like "2026-12-25 Überweisung an Vermieter.pdf".
    var file: String {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: entry.date)
        return String(format: "%04d-%02d-%02d ", c.year ?? 0, c.month ?? 0, c.day ?? 0) + title.replacing(/[\/:\\]/, with: "-") + ".pdf"
    }

    var lines: [(name: String, text: String)] {
        var out = [(loc("Empfänger"), payment.payee), ("IBAN", IBAN.format(payment.iban))]
        if let bank = BankList.code(iban: payment.iban).flatMap({ code in BankBook.shared.list?.banks.first { $0.code == code }?.name }) { out.append((loc("Bank"), bank)) }
        if !payment.purpose.isEmpty { out.append((loc("Verwendungszweck"), payment.purpose)) }
        out += [(loc("Von Konto"), account), ("IBAN", IBAN.format(entry.from))]
        switch payment.kind {
        case .now: out.append((loc("Ausführung"), loc("Sofort")))
        case .instant: out.append((loc("Ausführung"), loc("Echtzeit")))
        case .on(let day): out.append((loc("Ausführung"), loc("Am \(Day.text(day))")))
        case .standing(let order):
            out += [(loc("Wiederholen"), order.rhythm.title), (loc("Zum ersten Mal"), Day.text(order.first)), (loc("Endet"), order.last.map { loc("Am \(Day.text($0))") } ?? loc("Nie"))]
        }
        out.append((loc("Von der Bank angenommen"), entry.date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().hour().minute().locale(germanDays)) + loc(" Uhr")))
        out.append((loc("Auftragsnummer"), payment.id))
        return out
    }

    func pdf() -> Data {
        let data = NSMutableData(), size = BookingPrint.page
        var box = CGRect(origin: .zero, size: size)
        let info = [kCGPDFContextTitle: title, kCGPDFContextCreator: "FinanzVault"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }
        ImageRenderer(content: TransferPaper(record: self).frame(width: size.width, height: size.height).environment(\.colorScheme, .light)).render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}

/// Black on white with fixed sizes, like the printed bookings.
private struct TransferPaper: View {
    let record: TransferRecord
    private let grey = Color(white: 0.35)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(record.kind).font(.system(size: 20, weight: .bold))
            Text(Money.format(record.entry.payment.cents)).font(.system(size: 28, weight: .semibold)).monospacedDigit().padding(.top, 8).padding(.bottom, 24)
            ForEach(Array(record.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(line.name).foregroundStyle(grey).frame(width: 160, alignment: .leading)
                    Text(line.text).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12)).padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.85)).frame(height: 1) }
            }
            Spacer(minLength: 0)
            Text("Erstellt mit FinanzVault am \(Day.text(.now)). Eigener Nachweis über den gesendeten Auftrag, kein Beleg der Bank. Ob das Geld gebucht ist, zeigt der Kontoauszug.")
                .font(.system(size: 9)).foregroundStyle(grey).fixedSize(horizontal: false, vertical: true)
        }
        .padding(BookingPrint.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.black).background(.white)
    }
}

/// Draws the PDF only when the person shares it.
struct RecordExport: Transferable {
    let record: TransferRecord, name: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { await $0.record.pdf() }.suggestedFileName { $0.name }
    }
}

extension AppModel {
    static let needsPaperless = loc("Richte Paperless zuerst in den Einstellungen ein.")

    func record(of entry: PaymentEntry) -> TransferRecord {
        TransferRecord(entry: entry, account: fetch(Account.self).first { IBAN.clean($0.iban) == entry.from }?.name ?? "")
    }

    func printTransfer(_ entry: PaymentEntry) {
        let record = record(of: entry)
        BookingPrint.show(record.pdf(), title: record.title)
    }

    /// Returns one sentence for the person, and whether it is there now.
    func fileTransfer(_ entry: PaymentEntry) async -> (isThere: Bool, text: String) {
        guard let paperless = PaperlessSafe.access, paperless.isReady else { return (false, Self.needsPaperless) }
        let record = record(of: entry), send = PaperlessSafe.testSend ?? Paperless.https
        do {
            let job = try await paperless.upload(transfer: record.pdf(), title: record.title, day: entry.date, name: record.file, send: send)
            switch try await paperless.wait(for: job, pause: .seconds(PaperlessSafe.testSend == nil ? 2 : 0.01), send: send) {
            case .done: PaymentLog.setFiled(entry.id); if phase == .unlocked { desk.load() }; return (true, loc("Die Überweisung ist jetzt in Paperless."))
            case .duplicate: PaymentLog.setFiled(entry.id); if phase == .unlocked { desk.load() }; return (true, loc("Die Überweisung war schon in Paperless."))
            case .working: return (false, loc("Angekommen, aber noch nicht fertig eingelesen. Schau in Paperless unter „Dateiaufgaben“ nach."))
            }
        } catch { return (false, error.localizedDescription) }
    }
}

/// The buttons for the record: print, share, send to Paperless. With names after the transfer, only symbols in the list.
struct RecordButtons: View {
    @Environment(AppModel.self) private var model
    let entry: PaymentEntry
    var isCompact = false
    /// What Paperless said.
    let done: ((isThere: Bool, text: String)) -> Void
    @State private var isSending = false
    @State private var isThere = false

    var body: some View {
        HStack(spacing: Space.sm) {
            Button { model.printTransfer(entry) } label: { face(loc("Drucken"), "printer") }.help("Drucken oder als PDF sichern")
            #if os(iOS)
            let record = model.record(of: entry)
            ShareLink(item: RecordExport(record: record, name: record.file), preview: SharePreview(record.title)) { face(loc("Teilen"), "square.and.arrow.up") }
            #endif
            Button {
                isSending = true
                Task {
                    let result = await model.fileTransfer(entry)
                    (isThere, isSending) = (result.isThere, false)
                    done(result)
                }
            } label: { face(loc("An Paperless"), BankSymbol.archive).opacity(isSending ? 0 : 1).overlay { if isSending { ProgressView().controlSize(.small) } } }
                .disabled(isSending || isThere).help(entry.filed == nil ? "An Paperless senden" : "Noch einmal an Paperless senden")
        }
        .buttonStyle(.bordered)
        .controlSize(isCompact ? .regular : .large)
    }

    @ViewBuilder private func face(_ title: String, _ symbol: String) -> some View {
        if isCompact { Label(title, systemImage: symbol).labelStyle(.iconOnly) } else {
            #if os(macOS)
            Label(title, systemImage: symbol).frame(maxWidth: .infinity)
            #else
            // Three beside each other fit a phone with the name below the symbol.
            VStack(spacing: Space.xs) { Image(systemName: symbol).font(.app(.title3)).frame(height: 24); Text(title).font(.app(.callout)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 20) }.frame(maxWidth: .infinity)
            #endif
        }
    }
}

/// Right after the transfer.
struct RecordSection: View {
    let entry: PaymentEntry
    @State private var result: (isThere: Bool, text: String)?

    var body: some View {
        Section {
            RecordButtons(entry: entry) { result = $0 }
                .buttonBorderShape(.roundedRectangle(radius: 12))
                #if os(iOS)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                #endif
            if let result {
                Label(result.text, systemImage: result.isThere ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(result.isThere ? AnyShapeStyle(.secondary) : AnyShapeStyle(Tone.warning)).fixedSize(horizontal: false, vertical: true)
            }
        } header: { Text("Nachweis") }
    }
}

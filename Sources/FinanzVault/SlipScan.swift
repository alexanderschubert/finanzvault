import FinanzVaultKit
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Fills the transfer slip from the clipboard, a photo, or a PDF. Everything is read on this
/// device and nothing of it is kept. It only fills in, it never sends.
@Observable
final class SlipScan {
    private(set) var isReading = false
    private(set) var news = ""
    private(set) var isWarning = false

    enum Source { case text(String), file(Data) }

    func read(_ source: Source?, into run: PaymentRun) async {
        guard !isReading else { return }
        (isReading, news, isWarning) = (true, "", false)
        defer { isReading = false }
        let fields: SlipFields? = switch source {
        case .text(let text): SlipReader.read(text)
        case .file(let data): await Self.fields(of: data)
        case nil: nil
        }
        guard case .form = run.step else { return }
        guard let fields, !fields.isEmpty else {
            (news, isWarning) = (source == nil ? loc("In der Zwischenablage ist kein Text und kein Bild.") : loc("Darin finde ich keine Angaben für eine Überweisung."), true)
            return
        }
        var done: [String] = []
        if !fields.payee.isEmpty { run.draft.payee = fields.payee; done.append(loc("Empfänger")) }
        if !fields.iban.isEmpty { run.draft.iban = IBAN.format(fields.iban); done.append("IBAN") }
        if let cents = fields.cents { run.draft.amount = Money.plain(cents); done.append(loc("Betrag")) }
        if !fields.purpose.isEmpty { run.draft.purpose = fields.purpose; done.append(loc("Verwendungszweck")) }
        news = loc("Eingetragen: \(done.joined(separator: ", ")). Bitte vergleiche alles mit dem Original.")
        if fields.hasMoreIBANs { (news, isWarning) = (news + loc(" Es gab mehrere IBAN, eingetragen ist die erste."), true) }
    }

    func fail(_ text: String) { (news, isWarning) = (text, true) }

    /// Text first, then a picture.
    static func clipboard() -> Source? {
        #if os(macOS)
        let board = NSPasteboard.general
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first, let data = try? Data(contentsOf: url, options: .mappedIfSafe) { return .file(data) }
        if let text = board.string(forType: .string), !text.isEmpty { return .text(text) }
        return (board.data(forType: .pdf) ?? board.data(forType: .png) ?? board.data(forType: .tiff)).map(Source.file)
        #else
        let board = UIPasteboard.general
        if board.hasStrings, let text = board.string, !text.isEmpty { return .text(text) }
        return board.image?.pngData().map(Source.file)
        #endif
    }

    /// The code on a bill is exact, so it wins over the words around it.
    @concurrent nonisolated static func fields(of data: Data) async -> SlipFields {
        guard data.count < 100_000_000 else { return SlipFields() }
        if data.starts(with: Data("%PDF".utf8)), let pdf = PDFDocument(data: data) {
            var texts: [String] = []
            for i in 0..<min(pdf.pageCount, 5) {
                guard let page = pdf.page(at: i) else { continue }
                let text = page.string ?? "", picture = picture(of: page)
                if let picture, let code = await code(in: picture) { return code }
                // A scan has no text of its own.
                if text.count > 20 { texts.append(text) } else if let picture { texts.append(await words(in: picture)) }
            }
            return SlipReader.read(texts.joined(separator: "\n"))
        }
        if let code = await code(in: data) { return code }
        return SlipReader.read(await words(in: data))
    }

    private nonisolated static func picture(of page: PDFPage) -> Data? {
        let box = page.bounds(for: .mediaBox), scale = min(3, 4_000 / max(box.width, box.height, 1))
        guard box.width > 0, box.height > 0,
              let canvas = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.scaleBy(x: scale, y: scale)
        canvas.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .mediaBox, to: canvas)
        let out = NSMutableData()
        guard let image = canvas.makeImage(), let file = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? out as Data : nil
    }

    private nonisolated static func code(in data: Data) async -> SlipFields? {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        let found = (try? await request.perform(on: data)) ?? []
        return found.lazy.compactMap(\.payloadString).compactMap(SlipReader.code).first
    }

    /// Line by line from the top. What stands at the same height is one line, as in a table.
    private nonisolated static func words(in data: Data) async -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "de-DE"), Locale.Language(identifier: "en-US")]
        request.usesLanguageCorrection = false
        let found = ((try? await request.perform(on: data)) ?? []).compactMap { item in item.topCandidates(1).first.map { (box: item.boundingBox.cgRect, text: $0.string) } }.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(box: CGRect, text: String)]] = []
        for item in found {
            if let last = rows.last?.first, abs(last.box.midY - item.box.midY) < min(last.box.height, item.box.height) / 2 { rows[rows.count - 1].append(item) } else { rows.append([item]) }
        }
        return rows.map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }
}

/// Above the slip: from the clipboard, or from a picture.
struct SlipButtons: View {
    let scan: SlipScan
    let run: PaymentRun
    @State private var choosesFile = false
    #if os(iOS)
    @State private var choosesPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var showsCamera = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Button("Einfügen", systemImage: "doc.on.clipboard") { let source = SlipScan.clipboard(); Task { await scan.read(source, into: run) } }
                    .help("Angaben aus kopiertem Text oder Bild übernehmen")
                #if os(macOS)
                Button("Foto oder PDF …", systemImage: "camera.viewfinder") { choosesFile = true }
                    .help("Angaben von einer Rechnung oder einem QR-Code lesen")
                #else
                Menu(loc("Foto oder PDF"), systemImage: "camera.viewfinder") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button(loc("Foto aufnehmen"), systemImage: "camera") { showsCamera = true } }
                    Button(loc("Aus Fotos wählen"), systemImage: "photo") { choosesPhoto = true }
                    Button(loc("Datei wählen"), systemImage: "folder") { choosesFile = true }
                }
                #endif
                if scan.isReading { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered).lineLimit(1).disabled(scan.isReading)
            if !scan.news.isEmpty {
                Label(scan.news, systemImage: scan.isWarning ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.app(.callout)).foregroundStyle(scan.isWarning ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.image, .pdf]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            read(try? Data(contentsOf: url))
        }
        #if os(iOS)
        .photosPicker(isPresented: $choosesPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let item = photo else { return }
            photo = nil
            Task { read(try? await item.loadTransferable(type: Data.self)) }
        }
        .fullScreenCover(isPresented: $showsCamera) { Camera { read($0) }.ignoresSafeArea() }
        #endif
    }

    private func read(_ data: Data?) {
        guard let data else { return scan.fail(loc("Die Datei lässt sich nicht öffnen.")) }
        Task { await scan.read(.file(data), into: run) }
    }
}

#if os(iOS)
/// One photo, only in memory.
private struct Camera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let done: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        (picker.sourceType, picker.delegate) = (.camera, context.coordinator)
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: Camera
        init(_ parent: Camera) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9)
            parent.dismiss()
            parent.done(data)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
#endif

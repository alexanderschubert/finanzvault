import CryptoKit
import FinanzVaultKit
import ImageIO
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// A picture the person chose for a bank. It lives in the encrypted database and travels with the sync.
/// It goes before the logo that comes with the app (ProviderLogo.swift).
@Model
final class BankLogo {
    var uid: UUID = UUID()
    /// `Provider.id`
    var provider: String = ""
    @Attribute(.externalStorage) var picture: Data = Data()
    init(provider: String, picture: Data) { (uid, self.provider, self.picture) = (Self.uid(provider), provider, picture) }

    /// The same on every device, so two devices never keep two for one bank.
    static func uid(_ provider: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("logo.\(provider)".utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// The pictures ready to draw, for every tile in the app. Empty while the app is locked.
@Observable
final class LogoBook {
    static let shared = LogoBook()
    private(set) var pictures: [String: CGImage] = [:]

    func load(_ context: ModelContext) {
        let list = (try? context.fetch(FetchDescriptor<BankLogo>())) ?? []
        pictures = Dictionary(list.compactMap { logo in Self.image(logo.picture).map { (logo.provider, $0) } }, uniquingKeysWith: { a, _ in a })
    }
    func clear() { Payees.clear(); if !pictures.isEmpty { pictures = [:] } }

    private static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// A small square PNG without see-through parts, so it looks the same on light and dark. nil: not a picture.
    static func prepare(_ data: Data, side: Int = 160) -> Data? {
        guard data.count < 30_000_000, let image = read(data), image.width > 0, image.height > 0,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: side, height: side), corner = cornerColor(image)
        context.setFillColor(corner ?? CGColor(gray: 1, alpha: 1))
        context.fill(full)
        context.interpolationQuality = .high
        // A logo without a ground of its own gets a white one and some air around it.
        let room = CGFloat(side) * (corner == nil ? 0.8 : 1), scale = min(room / CGFloat(image.width), room / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
        guard let new = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, new, nil)
        return CGImageDestinationFinalize(target) ? out as Data : nil
    }

    private static func read(_ data: Data) -> CGImage? {
        let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, small) { return image }
        #if os(macOS)
        // SVG and PDF.
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = 640 / max(image.size.width, image.size.height)
        var box = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        return image.cgImage(forProposedRect: &box, context: nil, hints: nil)
        #else
        return nil
        #endif
    }

    /// The color of the ground when all four corners have the same solid one, else nil.
    private static func cornerColor(_ image: CGImage) -> CGColor? {
        var found: [[UInt8]] = []
        for (x, y) in [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)] {
            var pixel = [UInt8](repeating: 0, count: 4)
            guard let dot = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
                  let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            found.append(pixel)
        }
        guard found.allSatisfy({ $0[3] > 250 }), found.allSatisfy({ zip($0, found[0]).allSatisfy { abs(Int($0) - Int($1)) < 24 } }) else { return nil }
        return CGColor(srgbRed: CGFloat(found[0][0]) / 255, green: CGFloat(found[0][1]) / 255, blue: CGFloat(found[0][2]) / 255, alpha: 1)
    }
}

extension AppModel {
    /// False when it is no picture. nil takes the picture away.
    @discardableResult
    func setLogo(_ data: Data?, for provider: String) -> Bool {
        guard phase == .unlocked else { return false }
        var new: Data?
        if let data {
            new = LogoBook.prepare(data)
            if new == nil { return false }
        }
        let old = fetch(BankLogo.self).filter { $0.provider == provider }
        if let new {
            if let first = old.first { first.picture = new } else { context.insert(BankLogo(provider: provider, picture: new)) }
        } else { old.forEach(context.delete) }
        save()
        LogoBook.shared.load(context)
        return true
    }

    /// The banks and companies of this person: accounts first, then loans and contracts.
    var ownProviders: [Provider] {
        let all = fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.compactMap(\.bankProvider)
            + fetch(Loan.self).compactMap { Provider.find(in: $0.lender, $0.name) } + fetch(Contract.self).compactMap { Provider.find(contract: $0.provider, $0.name) }
        var seen: Set<String> = []
        return all.filter { seen.insert($0.id).inserted }
    }
}

/// One bank with its tile, and the ways to give it a picture.
struct LogoRow: View {
    @Environment(AppModel.self) private var model
    let provider: Provider
    @State private var isChoosing = false
    @State private var isTarget = false
    @State private var isBad = false
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    @State private var showsPhotos = false
    #endif

    var body: some View {
        let has = LogoBook.shared.pictures[provider.id] != nil
        LabeledContent {
            HStack(spacing: Space.sm) {
                if has { Button("Entfernen", systemImage: "xmark.circle.fill") { model.setLogo(nil, for: provider.id) }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help("Wieder die Kachel von FinanzVault zeigen") }
                #if os(iOS)
                Menu(has ? loc("Ändern") : loc("Bild wählen")) {
                    Button(loc("Aus Fotos"), systemImage: "photo") { showsPhotos = true }
                    Button(loc("Aus Dateien"), systemImage: "folder") { isChoosing = true }
                }
                #else
                Button(has ? "Ändern …" : "Bild wählen …") { isChoosing = true }
                #endif
            }
        } label: {
            HStack(spacing: Space.sm) {
                BankTile(provider: provider, size: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(provider.name)
                    if isBad { Text("Das ist kein Bild, das FinanzVault lesen kann.").font(.app(.callout)).foregroundStyle(Tone.warning) }
                }
            }
        }
        .contentShape(.rect)
        .background { if isTarget { RoundedRectangle(cornerRadius: 8).fill(Palette.accent.opacity(0.16)) } }
        .dropDestination(for: URL.self) { urls, _ in urls.first { $0.isFileURL }.map(read) != nil } isTargeted: { isTarget = $0 }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: types) { if case .success(let url) = $0 { read(url) } }
        #if os(iOS)
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let item = photo else { return }
            photo = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self) { take(data) } else { isBad = true } }
        }
        #endif
    }

    private var types: [UTType] {
        #if os(macOS)
        [.image, .svg, .pdf]
        #else
        [.image]
        #endif
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { take(data) } else { isBad = true }
    }

    @discardableResult private func take(_ data: Data) -> Bool {
        let done = model.setLogo(data, for: provider.id)
        isBad = !done
        return done
    }
}

/// In the settings: every bank of this person once.
struct LogoSettings: View {
    @Environment(AppModel.self) private var model
    /// Plain values: the Settings window outlives the database that locking throws away.
    @State private var providers: [Provider] = []

    var body: some View {
        Section {
            // Never empty: an empty view would not even start to look for them.
            if providers.isEmpty { Text(model.phase == .unlocked ? "Sobald du Konten hast, kannst du hier Bilder für deine Banken wählen." : "Entsperre FinanzVault, um deine Banken zu sehen.").foregroundStyle(.secondary) }
            ForEach(providers) { LogoRow(provider: $0) }
        } header: { Text("Eigene Logos") } footer: {
            Text("Statt der Kachel zeigt FinanzVault dein Bild. Es liegt verschlüsselt in deiner Datenbank und erscheint auch auf deinen anderen Geräten. Logos gehören den Firmen: Nutze sie nur für dich.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: model.phase == .unlocked, initial: true) { _, open in providers = open ? model.ownProviders : [] }
    }
}

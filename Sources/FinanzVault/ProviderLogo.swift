import FinanzVaultKit
import SwiftUI

/// The logo of a bank or company from the asset catalog. Never from the internet.
/// The public app has none: the catalog `Logos/Firmen.xcassets` is only in an app someone builds for themselves.
/// The name of the asset is made from `Provider.id`, so there is no second list to keep: see docs/provider-logos.md.
struct ProviderLogo: View {
    let provider: Provider
    var size: CGFloat = 20

    var body: some View {
        if let name = Self.name(for: provider) {
            let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous), isPlain = Self.isTemplate(name)
            let ground = isPlain ? Color(hex: provider.color) : .white
            Image(name).resizable().scaledToFit()
                // A logo in its own colors is a whole tile already.
                .padding(isPlain ? size * (Self.isWide(name) ? 0.08 : 0.16) : 0)
                .frame(width: size, height: size)
                .foregroundStyle(BankCard.ink(on: provider.color))
                .background(ground)
                .clipShape(shape)
                // Keeps dark tiles visible on dark cards, and tiles on a card of their own color.
                .overlay { shape.strokeBorder(isPlain ? .white.opacity(0.35) : .gray.opacity(0.3)) }
                .accessibilityHidden(true)
        }
    }

    /// nil: the app has no logo for it. Asks the catalog only once for each name.
    static func name(for provider: Provider) -> String? {
        // Pictures that get published show no companies.
        if isOff { return nil }
        if let known = names[provider.id] { return known }
        let found = ["Bank_", "Contract_"].map { $0 + provider.id }.first { picture($0) != nil }
        names[provider.id] = .some(found)
        return found
    }

    private static let isOff = ProcessInfo.processInfo.environment["APP_PLAIN"] == "1"
    private static var names: [String: String?] = [:]
    private static var templates: [String: Bool] = [:]
    private static var wides: [String: Bool] = [:]

    private static func isTemplate(_ name: String) -> Bool {
        if let known = templates[name] { return known }
        #if os(macOS)
        let new = picture(name)?.isTemplate ?? false
        #else
        let new = picture(name)?.renderingMode == .alwaysTemplate
        #endif
        templates[name] = new
        return new
    }

    /// A name written out needs the room a sign does not.
    private static func isWide(_ name: String) -> Bool {
        if let known = wides[name] { return known }
        let size = picture(name)?.size ?? .zero, new = size.width > size.height * 1.5
        wides[name] = new
        return new
    }

    #if os(macOS)
    private static func picture(_ name: String) -> NSImage? { NSImage(named: name) }
    #else
    private static func picture(_ name: String) -> UIImage? { UIImage(named: name) }
    #endif
}

/// The company of a contract: its logo, else the tile of the bank, else the symbol of the kind.
struct ContractLogo: View {
    let provider: String, name: String
    let symbol: String, color: Color
    var size: CGFloat = 32

    var body: some View {
        if let found = Provider.find(contract: provider, name), Provider.with(id: found.id) != nil || ProviderLogo.name(for: found) != nil || LogoBook.shared.pictures[found.id] != nil {
            BankTile(provider: found, size: size)
        } else { IconTile(symbol: symbol, color: color) }
    }
}

/// Who a booking is with: the logo when the company is known and has one, else what stood there before.
struct PayeeLogo<Other: View>: View {
    let payee: String, purpose: String
    var size: CGFloat = 32
    @ViewBuilder let other: Other

    init(_ payee: String, _ purpose: String = "", size: CGFloat = 32, @ViewBuilder other: () -> Other) { (self.payee, self.purpose, self.size, self.other) = (payee, purpose, size, other()) }

    var body: some View {
        if let found = Payees.find(payee, purpose) { BankTile(provider: found, size: size).help(found.name) } else { other }
    }
}

/// Remembers what was found: a list draws its rows again and again while it scrolls.
enum Payees {
    private static var known: [String: Provider?] = [:]

    /// Only with a picture. Letters would say less than the category.
    static func find(_ payee: String, _ purpose: String) -> Provider? {
        let key = payee + "\n" + purpose, found: Provider?
        if let old = known[key] { found = old } else {
            if known.count > 20_000 { known = [:] }
            found = Provider.find(payee: payee, purpose: purpose)
            known[key] = .some(found)
        }
        return found.flatMap { ProviderLogo.name(for: $0) != nil || LogoBook.shared.pictures[$0.id] != nil ? $0 : nil }
    }
    /// The names are private: gone with the lock.
    static func clear() { known = [:] }
}

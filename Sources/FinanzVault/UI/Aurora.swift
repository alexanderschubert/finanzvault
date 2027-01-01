import FinanzVaultKit
import SwiftUI

/// The look of FinanzView: soft color fields behind quiet, translucent cards.
struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var plain

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { proxy in
            let size = max(proxy.size.width, proxy.size.height)
            Color(light: 0xEAF0F7, dark: 0x0A0F17)
            if !plain {
                field(0x10B981, dark ? 0.26 : 0.20, UnitPoint(x: 0, y: 0), size * 0.6)
                field(dark ? 0x7C3AED : 0x8B5CF6, dark ? 0.24 : 0.15, UnitPoint(x: 1, y: 0.35), size * 0.6)
                field(dark ? 0x0EA5E9 : 0x38BDF8, dark ? 0.20 : 0.20, UnitPoint(x: 0.4, y: 1), size * 0.55)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func field(_ color: UInt32, _ strength: Double, _ center: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(colors: [Color(hex: color).opacity(strength), Color(hex: color).opacity(0)], center: center, startRadius: 0, endRadius: radius)
    }
}

/// The surface of every card.
struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background {
                shape.fill(.white.opacity(scheme == .dark ? 0.06 : 0.72))
                    .overlay { if let tint { shape.fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)) } }
                    .overlay { shape.strokeBorder(.white.opacity(scheme == .dark ? 0.10 : 0.9)) }
                    .compositingGroup()
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.07), radius: 12, y: 6)
            }
    }
}

extension Font {
    /// Plus Jakarta Sans for big numbers, as in FinanzView. Falls back to the system font.
    static func display(_ size: CGFloat) -> Font {
        .custom("Plus Jakarta Sans", fixedSize: (size * ThemeStore.shared.textScale.factor).rounded()).weight(.bold)
    }
}

/// One number with an icon in its own color.
struct StatCard: View {
    let title: String
    let cents: Int
    let symbol: String
    let color: Color
    let area: String
    var detail: String?
    var flow = AmountFlow.auto

    var body: some View {
        Card(title: "", name: title, area: area, tint: color) {
            HStack(alignment: .top, spacing: Space.md) {
                IconTile(symbol: symbol, color: color)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).foregroundStyle(.secondary).lineLimit(1)
                    Amount(cents: cents, flow: flow).font(.display(20)).minimumScaleFactor(0.7)
                    if let detail { Text(detail).font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit() }
                }
            }
        }
    }
}

struct IconTile: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.app(.body).weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color.gradient, in: .rect(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A share of a whole, drawn as a ring.
struct Ring<Label: View>: View {
    let ratio: Double
    var color: Color = Palette.accent
    @ViewBuilder var label: Label
    private let line: CGFloat = 12

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: line)
            Circle().trim(from: 0, to: min(1, max(0, ratio)))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            label
        }
        .padding(line / 2)
    }
}

// MARK: Banks

extension Account {
    /// "" finds the bank by name, "none" shows none, anything else is a provider id.
    /// What the sidebar sorts by.
    var sidebarBank: String { bank.isEmpty ? isPoints ? "" : bankProvider?.name ?? "" : bank }
    var bankProvider: Provider? {
        if isPoints { Provider.payback } else { switch provider {
        case "": Provider.find(in: bank, name)
        case "none": nil
        default: Provider.with(id: provider)
        } }
    }
}

/// The picture the person chose (BankLogos.swift), else the logo of the app (ProviderLogo.swift),
/// else two letters on a color. All in the same shape.
struct BankTile: View {
    let provider: Provider
    var size: CGFloat = 20

    var body: some View {
        if let picture = LogoBook.shared.pictures[provider.id] { own(picture) } else if ProviderLogo.name(for: provider) != nil { ProviderLogo(provider: provider, size: size) } else { letters }
    }

    /// The picture the person chose.
    private func own(_ picture: CGImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        return Image(decorative: picture, scale: 1).resizable().interpolation(.high).frame(width: size, height: size).clipShape(shape)
            .overlay { shape.strokeBorder(.gray.opacity(0.3), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }

    private var letters: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous), color = Color(hex: provider.color)
        return Text(provider.short)
            .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
            .foregroundStyle(BankCard.ink(on: provider.color))
            .lineLimit(1).fixedSize()
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [color.mix(with: .white, by: 0.08), color.mix(with: .black, by: 0.08)], startPoint: .top, endPoint: .bottom), in: shape)
            // Keeps dark tiles visible on dark cards, and tiles on a card of their own color.
            .overlay { shape.strokeBorder(.white.opacity(0.35)) }
            .accessibilityHidden(true)
    }
}

/// The tile of the bank, or the symbol of the account type.
struct AccountIcon: View {
    let account: Account
    var body: some View {
        if let provider = account.bankProvider {
            BankTile(provider: provider)
        } else {
            Image(systemName: account.symbol).foregroundStyle(Palette.accentText)
        }
    }
}

/// Turns in the place of an icon while bookings of one of the accounts are fetched.
/// It stands at the left, where the window for fetching does not cover it.
struct FetchingMark<Icon: View>: View {
    @Environment(AppModel.self) private var model
    let accounts: [UUID]
    @ViewBuilder let icon: Icon
    var body: some View {
        let turns = !model.fetching.isDisjoint(with: accounts)
        icon.opacity(turns ? 0 : 1)
            .overlay {
                // The spinner of the system is hardly visible on the dark sidebar.
                if turns {
                    Image(systemName: "arrow.triangle.2.circlepath").fontWeight(.semibold).foregroundStyle(Palette.accentText)
                        .symbolEffect(.rotate, options: .repeat(.continuous)).accessibilityLabel("Wird abgerufen")
                }
            }
    }
}

struct AccountStatusIcon: View {
    let account: Account
    var body: some View { FetchingMark(accounts: [account.uid]) { AccountIcon(account: account) } }
}

/// An account on the overview: a quiet tile, and the look of a card only for credit cards.
struct AccountTile: View {
    static let height: CGFloat = 112
    let account: Account
    let cents: Int

    var body: some View {
        if account.kind == AccountKind.card.rawValue {
            BankCard(account: account, cents: cents, isCompact: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.sm) {
                    if let provider = account.bankProvider { BankTile(provider: provider, size: 32) } else { Image(systemName: account.symbol).foregroundStyle(Palette.accentText) }
                    Text((AccountKind(rawValue: account.kind) ?? .giro).title).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                Text(account.name).fontWeight(.medium).lineLimit(1)
                AccountValue(account: account, cents: cents).font(.display(20)).minimumScaleFactor(0.7)
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Space.text(Self.height))
            .modifier(CardSurface(tint: nil))
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }
}

/// An account that looks like a bank card.
struct BankCard: View {
    let account: Account
    let cents: Int
    /// Without the chip, as high as the other tiles.
    var isCompact = false

    var body: some View {
        let provider = account.bankProvider
        let base = provider?.color ?? fallback
        let bright = Self.isBright(base), ink = Self.ink(on: base)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                if let provider { BankTile(provider: provider, size: 32) } else { Image(systemName: account.symbol) }
                Text(provider?.name ?? (account.bank.isEmpty ? (AccountKind(rawValue: account.kind) ?? .giro).title : account.bank))
                    .font(.app(.callout).weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: isCompact ? "creditcard" : "wave.3.right").opacity(0.8)
            }
            Spacer(minLength: Space.sm)
            if !isCompact {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(hex: 0xF6E3A1), Color(hex: 0xD7B259), Color(hex: 0xB98D2F)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 32, height: 24)
                Spacer(minLength: Space.sm)
            }
            Text(account.name).fontWeight(.medium).lineLimit(1)
            Text(Money.format(cents)).font(.display(20)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(ink)
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Space.text(isCompact ? AccountTile.height : 140))
        .background {
            ZStack {
                LinearGradient(colors: [Color(hex: base), Color(hex: base).mix(with: .black, by: bright ? 0.12 : 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.white.opacity(bright ? 0.3 : 0.12), .clear, .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.2)) }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var fallback: UInt32 {
        switch AccountKind(rawValue: account.kind) ?? .giro {
        case .giro: 0x0B7155
        case .savings: 0x1F5FA8
        case .card: 0x3F3F45
        case .wallet: 0x4B3F9E
        case .cash: 0x8A6516
        case .payback: 0x1F5FA8
        }
    }

    /// Yellow and pastel colors need dark text.
    static func isBright(_ hex: UInt32) -> Bool { luminance(hex) > 0.4 }
    static func ink(on hex: UInt32) -> Color { isBright(hex) ? Color(hex: 0x121823) : .white }

    private static func luminance(_ hex: UInt32) -> Double {
        func part(_ shift: UInt32) -> Double {
            let c = Double(hex >> shift & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }
}

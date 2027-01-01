import FinanzVaultKit
import SwiftUI

/// How the symbols of pages and categories look, chosen in Settings > Appearance.
/// Only drawings: what a category has in the database stays the same.
enum IconPack: String, CaseIterable, Identifiable {
    case lines, filled, duo, tiles, circles, bank
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lines: loc("Linien"); case .filled: loc("Gefüllt"); case .duo: loc("Zweifarbig")
        case .tiles: loc("Kacheln"); case .circles: loc("Kreise"); case .bank: loc("Bank")
        }
    }

    /// Every page has a color of its own, except where the accent color does it.
    var isColorful: Bool { self == .tiles || self == .circles || self == .bank }

    /// The pack "Bank" also has other symbols, taken from banking.
    func symbol(for page: SidebarItem) -> String {
        guard self == .bank else { return page.symbol }
        return switch page {
        case .overview: "building.columns"
        case .bookings: "arrow.left.arrow.right"
        case .statements: "text.document"
        case .plan: "eurosign"
        case .recurring: "arrow.triangle.2.circlepath"
        case .reports: "chart.pie"
        case .loans: "percent"
        case .cards: "creditcard"
        case .categories: "square.stack.3d.up"
        case .rules: "checklist"
        case .outbox: "tray.and.arrow.up"
        case .planned: "clock"
        case .templates: "person.text.rectangle"
        case .tags: "number"
        case .contracts: "signature"
        }
    }
}

extension SidebarItem {
    var slot: Int {
        switch self {
        case .overview: 0; case .bookings: 5; case .statements: 6; case .plan: 1; case .recurring: 2
        case .reports: 4; case .loans: 7; case .cards: 0; case .categories: 3; case .rules: 6
        case .outbox: 5; case .planned: 1; case .templates: 3; case .tags: 1; case .contracts: 4
        }
    }
}

/// One symbol in the chosen pack. `size` is the edge of a tile or circle.
struct PackIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20
    /// Only for the choice in the settings.
    var pack: IconPack?
    /// Something around it already has a ground, so a tile would be too much.
    var isPlain = false

    var body: some View {
        let pack = pack ?? ThemeStore.shared.icons
        switch pack {
        case .lines: Image(systemName: symbol).foregroundStyle(color)
        case .filled: Image(systemName: symbol).symbolVariant(.fill).foregroundStyle(color)
        case .duo: Image(systemName: symbol).symbolVariant(.fill).symbolRenderingMode(.palette).foregroundStyle(color, color.opacity(0.4))
        case .tiles where !isPlain, .bank where !isPlain:
            glyph.foregroundStyle(.white).background(color.gradient, in: .rect(cornerRadius: size * (pack == .bank ? 0.5 : 0.26), style: .continuous))
        case .circles where !isPlain:
            glyph.foregroundStyle(color).background(color.opacity(0.18), in: .circle)
        default: Image(systemName: symbol).symbolVariant(.fill).foregroundStyle(color)
        }
    }

    private var glyph: some View {
        Image(systemName: symbol).resizable().scaledToFit().symbolVariant(.fill).fontWeight(.semibold).frame(width: size * 0.6, height: size * 0.6).frame(width: size, height: size)
    }
}

extension PackIcon {
    init(page: SidebarItem, size: CGFloat = 20, pack: IconPack? = nil) {
        let used = pack ?? ThemeStore.shared.icons
        self.init(symbol: used.symbol(for: page), color: used.isColorful ? CategoryColor.color(page.slot) : Palette.accentText, size: size, pack: pack)
    }
    init(category: SpendCategory?, size: CGFloat = 20, isPlain: Bool = false) {
        self.init(symbol: category?.symbol ?? "questionmark", color: category.map { CategoryColor.color($0.colorSlot) } ?? .secondary, size: size, isPlain: isPlain)
    }
}

/// The symbols for a category, in groups that fit the money of a household.
enum CategorySymbols {
    static let groups: [(title: String, symbols: [String])] = [
        (loc("Geld"), ["tag", "folder", "eurosign.circle", "banknote", "creditcard", "building.columns", "chart.line.uptrend.xyaxis", "percent", "briefcase", "arrow.left.arrow.right", "lock.shield", "umbrella"]),
        (loc("Zuhause"), ["house", "bed.double", "sofa", "bolt", "drop", "flame", "wifi", "phone", "wrench.and.screwdriver", "leaf", "key", "washer"]),
        (loc("Einkaufen"), ["cart", "basket", "bag", "tshirt", "gift", "fork.knife", "cup.and.saucer", "birthday.cake", "shippingbox", "desktopcomputer", "iphone", "scissors"]),
        (loc("Unterwegs"), ["tram", "car", "fuelpump", "bus", "bicycle", "airplane", "parkingsign.circle", "suitcase", "map", "tent"]),
        (loc("Leben"), ["ticket", "film", "tv", "music.note", "gamecontroller", "book", "graduationcap", "figure.run", "cross.case", "pills", "heart", "stroller", "pawprint", "doc.text"]),
    ]
}

/// A button with the current symbol. The whole choice opens beside it.
struct SymbolField: View {
    @Binding var symbol: String
    let slot: Int
    @State private var isOpen = false
    #if os(macOS)
    private let edge: CGFloat = 32
    #else
    private let edge: CGFloat = 44
    #endif

    var body: some View {
        LabeledContent("Symbol") {
            Button { isOpen = true } label: {
                HStack(spacing: Space.sm) { PackIcon(symbol: symbol, color: CategoryColor.color(slot), size: 24); Text("Ändern …") }
            }
            .popover(isPresented: $isOpen, arrowEdge: .trailing) { choice }
        }
    }

    private var choice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(CategorySymbols.groups, id: \.title) { group in
                    Text(group.title).font(.app(.callout).weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(edge), spacing: Space.xs), count: 6), spacing: Space.xs) {
                        ForEach(group.symbols, id: \.self) { name in
                            Button { symbol = name; isOpen = false } label: {
                                PackIcon(symbol: name, color: CategoryColor.color(slot), size: 24).frame(width: edge, height: edge)
                                    .background(name == symbol ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8, style: .continuous))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(name).accessibilityAddTraits(name == symbol ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(Space.lg)
        }
        .frame(height: 400)
        .presentationCompactAdaptation(.popover)
    }
}

/// Settings: every pack with four pages as a sample.
struct IconPackChoice: View {
    @Bindable private var store = ThemeStore.shared
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: Space.sm)], spacing: Space.sm) {
            ForEach(IconPack.allCases) { pack in
                let isChosen = store.icons == pack
                Button { store.icons = pack } label: {
                    VStack(spacing: Space.sm) {
                        HStack(spacing: Space.sm) {
                            ForEach([SidebarItem.overview, .bookings, .reports, .cards]) { PackIcon(page: $0, size: 24, pack: pack).frame(width: 24, height: 24) }
                        }
                        Text(pack.title).font(.app(.callout)).fontWeight(isChosen ? .semibold : .regular)
                    }
                    .padding(.vertical, Space.md).frame(maxWidth: .infinity)
                    .background(.quinary, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isChosen ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.clear), lineWidth: 2) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.vertical, Space.xs)
    }
}

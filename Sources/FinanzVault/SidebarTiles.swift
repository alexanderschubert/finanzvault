import FinanzVaultKit
import SwiftUI

extension SidebarItem {
    /// One word that fits under a small symbol.
    var shortTitle: String {
        switch self {
        case .statements: loc("Auszüge")
        case .plan: loc("Plan")
        case .cards: loc("Karten")
        case .outbox: loc("Ausgang")
        default: title
        }
    }

    /// Every page but these, by area.
    static func areas(without pages: [SidebarItem]) -> [(title: String, pages: [SidebarItem])] {
        [(loc("Start"), main), (loc("Zahlungen"), payments), (loc("Dokumente"), documents), (loc("Planen"), planning), (loc("Verwalten"), managing)].map { ($0.0, $0.1.filter { !pages.contains($0) }) }.filter { !$0.1.isEmpty }
    }
}

/// The pages on the tiles, chosen by the person and kept on this device.
@Observable
final class SidebarTiles {
    static let shared = SidebarTiles()
    static let standard: [SidebarItem] = [.overview, .bookings, .statements, .plan, .reports, .planned, .loans]
    private static let key = "sidebar.tiles"

    private(set) var pages: [SidebarItem]

    init() {
        let saved = Store.isOverridden ? nil : UserDefaults.standard.string(forKey: Self.key)
        pages = Self.clean(saved?.split(separator: ",").compactMap { SidebarItem(rawValue: String($0)) } ?? [])
    }

    /// Always seven different pages, whatever was saved: the eighth tile is "Mehr".
    static func clean(_ list: [SidebarItem]) -> [SidebarItem] {
        var out: [SidebarItem] = []
        for page in list + standard + SidebarItem.allCases where !out.contains(page) && out.count < standard.count { out.append(page) }
        return out
    }

    /// Everything that is not on a tile, by area.
    var rest: [(title: String, pages: [SidebarItem])] { SidebarItem.areas(without: pages) }

    func replace(_ old: SidebarItem, with new: SidebarItem) {
        guard let i = pages.firstIndex(of: old), !pages.contains(new) else { return }
        pages[i] = new
        save()
    }
    func move(_ page: SidebarItem, by step: Int) {
        guard let i = pages.firstIndex(of: page), pages.indices.contains(i + step) else { return }
        pages.swapAt(i, i + step)
        save()
    }
    func reset() { pages = Self.standard; save() }
    private func save() { if !Store.isOverridden { UserDefaults.standard.set(pages.map(\.rawValue).joined(separator: ","), forKey: Self.key) } }
}

/// Eight small tiles above the accounts: seven pages, and "Mehr" for all others.
struct SidebarTileGrid: View {
    @Environment(AppModel.self) private var model
    @State private var showsMore = false

    var body: some View {
        let tiles = SidebarTiles.shared, rest = tiles.rest
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xs), count: 4), spacing: Space.xs) {
            ForEach(tiles.pages) { page in
                Button { model.place = .page(page) } label: {
                    tile(page.shortTitle, isOpen: model.place == .page(page), calls: SidebarCounts.shared.shows(page.rawValue) ? model.calls(on: page) : 0) { PackIcon(page: page, size: 24) }
                }
                .buttonStyle(.plain)
                .help(page.title).accessibilityLabel(page.title)
                .accessibilityAddTraits(model.place == .page(page) ? .isSelected : [])
                .contextMenu { choices(page, tiles) }
            }
            // The page that is open but has no tile of its own shows here.
            let open = rest.flatMap(\.pages).first { model.place == .page($0) }
            let calls = rest.flatMap(\.pages).reduce(0) { $0 + (SidebarCounts.shared.shows($1.rawValue) ? model.calls(on: $1) : 0) }
            Button { showsMore = true } label: {
                tile(open?.shortTitle ?? loc("Mehr"), isOpen: open != nil, calls: calls) {
                    if let open { PackIcon(page: open, size: 24) } else { Image(systemName: "ellipsis").font(.app(.title3)).foregroundStyle(.secondary) }
                }
            }
            .buttonStyle(.plain)
            .help("Alle weiteren Seiten").accessibilityLabel(open.map { "Mehr, offen ist \($0.title)" } ?? "Mehr")
            .popover(isPresented: $showsMore, arrowEdge: .trailing) { SidebarMore(rest: rest) { showsMore = false } }
        }
        .padding(.horizontal, Space.md).padding(.top, Space.xs).padding(.bottom, Space.sm)
    }

    private func tile(_ title: String, isOpen: Bool, calls: Int, @ViewBuilder _ icon: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: Space.xs) {
            icon().frame(height: 24)
            Text(title).font(.app(.caption)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(isOpen ? .primary : .secondary)
        }
        .padding(.horizontal, Space.xs).padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity)
        .background(isOpen ? AnyShapeStyle(Palette.accent.opacity(0.24)) : AnyShapeStyle(.primary.opacity(0.06)), in: shape)
        .overlay { if isOpen { shape.strokeBorder(Palette.accent.opacity(0.6)) } }
        .overlay(alignment: .topTrailing) {
            if calls > 0 {
                Text(calls > 99 ? "99+" : "\(calls)").font(.app(.caption).weight(.bold)).monospacedDigit().foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Space.xs).frame(minWidth: 16, minHeight: 16).background(Palette.accent, in: .capsule).padding(Space.xs)
                    .accessibilityLabel("\(calls) neu oder fällig")
            }
        }
        .contentShape(shape)
    }

    @ViewBuilder private func choices(_ page: SidebarItem, _ tiles: SidebarTiles) -> some View {
        Menu("Tauschen gegen", systemImage: "arrow.left.arrow.right") {
            ForEach(tiles.rest, id: \.title) { area in
                Section(area.title) { ForEach(area.pages) { new in Button(new.title) { tiles.replace(page, with: new) } } }
            }
        }
        Button("Nach vorn", systemImage: "arrow.left") { tiles.move(page, by: -1) }.disabled(page == tiles.pages.first)
        Button("Nach hinten", systemImage: "arrow.right") { tiles.move(page, by: 1) }.disabled(page == tiles.pages.last)
        Divider()
        Button("Kacheln zurücksetzen", systemImage: "arrow.counterclockwise") { tiles.reset() }.disabled(tiles.pages == SidebarTiles.standard)
    }
}

/// All pages without a tile, by area.
struct SidebarMore: View {
    @Environment(AppModel.self) private var model
    let rest: [(title: String, pages: [SidebarItem])]
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            ForEach(rest, id: \.title) { area in
                VStack(alignment: .leading, spacing: 0) {
                    Text(area.title).font(.app(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, Space.sm).padding(.bottom, Space.xs)
                    ForEach(area.pages) { page in
                        MoreRow(page: page, isOpen: model.place == .page(page)) { model.place = .page(page); close() }
                    }
                }
            }
        }
        .padding(Space.md).frame(width: Space.text(232)).font(.app(.body))
        .presentationCompactAdaptation(.popover)
    }
}

private struct MoreRow: View {
    let page: SidebarItem
    let isOpen: Bool
    let open: () -> Void
    @State private var isHovered = false
    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.sm) {
                PackIcon(page: page).frame(width: Space.text(24))
                Text(page.title).lineLimit(1)
                Spacer(minLength: Space.sm)
                PagePill(page: page)
            }
            .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
            .background(isOpen ? AnyShapeStyle(Palette.accent.opacity(0.24)) : AnyShapeStyle(.primary.opacity(isHovered ? 0.08 : 0)), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

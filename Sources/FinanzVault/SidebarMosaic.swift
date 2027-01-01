import FinanzVaultKit
import SwiftUI

/// How the sidebar looks, chosen in Settings > Appearance.
enum SidebarStyle: String, CaseIterable, Identifiable {
    case mosaic, tiles, list
    var id: String { rawValue }
    var title: String { switch self { case .mosaic: loc("Mosaik"); case .tiles: loc("Kleine Kacheln"); case .list: loc("Liste") } }
}

enum TileSize: Int, CaseIterable {
    case large = 6, half = 3, small = 2
    var title: String { switch self { case .large: loc("Groß"); case .half: loc("Halb"); case .small: loc("Klein") } }
}

struct MosaicTile: Equatable, Identifiable {
    var page: SidebarItem, size: TileSize
    var id: SidebarItem { page }
}

/// The tiles of the mosaic, on this device. Every page that has none is under "Mehr".
@Observable
final class SidebarMosaic {
    static let shared = SidebarMosaic()
    static let standard: [MosaicTile] = [.init(page: .overview, size: .large), .init(page: .bookings, size: .half), .init(page: .statements, size: .half),
                                         .init(page: .plan, size: .large), .init(page: .loans, size: .small), .init(page: .reports, size: .small)]
    private static let key = "sidebar.mosaic", styleKey = "sidebar.style"
    private(set) var tiles: [MosaicTile]
    var style: SidebarStyle { didSet { if !Store.isOverridden { UserDefaults.standard.set(style.rawValue, forKey: Self.styleKey) } } }

    init() {
        let saved = Store.isOverridden ? nil : UserDefaults.standard.string(forKey: Self.key)
        tiles = saved.map(Self.read) ?? Self.standard
        style = (Store.isOverridden ? nil : UserDefaults.standard.string(forKey: Self.styleKey)).flatMap(SidebarStyle.init) ?? .mosaic
    }

    /// "overview:6,bookings:3". What cannot be read is left out, and there is always a tile.
    static func read(_ text: String) -> [MosaicTile] {
        var out: [MosaicTile] = []
        for part in text.split(separator: ",") {
            let pair = part.split(separator: ":")
            guard pair.count == 2, let page = SidebarItem(rawValue: String(pair[0])), let size = Int(pair[1]).flatMap(TileSize.init), !out.contains(where: { $0.page == page }) else { continue }
            out.append(MosaicTile(page: page, size: size))
        }
        return out.isEmpty ? standard : out
    }
    static func text(_ tiles: [MosaicTile]) -> String { tiles.map { "\($0.page.rawValue):\($0.size.rawValue)" }.joined(separator: ",") }

    var rest: [(title: String, pages: [SidebarItem])] { SidebarItem.areas(without: tiles.map(\.page)) }

    func resize(_ page: SidebarItem, _ size: TileSize) { change { if let i = $0.firstIndex(where: { $0.page == page }) { $0[i].size = size } } }
    func replace(_ old: SidebarItem, with new: SidebarItem) { change { list in if let i = list.firstIndex(where: { $0.page == old }), !list.contains(where: { $0.page == new }) { list[i].page = new } } }
    func add(_ page: SidebarItem) { change { if !$0.contains(where: { $0.page == page }) { $0.append(MosaicTile(page: page, size: .small)) } } }
    func remove(_ page: SidebarItem) { change { if $0.count > 1 { $0.removeAll { $0.page == page } } } }
    func move(_ page: SidebarItem, by step: Int) { change { if let i = $0.firstIndex(where: { $0.page == page }), $0.indices.contains(i + step) { $0.swapAt(i, i + step) } } }
    func reset() { change { $0 = Self.standard } }

    private func change(_ edit: (inout [MosaicTile]) -> Void) {
        edit(&tiles)
        if !Store.isOverridden { UserDefaults.standard.set(Self.text(tiles), forKey: Self.key) }
    }
}

/// Puts tiles into rows without gaps. Tiles of one row are equally high.
private nonisolated struct MosaicLayout: Layout {
    struct Units: LayoutValueKey { static let defaultValue = 6 }
    /// `Space.sm`
    var gap: CGFloat = 8

    private func frames(_ width: CGFloat, _ views: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let units = views.map { min(6, max(1, $0[Units.self])) }
        var frames = Array(repeating: CGRect.zero, count: views.count), y: CGFloat = 0
        for row in Mosaic.rows(units) {
            let sum = CGFloat(row.reduce(0) { $0 + units[$1] }), room = width - gap * CGFloat(row.count - 1)
            let widths = row.map { room * CGFloat(units[$0]) / sum }
            let height = zip(row, widths).map { views[$0].sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
            var x: CGFloat = 0
            for (i, w) in zip(row, widths) { frames[i] = CGRect(x: x, y: y, width: w, height: height); x += w + gap }
            y += height + gap
        }
        return (frames, max(0, y - gap))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 240
        return CGSize(width: width, height: frames(width, subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

/// The one surface of the sidebar: tiles, accounts, and the line with the logo. It is that of the
/// cards on the right (`CardSurface`), so both sides of the window belong together.
struct GlassTile: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var isOpen = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), dark = scheme == .dark
        content
            .background {
                shape.fill(.white.opacity(dark ? 0.06 : 0.6))
                    // Color means one thing only: here you are.
                    .overlay { if isOpen { shape.fill(Palette.accent.opacity(dark ? 0.34 : 0.22)) } }
            }
            .overlay { shape.strokeBorder(isOpen ? AnyShapeStyle(Palette.accent.opacity(0.7)) : AnyShapeStyle(.white.opacity(dark ? 0.1 : 0.9))) }
            .contentShape(shape)
    }
}

/// What the tiles say besides their name. Made once per change of the bookings.
struct TileFacts {
    var wealth = 0, course: [BalancePoint] = [], income = 0, expense = 0, today = 0
}

struct SidebarMosaicView: View {
    @Environment(AppModel.self) private var model
    let accounts: [Account]
    /// A low window: no course, and flat tiles.
    let isLow: Bool
    @State private var showsMore = false
    @State private var memo = Memo<FactKey, TileFacts>()
    private struct FactKey: Equatable { let books: Int, opening: Int, day: Date }

    private var facts: TileFacts {
        let ledger = model.ledger, mine = accounts.filter { !$0.isPoints }, opening = mine.reduce(0) { $0 + ledger.opening(of: $1) }
        return memo(.init(books: model.books.version, opening: opening, day: Day.calendar.startOfDay(for: .now))) {
            let month = Analysis.months(ledger.flow, count: 1)[0]
            return TileFacts(wealth: mine.reduce(0) { $0 + ledger.balance(of: $1) }, course: Analysis.balances(ledger.all, opening: opening, days: 30), income: month.income, expense: month.expense,
                             today: ledger.all.count { Day.calendar.isDateInToday($0.date) })
        }
    }

    var body: some View {
        let mosaic = SidebarMosaic.shared, facts = facts, rest = mosaic.rest
        MosaicLayout {
            ForEach(mosaic.tiles) { item in
                let isOpen = model.place == .page(item.page)
                Button { model.place = .page(item.page) } label: { face(item, facts, isOpen: isOpen) }
                    .buttonStyle(.plain).help(item.page.title)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(isOpen ? .isSelected : [])
                    .contextMenu { choices(item, mosaic) }
                    .layoutValue(key: MosaicLayout.Units.self, value: item.size.rawValue)
            }
            if !rest.isEmpty { more(rest, mosaic).layoutValue(key: MosaicLayout.Units.self, value: TileSize.small.rawValue) }
        }
        .padding(.horizontal, Space.md).padding(.top, Space.xs)
    }

    @ViewBuilder private func face(_ item: MosaicTile, _ facts: TileFacts, isOpen: Bool) -> some View {
        let page = item.page, calls = SidebarCounts.shared.shows(page.rawValue) ? model.calls(on: page) : 0
        Group {
            switch item.size {
            case .large where page == .overview: wealth(facts)
            case .large: wide(page, facts, calls)
            case .half:
                VStack(alignment: .leading, spacing: isLow ? 0 : Space.xs) {
                    HStack { TileIcon(page: page); Spacer(minLength: 0); badge(calls) }
                    Text(page.shortTitle).font(.app(.body).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    if !isLow { Text(detail(page, facts) ?? " ").font(.app(.caption)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(isLow ? Space.sm : Space.md)
            case .small: small(page.shortTitle, calls) { TileIcon(page: page) }
            }
        }
        .frame(maxHeight: .infinity)
        .modifier(GlassTile(isOpen: isOpen))
    }

    private func wealth(_ facts: TileFacts) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                Text("Gesamtvermögen").font(.app(.caption)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let first = facts.course.first?.cents { Text(Money.format(facts.wealth - first, sign: true)).font(.app(.caption)).monospacedDigit().foregroundStyle(.secondary).help("In 30 Tagen") }
            }
            Text(Money.format(facts.wealth)).font(.display(isLow ? 20 : 22)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if !isLow, facts.course.count > 1 { Course(points: facts.course.map(\.cents)).stroke(Palette.accentText, style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(height: 32).padding(.top, Space.sm).accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(isLow ? Space.sm : Space.md)
    }

    private func wide(_ page: SidebarItem, _ facts: TileFacts, _ calls: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                TileIcon(page: page)
                Text(page.title).font(.app(.body).weight(.semibold)).lineLimit(1)
                Spacer(minLength: Space.xs)
                badge(calls)
                if calls == 0, let detail = detail(page, facts) { Text(detail).font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
            }
            if page == .plan, facts.income > 0, !isLow {
                // How much of the income of this month is spent.
                GeometryReader { room in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.14))
                        Capsule().fill(Palette.accent).frame(width: room.size.width * min(1, Double(facts.expense) / Double(facts.income)))
                    }
                }
                .frame(height: 4).accessibilityHidden(true)
            }
        }
        .padding(isLow ? Space.sm : Space.md)
    }

    private func small(_ title: String, _ calls: Int, @ViewBuilder _ icon: () -> some View) -> some View {
        VStack(spacing: Space.xs) {
            icon().frame(height: 24)
            Text(title).font(.app(.caption)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, Space.xs).padding(.vertical, Space.sm)
        .overlay(alignment: .topTrailing) { badge(calls).padding(Space.xs) }
    }

    @ViewBuilder private func badge(_ calls: Int) -> some View {
        if calls > 0 {
            Text(calls > 99 ? "99+" : "\(calls)").font(.app(.caption).weight(.bold)).monospacedDigit().foregroundStyle(Palette.onAccent)
                .padding(.horizontal, Space.xs).frame(minWidth: 20, minHeight: 20).background(Palette.accent, in: .capsule).accessibilityLabel("\(calls) neu oder fällig")
        }
    }

    /// One short fact that is true right now.
    private func detail(_ page: SidebarItem, _ facts: TileFacts) -> String? {
        switch page {
        case .overview: return Money.format(facts.wealth)
        case .bookings: return facts.today > 0 ? (facts.today == 1 ? loc("1 heute") : loc("\(facts.today) heute")) : model.entries(on: page).map { loc("\($0.formatted(.number.locale(german))) gesamt") }
        case .statements: return model.statements.newCount > 0 ? loc("\(model.statements.newCount) neu") : model.statements.list.isEmpty ? nil : StatementGroup.count(model.statements.list.filter { !$0.isNotice })
        case .plan: return facts.income == 0 && facts.expense == 0 ? nil : facts.income >= facts.expense ? loc("\(Money.format(facts.income - facts.expense)) übrig") : loc("\(Money.format(facts.expense - facts.income)) im Minus")
        case .reports: return nil
        default: return model.entries(on: page).flatMap { $0 > 0 ? "\($0)" : nil }
        }
    }

    private func more(_ rest: [(title: String, pages: [SidebarItem])], _ mosaic: SidebarMosaic) -> some View {
        let open = rest.flatMap(\.pages).first { model.place == .page($0) }
        let calls = rest.flatMap(\.pages).reduce(0) { $0 + (SidebarCounts.shared.shows($1.rawValue) ? model.calls(on: $1) : 0) }
        return Button { showsMore = true } label: {
            small(open?.shortTitle ?? loc("Mehr"), calls) { if let open { TileIcon(page: open) } else { Image(systemName: "ellipsis").font(.app(.title3)).foregroundStyle(.secondary) } }
                .frame(maxHeight: .infinity).modifier(GlassTile(isOpen: open != nil))
        }
        .buttonStyle(.plain).help("Alle weiteren Seiten").accessibilityLabel(open.map { "Mehr, offen ist \($0.title)" } ?? "Mehr")
        .popover(isPresented: $showsMore, arrowEdge: .trailing) { SidebarMore(rest: rest) { showsMore = false } }
        .contextMenu { add(mosaic) }
    }

    private func add(_ mosaic: SidebarMosaic) -> some View {
        Menu("Kachel hinzufügen", systemImage: "plus") {
            ForEach(mosaic.rest, id: \.title) { area in Section(area.title) { ForEach(area.pages) { page in Button(page.title) { mosaic.add(page) } } } }
        }
    }

    @ViewBuilder private func choices(_ item: MosaicTile, _ mosaic: SidebarMosaic) -> some View {
        Picker("Größe", selection: .init(get: { item.size }, set: { mosaic.resize(item.page, $0) })) { ForEach(TileSize.allCases, id: \.self) { Text($0.title).tag($0) } }
        Menu("Tauschen gegen", systemImage: "arrow.left.arrow.right") {
            ForEach(mosaic.rest, id: \.title) { area in Section(area.title) { ForEach(area.pages) { new in Button(new.title) { mosaic.replace(item.page, with: new) } } } }
        }
        .disabled(mosaic.rest.isEmpty)
        Button("Nach vorn", systemImage: "arrow.left") { mosaic.move(item.page, by: -1) }.disabled(item.page == mosaic.tiles.first?.page)
        Button("Nach hinten", systemImage: "arrow.right") { mosaic.move(item.page, by: 1) }.disabled(item.page == mosaic.tiles.last?.page)
        Button("Unter „Mehr“ ablegen", systemImage: "ellipsis.circle") { mosaic.remove(item.page) }.disabled(mosaic.tiles.count < 2)
        Divider()
        add(mosaic)
        Button("Kacheln zurücksetzen", systemImage: "arrow.counterclockwise") { mosaic.reset() }.disabled(mosaic.tiles == SidebarMosaic.standard)
    }
}

/// Only the drawing, in one color: the tile already is its ground.
private struct TileIcon: View {
    let page: SidebarItem
    var body: some View {
        Image(systemName: ThemeStore.shared.icons.symbol(for: page)).font(.app(.title3)).foregroundStyle(Palette.accentText).frame(width: 24, height: 24)
    }
}

/// A line without axes, from the lowest to the highest point.
private nonisolated struct Course: Shape {
    let points: [Int]
    func path(in rect: CGRect) -> Path {
        guard points.count > 1, let low = points.min(), let high = points.max() else { return Path() }
        let span = CGFloat(max(1, high - low))
        return Path { path in
            for (i, value) in points.enumerated() {
                let spot = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(points.count - 1), y: high == low ? rect.midY : rect.maxY - rect.height * CGFloat(value - low) / span)
                if i == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
            }
        }
    }
}

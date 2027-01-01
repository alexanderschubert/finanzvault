import FinanzVaultKit
import SwiftUI

/// What the bar above the statements leaves in.
enum StatementPeriod: Hashable {
    case all, quarter, year(Int), own(BookingPeriod)
    /// Opens the window to type one.
    static let custom = StatementPeriod.own(.custom)
    func contains(_ day: Date) -> Bool {
        switch self {
        case .all: true
        case .quarter: day >= Day.calendar.date(byAdding: .month, value: -3, to: .now) ?? .now
        case .year(let year): Day.calendar.component(.year, from: day) == year
        case .own(let period): period.range()?.contains(day) ?? true
        }
    }
}

enum StatementKind: String, CaseIterable {
    case all = "Alle anzeigen", statements = "Kontoauszüge", notices = "Mitteilungen"
    func contains(_ item: StatementInfo) -> Bool { self == .all || item.isNotice == (self == .notices) }
}

enum StatementStatus: String, CaseIterable {
    case all = "Alle anzeigen", new = "Neu", open = "Nicht in Paperless", sent = "In Paperless"
    func contains(_ item: StatementInfo) -> Bool {
        switch self {
        case .all: true
        // The book knows, see `isNew`.
        case .new: item.seen == nil
        case .open: item.sent == nil
        case .sent: item.sent != nil
        }
    }
}

/// The first page of a PDF, small. Runs off the main thread.
nonisolated enum Thumbnail {
    @concurrent static func make(_ id: UUID, shelf: StatementShelf, vault: Vault, width: Int = 264) async -> CGImage? {
        guard let data = try? shelf.pdf(id, with: vault), let provider = CGDataProvider(data: data as CFData),
              let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox), turned = page.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { return nil }
        let height = min(width * 3, Int(CGFloat(width) * size.height / size.width))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        let scale = CGFloat(width) / size.width
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

/// Period, status, and account, above both views.
struct StatementFilters: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var narrow
    let accounts: [Account]
    @Binding var isGallery: Bool
    @State private var choosing = false

    var body: some View {
        @Bindable var book = model.statements
        let used = Set(book.list.compactMap(\.account)), years = Set(book.list.map { Day.calendar.component(.year, from: $0.day) }).sorted(by: >)
        ScrollView(.horizontal) {
            HStack(spacing: Space.lg) {
                filter(loc("Zeitraum")) {
                    Picker("Zeitraum", selection: .init(get: { book.period }, set: { if $0 == .custom { choosing = true } else { book.period = $0 } })) {
                        Text("Alle anzeigen").tag(StatementPeriod.all)
                        Text("Letzte 3 Monate").tag(StatementPeriod.quarter)
                        ForEach(years, id: \.self) { Text(String($0)).tag(StatementPeriod.year($0)) }
                        if case .own(let period) = book.period { Text(period.title).tag(book.period) }
                        Divider()
                        Text("Jahr oder Datum eingeben …").tag(StatementPeriod.custom)
                    }
                }
                if book.list.contains(where: \.isNotice) { filter(loc("Art")) { Picker("Art", selection: $book.kind) { ForEach(StatementKind.allCases, id: \.self) { Text(loc(key: $0.rawValue)).tag($0) } } } }
                filter(loc("Status")) { Picker("Status", selection: $book.status) { ForEach(StatementStatus.allCases, id: \.self) { Text(loc(key: $0.rawValue)).tag($0) } } }
                filter(loc("Konto")) {
                    Picker("Konto", selection: $book.account) {
                        Text("Alle anzeigen").tag(UUID?.none)
                        ForEach(accounts.filter { used.contains($0.uid) }) { Text($0.name).tag(Optional($0.uid)) }
                    }
                }
                Picker("Ansicht", selection: $isGallery) {
                    Label("Galerie", systemImage: "square.grid.2x2").tag(true)
                    Label("Liste", systemImage: "list.bullet").tag(false)
                }
                .pickerStyle(.segmented).labelStyle(.iconOnly).labelsHidden().fixedSize().help("Galerie oder Liste")
            }
            .font(.app(.callout))
            .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
        }
        .scrollIndicators(.never)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $choosing) {
            PeriodSheet(period: .init(get: {
                switch book.period {
                case .own(let period): period
                case .year(let year): BookingPeriod.parse(String(year)) ?? .all
                case .all, .quarter: .all
                }
            }, set: { book.period = .own($0) })).themed()
        }
    }

    private func filter(_ title: String, @ViewBuilder _ picker: () -> some View) -> some View {
        HStack(spacing: Space.xs) {
            Text(title + ":").foregroundStyle(.secondary)
            picker().labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }
}

/// All statements as small pages. A click chooses, a double click opens.
struct StatementGallery<Choices: View>: View {
    @Environment(AppModel.self) private var model
    let accounts: [Account]
    let open: (StatementInfo) -> Void
    let delete: (Set<UUID>) -> Void
    @ViewBuilder let choices: (Set<UUID>) -> Choices
    /// Where ⇧ starts from.
    @State private var anchor: UUID?
    @State private var columns = 1
    /// The boxes that are closed, one id per line.
    @AppStorage("statements.closed") private var closed = ""
    #if os(macOS)
    @FocusState private var isFocused: Bool
    #endif
    @Environment(\.isNarrow) private var narrow
    /// On a phone two pages fit side by side, also inside a box.
    private var cell: CGFloat { Space.text(narrow ? 120 : 136) }
    private var margin: CGFloat { narrow ? Space.md : Space.lg }
    private var inset: CGFloat { model.statements.account == nil ? (narrow ? Space.sm : Space.lg) : 0 }

    var body: some View {
        let book = model.statements, groups = StatementGroup.make(book.shown, accounts: accounts)
        // A closed box is passed over by the arrow keys and by ⇧.
        let open = groups.filter { !isClosed($0) }.flatMap { group in group.parts.map(group.only) }, items = open.flatMap(\.items)
        ScrollViewReader { reader in
            ScrollView {
                // Not lazy: a box says how tall it is only once it is there. The pages inside load by themselves.
                VStack(spacing: Space.lg) {
                    // With one account chosen above there is nothing to keep apart.
                    if book.account != nil { ForEach(groups) { parts($0, items) } } else { ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: Space.lg) {
                            Button { toggle(group) } label: { StatementGroupTitle(group: group, isOpen: !isClosed(group)).contentShape(.rect) }
                                .buttonStyle(.plain).help(isClosed(group) ? "Auszüge zeigen" : "Auszüge einklappen")
                            if !isClosed(group) { parts(group, items) }
                        }
                        .padding(.horizontal, inset).padding(.vertical, Space.lg)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .modifier(CardSurface(tint: nil))
                    } }
                }
                .padding(margin)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columns = max(1, Int(($0 - 2 * (margin + inset) + Space.sm) / (cell + Space.sm))) }
                if groups.isEmpty { Text("Kein Auszug passt zu den Filtern.").foregroundStyle(.secondary).padding(Space.xxl) }
                if book.foreign > 0 { Text("\(book.foreign) weitere gehören zu einem anderen Passwort.").font(.app(.callout)).foregroundStyle(.secondary).padding(.bottom, Space.lg) }
            }
            #if os(macOS)
            .focusable().focusEffectDisabled().focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let across = switch press.key { case .leftArrow: -1; case .rightArrow: 1; default: 0 }
                let now = items.first { $0.id == anchor } ?? items.first { book.selection.contains($0.id) }
                guard let next = StatementGroup.next(from: now?.id, in: open, columns: columns, across: across, down: press.key == .upArrow ? -1 : 1),
                      let item = items.first(where: { $0.id == next }) else { return .handled }
                choose(item, items, plain: true)
                reader.scrollTo(next)
                return .handled
            }
            .onKeyPress(keys: [.space, .return]) { _ in
                guard let item = book.chosen.first else { return .ignored }
                self.open(item)
                return .handled
            }
            .onDeleteCommand { delete(Set(book.chosen.map(\.id))) }
            #endif
        }
    }

    /// Statements and other letters of one account, apart. A title only where there are both, or letters alone.
    @ViewBuilder private func parts(_ group: StatementGroup, _ items: [StatementInfo]) -> some View {
        let parts = group.parts
        ForEach(parts) { part in
            VStack(alignment: .leading, spacing: Space.md) {
                if parts.contains(where: \.isNotice) { StatementPartTitle(part: part) }
                pages(group.only(part), items)
            }
        }
    }

    private func pages(_ group: StatementGroup, _ items: [StatementInfo]) -> some View {
        let book = model.statements
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: cell), spacing: Space.sm, alignment: .top)], spacing: Space.lg) {
            ForEach(group.items) { item in
                StatementCell(item: item, account: group.account, isChosen: book.selection.contains(item.id))
                    .contentShape(.rect)
                    #if os(macOS)
                    .onTapGesture(count: 2) { choose(item, items, plain: true); open(item) }
                    .simultaneousGesture(TapGesture().onEnded { choose(item, items, plain: false); isFocused = true })
                    #else
                    .onTapGesture { book.selection = [item.id]; open(item) }
                    #endif
                    .contextMenu { choices(book.selection.contains(item.id) ? book.selection : [item.id]) }
                    .id(item.id)
            }
        }
    }

    private func isClosed(_ group: StatementGroup) -> Bool { model.statements.account == nil && closed.split(separator: "\n").contains(Substring(group.id)) }

    private func toggle(_ group: StatementGroup) {
        let wasClosed = isClosed(group)
        var ids = closed.split(separator: "\n").map(String.init).filter { $0 != group.id }
        // What cannot be seen must not be chosen: Delete would take it.
        if !wasClosed { ids.append(group.id); model.statements.selection.subtract(group.items.map(\.id)) }
        closed = ids.joined(separator: "\n")
    }

    #if os(macOS)
    private func choose(_ item: StatementInfo, _ items: [StatementInfo], plain: Bool) {
        let keys = plain ? [] : NSEvent.modifierFlags, book = model.statements
        if keys.contains(.command) {
            if book.selection.remove(item.id) == nil { book.selection.insert(item.id) }
        } else if keys.contains(.shift), let a = items.firstIndex(where: { $0.id == anchor }), let b = items.firstIndex(where: { $0.id == item.id }) {
            book.selection = Set(items[min(a, b)...max(a, b)].map(\.id))
            return
        } else { book.selection = [item.id] }
        anchor = item.id
    }
    #endif
}

/// "Mitteilungen 4", inside the box of an account.
struct StatementPartTitle: View {
    let part: StatementGroup.Part
    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: part.isNotice ? "envelope" : "doc.text").accessibilityHidden(true)
            Text(part.title).fontWeight(.medium)
            Text("\(part.items.count)").monospacedDigit()
        }
        .font(.app(.callout)).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Account, number of statements, and how many are new, above the statements of one account.
struct StatementGroupTitle: View {
    @Environment(AppModel.self) private var model
    let group: StatementGroup
    /// nil where it cannot be closed.
    var isOpen: Bool?

    var body: some View {
        let new = group.items.count(where: model.statements.isNew)
        HStack(spacing: Space.sm) {
            if let account = group.account { AccountIcon(account: account) } else { Image(systemName: "doc.text").foregroundStyle(.secondary) }
            Text(group.title).font(.app(.headline)).foregroundStyle(Color.primary).lineLimit(1)
            if new > 0 { NewDot() }
            Spacer(minLength: Space.sm)
            Text(StatementGroup.count(group.items) + (new > 0 ? loc(", \(new) neu") : "")).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
            if let isOpen { Image(systemName: "chevron.right").font(.app(.callout)).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)).accessibilityHidden(true) }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}

/// The blue dot: nobody has opened this yet.
struct NewDot: View {
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(Tone.fresh).frame(width: size, height: size)
            // A rim, so it also shows on a white page and on a dark one.
            .overlay { Circle().strokeBorder(.background, lineWidth: size > 10 ? 2 : 0) }
            .help("Neu, noch nicht geöffnet").accessibilityLabel("Neu")
    }
}

private struct StatementCell: View {
    @Environment(AppModel.self) private var model
    let item: StatementInfo
    let account: Account?
    let isChosen: Bool
    @State private var picture: CGImage?

    var body: some View {
        VStack(spacing: Space.xs) {
            page
                .frame(width: Space.text(96), height: Space.text(136))
                .background(.white)
                .clipShape(.rect(cornerRadius: 4, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.separator) }
                .overlay(alignment: .bottomLeading) { if let account { AccountIcon(account: account).padding(Space.xs) } }
                .overlay(alignment: .topTrailing) {
                    if let sent = item.sent {
                        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, Tone.incomeBar).padding(Space.xs)
                            .help("Am \(Day.text(sent)) an Paperless gesendet").accessibilityLabel("In Paperless")
                    }
                }
                .overlay(alignment: .topLeading) { if model.statements.isNew(item) { NewDot(size: 14).offset(x: -4, y: -4) } }
                .padding(Space.xs)
                .background(isChosen ? AnyShapeStyle(Palette.accent.opacity(0.3)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8, style: .continuous))
            Text(item.title).font(.app(.callout).weight(.medium)).lineLimit(1).truncationMode(.middle)
            Text(Day.text(item.day)).font(.app(.callout)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .help([item.title, account?.name ?? item.accountName].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .task(id: item.hash) { picture = await model.statements.picture(of: item) }
    }

    @ViewBuilder private var page: some View {
        if let picture { Image(decorative: picture, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: Space.text(96), height: Space.text(136), alignment: .top) } else {
            Image(systemName: "doc.text").font(.app(.title2)).foregroundStyle(.gray)
        }
    }
}

import FinanzVaultKit
import SwiftUI

/// Colors people can give a category. Always shown with an icon and a name.
enum CategoryColor {
    private static let values: [(String, UInt32, UInt32)] = [
        (loc("Blau"), 0x257DE0, 0x338CED), ("Orange", 0xF47230, 0xE76624), (loc("Türkis"), 0x00B894, 0x00A888),
        (loc("Gelb"), 0xF2A600, 0xD28E05), ("Magenta", 0xEE7FAC, 0xE24D8B), (loc("Grün"), 0x008A17, 0x0AAC23),
        (loc("Violett"), 0x6A4CE2, 0x9887EF), (loc("Rot"), 0xEC4647, 0xEB6263),
    ]
    static var count: Int { values.count }
    static func name(_ slot: Int) -> String { values[slot % count].0 }
    static func color(_ slot: Int) -> Color { Color(light: values[slot % count].1, dark: values[slot % count].2) }

    /// The slot closest to "#rrggbb", blue when unreadable.
    static func nearest(_ hex: String) -> Int {
        guard hex.count == 7, let wanted = UInt32(hex.dropFirst(), radix: 16) else { return 0 }
        func distance(_ other: UInt32) -> Int {
            [16, 8, 0].reduce(0) { sum, shift in
                let d = Int(wanted >> shift & 0xFF) - Int(other >> shift & 0xFF)
                return sum + d * d
            }
        }
        return values.indices.min { distance(values[$0].1) < distance(values[$1].1) } ?? 0
    }
}

enum Tone {
    static let income = Color(light: 0x0B7A3B, dark: 0x5FD38D)
    static let minus = Color(light: 0xC43B3B, dark: 0xFF7B7B)
    static let warning = Color(light: 0xB3261E, dark: 0xFF8A80)
    /// Neither good nor bad: nobody knows yet.
    static let unsure = Color(light: 0xB45309, dark: 0xFFB347)
    /// Checked for color blindness and contrast as a pair, light and dark.
    static let incomeBar = Color(light: 0x12946E, dark: 0x16A57A)
    static let expenseBar = Color(hex: 0xE5484D)
    static let debt = Color(light: 0x6A4CE2, dark: 0x9887EF)
    /// The dot on something new.
    static let fresh = Color(light: 0x257DE0, dark: 0x4DA3FF)
    static let left = Color(light: 0x257DE0, dark: 0x338CED)
}

/// How an amount is colored.
enum AmountFlow {
    /// Plus is green, minus is red.
    case auto
    /// Money that goes out, written without a minus: red.
    case out
    /// Neither, like the parts of a list of expenses.
    case plain
}

/// Money in is green, money out is red.
struct Amount: View {
    @Environment(\.backgroundProminence) private var prominence
    let cents: Int
    var signed = false
    var flow = AmountFlow.auto
    /// "−45,10" as on a statement, where every amount is in euros.
    var isBare = false
    var body: some View {
        Text(isBare ? Self.bare(cents) : Money.format(cents, sign: signed))
            .accessibilityLabel(Money.format(cents, sign: signed))
            .monospacedDigit()
            .foregroundStyle(style)
            .lineLimit(1)
    }

    static func bare(_ cents: Int) -> String {
        Money.format(cents).replacing("€", with: "").replacing("-", with: "\u{2212}").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var style: AnyShapeStyle {
        // Red or green on a selected blue row cannot be read.
        if prominence == .increased { return AnyShapeStyle(.primary) }
        return switch flow {
        case .plain: AnyShapeStyle(.primary)
        case .out: cents > 0 ? AnyShapeStyle(Tone.minus) : AnyShapeStyle(.primary)
        case .auto: cents < 0 ? AnyShapeStyle(Tone.minus) : cents > 0 ? AnyShapeStyle(Tone.income) : AnyShapeStyle(.primary)
        }
    }
}

/// A name on the left and an amount on the right edge.
struct AmountLine: View {
    let title: String
    let cents: Int
    var flow = AmountFlow.auto
    var body: some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Amount(cents: cents, flow: flow)
        }
        .contentShape(.rect)
    }
}

struct CategoryTile: View {
    let category: SpendCategory?
    var body: some View {
        let color = category.map { CategoryColor.color($0.colorSlot) } ?? Color.secondary
        let pack = ThemeStore.shared.icons
        Group {
            if pack.isColorful { PackIcon(category: category, size: 32) } else {
                PackIcon(category: category).font(.app(.body).weight(.medium)).frame(width: 32, height: 32).background(color.opacity(0.16), in: .circle)
            }
        }
            .accessibilityHidden(true)
    }
}

/// A quiet content surface with a title line.
struct Card<Content: View>: View {
    let title: String
    var name: String
    var area: String
    var tint: Color?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if !title.isEmpty { Text(title).font(.app(.headline)) }
            content
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(CardSurface(tint: tint))
        .gridProbe(name, area: area, edge: nil)
    }
}

struct BudgetBar: View {
    let spent: Int
    let budget: Int
    var color: Color = Palette.accent
    var body: some View {
        let over = spent > budget
        GeometryReader { proxy in
            Capsule().fill(.quaternary)
            Capsule().fill((over ? Tone.warning : color).gradient)
                .frame(width: proxy.size.width * min(1, Double(max(0, spent)) / Double(max(1, budget))))
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Budget")
        .accessibilityValue("\(Money.format(spent)) von \(Money.format(budget))")
    }
}

extension CategoryTree {
    init(_ categories: [SpendCategory]) { self.init(categories.map { .init(id: $0.uid, name: $0.name, parent: $0.parentID, rank: $0.rank) }) }
}

/// The choices of a category picker: main categories, each followed by its own.
struct CategoryOptions: View {
    let categories: [SpendCategory]
    var body: some View {
        let tree = CategoryTree(categories)
        ForEach(tree.ordered, id: \.self) { Text(tree.path(of: $0)).tag(Optional($0)) }
    }
}

/// Page data computed once per redraw from the queries.
final class Ledger {
    let categories: [UUID: SpendCategory]
    let tree: CategoryTree
    let bookings: [Booking]
    let all: [Entry]
    /// Without moves between own accounts.
    let flow: [Entry]
    /// What the bookings up to today add up to, per account.
    private let sums: [UUID: Int]
    let transfers: Set<UUID>
    /// Where the bookings of an account stand in `bookings` and `all`.
    private let places: [UUID: [Int]]
    private let ids: [UUID]
    private var paid: [UUID: (since: Date?, cents: Int)] = [:]

    init(_ bookings: [Booking], _ categories: [SpendCategory]) {
        self.bookings = bookings
        self.categories = Dictionary(categories.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        tree = CategoryTree(categories)
        let transfers = Set(categories.filter(\.isTransfer).map(\.uid)), now = Date.now
        // Each property of a model is slow to read, so each is read once.
        var all: [Entry] = [], sums: [UUID: Int] = [:], places: [UUID: [Int]] = [:], ids: [UUID] = []
        all.reserveCapacity(bookings.count)
        for b in bookings {
            let entry = Entry(date: b.date, cents: b.cents, category: b.categoryID)
            all.append(entry)
            let account = b.accountID
            places[account, default: []].append(ids.count)
            ids.append(b.uid)
            if entry.date <= now { sums[account, default: 0] += entry.cents }
        }
        (self.all, self.sums, self.places, self.ids, self.transfers) = (all, sums, places, ids, transfers)
        flow = all.filter { $0.category.map { !transfers.contains($0) } ?? true }
    }

    /// Without own transfers, counted for the main categories.
    private(set) lazy var mainFlow: [Entry] = tree.rolledUp(flow)

    /// The bookings of one account, newest first.
    func list(of account: UUID) -> [(id: UUID, booking: Booking, entry: Entry)] { (places[account] ?? []).map { (ids[$0], bookings[$0], all[$0]) } }

    private(set) lazy var looseCount = all.count { $0.category == nil }

    func balance(of account: Account) -> Int { opening(of: account) + (sums[account.uid] ?? 0) }

    private var totals: [UUID: (day: Date, cents: Int)] = [:]
    /// All bookings of an account up to this day, the day included.
    func total(of account: UUID, until date: Date) -> Int {
        let day = Day.calendar.startOfDay(for: date)
        if let known = totals[account], known.day == day { return known.cents }
        let end = Day.calendar.date(byAdding: .day, value: 1, to: day)!
        let cents = (places[account] ?? []).reduce(0) { all[$1].date < end ? $0 + all[$1].cents : $0 }
        totals[account] = (day, cents)
        return cents
    }

    /// What each card billed, worked out once.
    var cards: [UUID: CardPlan] = [:]

    /// What each category spent this month. Main categories include their own subcategories.
    private(set) lazy var spentThisMonth: [UUID?: Int] = spentInMonth(flow).merging(mainSpentThisMonth) { _, main in main }

    /// What counts against the budget: this month, or everything for a total budget.
    func spentOfBudget(_ category: SpendCategory, month: [UUID?: Int]) -> Int {
        guard category.isTotalBudget, category.budgetCents > 0 else { return month[category.uid] ?? 0 }
        let since = category.budgetStart
        if let known = paid[category.uid], known.since == since { return known.cents }
        let cents = Analysis.paid(flow, in: tree.family(of: category.uid), since: since)
        paid[category.uid] = (since, cents)
        return cents
    }

    private(set) lazy var mainSpentThisMonth: [UUID?: Int] = spentInMonth(mainFlow)

    private func spentInMonth(_ entries: [Entry]) -> [UUID?: Int] {
        let start = Analysis.startOfMonth(.now)
        return Analysis.spending(entries, from: start, to: Day.calendar.date(byAdding: .month, value: 1, to: start)!)
    }
}

/// Puts views next to each other and starts a new line when it is full.
struct FlowRow: Layout {
    var spacing: CGFloat
    var lines: CGFloat

    private func place(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, height) = (0, y + height + lines, 0) }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            height = max(height, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

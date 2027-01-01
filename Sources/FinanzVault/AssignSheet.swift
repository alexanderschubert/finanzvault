import FinanzVaultKit
import SwiftData
import SwiftUI

extension AppModel {
    /// One step of assigning, so it can be taken back.
    struct Assignment {
        let name: String, bookings: Set<UUID>
        /// The keyword list of the category as it was before.
        let category: UUID, keywordsBefore: String
    }

    func assign(_ group: PayeeGroup, to category: UUID, remember: Bool) -> Assignment? {
        guard let target = fetch(SpendCategory.self).first(where: { $0.uid == category }) else { return nil }
        let step = Assignment(name: group.name, bookings: Set(group.items), category: category, keywordsBefore: target.keywords)
        if remember, let word = group.keyword {
            target.keywords = Tags.split(target.keywords + "," + word).joined(separator: ", ")
        }
        setCategory(step.bookings, category)
        return step
    }

    func takeBack(_ step: Assignment) {
        fetch(SpendCategory.self).first { $0.uid == step.category }?.keywords = step.keywordsBefore
        setCategory(step.bookings, nil)
    }
}

/// Bookings without a category, one line per payee. One choice sorts them all.
struct AssignSheet: View {
    @Environment(\.isNarrow) private var isNarrow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var bookings: [Booking]
    @Query private var categories: [SpendCategory]
    @AppStorage("assign.remember") private var remember = true
    @State private var steps: [AppModel.Assignment] = []
    @State private var open: Set<String> = []

    var body: some View {
        let byID = Dictionary(bookings.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = groups(byID)
        let left = groups.reduce(0) { $0 + $1.items.count }
        let suggested = groups.filter { $0.suggestion != nil }

        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Umsätze zuordnen").font(.app(.title2).weight(.semibold))
                Text("Wähle einmal die Kategorie, sie gilt für alle Umsätze dieses Empfängers. Die größten Beträge stehen oben.")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                ProgressView(value: Double(bookings.count - left), total: Double(max(1, bookings.count)))
                Text("\(bookings.count - left) von \(bookings.count) Umsätzen haben eine Kategorie").foregroundStyle(.secondary).monospacedDigit()
            }
            if groups.isEmpty {
                ContentUnavailableView("Alles zugeordnet", systemImage: "checkmark.circle").sheetList(400)
            } else {
                List(groups) { group in row(group, byID) }.sheetList(400)
            }
            Toggle("Für neue Umsätze merken", isOn: $remember)
                .help("Legt das Stichwort bei der Kategorie ab. Unter Kategorien kannst du es ändern.")
            HStack {
                if let last = steps.last {
                    Button("„\(String(last.name.prefix(24)))“ rückgängig", systemImage: "arrow.uturn.backward") {
                        model.takeBack(last)
                        steps.removeLast()
                    }
                }
                Spacer()
                if suggested.count > 1 {
                    Button("\(suggested.count) Vorschläge übernehmen") {
                        for group in suggested { if let id = group.suggestion { choose(group, id) } }
                    }
                }
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.margin)
        .sheetWidth(680)
        .noInitialFocus()
    }

    /// The biggest amounts first.
    private func groups(_ byID: [UUID: Booking]) -> [PayeeGroup] {
        func size(_ group: PayeeGroup) -> Int { group.items.reduce(0) { $0 + abs(byID[$1]?.cents ?? 0) } }
        return PayeeGroup.make(bookings.map { .init(id: $0.uid, payee: $0.payee, purpose: $0.purpose, category: $0.categoryID) })
            .map { (group: $0, size: size($0)) }.sorted { ($1.size, $0.group.id) < ($0.size, $1.group.id) }.map(\.group)
    }

    private func choose(_ group: PayeeGroup, _ category: UUID) {
        if let step = model.assign(group, to: category, remember: remember) { steps.append(step) }
    }

    private func row(_ group: PayeeGroup, _ byID: [UUID: Booking]) -> some View {
        let items = group.items.compactMap { byID[$0] }.sorted { $0.date > $1.date }
        let isOpen = open.contains(group.id)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Flex(spacing: Space.md, lines: Space.sm) {
                Button { if isOpen { open.remove(group.id) } else { open.insert(group.id) } } label: {
                    HStack(spacing: Space.md) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").foregroundStyle(.secondary).frame(width: 12)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(group.name).fontWeight(.medium).lineLimit(1)
                            Text(detail(group, items)).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: Space.sm)
                        Amount(cents: items.reduce(0) { $0 + $1.cents }, signed: true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Umsätze ausblenden" : "Umsätze zeigen")
                if let id = group.suggestion, let category = categories.first(where: { $0.uid == id }) {
                    Button(category.name, systemImage: "checkmark") { choose(group, id) }
                        .help("Vorschlag: So sind andere Umsätze dieses Empfängers zugeordnet")
                }
                Picker("Kategorie für \(group.name)", selection: .init(get: { UUID?.none }, set: { if let id = $0 { choose(group, id) } })) {
                    Text("Kategorie wählen").tag(UUID?.none)
                    Divider()
                    CategoryOptions(categories: categories)
                }
                .labelsHidden()
                .frame(width: isNarrow ? nil : Space.text(152))
            }
            if isOpen {
                ForEach(items.prefix(8)) { booking in
                    HStack(spacing: Space.md) {
                        Text(Day.text(booking.date)).monospacedDigit()
                        Text(booking.purpose.isEmpty ? booking.title : booking.purpose).lineLimit(1)
                        Spacer()
                        Text(Money.format(booking.cents)).monospacedDigit()
                    }
                    .font(.app(.callout)).foregroundStyle(.secondary)
                    .padding(.leading, Space.xxl)
                }
                if items.count > 8 {
                    Text("und \(items.count - 8) weitere").font(.app(.callout)).foregroundStyle(.secondary).padding(.leading, Space.xxl)
                }
            }
        }
        .padding(.vertical, Space.xs)
    }

    private func detail(_ group: PayeeGroup, _ items: [Booking]) -> String {
        let count = items.count == 1 ? loc("1 Umsatz") : loc("\(items.count) Umsätze")
        let word = !remember ? "" : group.keyword.map { loc(" · Stichwort „\($0)“") } ?? loc(" · ohne Stichwort")
        return count + (items.first.map { loc(" · zuletzt \(Day.text($0.date))") } ?? "") + word
    }
}

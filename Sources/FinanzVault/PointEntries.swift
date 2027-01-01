import FinanzVaultKit
import SwiftData
import SwiftUI

/// Points that came or went. Not a `Booking`: points are no money and must never get into a sum of it.
@Model
final class PointEntry {
    var uid: UUID = UUID()
    var accountID: UUID = UUID()
    var date: Date = Date.now
    var title: String = ""
    var detail: String = ""
    var points: Int = 0
    init(uid: UUID, account: UUID, line: PointLine) { (self.uid, accountID, date, title, detail, points) = (uid, account, line.date, line.title, line.detail, line.points) }
}

extension AppModel {
    /// Adds what is new and returns how many that were. What is there stays, also when the page no longer shows it.
    @discardableResult
    func takePoints(_ lines: [PointLine]) -> Int {
        guard phase == .unlocked, !lines.isEmpty, let account = fetch(Account.self).filter(\.isPoints).min(by: { $0.createdAt < $1.createdAt }) else { return 0 }
        let known = Dictionary(fetch(PointEntry.self).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        var new = 0, changed = false
        let named = PointList.named(lines, account: account.uid), ids = Set(named.map(\.id))
        // The reader before 6.1 may have given the same line another name.
        var others = known.values.filter { $0.accountID == account.uid && !ids.contains($0.uid) }
        for (id, line) in named {
            if let old = known[id] {
                if old.detail != line.detail { (old.detail, changed) = (line.detail, true) }
            } else if let i = others.firstIndex(where: { $0.points == line.points && Day.calendar.isDate($0.date, inSameDayAs: line.date) && line.isSame(title: $0.title, detail: $0.detail) }) {
                let old = others.remove(at: i)
                if old.title != line.title || old.detail != line.detail { (old.title, old.detail, changed) = (line.title, line.detail, true) }
            } else { context.insert(PointEntry(uid: id, account: account.uid, line: line)); new += 1 }
        }
        if new > 0 || changed { save() }
        return new
    }
}

/// The list below the number of points, newest first, by month.
struct PointEntriesCard: View {
    let account: Account
    @Query private var entries: [PointEntry]
    @State private var search = ""

    init(account: Account) {
        self.account = account
        let id = account.uid
        _entries = Query(filter: #Predicate<PointEntry> { $0.accountID == id }, sort: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.title)])
    }

    var body: some View {
        if !entries.isEmpty {
            let shown = search.isEmpty ? entries : entries.filter { "\($0.title) \($0.detail)".localizedStandardContains(search) }
            let months = Dictionary(grouping: shown) { Analysis.startOfMonth($0.date) }.sorted { $0.key > $1.key }
            Card(title: entries.count == 1 ? loc("1 Umsatz") : loc("\(entries.count) Umsätze"), name: "pointentries", area: "points") {
                if entries.count > 12 { TextField("Partner suchen", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: Space.text(280)) }
                if shown.isEmpty { Text("Kein Umsatz passt zur Suche.").foregroundStyle(.secondary) }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(months, id: \.key) { month, list in
                        HStack {
                            Text(month.formatted(.dateTime.month(.wide).year().locale(german)))
                            Spacer()
                            PointAmount(points: list.reduce(0) { $0 + $1.points })
                        }
                        .fontWeight(.semibold).padding(.top, Space.lg).padding(.bottom, Space.xs)
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                        ForEach(list) { row($0) }
                    }
                }
            }
        }
    }

    private func row(_ entry: PointEntry) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text(Day.text(entry.date)).foregroundStyle(.secondary).monospacedDigit()
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.title).lineLimit(1)
                    if !entry.detail.isEmpty { Text(entry.detail).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: Space.md)
                PointAmount(points: entry.points)
            }
            .padding(.vertical, Space.sm)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "+120 °P", green or red like an amount.
struct PointAmount: View {
    let points: Int
    var body: some View {
        Text("\(points > 0 ? "+" : "")\(points.formatted(.number.locale(german))) °P").monospacedDigit().lineLimit(1)
            .foregroundStyle(points < 0 ? AnyShapeStyle(Tone.minus) : points > 0 ? AnyShapeStyle(Tone.income) : AnyShapeStyle(.secondary))
            .accessibilityLabel("\(points) Punkte")
    }
}

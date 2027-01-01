import FinanzVaultKit
import SwiftUI

/// One tag and what stands behind it.
struct TagLine: Identifiable, Equatable {
    let name: String
    var count = 0, cents = 0, last = Date.distantPast
    var id: String { name.lowercased() }
}

extension AppModel {
    func makeTagLines() -> [TagLine] {
        var lines: [String: TagLine] = [:]
        for booking in fetch(Booking.self) {
            let text = booking.tags
            guard !text.isEmpty else { continue }
            let cents = booking.cents, date = booking.date
            for name in Tags.split(text) {
                var line = lines[name.lowercased()] ?? TagLine(name: name)
                (line.count, line.cents, line.last) = (line.count + 1, line.cents + cents, max(line.last, date))
                lines[line.id] = line
            }
        }
        return lines.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name of another tag joins both.
    func renameTag(_ old: String, to new: String, undo: UndoManager?) {
        changeTags(old, undo: undo) { Tags.renaming(old, to: new, in: $0) }
    }

    func deleteTag(_ name: String, undo: UndoManager?) {
        changeTags(name, undo: undo) { Tags.setting(name, false, in: $0) }
    }

    private func changeTags(_ name: String, undo: UndoManager?, _ change: (String) -> String) {
        // A filter for a name that is gone would show an empty list.
        if case .tag(let shown) = filter, shown.lowercased() == name.lowercased() { filter = .all }
        let hits = fetch(Booking.self).filter { Tags.has(name, in: $0.tags) }
        setTags(Dictionary(hits.map { ($0.uid, change($0.tags)) }, uniquingKeysWith: { a, _ in a }), undo: undo)
    }
}

struct TagsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    @State private var renamed: TagLine?
    @State private var newName = ""
    @State private var doomed: TagLine?

    var body: some View {
        let lines = model.tagLines.value
        Group {
            if lines.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Tags", systemImage: "number")
                } description: {
                    Text("Tags gelten quer über alle Kategorien, zum Beispiel „Urlaub“. Du setzt sie mit einem Rechtsklick oder langem Druck auf einen Umsatz.")
                } actions: { Button("Umsätze zeigen") { model.show(.all) } }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        Card(title: "", name: "tags", area: "tags") {
                            ForEach(lines) { line in
                                if line.id != lines.first?.id { Divider() }
                                row(line)
                            }
                        }
                        Text("Einen neuen Tag setzt du mit einem Rechtsklick oder langem Druck auf einen Umsatz.").font(.app(.callout)).foregroundStyle(.secondary)
                    }
                    .padding(Space.margin).gridArea("tags")
                }
            }
        }
        .navigationTitle("Tags")
        .navigationSubtitle(lines.isEmpty ? "" : lines.count == 1 ? "1 Tag" : "\(lines.count) Tags")
        .alert("Tag umbenennen", isPresented: .init(get: { renamed != nil }, set: { if !$0 { renamed = nil } }), presenting: renamed) { line in
            TextField("Name", text: $newName)
            Button("Umbenennen") { model.renameTag(line.name, to: newName, undo: undo) }.disabled(Tags.split(newName.replacing("#", with: "")).isEmpty)
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in Text("Gibt es den neuen Namen schon, werden beide Tags zu einem.") }
        .confirmationDialog("Tag „\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), titleVisibility: .visible, presenting: doomed) { line in
            Button("Löschen", role: .destructive) { model.deleteTag(line.name, undo: undo) }
        } message: { line in Text("Er wird von \(line.count == 1 ? loc("1 Umsatz") : loc("\(line.count) Umsätzen")) entfernt. Die Umsätze bleiben erhalten.") }
    }

    private func row(_ line: TagLine) -> some View {
        HStack(spacing: Space.md) {
            Button { model.show(.tag(line.name)) } label: {
                HStack(spacing: Space.md) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("#\(line.name)").font(.app(.headline)).lineLimit(1)
                        Text("\(line.count == 1 ? loc("1 Umsatz") : loc("\(line.count) Umsätze")), zuletzt \(Day.text(line.last))").font(.app(.callout)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Space.sm)
                    Amount(cents: line.cents, signed: true).fontWeight(.medium)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).help("Umsätze mit diesem Tag zeigen")
            Menu("Mehr zu \(line.name)", systemImage: "ellipsis") { actions(line) }
                .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden)
                #if os(iOS)
                .frame(width: 32, height: 32).contentShape(.rect.inset(by: -8))
                #else
                .fixedSize()
                #endif
                .foregroundStyle(.secondary)
        }
        .contextMenu { actions(line) }
    }

    @ViewBuilder private func actions(_ line: TagLine) -> some View {
        Button("Umsätze zeigen", systemImage: "list.bullet") { model.show(.tag(line.name)) }
        Button("Umbenennen …", systemImage: "pencil") { newName = line.name; renamed = line }
        Divider()
        Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = line }
    }
}

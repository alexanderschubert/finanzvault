import FinanzVaultKit
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The list on the left, the open statement on the right. On the iPhone the
/// list has the whole width, and a tap opens the statement above it.
struct StatementsPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    /// Paperless is set up. Read once, because it asks the keychain.
    @State private var canSend = false
    #else
    @State private var isAdding = false
    #endif
    /// The statement in a window of its own.
    @State private var opened: StatementInfo?
    @AppStorage("statements.gallery") private var isGallery = true
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @State private var pdf: PDFDocument?
    @State private var doomed: Set<UUID> = []
    @State private var isTarget = false

    var body: some View {
        @Bindable var book = model.statements
        let chosen = book.chosen
        VStack(spacing: 0) {
            #if os(macOS)
            if !book.waiting.isEmpty { arrivals(book) }
            PostboxBar()
            if model.postbox == nil { due }
            #endif
            if !book.list.isEmpty {
                StatementFilters(accounts: accounts, isGallery: $isGallery)
                Divider()
            }
            if book.list.isEmpty { empty.frame(maxHeight: .infinity) } else if isGallery {
                StatementGallery(accounts: accounts, open: { opened = $0 }, delete: { doomed = $0 }) { menu($0) }
            } else if narrow { list(book) } else {
                HStack(spacing: 0) {
                    list(book).frame(width: Space.text(296))
                    Divider()
                    reader(chosen).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        // In the list the reader shows the chosen one. Passing by does not count as reading.
        .task(id: narrow || isGallery ? nil : chosen.count == 1 ? chosen.first?.id : nil) {
            guard !narrow, !isGallery, chosen.count == 1, let id = chosen.first?.id else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            model.markSeen([id])
        }
        .navigationTitle("Kontoauszüge")
        .navigationSubtitle(book.progress ?? (book.list.isEmpty ? "" : StatementGroup.count(book.list) + (book.newCount > 0 ? loc(", \(book.newCount) neu") : "")))
        .toolbar { tools(chosen) }
        .overlay { if isTarget { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent, lineWidth: 2).padding(Space.xs).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { urls, _ in model.addStatements(urls); return true } isTargeted: { isTarget = $0 }
        .onChange(of: narrow || isGallery ? nil : chosen.count == 1 ? chosen.first?.id : nil, initial: true) { _, id in pdf = id.flatMap(book.pdf).flatMap(PDFDocument.init(data:)) }
        #if os(macOS)
        .onAppear { model.openStatements(); model.lookForStatements() }
        .onChange(of: model.wantsSettings) { if model.wantsSettings { model.wantsSettings = false; openSettings() } }
        #else
        .onAppear { model.openStatements() }
        .onChange(of: book.arrived, initial: true) { _, id in
            guard let id else { return }
            book.arrived = nil
            if narrow || isGallery { opened = book.list.first { $0.id == id } }
        }
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { if case .success(let urls) = $0 { model.addStatements(urls) } }
        #endif
        .sheet(item: $opened) { StatementSheet(item: $0).environment(model).themed() }
        .confirmationDialog(doomed.count == 1 ? "Kontoauszug löschen?" : "\(doomed.count) Kontoauszüge löschen?", isPresented: .init(get: { !doomed.isEmpty }, set: { if !$0 { doomed = [] } }), titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                do { try book.remove(doomed); model.syncSoon() } catch { model.message = error.localizedDescription }
                doomed = []
            }
        } message: { Text(loc("Das lässt sich nicht rückgängig machen.") + (StatementPlace.isOn && SyncPlace.isOn ? loc(" Der Auszug verschwindet auch auf deinen anderen Geräten.") : "")) }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Noch keine Kontoauszüge", systemImage: SidebarItem.statements.symbol)
        } description: {
            if model.statements.foreign > 0 {
                Text("\(model.statements.foreign) gespeicherte Auszüge gehören zu einer Datenbank mit einem anderen Passwort.")
            } else {
                #if os(macOS)
                Text("Rufe sie bei deiner Bank ab oder ziehe PDF-Dateien hierher. FinanzVault speichert sie verschlüsselt.")
                #else
                Text(loc("Öffne einen Auszug bei deiner Bank, tippe auf „Teilen“ und wähle FinanzVault. Er wird verschlüsselt gespeichert."))
                #endif
            }
        } actions: {
            #if os(macOS)
            Button("Kontoauszüge abrufen") { model.getStatements() }.buttonStyle(.borderedProminent)
            Button("PDF hinzufügen …") { model.chooseStatements() }
            if !model.statements.watches { Button("Downloads im Blick behalten") { model.statements.watches = true; model.lookForStatements() }.help("Neue Kontoauszüge im Download-Ordner erkennen. macOS fragt einmal nach der Erlaubnis.") }
            #else
            Button(loc("PDF hinzufügen …")) { isAdding = true }.buttonStyle(.borderedProminent)
            #endif
        }
    }

    private func list(_ book: StatementBook) -> some View {
        VStack(spacing: 0) {
            rows(book, StatementGroup.make(book.shown, accounts: accounts))
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .listStyle(.plain)
                #else
                .onDeleteCommand { doomed = Set(book.chosen.map(\.id)) }
                #endif
            if book.foreign > 0 {
                Text("\(book.foreign) weitere gehören zu einem anderen Passwort.").font(.app(.callout)).foregroundStyle(.secondary).padding(Space.md)
            }
        }
        .font(.app(.body))
    }

    @ViewBuilder private func rows(_ book: StatementBook, _ groups: [StatementGroup]) -> some View {
        @Bindable var book = book
        #if os(iOS)
        List {
            ForEach(groups) { group in
                Section {
                    let parts = group.parts
                    ForEach(parts) { part in
                        if parts.contains(where: \.isNotice) { StatementPartTitle(part: part).listRowBackground(Color.clear) }
                        ForEach(part.items) { item in
                        Button { if narrow { opened = item } else { book.selection = [item.id] } } label: { row(item).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .listRowBackground(!narrow && book.selection.contains(item.id) ? Palette.accent.opacity(0.16) : Color.clear)
                            .swipeActions { Button(loc("Löschen"), systemImage: "trash", role: .destructive) { doomed = [item.id] }.tint(.red) }
                            .contextMenu { menu([item.id]) }
                        }
                    }
                } header: { StatementGroupTitle(group: group) }
            }
        }
        #else
        List(selection: $book.selection) {
            ForEach(groups) { group in
                // One after the other in the same section, so each account keeps one title.
                Section {
                    let parts = group.parts
                    ForEach(parts) { part in
                        if parts.contains(where: \.isNotice) { StatementPartTitle(part: part).selectionDisabled() }
                        ForEach(part.items) { row($0) }
                    }
                } header: { StatementGroupTitle(group: group) }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { menu($0) }
        #endif
    }

    private func row(_ item: StatementInfo) -> some View {
        let account = accounts.first { $0.uid == item.account }
        return HStack(spacing: Space.md) {
            NewDot().opacity(model.statements.isNew(item) ? 1 : 0).accessibilityHidden(!model.statements.isNew(item))
            if let provider = account?.bankProvider { BankTile(provider: provider, size: 24) } else { Image(systemName: item.isNotice ? "envelope" : "doc.text").foregroundStyle(.secondary).frame(width: 24) }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.isNotice ? item.title : item.day.formatted(.dateTime.month(.wide).year().locale(german))).fontWeight(.medium).lineLimit(1)
                Text([item.isNotice ? nil : item.number.map { loc("Nr. \($0)") }, Day.text(item.day)].compactMap(\.self).joined(separator: " · "))
                    .font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let sent = item.sent {
                Image(systemName: "checkmark.circle").foregroundStyle(Tone.income).help("Am \(Day.text(sent)) an Paperless gesendet").accessibilityLabel("In Paperless")
            }
        }
        .padding(.vertical, Space.xs)
    }

    @ViewBuilder private func menu(_ ids: Set<UUID>) -> some View {
        let items = model.statements.shown.filter { ids.contains($0.id) }
        if !items.isEmpty {
            Button("An Paperless senden", systemImage: BankSymbol.archive) { model.sendStatements(items) }.disabled(model.statements.progress != nil)
            #if os(macOS)
            Button("Exportieren …", systemImage: "square.and.arrow.down") { model.exportStatements(items) }
            #endif
            Button("Drucken …", systemImage: "printer") { model.printStatements(items) }
            let fresh = items.contains(where: model.statements.isNew)
            if fresh || items.contains(where: model.statements.canBeNew) { Button(fresh ? "Als gelesen markieren" : "Als neu markieren", systemImage: fresh ? "circle" : "circle.fill") { model.markSeen(ids, fresh) } }
            Menu("Konto") {
                ForEach(accounts) { account in
                    Button(account.name) {
                        do { for item in items { try model.statements.change(item.id) { ($0.account, $0.accountName) = (account.uid, account.name) } } } catch { model.message = error.localizedDescription }
                        model.syncSoon()
                    }
                }
            }
            let asNotice = !items.allSatisfy(\.isNotice)
            Button(asNotice ? "Zu den Mitteilungen" : "Zu den Kontoauszügen", systemImage: asNotice ? "envelope" : "doc.text") {
                do { for item in items where item.isNotice != asNotice { try model.statements.change(item.id) { $0.notice = asNotice ? true : nil } } } catch { model.message = error.localizedDescription }
                model.syncSoon()
            }
            Divider()
            Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = ids }
        }
    }

    @ViewBuilder private func reader(_ chosen: [StatementInfo]) -> some View {
        if chosen.count > 1 {
            ContentUnavailableView("\(chosen.count) Kontoauszüge ausgewählt", systemImage: "doc.on.doc", description: Text("Du kannst sie zusammen exportieren, drucken oder an Paperless senden."))
        } else if let pdf, !chosen.isEmpty {
            PDFReader(document: pdf).accessibilityLabel(chosen[0].title)
        } else if !chosen.isEmpty {
            ContentUnavailableView("Dieser Auszug lässt sich nicht anzeigen", systemImage: "exclamationmark.triangle")
        } else {
            ContentUnavailableView("Kein Auszug ausgewählt", systemImage: SidebarItem.statements.symbol, description: Text("Wähle links einen Auszug aus."))
        }
    }

    #if os(iOS)
    @ToolbarContentBuilder private func tools(_ chosen: [StatementInfo]) -> some ToolbarContent {
        if !narrow, let item = chosen.first {
            ToolbarItem { ShareLink(item: StatementExport(name: item.exportName, data: model.statements.pdf(item.id) ?? Data()), preview: SharePreview(item.title)) }
            ToolbarItem { Button(loc("Drucken"), systemImage: "printer") { model.printStatements([item]) } }
        }
        ToolbarItem { Button(loc("PDF hinzufügen"), systemImage: "plus") { isAdding = true } }
    }
    #else
    /// Time to look again.
    @ViewBuilder private var due: some View {
        let accounts = model.dueStatements
        if let first = accounts.first {
            HStack(spacing: Space.md) {
                Image(systemName: "bell").foregroundStyle(Palette.accentText)
                Text("Neue Kontoauszüge? Zeit nachzusehen für \(accounts.map(\.name).formatted(.list(type: .and).locale(german)))").lineLimit(2)
                Spacer(minLength: Space.md)
                Button("Später") { model.markLooked(accounts.map(\.uid)) }.help("Beim nächsten Mal wieder erinnern")
                Button("Jetzt abrufen") { model.getStatements(for: first.uid) }.buttonStyle(.borderedProminent)
            }
            .font(.app(.body)).padding(.horizontal, Space.lg).padding(.vertical, Space.md)
            Divider()
        }
    }

    /// New files in the downloads, ready to be taken.
    private func arrivals(_ book: StatementBook) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.md) {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(Palette.accentText)
                VStack(alignment: .leading, spacing: 0) {
                    Text(book.waiting.count == 1 ? "1 neuer Kontoauszug in deinen Downloads" : "\(book.waiting.count) neue Kontoauszüge in deinen Downloads").fontWeight(.medium)
                    Text(book.waiting.prefix(3).map(\.lastPathComponent).joined(separator: ", ") + (book.waiting.count > 3 ? " …" : "")).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.md)
                Button("Nicht jetzt") { book.dismissWaiting() }
                if canSend {
                    Button("Nur hinzufügen") { model.takeWaiting(send: false) }
                    Button("Hinzufügen und an Paperless senden") { model.takeWaiting(send: true) }.buttonStyle(.borderedProminent).disabled(book.progress != nil)
                } else {
                    Button("Hinzufügen") { model.takeWaiting(send: false) }.buttonStyle(.borderedProminent)
                }
            }
            .font(.app(.body))
            .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
            Divider()
        }
        .onAppear { canSend = PaperlessSafe.access?.isReady == true }
        .onChange(of: AccessBook.paperless.arrivals) { canSend = PaperlessSafe.access?.isReady == true }
    }

    @ToolbarContentBuilder private func tools(_ chosen: [StatementInfo]) -> some ToolbarContent {
        ToolbarItemGroup {
            Button("An Paperless senden", systemImage: BankSymbol.archive) { model.sendStatements(chosen) }
                .help("An Paperless-ngx senden").disabled(chosen.isEmpty || model.statements.progress != nil)
            Button("Als PDF sichern", systemImage: "square.and.arrow.down") { model.exportStatements(chosen) }.help("Ausgewählte als PDF sichern").disabled(chosen.isEmpty)
            Button("Drucken", systemImage: "printer") { model.printStatements(chosen) }.help("Drucken (⌘P)").disabled(chosen.isEmpty)
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            Button { model.getStatements() } label: { Label("Auszüge abrufen", systemImage: BankSymbol.post).labelStyle(.titleAndIcon) }
                .help("Neue Kontoauszüge holen (⌥⌘B)")
            Button("Einstellungen", systemImage: "gearshape") { model.sheet = .statementPlans }.help("Woher die Kontoauszüge kommen")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem { Button("PDF hinzufügen", systemImage: "plus") { model.chooseStatements() }.help("Kontoauszüge als PDF hinzufügen") }
    }
    #endif
}

#if os(macOS)
private struct PDFReader: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        (view.autoScales, view.displayMode, view.backgroundColor) = (true, .singlePageContinuous, .clear)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document !== document else { return }
        view.document = document
        view.autoScales = true
        view.goToFirstPage(nil)
    }
}
#else
private struct PDFReader: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        (view.autoScales, view.displayMode, view.backgroundColor) = (true, .singlePageContinuous, .clear)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        guard view.document !== document else { return }
        view.document = document
        view.autoScales = true
        view.goToFirstPage(nil)
    }
}

#endif

/// A PDF for the share sheet, with a good name.
struct StatementExport: Transferable {
    let name: String, data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }.suggestedFileName { $0.name }
    }
}

/// One statement in a window of its own.
private struct StatementSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    let item: StatementInfo
    @State private var data: Data?
    private var hidesNow: Bool {
        #if os(iOS)
        scene != .active
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if let data, let pdf = PDFDocument(data: data) { PDFReader(document: pdf).ignoresSafeArea(edges: .bottom) } else if data != nil {
                    ContentUnavailableView("Dieser Auszug lässt sich nicht anzeigen", systemImage: "exclamationmark.triangle")
                }
            }
            .navigationTitle(item.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen", systemImage: "xmark") { dismiss() } }
                ToolbarItem { Button("Drucken", systemImage: "printer") { model.printStatements([item]) } }
                if let data { ToolbarItem { ShareLink(item: StatementExport(name: item.exportName, data: data), preview: SharePreview(item.title)) } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 820, minHeight: 560, idealHeight: 900)
        #endif
        // The app switcher must not show the statement.
        .overlay { if hidesNow { PrivacyCover() } }
        .onChange(of: item.id, initial: true) {
            data = model.statements.pdf(item.id) ?? Data()
            model.markSeen([item.id])
        }
        // Locking the app closes this window and what it shows.
        .onChange(of: model.phase) { if model.phase != .unlocked { data = nil; dismiss() } }
    }
}

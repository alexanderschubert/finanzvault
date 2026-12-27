#if os(macOS)
import FinanzVaultKit
import SwiftUI
import UniformTypeIdentifiers

/// The fixed part of the toolbar, the same on every page: back and forward, the three views, sharing, and paying.
/// What only one page needs stands on the right.
struct MainTools: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                Button("Zurück", systemImage: "chevron.left") { model.goBack() }.disabled(model.trail.isEmpty).help("Zurück")
                Button("Vor", systemImage: "chevron.right") { model.goForward() }.disabled(model.ahead.isEmpty).help("Vor")
            }
            .controlGroupStyle(.navigation)
        }
        ToolbarItem(placement: .navigation) {
            Picker("Ansicht", selection: .init(get: { model.showsBookings ? model.bookingsView : nil }, set: { if let new = $0 { model.open(new) } })) {
                ForEach(ViewChoice.allCases) { view in
                    Label(view.title, systemImage: view.symbol).help("Umsätze als \(view.title)").tag(Optional(view))
                }
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly).labelsHidden()
        }
        ToolbarItem(placement: .navigation) {
            Menu("Teilen", systemImage: "square.and.arrow.up") {
                Button("Drucken oder als PDF …", systemImage: "printer") { model.printBookings() }
                ShareLink(item: BookingsExport(model: model), preview: SharePreview("FinanzVault-Umsätze.csv")) { Label("Umsätze teilen …", systemImage: "square.and.arrow.up") }
                Button("Als CSV sichern …", systemImage: "tablecells") { model.exporting = true }
                Divider()
                Button("Sicherung speichern …", systemImage: "externaldrive") { model.saveBackup() }
            }
            .help("Drucken, teilen und sichern")
        }
        ToolbarItem(placement: .navigation) { PayButton() }
    }
}

/// The bookings as CSV, written only when they are really shared.
struct BookingsExport: Transferable {
    let model: AppModel
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in Data(await export.model.exportText().utf8) }.suggestedFileName("FinanzVault-Umsätze.csv")
    }
}
#endif

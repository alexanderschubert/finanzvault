import FinanzVaultKit
#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// On the left there is only the way back and forward. Everything else stands on the right and only on
/// pages where it does something, always in this order: how the page looks, share, bank, add, details.
struct MainTools: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                Button("Zurück", systemImage: "chevron.left") { model.goBack() }.disabled(model.trail.isEmpty).help("Zurück (⌘[)")
                Button("Vor", systemImage: "chevron.right") { model.goForward() }.disabled(model.ahead.isEmpty).help("Vor (⌘])")
            }
            .controlGroupStyle(.navigation)
        }
    }
}

/// List, bars, or ring: how these bookings are shown.
struct ViewPicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Picker("Ansicht", selection: $model.bookingsView) {
            ForEach(ViewChoice.allCases) { view in Label(view.title, systemImage: view.symbol).help("Umsätze als \(view.title)").tag(view) }
        }
        .pickerStyle(.segmented).labelStyle(.iconOnly).labelsHidden()
    }
}

/// Printing takes the shown bookings, the file takes all of them. Both say so.
struct ShareBookings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Menu("Teilen", systemImage: "square.and.arrow.up") {
            Button("Gezeigte Umsätze drucken oder als PDF …", systemImage: "printer") { model.printBookings() }
            Divider()
            ShareLink(item: BookingsExport(model: model), preview: SharePreview("FinanzVault-Umsätze.csv")) { Label("Alle Umsätze teilen …", systemImage: "square.and.arrow.up") }
            Button("Alle Umsätze als CSV sichern …", systemImage: "tablecells") { model.exporting = true }
        }
        .help("Umsätze drucken, teilen oder sichern")
    }
}

extension AppModel {
    /// Sidebar, list, and details need this much beside each other.
    static let roomForDetails: CGFloat = 1_264

    /// The window became narrower or wider. The details give way and come back.
    func fitDetails(_ width: CGFloat) {
        if width < Self.roomForDetails, showInspector { (showInspector, detailsWait) = (false, true) } else if width >= Self.roomForDetails, detailsWait { (showInspector, detailsWait) = (true, false) }
    }

    /// Opened on purpose in a narrow window: the window grows, as far as the screen allows.
    func toggleDetails() {
        detailsWait = false
        if !showInspector, let window = NSApp.keyWindow, window.frame.width < Self.roomForDetails, let screen = window.screen?.visibleFrame {
            var frame = window.frame
            frame.size.width = min(Self.roomForDetails, screen.width)
            frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
            window.setFrame(frame, display: true, animate: true)
        }
        showInspector.toggle()
    }
}

struct BookingsExport: Transferable {
    let model: AppModel
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in Data(await export.model.exportText().utf8) }.suggestedFileName(loc("FinanzVault-Umsätze.csv"))
    }
}
#endif

import FinanzVaultKit
#if os(macOS)
import AppKit
import SwiftUI

/// The balances behind an icon in the menu bar. While the database is locked there is nothing to show.
/// A status item and a panel, not `MenuBarExtra`: that one kept the app busy forever as soon as it was in the scenes.
final class MenuBar: NSObject {
    static let shared = MenuBar()
    static let key = "menuBar.shows"
    /// Test and snapshot runs put nothing into the menu bar of the person.
    static var isOn: Bool { Store.isOverridden ? isTried : UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// `APP_SNAPSHOT_PAGES=menubar` tries the real icon for a moment.
    static var isTried = false

    /// The steps of the logo. A template, so the system gives it the color of the menu bar.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let ring = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 15, height: 15)), steps = NSBezierPath()
            ring.lineWidth = 1.5
            steps.move(to: NSPoint(x: 4.8, y: 11.8))
            for (x, y) in [(7.6, 11.8), (7.6, 9.0), (10.4, 9.0), (10.4, 6.2), (13.2, 6.2)] { steps.line(to: NSPoint(x: x, y: y)) }
            (steps.lineWidth, steps.lineCapStyle, steps.lineJoinStyle) = (1.8, .round, .round)
            NSColor.black.setStroke()
            ring.stroke(); steps.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "FinanzVault"
        return image
    }()

    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var closed = Date.distantPast
    /// Opens the window again after it was closed. The window hands it over.
    var reopen: (() -> Void)?

    /// Shows or removes the icon, as the settings say.
    func update() {
        if Self.isOn, item == nil {
            let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            new.button?.image = Self.icon
            new.button?.toolTip = loc("Kontostände von FinanzVault")
            new.button?.target = self
            new.button?.action = #selector(toggle)
            item = new
        } else if !Self.isOn, let old = item {
            close()
            NSStatusBar.system.removeStatusItem(old)
            item = nil
        }
    }

    var openPanel: NSPanel? { panel?.isVisible == true ? panel : nil }

    @objc func toggle() {
        // The click on the icon already took the focus from the panel and closed it.
        guard panel == nil, Date.now.timeIntervalSince(closed) > 0.25 else { return close() }
        guard let place = item?.button?.window, let model = AppModel.current else { return }
        // Made anew each time, so nothing is computed while nobody looks.
        let view = NSHostingView(rootView: MenuBarPanel(open: { [weak self] in self?.showWindow() }, close: { [weak self] in self?.close() }).environment(model).themed())
        let size = view.fittingSize, ground = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        (ground.material, ground.state, ground.blendingMode) = (.popover, .active, .behindWindow)
        ground.wantsLayer = true
        ground.layer?.cornerRadius = 12
        ground.layer?.cornerCurve = .continuous
        ground.layer?.masksToBounds = true
        view.frame = ground.bounds
        view.autoresizingMask = [.width, .height]
        ground.addSubview(view)
        let new = QuietPanel(contentRect: ground.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        new.contentView = ground
        (new.isOpaque, new.backgroundColor, new.hasShadow, new.level) = (false, .clear, true, .popUpMenu)
        new.isReleasedWhenClosed = false
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        new.onLeave = { [weak self] in self?.close() }
        let screen = (place.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(place.frame.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        new.setFrameOrigin(NSPoint(x: x, y: place.frame.minY - size.height - 4))
        panel = new
        new.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let old = panel else { return }
        panel = nil
        closed = .now
        (old as? QuietPanel)?.onLeave = nil
        old.close()
    }

    func showWindow() {
        close()
        NSApp.activate()
        if let window = Self.window, window.isVisible || window.isMiniaturized { window.makeKeyAndOrderFront(nil) } else if let reopen { reopen() } else if !Store.isOverridden {
            // No window has been there yet to hand it over. Opening the running app does the same as a click in the Dock.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
        }
    }

    static var window: NSWindow? { NSApp.windows.first { $0.canBecomeMain && !$0.isSheet && $0.identifier?.rawValue.hasPrefix("main") == true } }
}

/// Takes clicks and keys without bringing the app to the front, and leaves with the next click elsewhere.
private final class QuietPanel: NSPanel {
    var onLeave: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); onLeave?() }
    override func cancelOperation(_ sender: Any?) { onLeave?() }
}

struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    /// Brings the window to the front, and opens it again when it was closed.
    let open: () -> Void
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.phase == .unlocked { balances } else { locked }
            Divider()
            HStack(spacing: Space.md) {
                Button("FinanzVault öffnen", action: open)
                Spacer(minLength: 0)
                if model.phase == .unlocked {
                    Button("Sperren", systemImage: "lock") { close(); model.lock() }.labelStyle(.iconOnly).help("FinanzVault sperren")
                }
                Button("Beenden", systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly).help("FinanzVault beenden")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        }
        .font(.app(.body))
        .frame(width: Space.text(320))
    }

    private var locked: some View {
        VStack(spacing: Space.sm) {
            Image(systemName: "lock.fill").font(.app(.title)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(model.phase == .setup ? "Noch nicht eingerichtet" : "FinanzVault ist gesperrt").font(.app(.headline))
            Text(model.phase == .setup ? "Öffne FinanzVault und lege ein Passwort fest." : "Entsperre es, dann stehen hier deine Kontostände.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            if model.phase != .setup { Button("Entsperren …", action: open).buttonStyle(.borderedProminent) }
        }
        .frame(maxWidth: .infinity).padding(Space.lg)
    }

    private var balances: some View {
        let ledger = model.ledger, accounts = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
        let groups = AccountGroups(accounts.map { ($0.uid, $0.group) })
        let sum = accounts.filter { !$0.isPoints }.reduce(0) { $0 + ledger.balance(of: $1) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Zusammen").font(.app(.headline))
                Spacer()
                Amount(cents: sum).font(.app(.title3).weight(.semibold))
            }
            .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
            Divider()
            if accounts.isEmpty { Text("Noch keine Konten.").foregroundStyle(.secondary).padding(Space.lg) }
            // As tall as its rows, and never taller than a small screen.
            ViewThatFits(in: .vertical) {
                rows(accounts, groups, ledger)
                ScrollView { rows(accounts, groups, ledger) }
            }
            .frame(maxHeight: 480)
            if let last = ledger.bookings.lazy.map(\.date).first(where: { $0 <= .now }) {
                HStack {
                    Text("Letzter Umsatz \(Day.text(last))").font(.app(.callout)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Umsätze abrufen", systemImage: BankSymbol.fetch) { open(); model.openBank() }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Kontoumsätze abrufen")
                }
                .padding(.horizontal, Space.lg).padding(.bottom, Space.md)
            }
        }
    }

    private func rows(_ accounts: [Account], _ groups: AccountGroups, _ ledger: Ledger) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(accounts.filter { groups.loose.contains($0.uid) }) { MenuBarRow(account: $0, cents: ledger.balance(of: $0), open: show) }
            ForEach(groups.groups) { group in
                Text(group.name).font(.app(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, Space.lg).padding(.top, Space.sm).padding(.bottom, Space.xs)
                ForEach(accounts.filter { group.accounts.contains($0.uid) }) { MenuBarRow(account: $0, cents: ledger.balance(of: $0), open: show) }
            }
        }
        .padding(.vertical, Space.sm)
    }

    private func show(_ account: UUID) { model.place = .account(account); open() }
}

private struct MenuBarRow: View {
    let account: Account
    let cents: Int
    let open: (UUID) -> Void
    @State private var isHovered = false

    var body: some View {
        Button { open(account.uid) } label: {
            HStack(spacing: Space.sm) {
                AccountStatusIcon(account: account).frame(width: Space.text(20))
                Text(account.name).lineLimit(1)
                Spacer(minLength: Space.md)
                if account.isPoints { AccountValue(account: account, cents: 0) } else { Amount(cents: cents) }
            }
            .padding(.horizontal, Space.sm).frame(minHeight: 28)
            .background(.primary.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Space.sm)
        .onHover { isHovered = $0 }
        .help("Umsätze von \(account.name) zeigen")
    }
}

struct MenuBarSettings: View {
    @AppStorage(MenuBar.key) private var shows = true
    var body: some View {
        Section {
            Toggle("Kontostände in der Menüleiste", isOn: $shows).onChange(of: shows) { MenuBar.shared.update() }
        } footer: {
            Text(shows ? "Das Symbol oben rechts zeigt deine Kontostände, solange FinanzVault entsperrt ist. Schließt du das Fenster, läuft FinanzVault dort weiter."
                 : "Schließt du das Fenster, wird FinanzVault beendet.").foregroundStyle(.secondary)
        }
    }
}
#endif

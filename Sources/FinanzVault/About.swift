import FinanzVaultKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// What stands in the About window: name, version, the day it was built, and what others made for it.
enum AppFacts {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }

    static var label: String { version + (Variant.isDevelopment ? loc(" Entwicklung") : "") }

    /// The build number is the time of the build: 202612261759.
    static func built(_ number: String?) -> String? {
        guard let number, number.count == 12, number.allSatisfy(\.isNumber) else { return nil }
        let n = Array(number)
        return "\(String(n[6...7])).\(String(n[4...5])).\(String(n[0...3]))"
    }
    static var day: String? { built(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) }
    static var year: String { day.map { String($0.suffix(4)) } ?? "2026" }

    static let credits: [(title: String, text: String)] = [
        (loc("Lizenz"), loc("GNU General Public License, Version 3. Ohne Gewährleistung. Den Quellcode findest du auf github.com/alexanderschubert/finanzvault")),
        (loc("Schrift für große Zahlen"), "Plus Jakarta Sans, © 2020 The Plus Jakarta Sans Project Authors, SIL Open Font License 1.1"),
        (loc("Symbole"), loc("SF Symbols von Apple")),
        (loc("Verbindung zur Bank"), loc("FinTS 3.0, der offene Standard der deutschen Banken")),
        (loc("PSD2, wenn du es einrichtest"), "Enable Banking"),
        (loc("Banken und Anbieter"), loc("Namen und Logos sind Marken der jeweiligen Firmen und dienen nur zum Erkennen. FinanzVault gehört zu keiner davon.")),
    ]
}

/// Picture on one side, facts on the other.
struct AboutView: View {
    let close: () -> Void
    @State private var showsCredits = false

    var body: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            AboutPicture().frame(width: 344, height: 340).clipped()
            VStack(alignment: .trailing, spacing: Space.lg) {
                LogoMark(size: 56)
                Spacer(minLength: 0)
                facts(.trailing)
                HStack(spacing: Space.md) {
                    Button { showsCredits = true } label: { Text("Mitwirkende …").frame(maxWidth: .infinity) }
                        .popover(isPresented: $showsCredits, arrowEdge: .top) { credits.padding(Space.lg).frame(width: 360) }
                    Button(action: close) { Text("OK").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
            .padding(Space.xl)
            .frame(width: 312, height: 340)
        }
        .background { Button("Schließen", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        #else
        ScrollView {
            VStack(spacing: Space.lg) {
                AboutPicture().frame(height: 280).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 24, style: .continuous))
                LogoMark(size: 64)
                facts(.center)
                Divider()
                credits
            }
            .padding(Space.margin)
        }
        .background { AuroraBackground() }
        .safeAreaInset(edge: .bottom) {
            Button(action: close) { Text("OK").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).padding(Space.margin).background(.bar)
        }
        #endif
    }

    private func facts(_ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: Space.md) {
            VStack(alignment: side, spacing: 0) {
                Text("FinanzVault").font(.app(.title3).weight(.bold))
                Text("Version \(AppFacts.label)").fontWeight(.semibold).monospacedDigit().textSelection(.enabled)
            }
            Text("© \(AppFacts.year) FinanzVault\nFreie Software, GPLv3").foregroundStyle(.secondary)
            Text((side == .trailing ? loc("Deine Daten liegen\nverschlüsselt bei dir.") : loc("Deine Daten liegen verschlüsselt bei dir.")) + (AppFacts.day.map { loc("\nStand vom \($0)") } ?? "")).foregroundStyle(.secondary).monospacedDigit()
        }
        .multilineTextAlignment(side == .trailing ? .trailing : .center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Mitwirkende").font(.app(.headline))
            ForEach(AppFacts.credits, id: \.title) { item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).fontWeight(.medium)
                    Text(item.text).font(.app(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pages of the app and a bank card, stacked and turned a little. Drawn, so it is sharp at every size.
struct AboutPicture: View {
    private static let green = Color(hex: 0x0D967D), deep = Color(hex: 0x0A6E5E)

    var body: some View {
        GeometryReader { area in
            // Everything is placed on 344 x 340 and fills the space that is there.
            let scale = max(area.size.width / 344, area.size.height / 340)
            ZStack {
                LinearGradient(colors: [Color(hex: 0x123B3A), Color(hex: 0x0B1F2B)], startPoint: .topLeading, endPoint: .bottomTrailing)
                page(Color(hex: 0x6A4CE2)) { ring }.rotationEffect(.degrees(16)).offset(x: 72, y: -26)
                page(Color(hex: 0xE8A13A)) { contracts }.rotationEffect(.degrees(8)).offset(x: 28, y: -30)
                page(Self.green) { bookings }.rotationEffect(.degrees(-3)).offset(x: -36, y: -30)
                card.rotationEffect(.degrees(14)).offset(x: 34, y: 100)
            }
            .frame(width: 344, height: 340)
            .scaleEffect(scale)
            .frame(width: area.size.width, height: area.size.height)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func page(_ color: Color, @ViewBuilder _ content: () -> some View) -> some View {
        content().padding(20).frame(width: 236, height: 316, alignment: .top)
            .background(LinearGradient(colors: [color.mix(with: .white, by: 0.12), color.mix(with: .black, by: 0.18)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.25)) }
            .shadow(color: .black.opacity(0.35), radius: 12, x: 4, y: 8)
    }

    /// Bars that climb, and bookings below.
    private var bookings: some View {
        VStack(spacing: 12) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array([34, 46, 40, 58, 52, 70, 64, 82, 96, 110].enumerated()), id: \.offset) { _, height in
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.9)).frame(height: CGFloat(height))
                }
            }
            .frame(height: 112, alignment: .bottom)
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 8) {
                    Circle().fill([Color(hex: 0xF47230), Color(hex: 0x257DE0), Color(hex: 0xEE7FAC), Color(hex: 0xF2A600)][i]).frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(Self.deep.opacity(0.8)).frame(width: [84, 64, 96, 72][i], height: 5)
                        Capsule().fill(Self.deep.opacity(0.35)).frame(width: [56, 76, 48, 60][i], height: 4)
                    }
                    Spacer(minLength: 0)
                    Capsule().fill(i == 1 ? Self.green : Color(hex: 0xE5484D)).frame(width: 32, height: 6)
                }
                .padding(.horizontal, 10).frame(height: 32).background(.white.opacity(0.92), in: .rect(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var ring: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.44).stroke(.white.opacity(0.95), lineWidth: 26)
            Circle().trim(from: 0.46, to: 0.72).stroke(.white.opacity(0.6), lineWidth: 26)
            Circle().trim(from: 0.74, to: 0.98).stroke(.white.opacity(0.35), lineWidth: 26)
        }
        .rotationEffect(.degrees(-90)).frame(width: 128, height: 128).padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var contracts: some View {
        VStack(alignment: .trailing, spacing: 16) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 8) {
                    Capsule().fill(.white.opacity(0.7)).frame(width: 96, height: 6)
                    Image(systemName: i < 4 ? "checkmark.circle.fill" : "circle").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// The steps of the logo in the place of a name.
    private var card: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x19B89A), Self.green, Self.deep], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.35)) }
                .shadow(color: .black.opacity(0.45), radius: 14, x: 4, y: 10)
            chip.offset(x: -78, y: -14)
            Path { p in
                p.move(to: CGPoint(x: 0, y: 72))
                for (x, y) in [(28, 72), (28, 48), (56, 48), (56, 24), (84, 24), (84, 0), (112, 0)] { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)).frame(width: 112, height: 72).offset(x: 36, y: 4)
            HStack(spacing: 10) { ForEach(0..<4, id: \.self) { _ in Capsule().fill(.white.opacity(0.55)).frame(width: 26, height: 5) } }.offset(x: -30, y: 58)
        }
        .frame(width: 240, height: 152)
    }

    private var chip: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(LinearGradient(colors: [Color(hex: 0xF6DFA0), Color(hex: 0xD2A24A)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Path { p in
                    for y in [11.0, 21.0] { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: 14, y: y)); p.move(to: CGPoint(x: 28, y: y)); p.addLine(to: CGPoint(x: 42, y: y)) }
                    p.addRoundedRect(in: CGRect(x: 14, y: 6, width: 14, height: 20), cornerSize: CGSize(width: 4, height: 4))
                }
                .stroke(Color(hex: 0x8A6420).opacity(0.7), lineWidth: 1.2)
            }
            .frame(width: 42, height: 32)
    }
}

#if os(macOS)
/// A small window of its own. Also there while the database is locked.
enum AboutWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let new = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            new.title = loc("Über FinanzVault")
            new.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: AboutView { window?.close() }.themed().font(.app(.body)).noInitialFocus())
            new.contentView = host
            new.setContentSize(host.fittingSize)
            new.center()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
    }
    static var current: NSWindow? { window?.isVisible == true ? window : nil }
    static func close() { window?.close() }
}
#endif

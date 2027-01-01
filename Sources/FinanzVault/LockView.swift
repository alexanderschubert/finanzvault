import FinanzVaultKit
import ImageIO
import SwiftUI

/// Setup, unlock, and restore. The only job of this screen is typing a
/// password, so its field gets the focus.
struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var again = ""
    @State private var error: String?
    @State private var working = false
    @State private var wantsPassword = false
    /// A low window shows the logo beside the name, so everything fits.
    @State private var height: CGFloat = 800
    /// Offered when the database arrives on this iPhone or iPad.
    @State private var wantsTouch = true
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        VStack(spacing: height < Space.text(600) ? Space.lg : Space.section) {
            LogoHeader(compact: height < Space.text(600))
            VStack(spacing: Space.lg) {
                VStack(spacing: Space.xs) {
                    if let title { Text(title).font(.app(.title3).weight(.semibold)) }
                    Text(explanation).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: Space.sm) {
                    SecureField(isSetup ? "Neues Passwort" : usesPIN ? "PIN" : "Passwort", text: $password)
                        .focused($focused)
                    if isSetup { SecureField("Passwort wiederholen", text: $again) }
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                #if os(macOS)
                .frame(width: Space.text(260))
                #endif
                .onSubmit(submit)
                .disabled(working)
                #if os(iOS)
                if (isSetup || isJoining), QuickUnlock.touchIsAvailable {
                    Toggle(loc("Mit \(ThisDevice.biometry.name) entsperren"), systemImage: ThisDevice.biometry.symbol, isOn: $wantsTouch)
                }
                #endif
                if model.phase == .locked, !model.statements.incoming.isEmpty {
                    let count = model.statements.incoming.count
                    Label(count == 1 ? "Ein Kontoauszug wartet. Entsperre, um ihn zu speichern." : "\(count) Kontoauszüge warten. Entsperre, um sie zu speichern.", systemImage: "tray.and.arrow.down")
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let hint { Label(hint, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning) }
                HStack(spacing: Space.sm) {
                    if isRestoring || isJoining { Button("Abbrechen") { model.cancelRestore() }.keyboardShortcut(.cancelAction) }
                    Button(action: submit) {
                        if working { ProgressView().controlSize(.small) } else { Text(button) }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
                }
                .controlSize(.large)
                if usesTouch {
                    Button("Mit \(ThisDevice.biometry.name) entsperren", systemImage: ThisDevice.biometry.symbol) { unlockWithTouch() }
                        #if os(iOS)
                        .buttonStyle(.bordered)
                        #endif
                        .controlSize(.large)
                        .disabled(working)
                }
                if model.phase == .locked, model.quick?.hasPIN == true {
                    Button(wantsPassword ? "PIN verwenden" : "Passwort verwenden") {
                        wantsPassword.toggle()
                        (password, error, focused) = ("", nil, true)
                    }
                    .linkButton()
                }
            }
            #if os(macOS)
            .frame(width: Space.text(300))
            #else
            .frame(maxWidth: 360)
            #endif
            .padding(Space.xxl)
            .modifier(CardSurface())
            #if os(iOS)
            if isSetup {
                Button(loc("Mit iCloud Drive verbinden …"), systemImage: "icloud") { model.wish = .join }
                    .buttonStyle(.bordered).controlSize(.large)
            }
            #endif
            if !isRestoring && !isJoining {
                Button("Sicherung wiederherstellen …") { model.chooseBackup() }.linkButton()
            }
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .background { LogoSteps() }
        .background { AuroraBackground() }
        // The page shows the name in large type, so the title bar stays empty.
        #if os(macOS)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
        .onAppear {
            focused = startsTyping
            // Ask for the finger once, right after the app was opened. After a
            // lock, the prompt waits for a click, so it never pops up unasked.
            #if os(macOS)
            let mayAsk = !Self.askedAtLaunch && !Store.isOverridden
            #else
            let mayAsk = !Self.askedAtLaunch || model.asksForFace
            #endif
            Self.askedAtLaunch = true
            model.asksForFace = false
            if usesTouch, mayAsk { unlockWithTouch() }
        }
        .onChange(of: model.asksForFace) { _, asks in
            guard asks else { return }
            model.asksForFace = false
            if usesTouch { unlockWithTouch() }
        }
        .onChange(of: model.phase) { (password, again, error, wantsPassword) = ("", "", nil, false); focused = startsTyping }
        .alert("FinanzVault", isPresented: .init(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
    }

    private static var askedAtLaunch = false
    private var startsTyping: Bool {
        #if os(macOS)
        true
        #else
        // The keyboard would hide the way to iCloud Drive and Face ID.
        model.phase != .setup && !usesTouch
        #endif
    }
    private var usesPIN: Bool { model.phase == .locked && model.quick?.hasPIN == true && !wantsPassword }
    private var usesTouch: Bool { model.phase == .locked && model.quick?.hasTouch == true && QuickUnlock.touchIsAvailable }
    private var isSetup: Bool { model.phase == .setup }
    private var isRestoring: Bool { if case .restoring = model.phase { true } else { false } }
    private var isJoining: Bool { if case .joining = model.phase { true } else { false } }
    private var title: String? {
        isSetup ? loc("Schütze deine Finanzen") : isRestoring ? loc("Sicherung wiederherstellen") : isJoining ? loc("Mit iCloud Drive verbinden") : nil
    }
    private var button: String { isSetup ? loc("Datenbank anlegen") : isRestoring ? loc("Wiederherstellen") : isJoining ? loc("Verbinden") : loc("Entsperren") }
    private var explanation: String {
        if isSetup { return loc("Mit diesem Passwort wird die Datenbank verschlüsselt. Es lässt sich nicht zurücksetzen: Ohne Passwort sind die Daten verloren. Bewahre es am besten im Passwortmanager auf.") }
        if isRestoring { return loc("Gib das Passwort der Sicherung ein. Sie ersetzt die jetzige Datenbank, deren Datei als Kopie erhalten bleibt.") }
        if isJoining { return loc("Gib das Passwort ein, mit dem du FinanzVault auf dem Mac öffnest.") }
        return loc("Gib \(usesPIN ? loc("deine PIN") : loc("dein Passwort")) ein\(usesTouch ? loc(" oder nimm \(ThisDevice.biometry.name)") : "").")
    }
    private var ready: Bool {
        !working && (isSetup ? password.count >= Vault.minimumLength && password == again : !password.isEmpty)
    }
    private var hint: String? {
        if let error { return error }
        guard isSetup, !again.isEmpty else { return nil }
        if password.count < Vault.minimumLength { return loc("Mindestens \(Vault.minimumLength) Zeichen.") }
        return password == again ? nil : loc("Die Passwörter sind verschieden.")
    }

    private func submit() {
        guard ready else { return }
        working = true
        error = nil
        #if os(iOS)
        let addsTouch = (isSetup || isJoining) && wantsTouch && QuickUnlock.touchIsAvailable
        #else
        let addsTouch = false
        #endif
        Task {
            do {
                switch model.phase {
                case .setup: try await model.createDatabase(password: password)
                case .restoring(let data): try await model.restore(data, password: password)
                case .joining(let data, let url): try await model.join(data, at: url, password: password)
                default:
                    if usesPIN { try await model.unlock(pin: password) } else { try await model.unlock(password: password) }
                }
                if addsTouch, model.phase == .unlocked {
                    do { try model.setTouch(true) } catch { model.message = loc("\(ThisDevice.biometry.name) lässt sich gerade nicht einschalten. Du findest es später in den Einstellungen.") }
                }
            } catch {
                self.error = error.localizedDescription
                if error as? VaultError == .wrongPIN {
                    let left = model.quick?.hasPIN == true ? model.quick?.triesLeft ?? 0 : 0
                    self.error = left == 0 ? loc("Zu viele Versuche. Die PIN wurde entfernt, nimm dein Passwort.")
                        : loc("Die PIN stimmt nicht. Noch \(left == 1 ? loc("1 Versuch") : loc("\(left) Versuche")).")
                }
            }
            password = ""
            again = ""
            working = false
            focused = true
        }
    }

    private func unlockWithTouch() {
        guard !working else { return }
        working = true
        error = nil
        Task {
            do { try await model.unlockWithTouch() } catch {
                // "Passwort verwenden" is a choice, not a problem.
                if QuickUnlock.isCancel(error) { wantsPassword = true } else {
                    self.error = loc("\(ThisDevice.biometry.name) hat nicht geklappt. Nimm \(usesPIN ? loc("deine PIN") : loc("dein Passwort")).")
                }
            }
            working = false
            // The field takes the focus only once it is active again.
            try? await Task.sleep(for: .seconds(0.05))
            focused = true
        }
    }
}

struct LogoMark: View {
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if size <= 40 {
                SmallLogo()
            } else if let logo = LogoPicture.scaled(to: Int((size * displayScale).rounded())) {
                // Exactly as many pixels as the screen shows, so nothing scales it again.
                Image(decorative: logo, scale: displayScale)
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The logo for small places, drawn on a grid of 32 points: a bigger circle and
/// thicker steps whose edges sit on whole pixels, also on a screen without
/// Retina. The colors are those of the logo and stay the same in every theme.
private struct SmallLogo: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 32, y: size.height / 32)
            let tile = Path(roundedRect: CGRect(x: 0, y: 0, width: 32, height: 32), cornerRadius: 7.5, style: .continuous)
            context.fill(tile, with: .linearGradient(
                Gradient(colors: [Color(red: 0.05, green: 0.59, blue: 0.49), Color(red: 0.05, green: 0.49, blue: 0.41)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 32)))
            context.fill(Path(ellipseIn: CGRect(x: 4, y: 4, width: 24, height: 24)), with: .color(.white.opacity(0.28)))
            var steps = Path()
            steps.move(to: CGPoint(x: 8.5, y: 20.5))
            for point in [(13.5, 20.5), (13.5, 15.5), (18.5, 15.5), (18.5, 10.5), (23.5, 10.5)] {
                steps.addLine(to: CGPoint(x: point.0, y: point.1))
            }
            context.stroke(steps, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The logo in the pixel size a place needs. Shrinking the big picture while
/// drawing skips pixels, and then the edges look jagged.
private enum LogoPicture {
    private static let original: CGImage? = {
        guard let url = Bundle.main.url(forResource: "Logo", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()
    private static var cache: [Int: CGImage] = [:]

    static func scaled(to pixels: Int) -> CGImage? {
        if let ready = cache[pixels] { return ready }
        guard pixels > 0, let original,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        // The picture has a bright rim that looks like white corners: draw it
        // a little bigger and cut the rim off.
        let area = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        let side = CGFloat(pixels)
        context.addPath(Path(roundedRect: area, cornerRadius: side * 0.235, style: .continuous).cgPath)
        context.clip()
        context.draw(original, in: area.insetBy(dx: -side * 0.045, dy: -side * 0.045))
        let picture = context.makeImage()
        cache[pixels] = picture
        return picture
    }
}

/// At the bottom of the sidebar: which app this is, and the way to lock it.
struct LogoFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Space.md) {
            LogoMark(size: 32)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(Variant.folder).font(.app(.headline)).lineLimit(1)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("v\(version)").font(.app(.caption)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                            .accessibilityLabel("Version \(version)")
                    }
                }
                Text("Verschlüsselt").font(.app(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Space.xs)
            Button("FinanzVault sperren", systemImage: "lock") { model.lock() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.app(.title3))
                .foregroundStyle(Palette.accentText)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #else
                .frame(width: 28, height: 28)
                #endif
                .contentShape(.rect)
                .help("FinanzVault sperren (⇧⌘L)")
        }
    }
}

/// The logo and the name of the app. The logo stays green, also when the
/// Mac shows dark or tinted icons in the Dock.
struct LogoHeader: View {
    let compact: Bool
    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: Space.md)) : AnyLayout(VStackLayout(spacing: Space.md))
        VStack(spacing: Space.sm) {
            layout {
                LogoMark(size: compact ? 56 : 112)
                    .shadow(color: .black.opacity(0.18), radius: compact ? 6 : 16, y: compact ? 3 : 8)
                Text("FinanzVault").font(.display(compact ? 28 : 40)).accessibilityAddTraits(.isHeader)
            }
            if !compact {
                Text("Deine Finanzen, sicher verschlüsselt").font(.app(.title3)).foregroundStyle(.secondary)
            }
        }
    }
}

/// The rising steps of the app icon, large and faint behind the start screen.
private struct LogoSteps: View {
    var body: some View {
        Canvas { context, size in
            let unit = max(size.width / 7, size.height / 5)
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            var path = Path()
            path.move(to: CGPoint(x: middle.x - unit * 5, y: middle.y + unit * 1.5))
            for step in 0..<4 {
                let x = middle.x + unit * (CGFloat(step) * 2 - 3)
                let y = middle.y + unit * (1.5 - CGFloat(step))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y - unit))
            }
            path.addLine(to: CGPoint(x: middle.x + unit * 5, y: middle.y - unit * 2.5))
            context.stroke(path, with: .color((ThemeStore.brand?.accent ?? Palette.accent).opacity(0.10)),
                           style: StrokeStyle(lineWidth: unit * 0.6, lineCap: .round, lineJoin: .round))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Settings > Sicherheit: Touch ID and PIN.
private struct QuickUnlockSettings: View {
    @Environment(AppModel.self) private var model
    @State private var pin = ""
    @State private var again = ""
    @State private var editing = false
    @State private var working = false
    @State private var result: String?

    var body: some View {
        let hasPIN = model.quick?.hasPIN == true
        Section {
            Toggle("Mit \(ThisDevice.biometry.name) entsperren", isOn: .init(get: { model.quick?.hasTouch == true }, set: { on in
                attempt { try model.setTouch(on) }
            }))
            .disabled(!QuickUnlock.touchIsAvailable && model.quick?.hasTouch != true)
            LabeledContent("PIN") {
                HStack(spacing: Space.sm) {
                    if hasPIN && !editing { Button("Entfernen") { attempt { try model.removePIN() } } }
                    Button(editing ? "Abbrechen" : hasPIN ? "Ändern …" : "Festlegen …") {
                        editing.toggle()
                        (pin, again, result) = ("", "", nil)
                    }
                }
            }
            if editing {
                SecureField("Neue PIN", text: $pin)
                SecureField("PIN wiederholen", text: $again)
                HStack {
                    if !again.isEmpty, let problem { Text(problem).foregroundStyle(Tone.warning) }
                    Spacer()
                    Button("PIN sichern", action: save).disabled(working || problem != nil)
                }
            }
            if let result { Text(result).foregroundStyle(.secondary) }
        } header: {
            Text("Schneller entsperren")
        } footer: {
            Text("Gilt nur auf \(ThisDevice.name). Nach \(QuickUnlock.maximumFailures) falschen Versuchen wird die PIN entfernt. Dein Passwort brauchst du weiterhin für Sicherungen und als Ersatz.")
                .foregroundStyle(.secondary)
        }
        .disabled(model.phase != .unlocked || !QuickUnlock.isSupported)
    }

    private var problem: String? {
        if !QuickUnlock.isGood(pin: pin) { return loc("Mindestens \(QuickUnlock.minimumPIN) Ziffern, keine einfache Folge.") }
        return pin == again ? nil : loc("Die PINs sind verschieden.")
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action(); result = nil } catch { result = error.localizedDescription }
    }

    private func save() {
        working = true
        Task {
            do {
                try await model.setPIN(pin)
                editing = false
                result = loc("Die PIN ist gesichert.")
            } catch { result = error.localizedDescription }
            (pin, again, working) = ("", "", false)
        }
    }
}

struct SecuritySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("lockWithScreen") private var lockWithScreen = true
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var result: String?
    @State private var working = false

    var body: some View {
        Section {
            #if os(macOS)
            Toggle("Mit dem Bildschirm sperren", isOn: $lockWithScreen)
            #else
            Toggle(loc("Automatisch sperren"), isOn: $lockWithScreen)
            #endif
        } footer: {
            #if os(macOS)
            Text("FinanzVault sperrt sich, sobald der Mac gesperrt wird oder in den Ruhezustand geht.").foregroundStyle(.secondary)
            #else
            Text(loc("FinanzVault sperrt sich, wenn du eine Minute lang eine andere App benutzt oder das Gerät sperrst.")).foregroundStyle(.secondary)
            #endif
        }
        QuickUnlockSettings()
        Section {
            SecureField("Bisheriges Passwort", text: $old)
            SecureField("Neues Passwort", text: $new)
            SecureField("Wiederholen", text: $again)
            HStack {
                if let result { Text(result).foregroundStyle(.secondary) }
                Spacer()
                Button("Passwort ändern") { change() }
                    .disabled(working || model.phase != .unlocked || old.isEmpty || new.count < Vault.minimumLength || new != again)
            }
        } header: {
            Text("Passwort")
        } footer: {
            Text("Mindestens \(Vault.minimumLength) Zeichen. Ältere Sicherungen behalten ihr altes Passwort.").foregroundStyle(.secondary)
        }
    }

    private func change() {
        working = true
        let hadPIN = model.quick?.hasPIN == true
        Task {
            do {
                try await model.changePassword(old: old, new: new)
                result = hadPIN ? loc("Passwort geändert. Lege die PIN neu fest.") : loc("Das Passwort ist geändert.")
            } catch { result = error.localizedDescription }
            (old, new, again, working) = ("", "", "", false)
        }
    }
}

/// Hides everything in the app switcher.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            AuroraBackground()
            LogoHeader(compact: false)
        }
    }
}

import FinanzVaultKit
import SwiftUI

/// What the app can do, one moving picture per page. Opens once after the first setup and from the Help menu.
enum TourPage: Int, CaseIterable, Identifiable {
    case welcome, accounts, fetching, rules, reports, plan, loans, contracts, statements, payments, safety
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: loc("Willkommen bei FinanzVault")
        case .accounts: loc("Alle Konten auf einen Blick")
        case .fetching: loc("Umsätze mit einem Klick")
        case .rules: loc("Ordnung ohne Handarbeit")
        case .reports: loc("Sieh, wohin dein Geld geht")
        case .plan: loc("Dein Monat im Voraus")
        case .loans: loc("Kredite und Ratenkäufe")
        case .contracts: loc("Verträge und Abos erkannt")
        case .statements: loc("Kontoauszüge an einem Ort")
        case .payments: loc("Überweisen, direkt aus der App")
        case .safety: loc("Deine Daten gehören dir")
        }
    }

    var text: String {
        switch self {
        case .welcome: loc("In einer Minute zeigen wir dir, was alles geht. Du kannst jederzeit überspringen.")
        case .accounts: loc("Girokonto, Kreditkarte, PayPal, Sparkonto oder Bargeld. Oben siehst du, was zusammen da ist.")
        case .fetching: loc("Rufe die Umsätze deiner Bank ab oder importiere eine Datei. Was schon da ist, kommt nicht doppelt.")
        case .rules: loc("Regeln und Stichwörter sortieren neue Umsätze in deine Kategorien. Tags verbinden, was zusammengehört.")
        case .reports: loc("Balken, Ring und Verlauf zeigen Einnahmen und Ausgaben. Budgets warnen dich, bevor es eng wird.")
        case .plan: loc("Trage feste Einnahmen und Ausgaben ein. Bezahltes hakt FinanzVault ab, und du siehst, was übrig bleibt.")
        case .loans: loc("Vom Autokredit bis zu Klarna: Jede Rate steht im Plan und bekommt ein Häkchen, sobald sie gebucht ist.")
        case .contracts: loc("FinanzVault findet Zahlungen, die immer wiederkommen. Du siehst, was sie kosten, wie lange sie laufen und bis wann du kündigen kannst.")
        case .statements: loc("Alle Auszüge liegen nach Konten sortiert und verschlüsselt bereit. Auf Wunsch gehen sie an Paperless.")
        case .payments: loc("Fülle die Überweisung aus der Zwischenablage oder einem Foto. Deine Bank fragt vor dem Senden nach deiner Freigabe.")
        case .safety: loc("Alles liegt mit deinem Passwort verschlüsselt auf deinen Geräten, ohne Abo. Auf Wunsch gleichen sich Mac, iPhone und iPad über dein iCloud Drive ab.")
        }
    }
}

extension AppModel {
    private static let tourKey = "tour.seen"

    /// After the first setup. Tests open it themselves.
    func offerTour() {
        guard !Store.isOverridden, !UserDefaults.standard.bool(forKey: Self.tourKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.tourKey)
        sheet = .tour(.welcome)
    }
}

struct TourView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State var page: TourPage
    /// The picture starts from the beginning with every page.
    @State private var start = Date.now

    var body: some View {
        VStack(spacing: Space.lg) {
            HStack {
                Text("\(page.rawValue + 1) von \(TourPage.allCases.count)").font(.app(.callout)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if !isLast { Button("Überspringen") { dismiss() }.buttonStyle(.borderless).keyboardShortcut(.cancelAction) }
            }
            #if os(iOS)
            Spacer(minLength: 0)
            #endif
            picture
            VStack(spacing: Space.sm) {
                Text(page.title).font(.display(24)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                Text(page.text).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            // The same height on every page, so the buttons stay in place.
            .frame(maxWidth: Space.text(480), minHeight: Space.text(112), alignment: .top)
            .id(page).transition(.opacity)
            #if os(iOS)
            Spacer(minLength: 0)
            #endif
            dots
            buttons
        }
        .padding(Space.margin)
        .background { AuroraBackground() }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 40).onEnded { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
            go(drag.translation.width < 0 ? 1 : -1)
        })
        #if os(macOS)
        .frame(width: Space.text(640))
        .focusable().focusEffectDisabled()
        .onKeyPress(.leftArrow) { go(-1); return .handled }
        .onKeyPress(.rightArrow) { go(1); return .handled }
        #endif
        .font(.app(.body))
    }

    private var isLast: Bool { page == TourPage.allCases.last }

    private var picture: some View {
        TimelineView(.animation(paused: still)) { line in
            // Without motion the finished picture stands still.
            TourScene(page: page, time: still ? TourScene.still(page) : line.date.timeIntervalSince(start).truncatingRemainder(dividingBy: TourScene.length))
        }
        .aspectRatio(TourScene.size.width / TourScene.size.height, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .modifier(CardSurface(tint: Palette.accent))
        .accessibilityHidden(true)
    }

    private var dots: some View {
        HStack(spacing: Space.sm) {
            ForEach(TourPage.allCases) { item in
                Capsule().fill(item == page ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.quaternary)).frame(width: item == page ? 20 : 8, height: 8)
                    .contentShape(.rect.inset(by: -Space.xs))
                    .onTapGesture { show(item) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Seite \(page.rawValue + 1) von \(TourPage.allCases.count)")
        .accessibilityAdjustableAction { go($0 == .increment ? 1 : -1) }
    }

    private var buttons: some View {
        HStack(spacing: Space.md) {
            Button("Zurück") { go(-1) }.disabled(page == .welcome)
            Spacer()
            if isLast {
                if model.fetch(Account.self).isEmpty { Button("Erstes Konto anlegen …") { model.sheet = .addAccount } }
                Button("Los geht’s") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                Button(page == .welcome ? "Tour starten" : "Weiter") { go(1) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        #if os(iOS)
        .controlSize(.large)
        #endif
    }

    private func go(_ step: Int) { if let next = TourPage(rawValue: page.rawValue + step) { show(next) } }

    private func show(_ next: TourPage) {
        withAnimation(still ? nil : .easeInOut(duration: 0.25)) { page = next }
        start = .now
    }
}

/// One picture at one moment. Everything follows from the time, so it can stand still, repeat, and be tested.
struct TourScene: View {
    static let size = CGSize(width: 560, height: 300)
    /// Seconds until it repeats.
    static let length = 7.0
    /// The moment when all is there. The statements have left by the end.
    static func still(_ page: TourPage) -> Double { page == .statements ? 2.3 : 6 }

    let page: TourPage
    let time: Double

    var body: some View {
        GeometryReader { area in
            scene
                .frame(width: Self.size.width, height: Self.size.height)
                // Fades out before it starts again.
                .opacity(1 - at(Self.length - 0.4, 0.4))
                .scaleEffect(area.size.width / Self.size.width)
                .frame(width: area.size.width, height: area.size.height)
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    /// From 0 to 1, beginning at `start`, soft at both ends.
    static func progress(_ time: Double, _ start: Double, _ length: Double) -> Double {
        let x = min(1, max(0, (time - start) / length))
        return x * x * (3 - 2 * x)
    }
    private func at(_ start: Double, _ length: Double = 0.6) -> Double { Self.progress(time, start, length) }

    @ViewBuilder private var scene: some View {
        switch page {
        case .welcome: welcome
        case .accounts: accounts
        case .fetching: fetching
        case .rules: rules
        case .reports: reports
        case .plan: plan
        case .loans: loans
        case .contracts: contracts
        case .statements: statements
        case .payments: payments
        case .safety: safety
        }
    }

    // MARK: Parts. Fixed sizes: the whole picture is scaled.

    private func words(_ text: String, _ size: CGFloat = 14, _ weight: Font.Weight = .medium) -> some View {
        Text(text).font(.system(size: size, weight: weight)).lineLimit(1).fixedSize()
    }

    private func money(_ cents: Int, _ part: Double = 1, _ size: CGFloat = 14) -> some View {
        Text(Money.format(Int((Double(cents) * part).rounded()))).font(.system(size: size, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(cents < 0 ? Tone.minus : Tone.income)
    }

    private func tile(_ symbol: String, _ color: Color, _ size: CGFloat = 32) -> some View {
        Image(systemName: symbol).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white).frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size / 4, style: .continuous))
    }

    private func plate(_ width: CGFloat, _ height: CGFloat = 44, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12) { content() }.padding(.horizontal, 12).frame(width: width, height: height)
            .background(.background.opacity(0.85), in: .rect(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.10), radius: 6, y: 3)
    }

    private func check(_ part: Double, _ size: CGFloat = 20) -> some View {
        ZStack {
            Circle().strokeBorder(.tertiary, lineWidth: 2).opacity(1 - part)
            Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(Tone.incomeBar).scaleEffect(part == 0 ? 0.01 : 0.6 + 0.4 * part).opacity(part)
        }
        .frame(width: size, height: size)
    }

    // MARK: Scenes

    private var welcome: some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(0..<9, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.accent.opacity(0.18 + 0.05 * Double(i)).gradient)
                        .frame(width: 44, height: CGFloat(24 + i * 12) * at(0.2 + Double(i) * 0.12, 0.8))
                }
            }
            VStack(spacing: 12) {
                LogoMark(size: 112).scaleEffect(0.6 + 0.4 * at(0.6, 0.7)).opacity(at(0.6, 0.5)).shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                words("FinanzVault", 24, .bold).opacity(at(1.3)).offset(y: 8 * (1 - at(1.3)))
            }
            .frame(maxHeight: .infinity).offset(y: -20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var accounts: some View {
        let list = [("building.columns", loc("Girokonto"), 248_350, 0), ("creditcard", loc("Kreditkarte"), -31_240, 6), ("wallet.bifold", "PayPal", 4_520, 2), ("leaf", loc("Sparkonto"), 980_000, 5)]
        let sum = list.reduce(0) { $0 + $1.2 }
        return VStack(spacing: 8) {
            HStack {
                words(loc("Zusammen"), 16, .semibold)
                Spacer()
                money(sum, at(2.4, 1.4), 24)
            }
            .frame(width: 360).opacity(at(2.2)).padding(.bottom, 4)
            ForEach(Array(list.enumerated()), id: \.offset) { i, item in
                let part = at(0.2 + Double(i) * 0.4)
                plate(360) {
                    tile(item.0, CategoryColor.color(item.3), 28)
                    words(item.1)
                    Spacer()
                    money(item.2, at(0.5 + Double(i) * 0.4, 1))
                }
                .offset(x: i.isMultiple(of: 2) ? -120 * (1 - part) : 120 * (1 - part)).opacity(part)
            }
        }
    }

    private var fetching: some View {
        let list = [(loc("Supermarkt am Platz"), -5_460, loc("LEBENSMITTEL"), 2), (loc("Arbeitgeber GmbH"), 284_000, loc("EINKOMMEN"), 5), (loc("Stadtwerke"), -8_900, loc("WOHNEN"), 0)]
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: at(4.6, 0.1) > 0 ? "checkmark" : "arrow.triangle.2.circlepath").rotationEffect(.degrees(at(4.6, 0.1) > 0 ? 0 : time * 300))
                words(at(4.6, 0.1) > 0 ? loc("3 neue Umsätze") : loc("Kontoumsätze abrufen"), 14, .semibold)
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.onAccent).padding(.horizontal, 16).frame(height: 36)
            .background(Palette.accent, in: .capsule).scaleEffect(1 - 0.06 * at(0.5, 0.15) + 0.06 * at(0.65, 0.2))
            ForEach(Array(list.enumerated()), id: \.offset) { i, item in
                let part = at(1.4 + Double(i) * 0.8), ribbon = at(2.0 + Double(i) * 0.8, 0.4)
                plate(440, 52) {
                    VStack(alignment: .leading, spacing: 4) {
                        words("2\(6 - i).12.2026", 12, .regular)
                        Text(item.2).font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 6).frame(width: 100, height: 14, alignment: .leading)
                            .background(CategoryColor.color(item.3).mix(with: .black, by: 0.28)).clipShape(.rect(cornerRadius: 2))
                            .mask(alignment: .leading) { Rectangle().frame(width: 100 * ribbon) }
                    }
                    words(item.0, 14, .bold)
                    Spacer()
                    money(item.1)
                }
                .offset(y: -40 * (1 - part)).opacity(part)
            }
        }
    }

    private var rules: some View {
        let list = [(loc("Tankstelle Süd"), loc("Mobilität"), "car", 1), (loc("Bäckerei Kornblume"), loc("Lebensmittel"), "cart", 2), (loc("Kino am Markt"), loc("Freizeit"), "ticket", 4)]
        return ZStack {
            ForEach(Array(list.enumerated()), id: \.offset) { i, item in
                let y = CGFloat(i - 1) * 84, move = at(1.4 + Double(i) * 1.1, 0.9), color = CategoryColor.color(item.3)
                // The box lights up when its booking arrives.
                HStack(spacing: 12) {
                    tile(item.2, color, 36)
                    words(item.1, 16, .semibold)
                    Spacer()
                    check(at(2.2 + Double(i) * 1.1, 0.3))
                }
                .padding(.horizontal, 12).frame(width: 220, height: 64)
                .background(color.opacity(0.12 + 0.18 * at(2.2 + Double(i) * 1.1, 0.4)), in: .rect(cornerRadius: 16, style: .continuous))
                .offset(x: 144, y: y)
                plate(176, 40) { words(item.0, 13); Spacer(minLength: 0) }
                    .scaleEffect(1 - 0.5 * move).opacity(at(0.2 + Double(i) * 0.2) * (1 - at(2.1 + Double(i) * 1.1, 0.3)))
                    .offset(x: -168 + 250 * move, y: y - 24 * sin(move * .pi))
            }
            Image(systemName: "wand.and.stars").font(.system(size: 32, weight: .semibold)).foregroundStyle(Palette.accentText)
                .rotationEffect(.degrees(10 * sin(time * 3))).offset(x: -16)
        }
    }

    private var reports: some View {
        let bars: [(Double, Double)] = [(0.7, 0.5), (0.75, 0.62), (0.72, 0.4), (0.9, 0.7), (0.74, 0.55), (0.95, 0.48)]
        let ring: [(Double, Int)] = [(0.38, 0), (0.24, 2), (0.2, 1), (0.18, 4)]
        return HStack(spacing: 48) {
            HStack(alignment: .bottom, spacing: 16) {
                ForEach(Array(bars.enumerated()), id: \.offset) { i, bar in
                    HStack(alignment: .bottom, spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(Tone.incomeBar).frame(width: 14, height: 180 * bar.0 * at(0.2 + Double(i) * 0.2, 0.8))
                        RoundedRectangle(cornerRadius: 4).fill(Tone.expenseBar).frame(width: 14, height: 180 * bar.1 * at(0.3 + Double(i) * 0.2, 0.8))
                    }
                }
            }
            .frame(height: 188, alignment: .bottom)
            ZStack {
                ForEach(Array(ring.enumerated()), id: \.offset) { i, part in
                    let from = ring.prefix(i).reduce(0) { $0 + $1.0 }, shown = at(1.6, 1.8)
                    Circle().trim(from: min(from, shown), to: max(min(from, shown), min(from + part.0 - 0.01, shown)))
                        .stroke(CategoryColor.color(part.1), style: StrokeStyle(lineWidth: 24)).rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) { words(loc("Ausgaben"), 12, .regular).foregroundStyle(.secondary); money(-168_420, at(1.6, 1.8), 18) }
            }
            .frame(width: 144, height: 144)
        }
    }

    private var plan: some View {
        let list = [(loc("Gehalt"), 284_000), (loc("Miete"), -89_000), (loc("Strom"), -6_800), (loc("Sparrate"), -30_000)]
        let left = list.enumerated().reduce(0.0) { $0 + Double($1.element.1) * at(0.8 + Double($1.offset) * 0.9, 0.5) }
        return VStack(spacing: 8) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, item in
                plate(380, 40) {
                    check(at(0.8 + Double(i) * 0.9, 0.35))
                    words(item.0)
                    Spacer()
                    money(item.1)
                }
                .opacity(at(0.1 + Double(i) * 0.1))
            }
            HStack {
                words(loc("Bleibt übrig"), 16, .semibold)
                Spacer()
                money(max(0, Int(left)), 1, 24)
            }
            .frame(width: 380).padding(.top, 12)
        }
    }

    private var loans: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    tile("cart", Tone.debt)
                    VStack(alignment: .leading, spacing: 0) { words("Notebook", 16, .semibold); words(loc("6 Raten, jeden Monat"), 12, .regular).foregroundStyle(.secondary) }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        words(Money.format(Int(60_000 - 60_000 * paid / 6)), 18, .bold).monospacedDigit()
                        words(loc("noch offen"), 12, .regular).foregroundStyle(.secondary)
                    }
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Palette.accent.gradient).frame(width: 388 * paid / 6)
                }
                .frame(width: 388, height: 8)
            }
            .padding(16).frame(width: 420)
            .background(.background.opacity(0.85), in: .rect(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.1), radius: 6, y: 3)
            .opacity(at(0.1)).offset(y: 16 * (1 - at(0.1)))
            HStack(spacing: 16) {
                ForEach(0..<6, id: \.self) { i in
                    VStack(spacing: 8) { check(at(1 + Double(i) * 0.7, 0.35), 32); words(["Jan", "Feb", loc("Mär"), "Apr", loc("Mai"), "Jun"][i], 12, .regular).foregroundStyle(.secondary) }
                        .frame(width: 52).opacity(at(0.4 + Double(i) * 0.08))
                }
            }
        }
    }
    private var paid: Double { (0..<6).reduce(0) { $0 + at(1 + Double($1) * 0.7, 0.35) } }

    private var contracts: some View {
        let list = [("play.rectangle", loc("Videodienst"), 1_299, 4, "monatlich"), ("wifi", loc("Internet"), 3_999, 0, loc("läuft bis 31.03.")), ("umbrella", loc("Haftpflicht"), 740, 6, loc("jährlich"))]
        return HStack(spacing: 32) {
            VStack(spacing: 8) {
                ForEach(0..<9, id: \.self) { i in
                    // Every third line is one that comes back, and lights up.
                    let color = CategoryColor.color(list[i % 3].3), lit = i < 3 || i > 5 ? at(1 + Double(i % 3) * 0.7, 0.4) : 0
                    HStack(spacing: 8) { Capsule().frame(width: CGFloat([76, 92, 60][i % 3]), height: 8); Spacer(); Capsule().frame(width: 32, height: 8) }
                        .foregroundStyle(lit > 0.5 ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary)).padding(.horizontal, 8).frame(width: 168, height: 20)
                        .background(color.opacity(0.18 * lit), in: .capsule).opacity(at(0.1 + Double(i) * 0.05))
                }
            }
            VStack(spacing: 12) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, item in
                    let part = at(1.5 + Double(i) * 0.7)
                    plate(256, 56) {
                        tile(item.0, CategoryColor.color(item.3))
                        VStack(alignment: .leading, spacing: 0) { words(item.1, 14, .semibold); words(item.4, 12, .regular).foregroundStyle(.secondary) }
                        Spacer()
                        money(-item.2)
                    }
                    .offset(x: -60 * (1 - part)).opacity(part)
                }
            }
        }
    }

    private var statements: some View {
        ZStack {
            VStack(spacing: 8) {
                Image(systemName: "archivebox.fill").font(.system(size: 64)).foregroundStyle(Palette.accentText).scaleEffect(1 + 0.12 * sin(at(4.4, 0.5) * .pi))
                words(at(5.2, 0.1) > 0 ? loc("4 Auszüge verschlüsselt") : loc("Verschlüsselt"), 14, .semibold)
            }
            .offset(x: 184 - 184 * at(5.2, 0.6)).opacity(at(1.6))
            ForEach(0..<4, id: \.self) { i in
                let out = at(0.2 + Double(i) * 0.15), away = at(2.4 + Double(i) * 0.5, 0.8)
                VStack(alignment: .leading, spacing: 8) {
                    words(loc("Kontoauszug"), 11, .bold)
                    ForEach(0..<6, id: \.self) { line in Capsule().fill(.quaternary).frame(width: line.isMultiple(of: 2) ? 84 : 60, height: 5) }
                    Spacer(minLength: 0)
                    words(["September", loc("Oktober"), "November", loc("Dezember")][i], 11, .regular).foregroundStyle(.secondary)
                }
                .padding(12).frame(width: 112, height: 152, alignment: .topLeading)
                .background(.background, in: .rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                .rotationEffect(.degrees(Double(i * 8 - 12) * out * (1 - away)))
                .scaleEffect(1 - 0.75 * away).opacity(out * (1 - at(3.0 + Double(i) * 0.5, 0.2)))
                .offset(x: -176 + CGFloat(i) * 56 * out * (1 - away) + 360 * away, y: 32 * (1 - out) - 40 * sin(away * .pi))
                .zIndex(Double(4 - i))
            }
        }
    }

    private var payments: some View {
        let fields = [(loc("Empfänger"), loc("Erika Beispiel")), ("IBAN", "DE00 1234 5678 9012 3456 78"), (loc("Betrag"), "45,00 €")], done = at(4.2, 0.5)
        return ZStack {
            VStack(spacing: 8) {
                ForEach(Array(fields.enumerated()), id: \.offset) { i, field in
                    let typed = Int(Double(field.1.count) * min(1, max(0, (time - 0.6 - Double(i) * 0.9) / 0.8)))
                    plate(400, 44) {
                        words(field.0, 13, .regular).foregroundStyle(.secondary)
                        Spacer()
                        words(String(field.1.prefix(typed)), 14, .semibold).monospacedDigit()
                    }
                }
                words(loc("Senden"), 14, .semibold).foregroundStyle(Palette.onAccent).frame(width: 400, height: 40).background(Palette.accent, in: .rect(cornerRadius: 12, style: .continuous))
                    .scaleEffect(1 - 0.05 * sin(at(3.6, 0.4) * .pi)).padding(.top, 4)
            }
            .opacity(1 - 0.85 * done).blur(radius: 4 * done)
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 88)).foregroundStyle(.white, Tone.incomeBar).scaleEffect(done == 0 ? 0.01 : 0.5 + 0.5 * done + 0.12 * sin(done * .pi))
                words(loc("Überweisung gesendet"), 16, .semibold)
            }
            .opacity(done)
        }
    }

    private var safety: some View {
        let shut = at(2.4, 0.4), places: [(String, CGFloat, CGFloat, CGFloat)] = [("macbook", -192, 32, 76), ("ipad", 176, 48, 60), ("iphone", 176, -72, 48)]
        return ZStack {
            ForEach(Array(places.enumerated()), id: \.offset) { i, place in
                let part = at(0.2 + Double(i) * 0.3), line = at(1.2 + Double(i) * 0.2, 0.8)
                Path { p in p.move(to: CGPoint(x: 280, y: 150)); p.addLine(to: CGPoint(x: 280 + place.1, y: 150 + place.2)) }
                    .trim(from: 0, to: line).stroke(Palette.accent.opacity(0.6), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 10], dashPhase: -time * 24))
                Image(systemName: place.0).font(.system(size: place.3, weight: .light)).padding(8)
                    .background(.background.opacity(0.9), in: .rect(cornerRadius: 16, style: .continuous))
                    .opacity(part).scaleEffect(0.8 + 0.2 * part).offset(x: place.1, y: place.2)
            }
            Circle().fill(Palette.accent.gradient).frame(width: 128, height: 128).shadow(color: Palette.accent.opacity(0.4), radius: 20 * shut)
            Image(systemName: shut > 0.5 ? "lock.fill" : "lock.open.fill").font(.system(size: 52, weight: .semibold)).foregroundStyle(Palette.onAccent)
                .scaleEffect(1 + 0.2 * sin(shut * .pi))
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

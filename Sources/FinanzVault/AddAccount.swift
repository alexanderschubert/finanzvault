import FinanzVaultKit
import SwiftData
import SwiftUI

/// What the form for a new account starts with.
struct AccountDraft {
    var name = "", bank = "", kind = AccountKind.giro, iban = "", provider = ""
}

/// Everything that is not a bank with an IBAN.
enum AccountOffer: Hashable {
    case web(WebAccount), card(String), hand(AccountKind), openBanking, file

    /// Cards and services whose bookings come by a file or by hand.
    static let cards = ["visa", "mastercard", "barclays", "hanseatic-bank", "advanzia", "bank-norwegian", "santander", "klarna", "amazon-pay", "wise"]

    var title: String {
        switch self {
        case .web(let web): web.name
        case .card(let id): Provider.with(id: id).map { Self.isWallet(id) ? $0.name : loc("\($0.name) Kreditkarte") } ?? id
        case .hand(let kind): kind.title
        case .openBanking: loc("Bank mit Freigabe (PSD2)")
        case .file: loc("Konten aus einer Datei")
        }
    }
    var hint: String {
        switch self {
        case .web: loc("FinanzVault öffnet die Webseite. Du meldest dich dort an, und „Alles holen“ lädt deine Umsätze.")
        case .card: loc("Die Umsätze kommen aus einer Datei oder von Hand.")
        case .hand(.payback): loc("Punkte stehen für sich und zählen nicht zu deinem Vermögen.")
        case .hand: loc("Du trägst die Umsätze selbst ein oder importierst eine Datei.")
        case .openBanking: loc("Du gibst den Zugriff auf der Seite deiner Bank frei. FinanzVault liest dann nur.")
        case .file: loc("Aus MoneyMoney, FinanzView oder einer CSV-Datei deiner Bank.")
        }
    }
    static func isWallet(_ id: String) -> Bool { ["klarna", "amazon-pay", "wise"].contains(id) }
}

/// What a typed IBAN or bank code leads to.
enum BankNumber: Equatable {
    case empty, unfinished, wrong, foreign
    /// This very account is here already.
    case known(String)
    /// `connected`: the access to this bank is set up.
    case bank(code: String, iban: String, connected: Bool)
    /// There is an access already, but to another bank.
    case other(code: String, iban: String, bank: String)

    @MainActor static func read(_ text: String, _ model: AppModel) -> BankNumber {
        let clean = IBAN.clean(text)
        guard !clean.isEmpty else { return .empty }
        var iban = "", code = clean
        if clean.first?.isLetter == true {
            guard clean.count < 2 || clean.hasPrefix("DE") else { return clean.count < 15 ? .unfinished : IBAN.isValid(clean) ? .foreign : .wrong }
            guard clean.count >= 22 else { return .unfinished }
            guard IBAN.isValid(clean), let found = BankList.code(iban: clean) else { return .wrong }
            (iban, code) = (clean, found)
            if let account = model.fetch(Account.self).first(where: { IBAN.clean($0.iban) == clean }) { return .known(account.name) }
        }
        guard code.allSatisfy({ $0.isASCII && $0.isNumber }), code.count <= 8 else { return .wrong }
        guard code.count == 8 else { return .unfinished }
        guard let login = BankSafe.access?.login, login.isComplete else { return .bank(code: code, iban: iban, connected: false) }
        return login.bankCode == code ? .bank(code: code, iban: iban, connected: true) : .other(code: code, iban: iban, bank: BankBook.shared.name(for: login, model) ?? loc("BLZ \(login.bankCode)"))
    }
}

extension AppModel {
    /// "Weiter" with an IBAN or a bank code.
    func addAccount(_ number: BankNumber) {
        switch number {
        case .bank(let code, _, let connected):
            startBank = connected ? .links : .code(code)
            sheet = .bank
        case .other(let code, let iban, _):
            accountDraft = AccountDraft(bank: bankName(code) ?? "", iban: IBAN.format(iban))
            sheet = .account(nil)
        default: break
        }
    }

    func addAccount(_ offer: AccountOffer) {
        switch offer {
        case .web(let web):
            let account = addWebAccount(web)
            place = .account(account.uid)
            sheet = nil
        case .card(let id):
            let name = Provider.with(id: id)?.name ?? ""
            accountDraft = AccountDraft(name: name, bank: name, kind: AccountOffer.isWallet(id) ? .wallet : .card, provider: id)
            sheet = .account(nil)
        case .hand(let kind):
            accountDraft = AccountDraft(name: [.cash, .payback].contains(kind) ? (kind == .payback ? "PAYBACK" : kind.title) : "", kind: kind)
            sheet = .account(nil)
        case .openBanking: sheet = .openBanking(.connect)
        case .file: sheet = .importGuide
        }
    }

    func bankName(_ code: String) -> String? {
        BankBook.shared.names[code] ?? fetch(Account.self).first { BankList.code(iban: $0.iban) == code && !$0.bank.isEmpty }?.bank
    }
}

/// The first step to a new account: the number of a bank account, or one of the others.
struct AddAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isBank = true
    @State private var number = ""
    @State private var offer = AccountOffer.web(.paypal)
    @State private var helps = false
    @FocusState private var types: Bool

    private var state: BankNumber { BankNumber.read(number, model) }
    private var canPSD2: Bool { OpenBankingAccess.saved.map { !$0.app.isEmpty && !$0.pem.isEmpty } ?? false }
    /// The phone has no buttons to choose between the two: a typed number means a bank.
    private var usesBank: Bool {
        #if os(iOS)
        !number.isEmpty
        #else
        isBank
        #endif
    }
    private var isValid: Bool {
        guard usesBank else { return true }
        return switch state { case .bank, .other: true; default: false }
    }

    private func go() { if usesBank { model.addAccount(state) } else { model.addAccount(offer) } }

    #if os(iOS)
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(loc("IBAN oder Bankleitzahl"), text: $number).font(.app(.body).monospaced()).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .onChange(of: number) { tidy() }
                } header: { Text(loc("Bankkonto")) } footer: { answer }
                Section { picker } header: { Text(loc("Oder")) } footer: { if !usesBank { Text(offer.hint) } }
            }
            .navigationTitle(loc("Konto hinzufügen")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("Abbrechen"), role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(loc("Weiter"), action: go).disabled(!isValid) }
            }
        }
    }
    #else
    var body: some View {
        HStack(spacing: 0) {
            AccountArt().frame(width: 136).frame(maxHeight: .infinity).clipped().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack {
                    Text("Konto hinzufügen").font(.app(.title2).weight(.semibold))
                    Spacer()
                    Button("Hilfe", systemImage: "questionmark") { helps = true }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Was ist was?")
                        .popover(isPresented: $helps, arrowEdge: .bottom) { help }
                }
                VStack(alignment: .leading, spacing: Space.lg) {
                    choice(loc("IBAN oder Bankleitzahl"), isOn: isBank, { isBank = true; types = true }) {
                        TextField("IBAN oder Bankleitzahl", text: $number, prompt: Text("DE00 0000 0000 0000 0000 00"))
                            .labelsHidden().textFieldStyle(.roundedBorder).font(.app(.body).monospaced()).focused($types)
                            .onChange(of: number) { tidy() }
                    }
                    answer.padding(.leading, Space.xl).frame(minHeight: Space.text(48), alignment: .topLeading)
                    HStack(spacing: Space.md) { line; Text("oder").foregroundStyle(.secondary); line }
                    choice(loc("Andere"), isOn: !isBank, { isBank = false }) { picker.labelsHidden().frame(maxWidth: .infinity, alignment: .leading) }
                    Text(offer.hint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, Space.xl).frame(minHeight: Space.text(36), alignment: .topLeading).opacity(isBank ? 0 : 1).accessibilityHidden(isBank)
                }
                .padding(Space.lg)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator) }
                HStack {
                    Spacer()
                    Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Weiter", action: go).keyboardShortcut(.defaultAction).disabled(!isValid)
                }
            }
            .padding(Space.margin)
        }
        .font(.app(.body))
        .frame(width: Space.text(600))
        .fixedSize(horizontal: false, vertical: true)
        // Typing the number is what this window is for.
        .onAppear { types = true }
    }

    private var line: some View { Rectangle().fill(.separator).frame(height: 1) }

    private func choice(_ title: String, isOn: Bool, _ choose: @escaping () -> Void, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(alignment: .center, spacing: Space.sm) {
            Button(action: choose) {
                HStack(spacing: Space.sm) {
                    Image(systemName: isOn ? "largecircle.fill.circle" : "circle").foregroundStyle(isOn ? AnyShapeStyle(Palette.accentText) : AnyShapeStyle(.secondary))
                    Text(title).frame(width: Space.text(88), alignment: .leading).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            field().frame(maxWidth: .infinity)
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("IBAN oder Bankleitzahl").fontWeight(.semibold)
            Text("Für Konten bei Banken mit FinTS, zum Beispiel Sparkassen und Volksbanken. FinanzVault ruft Umsätze und Kontostand dort selbst ab.")
            Text("Andere").fontWeight(.semibold)
            Text("Für PayPal, American Express und andere Karten, für Bargeld und für Konten, die du selbst führst.")
        }
        .font(.app(.body)).fixedSize(horizontal: false, vertical: true).frame(width: Space.text(280), alignment: .leading).padding(Space.lg)
    }
    #endif

    private var picker: some View {
        Picker("Andere", selection: .init(get: { offer }, set: { offer = $0; isBank = false })) {
            Section("Webseiten") { ForEach(WebAccount.allCases) { Text($0.name).tag(AccountOffer.web($0)) } }
            Section("Karten und Bezahldienste") { ForEach(AccountOffer.cards, id: \.self) { Text(AccountOffer.card($0).title).tag(AccountOffer.card($0)) } }
            Section("Von Hand") { ForEach(AccountKind.allCases) { Text($0.title).tag(AccountOffer.hand($0)) } }
            Section("Weitere Wege") {
                if canPSD2 { Text(AccountOffer.openBanking.title).tag(AccountOffer.openBanking) }
                Text(AccountOffer.file.title).tag(AccountOffer.file)
            }
        }
    }

    /// Which bank it is, and what comes next.
    @ViewBuilder private var answer: some View {
        switch state {
        case .empty, .unfinished: Text("FinanzVault erkennt deine Bank an der Nummer.").foregroundStyle(.secondary)
        case .wrong: Label("Die Nummer stimmt nicht. Vergleiche sie noch einmal.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning)
        case .foreign: Label("Das ist keine deutsche IBAN. Wähle unten „Andere“ und lege das Konto von Hand an.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
        case .known(let name): Label("Dieses Konto gibt es schon: „\(name)“.", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .bank(let code, _, let connected):
            VStack(alignment: .leading, spacing: Space.xs) {
                BankName(name: model.bankName(code), fallback: loc("Bankleitzahl \(code)")).fontWeight(.medium)
                Text(connected ? "Der Bankzugang ist eingerichtet. Du wählst gleich, welche Konten du abrufst." : "Als Nächstes richtest du den Bankzugang ein.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .other(let code, _, let bank):
            VStack(alignment: .leading, spacing: Space.xs) {
                BankName(name: model.bankName(code), fallback: loc("Bankleitzahl \(code)")).fontWeight(.medium)
                Text("Dein FinTS-Zugang gehört zu \(bank), ein zweiter geht noch nicht. Du kannst das Konto anlegen und Umsätze importieren.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Groups of four while typing. Never more than an IBAN has.
    private func tidy() {
        if !number.isEmpty { isBank = true }
        let clean = String(IBAN.clean(number).prefix(34)), new = clean.first?.isLetter == true ? IBAN.format(clean) : clean
        if new != number.trimmingCharacters(in: .whitespaces) { number = new }
    }
}

#if os(macOS)
/// Own picture: a fan of blank cards before a vault door.
private struct AccountArt: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Palette.accent.opacity(0.35), Palette.accent.opacity(0.1)], startPoint: .top, endPoint: .bottom)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 12).frame(width: 232, height: 232).offset(x: -56, y: 96)
            ForEach(0..<8, id: \.self) { i in Capsule().fill(.white.opacity(0.35)).frame(width: 8, height: 32).offset(y: -84).rotationEffect(.degrees(Double(i) * 45)).offset(x: -56, y: 96) }
            card(.orange, 34).offset(x: 4, y: -36)
            card(.pink, 18).offset(x: -8, y: -20)
            card(.teal, 2).offset(x: -20, y: 0)
            card(.blue, -14).offset(x: -32, y: 24)
        }
    }
    private func card(_ color: Color, _ angle: Double) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.gradient)
            .overlay(alignment: .topLeading) { RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.7)).frame(width: 24, height: 16).padding(16) }
            .overlay(alignment: .bottomLeading) { HStack(spacing: 8) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(.white.opacity(0.6)).frame(width: 20, height: 4) } }.padding(16) }
            .frame(width: 128, height: 200).rotationEffect(.degrees(angle), anchor: .bottomLeading).shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }
}
#endif

import FinanzVaultKit
import SwiftUI
import UniformTypeIdentifiers

/// The person's own list of banks, next to the database. Nothing in it is secret.
@Observable
final class BankBook {
    static let shared = BankBook()
    private(set) var list: BankList? { didSet { names = Self.names(list) } }
    /// By bank code, because the list of bookings asks for every row.
    private(set) var names: [String: String] = [:]
    private static func names(_ list: BankList?) -> [String: String] { Dictionary((list?.banks ?? []).map { ($0.code, $0.name) }, uniquingKeysWith: { a, _ in a }) }
    var problem: String?

    private static var url: URL { Store.url.deletingLastPathComponent().appending(path: "Bankenliste.json") }

    init() {
        list = (try? Data(contentsOf: Self.url)).flatMap { try? JSONDecoder().decode(BankList.self, from: $0) }
        names = Self.names(list)
    }

    /// The list knows the name. Without it, an own account at this bank may.
    func name(for login: BankLogin, _ model: AppModel) -> String? {
        let found = list?.banks.filter { $0.code == login.bankCode } ?? []
        if let bank = found.first(where: { $0.address == login.address }) ?? found.first { return bank.name }
        return model.fetch(Account.self).first { BankList.code(iban: $0.iban) == login.bankCode && !$0.bank.isEmpty }?.bank
    }

    #if os(macOS)
    func choose() {
        let panel = NSOpenPanel()
        panel.message = "Wähle deine FinTS-Bankenliste (fints_institute … Master.csv)."
        panel.prompt = "Laden"
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }
    #endif

    func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let new = try BankList(Data(contentsOf: url))
            try JSONEncoder().encode(new).write(to: Self.url, options: .atomic)
            (list, problem) = (new, nil)
        } catch { problem = error.localizedDescription }
    }
}

extension BankLogin {
    var clean: BankLogin {
        var new = self
        new.product = Self.cleanProduct(product)
        new.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        new.bankCode = bankCode.filter { !$0.isWhitespace }
        new.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        return new
    }
}

/// Bank list, search, and access data. Used in Settings and in the fetch window.
struct BankFields: View {
    @Environment(AppModel.self) private var model
    @Binding var login: BankLogin
    /// What is in the keychain already. Its number and user name are not shown again.
    let saved: BankLogin
    /// Codes of the banks that the person already has an account with.
    @State private var known: Set<String> = []
    @State private var search = ""
    #if os(iOS)
    @State private var isChoosing = false
    #endif
    private let book = BankBook.shared

    var body: some View {
        Section {
            LabeledContent {
                Button(book.list == nil ? "Datei laden …" : "Ersetzen …") {
                    #if os(macOS)
                    book.choose()
                    #else
                    isChoosing = true
                    #endif
                }
            } label: {
                Text("Bankenliste")
                Text(book.list.map { "\($0.banks.count.formatted(.number.locale(Locale(identifier: "de_DE")))) Banken, geladen am \(Day.text($0.loaded))" } ?? "Deine Datei „fints_institute … Master.csv“")
            }
            #if os(iOS)
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { if case .success(let url) = $0 { book.load(url) } }
            #endif
            if let problem = book.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let list = book.list {
                Field("Bank suchen", text: $search, prompt: Text("Name, Ort oder Bankleitzahl"))
                let found = search.isEmpty ? own(list) : list.search(search)
                ForEach(found) { bank in
                    Button { choose(bank) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(bank.name)
                            Text(detail(bank)).font(.app(.callout)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Diese Bank übernehmen")
                }
                if found.isEmpty, search.count > 1 { Text("Keine Bank gefunden. Du kannst die Felder auch von Hand ausfüllen.").foregroundStyle(.secondary) }
            }
        }
        Section {
            if login.clean.bankCode.count == 8 {
                LabeledContent("Bank") {
                    BankName(name: book.name(for: login.clean, model), fallback: book.list == nil ? "Lade die Bankenliste, um den Namen zu sehen" : "Nicht in der Bankenliste")
                }
            }
            Field("Bankleitzahl", text: $login.bankCode, prompt: Text("8 Ziffern"))
            Field("FinTS-Adresse", text: $login.address, prompt: Text("https://…"))
            HiddenField(title: "Anmeldename", text: $login.user, saved: saved.user, prompt: "Wie im Online-Banking")
            HiddenField(title: "Registrierungsnummer", text: $login.product, saved: saved.product, prompt: "FinTS-Produktnummer")
            if let problem = BankLogin.productProblem(login.product) {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true)
            }
            if !login.address.isEmpty, login.clean.url == nil {
                Label("Die Adresse muss mit https:// beginnen.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning)
            }
        } footer: {
            Text("Der Zugang liegt im Schlüsselbund \(ThisDevice.owner)." + (AccessBook.shared.isOn ? " Ohne PIN geht er verschlüsselt auch an deine anderen Geräte." : "")).foregroundStyle(.secondary)
        }
        .onChange(of: login.bankCode) { fill() }
        .onAppear { known = Set(model.fetch(Account.self).compactMap { BankList.code(iban: $0.iban) }) }
    }

    /// The person's own banks, as long as none is chosen.
    private func own(_ list: BankList) -> [BankEntry] {
        guard login.bankCode.isEmpty else { return [] }
        return Array(list.banks.filter { known.contains($0.code) }.prefix(4))
    }

    private func detail(_ bank: BankEntry) -> String {
        let more = bank.places.count > 1 ? " und \(bank.places.count - 1) weitere" : ""
        return "BLZ \(bank.code)" + (bank.places.first.map { " · \($0)\(more)" } ?? "")
    }

    private func choose(_ bank: BankEntry) {
        (login.bankCode, login.address, search) = (bank.code, bank.address, "")
    }

    /// A typed bank code brings its address. An address typed by hand stays.
    private func fill() {
        guard let list = book.list, let bank = list.bank(code: login.clean.bankCode),
              login.address.isEmpty || list.banks.contains(where: { $0.address == login.address }) else { return }
        login.address = bank.address
    }
}

/// The tile and the name of the bank.
struct BankName: View {
    let name: String?
    let fallback: String
    var body: some View {
        HStack(spacing: Space.sm) {
            if let provider = name.flatMap({ Provider.find(in: $0) }) { BankTile(provider: provider, size: 20) }
            Text(name ?? fallback)
        }
    }
}

/// A field that shows only dots once its text is saved. Changing it starts empty,
/// so the saved text never appears on screen again.
struct HiddenField: View {
    let title: String
    @Binding var text: String
    let saved: String
    let prompt: String

    var body: some View {
        if !saved.isEmpty, text == saved {
            LabeledContent(title) {
                HStack(spacing: Space.md) {
                    // Always the same number, so the length stays unknown.
                    Text(String(repeating: "•", count: 10)).foregroundStyle(.secondary).accessibilityLabel("Gesichert und verborgen")
                    Button("Ändern …") { text = "" }.accessibilityLabel("\(title) ändern")
                }
            }
        } else {
            Field(title, text: $text, prompt: Text(prompt))
            if !saved.isEmpty {
                LabeledContent("") { Button("Gesicherten Eintrag behalten") { text = saved }.help("\(title) nicht ändern") }
            }
        }
    }
}

/// Settings: the access to the bank.
struct BankSettings: View {
    @Environment(AppModel.self) private var model
    /// Plain copies: the Settings window outlives the database that locking throws away.
    @State private var accounts: [(id: UUID, name: String)] = []
    @State private var access = BankAccess()
    @State private var login = BankLogin()
    @State private var hasPIN = false
    @State private var asksRemoval = false

    /// The fetch window saves the access itself.
    private var isFetching: Bool { model.sheet?.id == ActiveSheet.bank.id }

    var body: some View {
        Group {
            if model.phase != .unlocked {
                Section { Text("Entsperre FinanzVault, um den Kontoabruf einzurichten.").foregroundStyle(.secondary) }
            } else if isFetching {
                Section { Text("Der Abruf läuft gerade im Hauptfenster.").foregroundStyle(.secondary) }
            } else {
                WebAccountsSection()
                if !access.login.isComplete { AccessOffer(share: AccessShare.self) }
                BankFields(login: $login, saved: access.login)
                Section {
                    #if os(macOS)
                    HStack {
                        isSaved
                        Spacer()
                        saveButton
                        fetchButton.buttonStyle(.borderedProminent)
                    }
                    #else
                    isSaved
                    saveButton
                    fetchButton
                    #endif
                }
                if access.login.isComplete { saved }
            }
        }
        .onAppear(perform: load)
        .onChange(of: isFetching) { load() }
        .onChange(of: AccessBook.shared.arrivals) {
            // What is being typed stays.
            let typed = login.clean == access.login.clean ? nil : login
            load()
            if let typed { login = typed }
        }
        .onChange(of: model.phase) { load() }
        .confirmationDialog("Bankzugang entfernen?", isPresented: $asksRemoval) {
            Button("Entfernen", role: .destructive) {
                (BankSafe.access, BankSafe.pin) = (nil, nil)
                PaymentLog.tidy()
                load()
                model.syncSoon()
            }
        } message: { Text((AccessBook.shared.isOn ? "Er verschwindet auch auf deinen anderen Geräten, die Bankzugänge abgleichen. " : "") + "Deine Konten und Umsätze bleiben erhalten.") }
    }

    @ViewBuilder private var isSaved: some View {
        if access.login.isComplete, login.clean == access.login { Label("Zugang gesichert", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
    }
    private var saveButton: some View { Button("Zugang sichern", action: save).disabled(!login.clean.isComplete || login.clean == access.login) }
    private var fetchButton: some View { Button("Kontoumsätze abrufen") { fetch() }.disabled(!login.clean.isComplete) }

    @ViewBuilder private var saved: some View {
        #if os(macOS)
        Section {
            Picker("Kontoumsätze abrufen", selection: .init(get: { access.atStart == true }, set: { access.atStart = $0; BankSafe.access = access })) {
                Text("Manuell").tag(false)
                Text("Bei jedem Start").tag(true)
            }
        } footer: {
            if access.atStart == true {
                Text(hasPIN ? "Nach dem Entsperren holt FinanzVault neue Umsätze und zeigt sie dir vor dem Übernehmen. Gibt es nichts Neues, schließt sich das Fenster von selbst."
                     : "Nach dem Entsperren fragt FinanzVault nach deiner PIN. Damit es von selbst losgeht, schalte beim Abrufen „PIN im Schlüsselbund \(ThisDevice.owner) merken“ ein.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        #endif
        if !access.links.isEmpty {
            Section("Abgerufene Konten") {
                ForEach(access.links.keys.sorted(), id: \.self) { key in
                    Picker(selection: .init(get: { access.links[key]?.account }, set: { link(key, $0) })) {
                        Text("Nicht abrufen").tag(UUID?.none)
                        ForEach(accounts, id: \.id) { account in
                            if account.id == access.links[key]?.account || !access.links.values.contains(where: { $0.account == account.id }) {
                                Text(account.name).tag(Optional(account.id))
                            }
                        }
                    } label: {
                        // Cards have no IBAN. Their number is not shown.
                        Text(key.contains("-") ? "Karte •••• \(key.split(separator: "-").dropFirst().first?.suffix(4) ?? "")" : IBAN.format(key))
                        if let day = access.links[key]?.fetched { Text("Zuletzt \(Day.text(day))") }
                    }
                }
            }
        }
        Section {
            if hasPIN {
                LabeledContent("PIN ist gemerkt") {
                    Button("PIN vergessen") {
                        BankSafe.pin = nil
                        access.keepsPIN = false
                        BankSafe.access = access
                        hasPIN = false
                    }
                }
            }
            LabeledContent("Zugang") { Button("Entfernen …", role: .destructive) { asksRemoval = true } }
        }
    }

    /// Locked means: nothing of the access stays in memory here.
    private func load() {
        access = model.phase == .unlocked ? BankSafe.access ?? BankAccess() : BankAccess()
        login = access.login
        accounts = model.fetch(Account.self).filter { !$0.isPoints }.sorted { $0.createdAt < $1.createdAt }.map { ($0.uid, $0.name) }
        hasPIN = model.phase == .unlocked && BankSafe.pin != nil
    }

    private func save() {
        access.take(login.clean)
        load()
        model.syncSoon()
    }

    private func link(_ key: String, _ account: UUID?) {
        // Another account starts with 90 days again.
        access.links[key] = .init(account: account, name: access.links[key]?.name)
        BankSafe.access = access
        model.syncSoon()
    }

    private func fetch() {
        if login.clean != access.login { save() }
        #if os(iOS)
        // The window cannot open while the settings still close.
        model.showsSettings = false
        Task { try? await Task.sleep(for: .seconds(0.6)); model.openBank() }
        #else
        model.openBank()
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible && !$0.isSheet && $0 !== NSApp.keyWindow }?.makeKeyAndOrderFront(nil)
        #endif
    }
}

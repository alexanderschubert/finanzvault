import FinanzVaultKit
import SwiftUI

/// Settings: statements from the downloads, and the person's Paperless server.
struct PaperlessSettings: View {
    @Environment(AppModel.self) private var model
    @State private var paper = Paperless()
    @State private var saved = Paperless()
    @State private var lists: [Paperless.Kind: [Paperless.Entry]] = [:]
    @State private var problem: String?
    @State private var isBusy = false
    @State private var asksRemoval = false

    var body: some View {
        Group {
            if model.phase != .unlocked {
                Section { Text("Entsperre FinanzVault, um das einzurichten.").foregroundStyle(.secondary) }
            } else {
                #if os(macOS)
                @Bindable var book = model.statements
                Section {
                    Toggle("Neue Auszüge in den Downloads erkennen", isOn: $book.watches)
                    if book.watches { Toggle("Nach dem Hinzufügen in den Papierkorb legen", isOn: $book.tidies) }
                } header: { Text("Download-Ordner") } footer: {
                    Text("Lade den Auszug im Online-Banking herunter und wechsle zu FinanzVault. Dort kannst du ihn mit einem Klick hinzufügen. Die Datei in den Downloads ist nicht verschlüsselt.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .onChange(of: book.watches) { model.lookForStatements(); if !book.watches { book.look() } }
                #endif
                if !saved.isReady { AccessOffer(share: PaperlessShare.self, detail: loc("Adresse und Token liegen verschlüsselt in iCloud Drive."), done: load) }
                Section {
                    Field(loc("Adresse"), text: $paper.address, prompt: Text("http://192.168.1.20:8000"))
                    HiddenField(title: loc("API-Token"), text: $paper.token, saved: saved.token, prompt: loc("Aus „Mein Profil“ in Paperless"))
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning).fixedSize(horizontal: false, vertical: true) }
                    HStack {
                        if isBusy { ProgressView().controlSize(.small) } else if saved.isReady, !lists.isEmpty, problem == nil { Label("Verbunden", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                        Spacer()
                        Button("Verbinden und sichern") { Task { await connect() } }.buttonStyle(.borderedProminent)
                            .disabled(isBusy || paper.address.isEmpty || paper.token.isEmpty)
                    }
                } header: { Text("Paperless-ngx") } footer: {
                    Text("Adresse und Token liegen im Schlüsselbund \(ThisDevice.owner)\(AccessBook.paperless.isOn ? loc(" und gehen verschlüsselt auch an deine anderen Geräte") : ""). Mit http statt https geht der Token unverschlüsselt durch dein Heimnetz.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if saved.isReady {
                    Section {
                        choice(loc("Korrespondent"), .correspondents, \.correspondent)
                        choice(loc("Dokumenttyp für Auszüge"), .types, \.type)
                        choice(loc("Dokumenttyp für Überweisungen"), .types, \.transferType)
                        choice("Tag", .tags, \.tag)
                        #if os(macOS)
                        Toggle("Neue Auszüge nach dem Abruf gleich senden", isOn: .init(get: { saved.isAutomatic }, set: { store(\.isAutomatic, $0) }))
                        #endif
                    } header: { Text("Beim Senden") }
                    Section { LabeledContent("Verbindung") { Button("Entfernen …", role: .destructive) { asksRemoval = true } } }
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: model.phase) { load() }
        // What is being typed stays.
        .onChange(of: AccessBook.paperless.arrivals) { if paper == saved, !isBusy { load() } }
        .confirmationDialog("Verbindung zu Paperless entfernen?", isPresented: $asksRemoval) {
            Button("Entfernen", role: .destructive) { PaperlessSafe.access = nil; load(); model.syncSoon() }
        } message: { Text((AccessBook.paperless.isOn ? loc("Sie verschwindet auch auf deinen anderen Geräten, die den Paperless-Zugang abgleichen. ") : "") + loc("Deine Auszüge bleiben in FinanzVault und in Paperless erhalten.")) }
    }

    private func choice(_ title: String, _ kind: Paperless.Kind, _ path: WritableKeyPath<Paperless, Int?>) -> some View {
        Picker(title, selection: .init(get: { saved[keyPath: path] }, set: { store(path, $0) })) {
            Text("Paperless entscheidet").tag(Int?.none)
            // A choice stays visible while the server cannot be reached.
            if let id = saved[keyPath: path], lists[kind]?.contains(where: { $0.id == id }) != true { Text("Nr. \(id)").tag(Optional(id)) }
            ForEach(lists[kind] ?? []) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func store<T>(_ path: WritableKeyPath<Paperless, T>, _ value: T) {
        saved[keyPath: path] = value
        paper[keyPath: path] = value
        PaperlessSafe.access = saved
        model.syncSoon()
    }

    private func load() {
        saved = model.phase == .unlocked ? PaperlessSafe.access ?? Paperless() : Paperless()
        (paper, lists, problem) = (saved, [:], nil)
        if saved.isReady { Task { await fill(saved) } }
    }

    private func fill(_ access: Paperless) async {
        isBusy = true
        defer { isBusy = false }
        do {
            var new: [Paperless.Kind: [Paperless.Entry]] = [:]
            for kind in Paperless.Kind.allCases { new[kind] = try await access.list(kind, send: PaperlessSafe.testSend ?? Paperless.https) }
            (lists, problem) = (new, nil)
        } catch { problem = error.localizedDescription }
    }

    private func connect() async {
        // The numbers belong to one server.
        if paper.address != saved.address { (paper.correspondent, paper.type, paper.transferType, paper.tag) = (nil, nil, nil, nil) }
        await fill(paper)
        guard problem == nil, model.phase == .unlocked else { return }
        saved = paper
        PaperlessSafe.access = paper
        model.syncSoon()
    }
}

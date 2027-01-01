import FinanzVaultKit
import SwiftData
import SwiftUI

/// All contracts and subscriptions: what they cost, how long they run, and what was found in the bookings.
struct ContractsPage: View {
    @Environment(\.isNarrow) private var narrow
    @Environment(AppModel.self) private var model
    @Query(sort: \Contract.name) private var all: [Contract]
    @State private var doomed: Contract?
    @State private var showsIgnored = false

    var body: some View {
        let known = all.filter { !$0.isIgnored }, ignored = all.filter(\.isIgnored), found = model.newContracts(all)
        let running = known.filter { !$0.term.isOver() }, over = known.filter { $0.term.isOver() }
        Group {
            if known.isEmpty, found.isEmpty, ignored.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Verträge", systemImage: "signature")
                } description: {
                    Text("Sobald Zahlungen regelmäßig wiederkommen, schlägt FinanzVault sie hier vor. Du kannst Verträge auch selbst eintragen.")
                } actions: {
                    Button("Vertrag eintragen") { model.sheet = .contract(nil, from: nil) }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        if !running.isEmpty { sums(running) }
                        if !found.isEmpty { suggestions(found) }
                        ForEach(ContractSort.inOrder(running.map(\.sort)), id: \.self) { kind in
                            // An unknown kind from a newer version counts as "Weitere Verträge".
                            let list = running.filter { $0.sort == kind || kind.raw == ContractKind.other.rawValue && $0.sort.own == nil && ContractKind(rawValue: $0.kind) == nil }.sorted { ($0.perMonth, $1.name) > ($1.perMonth, $0.name) }
                            if !list.isEmpty { group(kind.title, list, sum: list.reduce(0) { $0 + $1.perMonth }) }
                        }
                        if !over.isEmpty { group(loc("Beendet"), over, sum: nil) }
                        if !ignored.isEmpty { hidden(ignored) }
                    }
                    .padding(Space.margin)
                    .gridArea("contracts")
                }
            }
        }
        .navigationTitle("Verträge")
        .navigationSubtitle(running.isEmpty ? "Verträge und Abos aus deinen Umsätzen" : "\(running.count == 1 ? loc("1 Vertrag") : loc("\(running.count) Verträge")), \(Money.format(running.reduce(0) { $0 + $1.perMonth })) im Monat")
        .toolbar {
            ToolbarItem {
                Button("Neuer Vertrag", systemImage: "plus") { model.sheet = .contract(nil, from: nil) }.help("Vertrag oder Abo eintragen")
            }
        }
        .confirmationDialog("„\(doomed?.name ?? "")“ löschen?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { if let doomed { model.deleteContract(doomed.uid) }; doomed = nil }
        } message: { Text("Die Umsätze bleiben erhalten. Zahlst du weiter, schlägt FinanzVault den Vertrag wieder vor.") }
    }

    private func sums(_ list: [Contract]) -> some View {
        let next = list.compactMap { c in c.term.nextChance().flatMap { chance in c.term.currentEnd() == nil ? nil : (contract: c, by: chance.by) } }.min { $0.by < $1.by }
        return Flex {
            StatCard(title: loc("Im Monat"), cents: list.reduce(0) { $0 + $1.perMonth }, symbol: "calendar", color: Tone.expenseBar, area: "contracts", flow: .out)
            StatCard(title: loc("Im Jahr"), cents: list.reduce(0) { $0 + $1.perYear }, symbol: "calendar.badge.clock", color: Tone.debt, area: "contracts", flow: .out)
            Card(title: "", name: "notice", area: "contracts", tint: Tone.left) {
                HStack(alignment: .top, spacing: Space.md) {
                    IconTile(symbol: "bell", color: Tone.left)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Nächste Kündigungsfrist").foregroundStyle(.secondary).lineLimit(1)
                        Text(next.map { Day.text($0.by) } ?? loc("Keine")).font(.display(20)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                        Text(next?.contract.name ?? loc("Trage Laufzeiten ein")).font(.app(.callout)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Found

    private func suggestions(_ list: [ContractFinder.Found]) -> some View {
        Card(title: "", name: "found", area: "contracts", tint: Palette.accent) {
            HStack(spacing: Space.sm) {
                Image(systemName: "sparkles").foregroundStyle(Palette.accentText).accessibilityHidden(true)
                Text(list.count == 1 ? "1 Vertrag erkannt" : "\(list.count) Verträge erkannt").font(.app(.headline))
                Spacer(minLength: Space.sm)
                if list.count > 1 { Button("Alle übernehmen") { list.forEach { model.take($0) } } }
            }
            Text("Diese Zahlungen kommen regelmäßig wieder.").font(.app(.callout)).foregroundStyle(.secondary)
            ForEach(list) { found in
                Divider()
                Flex(spacing: Space.md, lines: Space.sm) {
                    HStack(spacing: Space.md) {
                        ContractLogo(provider: "", name: found.name, symbol: found.kind.symbol, color: found.kind.color)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(found.name).fontWeight(.medium).lineLimit(1)
                            Text("\(Contract.rhythmName(found.months)), \(found.payments.count) Zahlungen seit \(Day.text(found.first))").font(.app(.callout)).foregroundStyle(.secondary).lineLimit(narrow ? 2 : 1)
                        }
                        Spacer(minLength: Space.sm)
                        Text(Money.format(found.cents)).fontWeight(.medium).monospacedDigit()
                    }
                    HStack(spacing: Space.sm) {
                        if narrow { Spacer(minLength: 0) }
                        Button("Kein Vertrag") { model.take(found, ignoring: true) }.help("Nicht mehr vorschlagen")
                        Button("Übernehmen") { model.take(found) }.buttonStyle(.borderedProminent)
                    }
                    .fixedSize(horizontal: !narrow, vertical: false)
                }
            }
        }
    }

    private func hidden(_ list: [Contract]) -> some View {
        DisclosureGroup(isExpanded: $showsIgnored) {
            VStack(spacing: Space.sm) {
                ForEach(list) { item in
                    HStack {
                        Text(item.name).lineLimit(1)
                        Spacer(minLength: Space.sm)
                        Text(Money.format(item.cents)).monospacedDigit()
                        Button("Doch ein Vertrag") { item.isIgnored = false; model.save() }
                    }
                }
            }
            .padding(.top, Space.sm)
        } label: { Text("\(list.count) als „Kein Vertrag“ markiert") }
            .foregroundStyle(.secondary)
    }

    // MARK: Contracts

    private func group(_ title: String, _ list: [Contract], sum: Int?) -> some View {
        Card(title: "", name: title, area: "contracts") {
            HStack {
                Text(title).font(.app(.headline))
                Spacer()
                if let sum { Text("\(Money.format(sum)) im Monat").foregroundStyle(.secondary).monospacedDigit() }
            }
            ForEach(list) { item in
                Divider()
                Button { model.sheet = .contract(item.uid, from: nil) } label: { row(item) }
                    .buttonStyle(.plain).help("Vertrag öffnen und bearbeiten")
                    .contextMenu {
                        Button("Öffnen und bearbeiten …", systemImage: "pencil") { model.sheet = .contract(item.uid, from: nil) }
                        Button("Umsätze zeigen", systemImage: "list.bullet") { model.showBookings(of: item) }.disabled(item.key.isEmpty)
                        Divider()
                        Button("Löschen …", systemImage: "trash", role: .destructive) { doomed = item }
                    }
            }
        }
    }

    private func row(_ item: Contract) -> some View {
        HStack(spacing: Space.md) {
            ContractLogo(provider: item.provider, name: item.name, symbol: item.sort.symbol, color: item.sort.color)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).fontWeight(.medium).lineLimit(1)
                Text(item.termText()).font(.app(.callout)).foregroundStyle(item.isUrgent() ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)).lineLimit(narrow ? 3 : 1)
            }
            Spacer(minLength: Space.sm)
            VStack(alignment: .trailing, spacing: 0) {
                Text(Money.format(item.cents)).fontWeight(.medium).monospacedDigit()
                Text(Contract.rhythmName(item.months) + (item.months == 1 || narrow ? "" : loc(", \(Money.format(item.perMonth)) im Monat"))).font(.app(.callout)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension AppModel {
    func showBookings(of contract: Contract) {
        let word = PayeeSearch.word(payments(of: contract, among: fetch(Contract.self)).list.last?.payee ?? contract.provider)
        sheet = nil
        show(.all)
        search = word
    }
}

enum PayeeSearch {
    /// The first word that says something, because banks add more and more behind it.
    static func word(_ payee: String) -> String { payee.split(separator: " ").map(String.init).first { $0.count >= 4 } ?? payee }
}

/// One contract in a window of its own, with everything that is known about it.
struct ContractSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Account.createdAt) private var accounts: [Account]
    @Query private var all: [Contract]
    let id: UUID?
    /// The booking it was started from.
    let from: UUID?
    @State private var name = ""
    @State private var provider = ""
    @State private var kind = ContractSort(.other)
    /// The name of a new kind while it is typed. nil: one from the list.
    @State private var ownKind: String?
    @State private var amount = ""
    @State private var months = 1
    @State private var account: UUID?
    @State private var category: UUID?
    @State private var key = ""
    @State private var started: Date?
    @State private var ends: Date?
    @State private var after = "open"
    @State private var notice = 0
    @State private var unit = ContractTerm.Unit.month
    @State private var cancelled: Date?
    @State private var reference = ""
    @State private var customer = ""
    @State private var contact = ""
    @State private var note = ""

    var body: some View {
        let cents = Money.parse(amount) ?? 0
        FormSheet(title: id == nil ? loc("Neuer Vertrag") : name.isEmpty ? loc("Vertrag") : name, confirm: id == nil ? loc("Anlegen") : loc("Sichern"),
                  valid: !name.trimmingCharacters(in: .whitespaces).isEmpty && cents > 0, action: save, width: 560) {
            if let contract = all.first(where: { $0.uid == id }) { overview(contract) }
            Section("Vertrag") {
                Field("Name", text: $name, prompt: Text("z. B. Handyvertrag"))
                Field(loc("Anbieter"), text: $provider, prompt: Text("Optional"))
                Picker("Art", selection: .init(get: { ownKind == nil ? kind : Self.newKind }, set: { if $0 == Self.newKind { ownKind = "" } else { (kind, ownKind) = ($0, nil) } })) {
                    ForEach(ContractSort.inOrder(all.map(\.sort) + [kind]), id: \.self) { Text($0.title).tag($0) }
                    Divider()
                    Text("Eigene Art …").tag(Self.newKind)
                }
                if ownKind != nil { Field(loc("Name der Art"), text: .init(get: { ownKind ?? "" }, set: { ownKind = $0 }), prompt: Text("z. B. Leasing")) }
                Field(loc("Betrag in €"), text: $amount, prompt: Text("0,00"))
                Picker("Zahlweise", selection: $months) { ForEach(Contract.rhythms.contains(months) ? Contract.rhythms : (Contract.rhythms + [months]).sorted(), id: \.self) { Text(Contract.rhythmName($0)).tag($0) } }
                Picker("Abbuchung von", selection: $account) {
                    Text("Nicht festgelegt").tag(UUID?.none)
                    Divider()
                    ForEach(accounts.filter { !$0.isPoints }) { Text($0.name).tag(Optional($0.uid)) }
                }
            }
            Section {
                day(loc("Beginn"), $started)
                Picker("Laufzeit", selection: length) {
                    Text("Noch nicht eingetragen").tag(Length.unknown)
                    Text("Keine, läuft bis zur Kündigung").tag(Length.until)
                    Text("Fest bis zu einem Datum").tag(Length.fixed)
                }
                if let end = ends {
                    DatePicker("Läuft bis", selection: .init(get: { end }, set: { ends = $0 }), displayedComponents: .date)
                    Picker("Danach", selection: $after) {
                        Text("Läuft unbefristet weiter").tag("open")
                        Text("Endet von selbst").tag("ends")
                        Divider()
                        ForEach([1, 3, 6, 12, 24], id: \.self) { Text("Verlängert sich um \($0 == 1 ? loc("1 Monat") : loc("\($0) Monate"))").tag("\($0)") }
                    }
                }
                if length.wrappedValue == .until || length.wrappedValue == .fixed && after != "ends" {
                    HStack {
                        Stepper(value: $notice, in: 0...60) { LabeledContent("Kündigungsfrist", value: notice == 0 ? loc("Keine") : "\(notice)") }
                        if notice > 0 {
                            Picker("Einheit", selection: $unit) { Text("Tage").tag(ContractTerm.Unit.day); Text("Wochen").tag(ContractTerm.Unit.week); Text("Monate").tag(ContractTerm.Unit.month) }.labelsHidden().fixedSize()
                        }
                    }
                }
                day(loc("Gekündigt zum"), $cancelled)
            } header: { Text("Laufzeit") } footer: { Text(draft.termText().prefix(1).uppercased() + draft.termText().dropFirst() + ".").foregroundStyle(draft.isUrgent() ? AnyShapeStyle(Tone.warning) : AnyShapeStyle(.secondary)) }
            Section("Angaben") {
                Field(loc("Vertragsnummer"), text: $reference, prompt: Text("Optional"))
                Field(loc("Kundennummer"), text: $customer, prompt: Text("Optional"))
                Field(loc("Kontakt oder Webseite"), text: $contact, prompt: Text("Optional"))
                if let link = ContactLink.url(contact) { Link("Öffnen", destination: link) }
                TextField("Notiz", text: $note, prompt: Text("Notiz"), axis: .vertical).lineLimit(2...6)
            }
            if let id { Section { Button("Vertrag löschen", systemImage: "trash", role: .destructive) { model.deleteContract(id); dismiss() }.foregroundStyle(Tone.warning) } }
        }
        .onAppear(perform: load)
    }

    @ViewBuilder private func overview(_ contract: Contract) -> some View {
        let paid = model.payments(of: contract, among: all)
        Section {
            LabeledContent("Kosten", value: loc("\(Money.format(contract.perMonth)) im Monat, \(Money.format(contract.perYear)) im Jahr"))
            if let last = paid.list.last {
                LabeledContent("Bisher gezahlt", value: loc("\(Money.format(paid.total)) in \(paid.list.count == 1 ? loc("1 Zahlung") : loc("\(paid.list.count) Zahlungen"))"))
                LabeledContent("Letzte Zahlung", value: loc("\(Money.format(last.cents)) am \(Day.text(last.date))"))
                if let next = paid.next { LabeledContent("Nächste Zahlung", value: loc("um den \(Day.text(next))")) }
                ForEach(Array(paid.changes.suffix(3).enumerated()), id: \.offset) { _, change in
                    LabeledContent("Neuer Betrag am \(Day.text(change.date))") {
                        Text("\(Money.format(change.from)) → \(Money.format(change.to))").foregroundStyle(change.to > change.from ? Tone.minus : Tone.income).monospacedDigit()
                    }
                }
                if last.cents != contract.cents, amount == Money.plain(contract.cents) {
                    Button("Betrag auf \(Money.format(last.cents)) ändern") { amount = Money.plain(last.cents) }
                }
                Button("Umsätze zeigen", systemImage: "list.bullet") { model.showBookings(of: contract) }
            }
        }
    }

    private static let newKind = ContractSort("new")
    private enum Length { case unknown, until, fixed }
    private var length: Binding<Length> {
        .init(get: { ends != nil ? .fixed : after == "until" ? .until : .unknown }, set: { new in
            switch new {
            case .fixed: (ends, after) = (Day.calendar.date(byAdding: .year, value: 1, to: Day.calendar.startOfDay(for: .now)), "open")
            case .until: (ends, after) = (nil, "until")
            case .unknown: (ends, after, notice) = (nil, "open", 0)
            }
        })
    }

    /// Off means: not known.
    private func day(_ title: String, _ date: Binding<Date?>) -> some View {
        HStack {
            Toggle(title, isOn: .init(get: { date.wrappedValue != nil }, set: { date.wrappedValue = $0 ? Day.calendar.startOfDay(for: .now) : nil }))
            if let value = date.wrappedValue { DatePicker(title, selection: .init(get: { value }, set: { date.wrappedValue = $0 }), displayedComponents: .date).labelsHidden() }
        }
    }

    /// What is typed, to show at once what it means. Never stored.
    private var draft: Contract {
        let new = Contract(name: name, cents: 1, months: months)
        (new.ends, new.after, new.notice, new.noticeUnit, new.cancelled) = (ends, after, notice, unit.rawValue, cancelled)
        return new
    }

    private func load() {
        if let c = model.fetch(Contract.self).first(where: { $0.uid == id }) {
            (name, provider, kind, amount, months, account, category, key) = (c.name, c.provider, c.sort, Money.plain(c.cents), c.months, c.accountID, c.categoryID, c.key)
            (started, ends, after, notice, unit, cancelled) = (c.started, c.ends, c.after, c.notice, .init(rawValue: c.noticeUnit) ?? .month, c.cancelled)
            // Before 4.1 a notice period without an end meant the same.
            if ends == nil, after != "until", notice > 0 { after = "until" }
            (reference, customer, contact, note) = (c.reference, c.customer, c.contact, c.note)
        } else if let b = model.fetch(Booking.self).first(where: { $0.uid == from }) {
            key = ContractFinder.key(payee: b.payee, purpose: b.purpose)
            let found = model.foundContracts.value.first { $0.payments.contains { $0.id == b.uid } }
            name = ContractFinder.name(payee: b.payee, purpose: b.purpose)
            (provider, kind, amount) = (name, ContractSort(found?.kind ?? .guess("\(b.payee) \(b.purpose)")), Money.plain(found?.cents ?? abs(b.cents)))
            (months, account, category) = (found?.months ?? 1, b.accountID, b.categoryID)
        }
    }

    private func save() {
        guard let cents = Money.parse(amount), cents > 0 else { return }
        if let own = ownKind?.trimmingCharacters(in: .whitespaces), !own.isEmpty {
            // The name of one that is there already means that one.
            kind = ContractSort.inOrder(all.map(\.sort)).first { $0.title.localizedCaseInsensitiveCompare(own) == .orderedSame } ?? ContractSort(own: own)
        }
        let c = model.fetch(Contract.self).first { $0.uid == id } ?? {
            let new = Contract(name: name, cents: cents, months: months)
            model.context.insert(new)
            return new
        }()
        (c.name, c.provider, c.kind, c.cents, c.months, c.accountID, c.categoryID, c.key) = (name.trimmingCharacters(in: .whitespaces), provider, kind.raw, cents, months, account, category, key)
        (c.started, c.ends, c.after, c.notice, c.noticeUnit, c.cancelled) = (started, ends, after, notice, unit.rawValue, cancelled)
        (c.reference, c.customer, c.contact, c.note) = (reference, customer, contact, note)
        model.save()
    }
}

enum ContactLink {
    /// Only a web address or an e-mail address opens something.
    static func url(_ contact: String) -> URL? {
        let text = contact.trimmingCharacters(in: .whitespaces)
        guard !text.contains(" "), text.contains(".") else { return nil }
        if text.contains("@") { return URL(string: "mailto:\(text)") }
        let url = URL(string: text.lowercased().hasPrefix("http") ? text : "https://\(text)")
        return ["http", "https"].contains(url?.scheme?.lowercased() ?? "") && url?.host()?.contains(".") == true ? url : nil
    }
}

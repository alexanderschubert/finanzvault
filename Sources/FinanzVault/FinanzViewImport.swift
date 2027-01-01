import FinanzVaultKit
import SwiftData
import SwiftUI

/// No menu names this any more, on request. "Umsätze importieren" still knows the file.
struct FinanzViewDraft {
    let name: String
    let backup: FinanzViewBackup
    let balances: [UUID: Int]

    init(name: String, backup: FinanzViewBackup) {
        self.name = name
        self.backup = backup
        balances = Dictionary(uniqueKeysWithValues: backup.accounts.map { ($0.id, backup.balance(of: $0)) })
    }
}

extension AppModel {
    /// Adds what is not here yet. Nothing that exists is changed, except on
    /// the first run: then rules and budgets join categories of the same name.
    func take(_ backup: FinanzViewBackup, withDeleted: Bool) throws {
        try persist()
        try Store.keepCopy("Vor FinanzView-Übernahme")

        let present = Set(fetch(Account.self).map(\.uid))
        let isFirst = !backup.accounts.contains { present.contains($0.id) }
        let wanted = backup.accounts.filter { withDeleted || !$0.deleted }
        for (index, a) in wanted.enumerated() where !present.contains(a.id) {
            let new = Account(name: a.name, bank: a.bank, kind: AccountKind(rawValue: a.kind) ?? .giro, openingCents: a.openingCents)
            new.uid = a.id
            // The sidebar sorts by this date.
            new.createdAt = Date.now.addingTimeInterval(Double(index) / 1000)
            context.insert(new)
        }

        // Card details also reach accounts from earlier runs, while nothing is set there.
        let owned = fetch(Account.self), ids = Set(owned.map(\.uid))
        for a in wanted where !a.iban.isEmpty { owned.first { $0.uid == a.id && $0.iban.isEmpty }?.iban = a.iban }
        for a in wanted {
            guard let card = a.card, let account = owned.first(where: { $0.uid == a.id }), account.kind == AccountKind.card.rawValue,
                  account.limitCents == 0, account.billingDay == 0, account.dueDay == 0 else { continue }
            (account.limitCents, account.billingDay, account.dueDay) = (card.limitCents, card.billingDay, card.dueDay)
            account.payFrom = card.payFrom.flatMap { ids.contains($0) ? $0 : nil }
        }

        let existing = fetch(SpendCategory.self)
        let byID = Dictionary(existing.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let tree = CategoryTree(existing)
        let byPath = Dictionary(existing.map { (tree.path(of: $0.uid).lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let coming = CategoryTree(backup.categories.map { .init(id: $0.id, name: $0.name, parent: $0.parent) })
        var categories: [UUID: UUID] = [:], colorless: Set<UUID> = []
        // Main categories first, so the others find them.
        for c in backup.categories.sorted(by: { $0.parent == nil && $1.parent != nil }) {
            if let known = byID[c.id] ?? byPath[coming.path(of: c.id).lowercased()] {
                categories[c.id] = known.uid
                // Earlier versions could not take over budgets of main categories with subcategories.
                if known.budgetCents == 0, !coming.children(of: c.id).isEmpty { known.budgetCents = c.budgetCents }
                guard isFirst else { continue }
                if c.budgetCents > 0, !known.isTotalBudget { known.budgetCents = c.budgetCents }
                let old = Tags.split(known.keywords)
                known.keywords = Tags.split((old + c.keywords).joined(separator: ",")).joined(separator: ", ")
            } else {
                let new = SpendCategory(name: c.name, symbol: Self.symbol(c.icon), colorSlot: CategoryColor.nearest(c.color),
                                        budgetCents: c.budgetCents, keywords: c.keywords.joined(separator: ", "))
                new.uid = c.id
                // Only one level: a reused category may itself be a subcategory here.
                if let top = c.parent.flatMap({ categories[$0] }), byID[top]?.parentID == nil {
                    new.parentID = top
                    new.isTransfer = byID[top]?.isTransfer ?? false
                }
                context.insert(new)
                categories[c.id] = c.id
                if c.color.isEmpty, new.parentID == nil { colorless.insert(c.id) }
            }
        }

        let accounts = Set(wanted.map(\.id)), booked = Set(fetch(Booking.self).map(\.uid))
        let fresh = backup.bookings.filter { accounts.contains($0.account) && !booked.contains($0.id) }
        let transfer = fresh.contains(where: \.isTransfer) ? transferCategory().uid : nil
        var expected = expectedBookings()
        for b in fresh {
            // FinanzView may have booked the same recurring payment.
            if !b.isTransfer, let known = replaceExpected(b.content, key: b.key, account: b.account, in: &expected) {
                (known.uid, known.tags) = (b.id, known.tags.isEmpty ? b.tags : known.tags)
                continue
            }
            let new = Booking(b.content, account: b.account, category: b.isTransfer ? transfer : b.category.flatMap { categories[$0] })
            (new.uid, new.importKey, new.tags, new.isDone, new.notTransfer) = (b.id, b.key, b.tags, !b.pending, b.notTransfer)
            context.insert(new)
        }

        if !colorless.isEmpty { spreadColors(colorless) }

        let recurring = Set(fetch(Recurring.self).map(\.uid)), here = Set(fetch(Account.self).map(\.uid))
        for r in backup.recurring where !recurring.contains(r.id) && here.contains(r.account) {
            let new = Recurring(name: r.name, cents: r.cents, account: r.account, category: r.category.flatMap { categories[$0] },
                                months: r.months, next: r.next, end: r.end)
            new.uid = r.id
            context.insert(new)
        }

        let posts = Dictionary(fetch(PlanPost.self).map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for p in backup.posts {
            if let known = posts[p.id] {
                // Earlier versions did not take over the day.
                if known.dueDay == 0 { known.dueDay = p.day }
                continue
            }
            let new = PlanPost(name: p.name, group: p.group, isIncome: p.isIncome, cents: p.cents, every: p.every, start: p.start, end: p.end)
            (new.uid, new.dueDay) = (p.id, p.day)
            context.insert(new)
        }

        let loans = Set(fetch(Loan.self).map(\.uid))
        for l in backup.loans where !loans.contains(l.id) {
            let new = Loan(name: l.name, lender: l.lender, principalCents: l.terms.principal, yearlyRate: l.terms.yearlyRate,
                           installmentCents: l.terms.installment, first: l.terms.first)
            new.uid = l.id
            context.insert(new)
            for e in l.terms.extras where e.cents > 0 { context.insert(LoanExtra(loanID: l.id, date: e.date, cents: e.cents)) }
        }
        try persist()
        bookDue()
    }

    /// FinanzView uses an emoji or a Lucide name. Common ones get a matching symbol.
    private static func symbol(_ icon: String) -> String {
        let table: [(String, [String])] = [
            ("house", ["home", "house", "🏠", "🏡"]), ("cart", ["shopping", "🛒", "🛍"]), ("fork.knife", ["utensils", "coffee", "🍽", "🍔", "☕"]),
            ("car", ["car", "fuel", "🚗", "⛽"]), ("tram", ["train", "bus", "🚆", "🚌"]), ("ticket", ["ticket", "film", "🎬", "🎟"]),
            ("cross.case", ["heart", "pill", "stethoscope", "❤", "💊", "🏥"]), ("briefcase", ["briefcase", "banknote", "wallet", "💰", "💶", "💼"]),
            ("airplane", ["plane", "✈", "🏖"]), ("gift", ["gift", "🎁"]), ("pawprint", ["paw", "dog", "cat", "🐶", "🐱"]),
            ("book", ["book", "graduation", "📚", "🎓"]), ("gamecontroller", ["gamepad", "🎮"]),
            ("doc.text", ["file", "shield", "smartphone", "🛡", "📱", "📄"]),
        ]
        let isEmoji = !icon.hasPrefix("lucide:")
        // Whole words, so "credit-card" is not a car.
        let words = Set(icon.dropFirst(isEmoji ? 0 : 7).split(separator: "-").map(String.init))
        return table.first { entry in entry.1.contains { isEmoji ? icon.hasPrefix($0) : words.contains($0) } }?.0 ?? "tag"
    }
}

/// What the backup holds, before anything is added.
struct FinanzViewSheet: View {
    @Environment(AppModel.self) private var model
    let draft: FinanzViewDraft
    @State private var withDeleted = false

    var body: some View {
        let backup = draft.backup
        let accounts = backup.accounts.filter { withDeleted || !$0.deleted }
        let ids = Set(accounts.map(\.id))
        FormSheet(title: loc("Aus FinanzView übernehmen"), confirm: loc("Übernehmen"), valid: !backup.accounts.isEmpty, action: save) {
            Section {
                ForEach(accounts, id: \.id) { account in
                    LabeledContent(account.name) { Amount(cents: draft.balances[account.id] ?? 0) }
                }
                if backup.accounts.contains(where: \.deleted) {
                    Toggle("Gelöschte Konten mitnehmen", isOn: $withDeleted)
                }
            } header: {
                Text("Kontostände")
            } footer: {
                Text("Vergleiche die Kontostände mit FinanzView, bevor du übernimmst.").foregroundStyle(.secondary)
            }
            Section("Inhalt") {
                LabeledContent("Buchungen", value: "\(backup.bookings.filter { ids.contains($0.account) }.count)")
                LabeledContent("Kategorien", value: "\(backup.categories.count)")
                LabeledContent("Wiederkehrende Buchungen", value: "\(backup.recurring.filter { ids.contains($0.account) }.count)")
                LabeledContent("Planposten", value: "\(backup.posts.count)")
                LabeledContent("Kredite", value: "\(backup.loans.count)")
            }
            if !backup.notes.isEmpty {
                Section("Hinweise") {
                    ForEach(backup.notes, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                }
            }
            Section {} footer: {
                Text("Umbuchungen zählen als zwei Buchungen, eine je Konto. Schon Übernommenes wird nicht doppelt angelegt. Vorher wird eine Kopie deiner Datenbank gesichert.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        do {
            try model.take(draft.backup, withDeleted: withDeleted)
            model.show(.all)
            model.place = .page(.overview)
        } catch {
            let text = loc("Übernahme fehlgeschlagen: \(error.localizedDescription)")
            Task {
                // An alert cannot open while the sheet still closes.
                try? await Task.sleep(for: .seconds(0.6))
                model.message = text
            }
        }
    }
}

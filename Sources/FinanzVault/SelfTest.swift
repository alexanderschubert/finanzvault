import FinanzVaultKit
#if os(macOS)
import AppKit
import PDFKit
import SwiftData

/// Self-test for agents: runs the app's real functions on a test store,
/// prints PASS or FAIL per check, and quits with exit code 0 or 1.
///   APP_STORE=/tmp/FinanzVault-self.store "~/Applications/FinanzVault Dev.app"/Contents/MacOS/FinanzVault --selftest
/// (tools/selftest.sh does this.) Add a check for every story with logic.
@MainActor
enum SelfTest {
    static var requested: Bool { CommandLine.arguments.contains("--selftest") }
    /// Read by AppDelegate.applicationWillTerminate.
    static var exitCode: Int32 = 0
    private static var failures = 0
    private static var count = 0

    static func runIfRequested(model: AppModel) {
        guard requested else { return }
        // Print each line at once, so a crash keeps the lines before it.
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            SeedData.insert(into: model)
            let accounts = model.fetch(Account.self)
            @MainActor func bookings() -> [Booking] { model.fetch(Booking.self) }
            check("sample data has three accounts", accounts.count == 3)
            check("rules find the transfers", bookings().contains { $0.purpose.hasPrefix("Umbuchung") && $0.categoryID != nil })
            guard let account = accounts.first else { finish(code: 1); return }
            let accountID = account.uid

            let before = bookings().count
            let items = [ImportedBooking(date: Day.parse("01.02.2020")!, payee: "Test", purpose: "", cents: -100, category: "Ganz neu")]
            check("import adds a new booking", model.add(items, to: accountID) == 1)
            check("importing again adds nothing", model.add(items, to: accountID) == 0)
            check("import creates a missing category", model.fetch(SpendCategory.self).contains { $0.name == "Ganz neu" })

            let undo = UndoManager()
            if let booking = bookings().first(where: { $0.payee == "Test" }) {
                let id = booking.uid
                booking.isDone = true
                model.delete([id], undo: undo)
                check("delete removes the booking", bookings().count == before)
                undo.undo()
                check("undo brings it back", bookings().first { $0.uid == id }?.isDone == true)
                check("undo keeps the category", bookings().first { $0.uid == id }?.categoryID != nil)
            }
            check("export can be read again", (try? CSV.read(model.exportText()))?.bookings.count == bookings().count)
            if let category = model.fetch(SpendCategory.self).first(where: { $0.name == "Ganz neu" }) {
                model.deleteCategory(category.uid)
                check("deleting a category keeps its bookings", bookings().first { $0.payee == "Test" }.map { $0.categoryID == nil } == true)
            }
            check("sample transfers are already marked", model.transferPairs().isEmpty)
            if accounts.count == 3 {
                let day = Day.parse("10.02.2020")!
                @MainActor func own(_ kind: AccountKind) -> Account { accounts.first { $0.kind == kind.rawValue } ?? account }
                let giro = own(.giro), savings = own(.savings), card = own(.card)
                model.add([.init(date: day, payee: "Karte", purpose: "Abrechnung", cents: -777)], to: giro.uid)
                model.add([.init(date: day, payee: "Zahlung", purpose: "", cents: 777)], to: card.uid)
                @MainActor func sides(_ cents: Int) -> [Booking] { bookings().filter { abs($0.cents) == cents && $0.date == day } }
                check("a card payment is a transfer by itself", sides(777).count == 2 && sides(777).allSatisfy { model.ledger.transfers.contains($0.categoryID ?? UUID()) } && model.transferPairs().isEmpty)
                model.setCategory(Set(sides(777).map(\.uid)), nil)
                model.settleTransfers()
                check("taken out by hand it stays out", sides(777).allSatisfy { $0.categoryID == nil } && model.transferPairs().isEmpty)
                model.setCategory(Set(sides(777).map(\.uid)), model.transferCategory().uid)
                model.add([.init(date: day, payee: "Irgendwer", purpose: "", cents: -778)], to: giro.uid)
                model.add([.init(date: day, payee: "Jemand", purpose: "", cents: 778)], to: savings.uid)
                check("an unclear one is only suggested", sides(778).allSatisfy { $0.categoryID == nil } && model.transferPairs().count == 1)
                if let pair = model.transferPairs().first { model.confirm(pair) }
                check("a confirmed transfer is no longer suggested", model.transferPairs().isEmpty)
                model.add([.init(date: day, payee: "Ich", purpose: "Sparen", cents: -779, details: .init(kind: "", value: nil, account: savings.iban, bic: ""))], to: giro.uid)
                check("the IBAN of an own account makes a transfer", sides(779).first.map { model.ledger.transfers.contains($0.categoryID ?? UUID()) } == true)
                bankBalance(model, savings)
            }

            // Recurring bookings: due dates, the bank delivering the same payment, and old files.
            let first = Day.parse("31.01.2020")!, last = Day.parse("31.03.2020")!
            let rent = Recurring(name: "Testmiete", cents: -55_501, account: accountID, category: nil, months: 1, next: first)
            model.context.insert(rent)
            @MainActor func rents() -> [Booking] { bookings().filter { $0.cents == -55_501 }.sorted { $0.date < $1.date } }
            check("due dates are booked", model.bookDue(today: last) == 3 && rents().map { Day.text($0.date) } == ["31.01.2020", "29.02.2020", "31.03.2020"])
            check("nothing is booked twice", model.bookDue(today: last) == 0 && Day.text(rent.next) == "30.04.2020")
            model.add([.init(date: Day.parse("02.03.2020")!, payee: "Hausverwaltung", purpose: "Miete", cents: -55_501)], to: accountID)
            check("the bank's payment replaces the booked one", rents().count == 3 && rents()[1].payee == "Hausverwaltung" && rents()[1].recurringID == rent.uid)
            model.add([.init(date: Day.parse("02.03.2020")!, payee: "Hausverwaltung", purpose: "Miete", cents: -55_501)], to: accountID)
            check("importing it again adds nothing", rents().count == 3)
            model.add([.init(date: Day.parse("29.04.2020")!, payee: "Hausverwaltung", purpose: "Miete April", cents: -55_501)], to: accountID)
            check("a payment that came first is used", model.bookDue(today: Day.parse("30.04.2020")!) == 0 && rents().count == 4 && rents()[3].recurringID == rent.uid)
            model.setPaused(rent, true)
            check("a paused one books nothing", model.bookDue(today: Day.parse("31.12.2020")!) == 0)
            model.setPaused(rent, false)
            check("the break is not booked later", rents().count <= 5 && rent.next >= Day.calendar.startOfDay(for: .now))
            model.deleteRecurring(rent.uid)
            model.delete(Set(rents().map(\.uid)), undo: nil)
            if let archive = try? Archive(from: model.context), let json = try? JSONEncoder().encode(archive),
               var old = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] {
                old["version"] = 1
                old["recurring"] = nil; old["rules"] = nil
                old["accounts"] = (old["accounts"] as? [[String: Any]])?.map { var a = $0; for k in ["group", "iban", "provider", "limitCents", "billingDay", "dueDay", "payFrom"] { a[k] = nil }; return a }
                old["posts"] = (old["posts"] as? [[String: Any]])?.map { var p = $0; for k in ["dueDay", "categoryID", "marks"] { p[k] = nil }; return p }
                old["bookings"] = (old["bookings"] as? [[String: Any]])?.map { var b = $0; b["recurringID"] = nil; return b }
                let read = try? Archive.read(JSONSerialization.data(withJSONObject: old))
                check("a file from the version before still opens", read?.bookings.count == bookings().count && read?.recurring?.isEmpty == true)
            } else { check("a file from the version before still opens", false) }

            // Assigning by payee: all at once, the keyword for later, and back.
            do {
                let day = Day.parse("05.03.2020")!
                model.add([.init(date: day, payee: "Probeladen GmbH", purpose: "A", cents: -101), .init(date: day, payee: "PROBELADEN GmbH 77", purpose: "B", cents: -102)], to: accountID)
                @MainActor func groups() -> [PayeeGroup] { PayeeGroup.make(bookings().map { .init(id: $0.uid, payee: $0.payee, purpose: $0.purpose, category: $0.categoryID) }) }
                let group = groups().first { $0.id == "probeladen" }
                let free = model.fetch(SpendCategory.self).first { $0.name == "Freizeit" }
                if let group, let free {
                    let words = free.keywords
                    let step = model.assign(group, to: free.uid, remember: true)
                    check("one choice sorts every booking of a payee", group.items.count == 2 && bookings().filter { $0.categoryID == free.uid && $0.payee.lowercased().hasPrefix("probe") }.count == 2)
                    model.add([.init(date: day, payee: "Probeladen Nord", purpose: "C", cents: -103)], to: accountID)
                    check("new bookings of the payee are sorted on import", bookings().first { $0.cents == -103 }?.categoryID == free.uid)
                    if let step { model.takeBack(step) }
                    check("taking it back restores bookings and keywords", free.keywords == words && groups().first { $0.id == "probeladen" }?.items.count == 2)
                } else { check("one choice sorts every booking of a payee", false) }
                model.delete(Set(bookings().filter { (-103 ... -101).contains($0.cents) }.map(\.uid)), undo: nil)
            }

            // Moving accounts keeps everything but the order, also after unlocking.
            @MainActor func order() -> [String] { model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.map(\.name) }
            let names = order(), money = Ledger(bookings(), []).balance(of: account)
            model.moveAccounts(in: model.accountGroups.loose, from: [2], to: 0)
            check("an account can be dragged to the top", order() == [names[2], names[0], names[1]])
            model.moveAccount(accountID, by: -1)
            model.moveAccount(accountID, by: -1)
            check("an account at the top stays there", order().first == account.name)
            check("moving changes no balance", Ledger(bookings(), []).balance(of: account) == money)
            if let index = order().firstIndex(of: names[0]) { model.moveAccounts(in: model.accountGroups.loose, from: [index], to: 0) }
            if let index = order().firstIndex(of: names[1]) { model.moveAccounts(in: model.accountGroups.loose, from: [index], to: 1) }
            check("the old order can be restored", order() == names)
            // Into another part of the sidebar: everything else stays, and it can go back.
            let placed = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.map { ($0.uid, $0.group) }
            model.setGroup("Probegruppe", of: placed[0].0)
            let moved = model.dropAccount(placed[2].0, at: .after(placed[0].0), byBank: true)
            check("an account can be dragged into another part", moved && model.accountGroups.groups.first { $0.name == "Probegruppe" }?.accounts == [placed[0].0, placed[2].0] && order().count == names.count)
            for (id, group) in placed { model.setGroup(group, of: id) }
            for i in placed.indices.dropFirst() { model.dropAccount(placed[i].0, at: .after(placed[i - 1].0), byBank: false) }
            check("and back again", order() == names && model.accountGroups.groups.isEmpty, "\(order())")
            model.place = .category(model.fetch(SpendCategory.self).first { $0.name == "Lebensmittel" }?.uid ?? UUID())
            try? await Task.sleep(for: .seconds(0.5))
            check("a category can be opened from the sidebar", model.categoryID != nil && model.filter == .all)
            model.place = .page(.overview)

            // The filters of the booking list, alone and together.
            do {
                let month = Analysis.startOfMonth(.now)
                var limits = BookingLimits(period: .month(month))
                @MainActor func shown() -> [Booking] { let range = limits.period.range(); return bookings().filter { limits.allows($0, in: range) } }
                check("the time filter keeps one month", !shown().isEmpty && shown().allSatisfy { Analysis.startOfMonth($0.date) == month } && shown().count < bookings().count)
                limits.size = .expense
                check("filters work together", !shown().isEmpty && shown().allSatisfy { $0.cents < 0 && $0.date >= month })
                let some = bookings().map(\.date).sorted(), middle = Day.calendar.startOfDay(for: some[some.count / 2])
                limits = BookingLimits(period: BookingPeriod.parse("ab \(Day.text(middle))") ?? .all)
                let later = shown().count
                limits.period = BookingPeriod.parse("bis \(Day.text(middle))") ?? .all
                let earlier = shown().count
                limits.period = BookingPeriod.parse(Day.text(middle)) ?? .all
                check("a day typed by hand splits the bookings", later > 0 && later < bookings().count && !shown().isEmpty && later + earlier == bookings().count + shown().count)
                let periods: [BookingPeriod] = [.month(month), .year(Day.calendar.dateInterval(of: .year, for: month)!.start), .day(middle), .span(middle, month), .span(middle, nil), .span(nil, month)]
                check("the name of a period can be typed again", periods.allSatisfy { BookingPeriod.parse($0.title)?.range() == $0.range() }, periods.map(\.title).joined(separator: ", "))
                limits = BookingLimits(status: .open)
                let open = shown().count
                limits.status = .done
                check("open and done make up everything", open > 0 && open + shown().count == bookings().count)
                let mine = bookings().filter { $0.accountID == accountID }.map { Entry(date: $0.date, cents: $0.cents) }
                let now = Ledger(bookings(), []).balance(of: account)
                check("the last bar is the balance", Analysis.monthEnds(mine, opening: account.openingCents).last?.cents == now)
                model.limits = limits
                model.show(.uncategorized)
                check("showing a category clears the other filters", model.limits == BookingLimits() && model.isFiltered)
                model.clearFilters()
                model.place = .page(.overview)
            }

            // Light, dark, and system reach the whole app. The saved choice is put back.
            let chosen = ThemeStore.shared.mode
            ThemeStore.shared.mode = .dark
            check("dark mode can be chosen", NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            ThemeStore.shared.mode = .light
            check("light mode can be chosen", NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
            ThemeStore.shared.mode = .system
            check("system follows the Mac", NSApp.appearance == nil)
            ThemeStore.shared.mode = chosen

            // Dragging bookings onto a category, and undo.
            if let shop = model.fetch(SpendCategory.self).first(where: { $0.name == "Gesundheit" }) {
                let picked = Array(bookings().filter { $0.categoryID != shop.uid }.prefix(2))
                let was = picked.map(\.categoryID), undo = UndoManager()
                undo.groupsByEvent = false
                undo.beginUndoGrouping()
                let done = model.drop([picked.map { BookingDrag.text($0.uid) }.joined(separator: "\n")], on: shop.uid, undo: undo)
                undo.endUndoGrouping()
                check("dragged bookings get the category", done && picked.allSatisfy { $0.categoryID == shop.uid })
                undo.undo()
                check("undo brings the old categories back", picked.map(\.categoryID) == was)
                undo.redo()
                check("redo assigns them again", picked.allSatisfy { $0.categoryID == shop.uid })
                undo.undo()
                check("other text is not accepted", !model.drop(["Hallo", UUID().uuidString], on: shop.uid, undo: nil))
            }

            // Credit cards: the bills add up and the next one is announced.
            if let card = model.fetch(Account.self).first(where: { $0.kind == "card" }) {
                let all = model.fetch(SpendCategory.self), bills = card.statements(model.ledger, count: 3)
                let spent = bookings().filter { $0.accountID == card.uid && $0.cents < 0 && bills[1].period.contains($0.date) }.reduce(0) { $0 - $1.cents }
                check("a closed card bill holds its period", bills.count == 3 && bills[1].isClosed && bills[1].cents == spent && spent > 0)
                recognized(model, card, bills)
                let coming = ComingPayment.bills(model.fetch(Account.self), model.ledger, all)
                check("the next card bill is announced", coming.count == 1 && coming[0].cents < 0 && coming[0].date >= Day.calendar.startOfDay(for: .now))
            } else { check("a closed card bill holds its period", false) }

            // Monthly plan: paid posts, ticks, running posts, and the day.
            do {
                let month = Analysis.startOfMonth(.now)
                @MainActor func plan(_ now: Date = .now) -> PlanMonth {
                    PlanMonth(month: month, posts: model.fetch(PlanPost.self), loans: model.fetch(Loan.self), extras: model.fetch(LoanExtra.self),
                              bookings: bookings(), ledger: model.ledger, now: now)
                }
                @MainActor func item(_ name: String, _ now: Date = .now) -> PlanMonth.Item? { (plan(now).incomes + plan(now).expenses).flatMap(\.items).first { $0.name == name } }
                let late = Day.calendar.date(byAdding: .day, value: 1, to: month)!
                check("the rent is found among the bookings", item("Miete", late)?.isPaid == true && item("Miete", late)?.booking != nil)
                check("nothing counts before it is booked", item("Fitness")?.isPaid == false)
                if let gym = item("Fitness")?.post {
                    model.mark(gym, paid: true, in: month)
                    check("a tick by hand counts", item("Fitness")?.isPaid == true)
                    model.mark(gym, paid: nil, in: month)
                    check("a tick can be taken back", item("Fitness")?.isPaid == false && gym.marks.isEmpty)
                }
                let food = model.fetch(SpendCategory.self).first { $0.name == "Lebensmittel" }
                let spent = food.flatMap { Ledger(bookings(), model.fetch(SpendCategory.self)).spentThisMonth[$0.uid] } ?? 0
                check("a running post counts its category", item("Lebensmittel")?.paid == min(45_000, spent))
                let all = plan()
                check("the sums of the plan add up", all.expense == all.expenses.flatMap(\.items).reduce(0) { $0 + $1.cents } && all.paid <= all.expense && all.income == 284_000)
                check("loan installments are in the plan", all.expenses.first { $0.name == "Kredite" }?.items.count == 2)
            }

            // Subcategories: budgets, filters, export, deleting, and names from before.
            if let food = model.fetch(SpendCategory.self).first(where: { $0.name == "Lebensmittel" }) {
                let foodID = food.uid
                let all = model.fetch(SpendCategory.self), tree = CategoryTree(all), ledger = Ledger(bookings(), all)
                let family = tree.family(of: foodID)
                check("sample bookings land in subcategories", family.count == 3 && bookings().contains { $0.categoryID.map { $0 != foodID && family.contains($0) } ?? false })
                let month = Analysis.startOfMonth(.now)
                let sum = bookings().filter { $0.date >= month && ($0.categoryID.map(family.contains) ?? false) }.reduce(0) { $0 - $1.cents }
                check("a main category counts its subcategories", (ledger.spentThisMonth[foodID] ?? 0) == max(0, sum))
                check("the export names the whole path", model.exportText().contains("Lebensmittel › Supermarkt"))
                let before = all.count
                model.add([.init(date: Day.parse("01.03.2020")!, payee: "Pfad", purpose: "", cents: -5, category: "Lebensmittel › Supermarkt"),
                           .init(date: Day.parse("01.03.2020")!, payee: "Pfad neu", purpose: "", cents: -6, category: "Lebensmittel › Hofladen")], to: accountID)
                let farm = model.fetch(SpendCategory.self).first { $0.name == "Hofladen" }
                check("importing a path uses or makes subcategories", model.fetch(SpendCategory.self).count == before + 1 && farm?.parentID == foodID)
                if let farm { model.deleteCategory(farm.uid) }
                model.delete(Set(bookings().filter { $0.payee.hasPrefix("Pfad") }.map(\.uid)), undo: nil)
                if var old = try? Archive(from: model.context) {
                    old.version = 2
                    for i in old.categories.indices { old.categories[i].name = tree.path(of: old.categories[i].uid); old.categories[i].parentID = nil }
                    let read = try? Archive.read(JSONEncoder().encode(old))
                    let found = read.map { CategoryTree($0.categories.map { .init(id: $0.uid, name: $0.name, parent: $0.parentID) }) }
                    check("long names from before become subcategories", found?.family(of: foodID) == family && read?.categories.contains { $0.name.contains("›") } == false)
                } else { check("long names from before become subcategories", false) }
            }

            // Encryption: what is on disk, lock, wrong and right password, new password.
            let counts = { @MainActor in [bookings().count, model.fetch(Loan.self).count, model.fetch(PlanPost.self).count,
                                          model.fetch(LoanExtra.self).count, model.fetch(SpendCategory.self).count, model.fetch(Recurring.self).count] }
            let full = counts()
            let raw = (try? Data(contentsOf: Store.url)) ?? Data()
            check("the file holds no readable text", !raw.isEmpty && ["Lindenhof", "Alltag", "accounts", "SQLite"].allSatisfy { raw.range(of: Data($0.utf8)) == nil })
            let mode = (try? FileManager.default.attributesOfItem(atPath: Store.url.path))?[.posixPermissions] as? Int
            check("only this user can read the file", mode == 0o600)
            model.lock()
            check("locking empties the app", model.phase == .locked && counts() == [0, 0, 0, 0, 0, 0])
            model.save()
            check("saving while locked keeps the file", (try? Data(contentsOf: Store.url))?.isEmpty == false)
            do { try await model.unlock(password: "falsches-passwort"); check("a wrong password is refused", false) }
            catch { check("a wrong password is refused", error as? VaultError == .wrongPassword && model.phase == .locked) }
            try? await model.unlock(password: TestRun.password)
            check("unlocking brings everything back", counts() == full)
            // A file from an earlier version is copied once, then written in the new format.
            @MainActor func copies() -> Int {
                ((try? FileManager.default.contentsOfDirectory(atPath: Store.url.deletingLastPathComponent().path)) ?? []).filter { $0.hasPrefix("Vor Aktualisierung") }.count
            }
            check("a current file makes no copy", copies() == 0)
            if let opened = try? Vault.open(Data(contentsOf: Store.url), password: TestRun.password), var old = try? Archive.read(opened.content) {
                model.lock()
                old.version = 1
                for i in old.categories.indices where !old.categories[i].isTransfer { old.categories[i].colorSlot = 0 }
                try? Store.write(opened.vault.seal(JSONEncoder().encode(old)))
                try? await model.unlock(password: TestRun.password)
                model.lock()
                try? await model.unlock(password: TestRun.password)
                check("an older file is copied once before the update", copies() == 1 && counts() == full)
                let now = model.fetch(SpendCategory.self), colors = CategoryTree(now)
                let slot = Dictionary(uniqueKeysWithValues: now.map { ($0.uid, $0.colorSlot) })
                let used = Set(bookings().filter { $0.cents < 0 }.compactMap(\.categoryID).map(colors.root)).filter { id in now.contains { $0.uid == id && !$0.isTransfer } }
                check("categories that were all blue get different colors", used.count > 3 && Set(used.map { slot[$0]! }).count == used.count)
                check("subcategories have the color of their main category", now.allSatisfy { $0.colorSlot == slot[colors.root(of: $0.uid)] })
            } else { check("an older file is copied once before the update", false) }
            if QuickUnlock.isSupported {
                try? await model.setPIN("204816")
                check("a PIN can be set", model.quick?.hasPIN == true)
                model.lock()
                do { try await model.unlock(pin: "204817"); check("a wrong PIN is refused", false) }
                catch { check("a wrong PIN is refused", error as? VaultError == .wrongPIN && Store.readQuick()?.triesLeft == 4) }
                try? await model.unlock(pin: "204816")
                check("the PIN unlocks and resets the tries", model.phase == .unlocked && counts() == full && model.quick?.triesLeft == 5)
                model.lock()
                for _ in 1...5 { try? await model.unlock(pin: "999990") }
                check("five wrong tries remove the PIN", model.quick?.hasPIN == false && Store.readQuick() == nil && model.phase == .locked)
                try? await model.unlock(password: TestRun.password)
                check("the password still works after that", model.phase == .unlocked && counts() == full)
                try? await model.setPIN("204816")
                if QuickUnlock.touchIsAvailable {
                    try? model.setTouch(true)
                    check("Touch ID can be turned on next to the PIN", model.quick?.hasTouch == true && model.quick?.hasPIN == true)
                }
            }
            let backup = (try? Data(contentsOf: Store.url)) ?? Data()
            try? await model.changePassword(old: TestRun.password, new: "ein-neues-passwort")
            check("a new password removes the PIN and keeps Touch ID", model.quick?.hasPIN == false && model.quick?.hasTouch == QuickUnlock.touchIsAvailable)
            model.lock()
            try? await model.unlock(password: TestRun.password)
            check("the old password no longer works", model.phase == .locked)
            try? await model.unlock(password: "ein-neues-passwort")
            check("the new password works", model.phase == .unlocked && counts() == full)
            if let some = bookings().first { model.delete([some.uid], undo: nil) }
            model.lock()
            model.phase = .restoring(backup)
            try? await model.restore(backup, password: TestRun.password)
            check("a restored backup drops Touch ID", model.quick == nil)
            check("a backup brings deleted data back", model.phase == .unlocked && counts() == full)
            if let loan = model.fetch(Loan.self).first(where: { $0.name == "Autokredit" }) {
                model.deleteLoan(loan.uid)
                check("deleting a loan removes its extra repayments", model.fetch(LoanExtra.self).isEmpty)
            }
            await categoryChecks(model)
            await loanChecks(model)
            await files(model)
            await bank(model)
            await payments(model)
            await statements(model)
            tileChecks(model)
            logoChecks(model)
            addAccountChecks(model)
            await payback(model)
            await postbox(model)
            await bankSite(model)
            await openBanking(model)
            groupChecks(model)
            clearChecks(model)
            ruleChecks(model)
            printChecks()
            widgetChecks(model)
            tagChecks(model)
            trailChecks(model)
            await budgetChecks(model)
            // Lock from the riskiest places: a selected booking with an open sheet.
            let sheets: [ActiveSheet] = [.booking, .transfers, .group(nil), .account(accountID)]
            for sheet in sheets {
                model.sidebar = .bookings
                model.selection = Set(bookings().first.map { [$0.uid] } ?? [])
                model.sheet = sheet
                try? await Task.sleep(for: .seconds(0.8))
                model.lock()
                try? await Task.sleep(for: .seconds(2.5))
                try? await model.unlock(password: TestRun.password)
            }
            check("locking with an open sheet is safe", model.phase == .unlocked && !bookings().isEmpty)
            // FinanzView: everything arrives once, and what the user changed here stays.
            if let backup = try? FinanzViewBackup(Data(SeedData.finanzView.utf8)) {
                let start = counts(), accountsBefore = model.fetch(Account.self).count
                try? model.take(backup, withDeleted: false)
                let ledger = Ledger(bookings(), model.fetch(SpendCategory.self))
                let taken = model.fetch(Account.self).filter { a in backup.accounts.contains { $0.id == a.uid } }.sorted { $0.createdAt < $1.createdAt }
                check("FinanzView accounts arrive without the deleted one", taken.map(\.name) == ["FV Giro", "FV Karte"])
                check("FinanzView balances match", taken.map { ledger.balance(of: $0) } == [103000, 2000])
                check("FinanzView card details arrive", taken.last.map { [$0.limitCents, $0.billingDay, $0.dueDay] == [150_000, 20, 3] && $0.payFrom == taken[0].uid } == true)
                check("FinanzView bookings, plan and loan arrive", bookings().count == start[0] + 4 && counts()[1] == start[1] + 1 && counts()[2] == start[2] + 1 && counts()[5] == start[5] + 1)
                let market = model.fetch(SpendCategory.self).filter { $0.name == "Lebensmittel" }
                check("a category with the same name is reused", market.count == 1 && model.fetch(SpendCategory.self).first { $0.name == "Bäcker" && $0.budgetCents == 3000 }?.parentID != nil && market[0].budgetCents == 30000 && market[0].keywords.hasSuffix("Frischmarkt"))
                check("a FinanzView transfer is no expense", bookings().filter { $0.purpose == "FV Ausgleich" }.allSatisfy { b in
                    model.fetch(SpendCategory.self).contains { $0.uid == b.categoryID && $0.isTransfer } })
                check("a copy from before is kept", (try? FileManager.default.contentsOfDirectory(atPath: Store.url.deletingLastPathComponent().path))?
                    .contains { $0.hasPrefix("Vor FinanzView-Übernahme") } == true)
                market.first?.budgetCents = 12345
                bookings().first { $0.purpose == "Einkauf FV" }?.payee = "Geändert"
                let once = counts()
                try? model.take(backup, withDeleted: false)
                check("taking FinanzView again adds nothing", counts() == once && model.fetch(Account.self).count == accountsBefore + 2)
                check("taking it again keeps changes", market.first?.budgetCents == 12345 && bookings().contains { $0.payee == "Geändert" })
                try? model.take(backup, withDeleted: true)
                check("the deleted account can be added later", model.fetch(Account.self).count == accountsBefore + 3 && counts()[0] == once[0] + 1)
                model.lock()
                try? await model.unlock(password: TestRun.password)
                check("FinanzView data is saved in the file", counts()[0] == once[0] + 1)
            } else { check("the FinanzView sample can be read", false) }
            await syncChecks(model, accountID)
            model.deleteAccount(accountID)
            check("deleting an account removes its bookings", !bookings().contains { $0.accountID == accountID })
            model.deleteEverything()
            check("delete all leaves nothing", bookings().isEmpty && model.fetch(Account.self).isEmpty)

            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    private static func categoryChecks(_ model: AppModel) async {
        func named(_ name: String) -> SpendCategory? { model.fetch(SpendCategory.self).first { $0.name == name } }
        let before = model.fetch(SpendCategory.self).count
        guard let food = named("Lebensmittel"), let home = named("Wohnen"), let deals = named("Verträge") else { check("the sample categories exist", false); return }
        let used = model.fetch(Booking.self).count { $0.categoryID == home.uid }

        // The sidebar only hides.
        let undo = UndoManager()
        model.place = .category(home.uid)
        model.setHidden([home.uid], true, undo: undo)
        check("removing from the sidebar deletes nothing", model.fetch(SpendCategory.self).count == before && named("Wohnen")?.isHidden == true
              && used > 0 && model.fetch(Booking.self).count { $0.categoryID == home.uid } == used)
        check("an open category closes when it is hidden", model.place == .page(.categories))
        undo.undo()
        check("undo shows it again", named("Wohnen")?.isHidden == false)
        if let shop = model.fetch(SpendCategory.self).first(where: { $0.parentID == food.uid })?.uid {
            model.setHidden([food.uid, shop], true)
            model.setHidden([shop], false)
            check("showing a subcategory shows its group", named("Lebensmittel")?.isHidden == false)
        }
        model.setHidden([home.uid], true)
        model.lock()
        try? await model.unlock(password: TestRun.password)
        check("hidden stays hidden after a restart", named("Wohnen")?.isHidden == true)
        model.setHidden([home.uid], false)

        // Sums are kept, but never stale.
        if let booking = model.fetch(Booking.self).first(where: { $0.categoryID == home.uid }), let account = model.fetch(Account.self).first(where: { $0.uid == booking.accountID }) {
            func fresh() -> Ledger { Ledger(model.fetch(Booking.self), model.fetch(SpendCategory.self)) }
            let first = model.ledger
            check("sums are kept while nothing changes", model.ledger === first)
            let old = booking.cents
            booking.cents -= 12_345
            check("a change shows at once, before saving", model.ledger !== first && model.ledger.balance(of: account) == fresh().balance(of: account)
                  && model.ledger.balance(of: account) == first.balance(of: account) - 12_345)
            booking.cents = old
            booking.categoryID = nil
            check("a category change moves the sums", model.ledger.looseCount == first.looseCount + 1)
            booking.categoryID = home.uid
            check("search finds new words", model.words.value[booking.uid]?.contains("Eichhörnchen") == false)
            booking.note = "Eichhörnchen"
            check("search finds new words after a change", model.words.value[booking.uid]?.contains("Eichhörnchen") == true)
            booking.note = ""
            let extra = Booking(ImportedBooking(date: .now.addingTimeInterval(-60), payee: "Neu", purpose: "", cents: -700), account: account.uid, category: nil)
            model.context.insert(extra)
            model.save()
            check("a new booking counts", model.ledger.balance(of: account) == first.balance(of: account) - 700)
            model.delete([extra.uid], undo: nil)
            check("a deleted booking no longer counts", model.ledger.balance(of: account) == first.balance(of: account) && model.ledger.bookings.count == first.bookings.count)
        }

        // The order in the sidebar.
        func roots() -> [String] { let all = model.fetch(SpendCategory.self); return CategoryTree(all).roots.compactMap { id in all.first { $0.uid == id }?.name } }
        let alphabetical = roots()
        if let first = named(alphabetical[0]), let a = named("Wohnen"), let b = named("Verträge") {
            let moving = UndoManager()
            moving.groupsByEvent = false
            moving.beginUndoGrouping()
            check("marked categories move together", model.moveCategories([a.uid, b.uid], to: .before(first.uid), undo: moving) && Array(roots().prefix(3)) == ["Verträge", "Wohnen", alphabetical[0]])
            moving.endUndoGrouping()
            moving.undo()
            check("undo brings the old order back", roots() == alphabetical)
            moving.redo()
            check("redo moves them again", roots().first == "Verträge")
            check("the same move again changes nothing", !model.moveCategories([a.uid, b.uid], to: .before(first.uid)))
            let order = roots()
            model.lock()
            try? await model.unlock(password: TestRun.password)
            check("the order stays after a restart", roots() == order)
            if let archive = try? Archive(from: model.context), var old = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(archive)) as? [String: Any] {
                old["version"] = 11
                old["categories"] = (old["categories"] as? [[String: Any]])?.map { $0.filter { $0.key != "rank" } }
                let read = (try? JSONSerialization.data(withJSONObject: old)).flatMap { try? Archive.read($0) }
                check("older files sort by name", read?.categories.allSatisfy { $0.rank == 0 } == true)
            }
            if let move = model.fetch(SpendCategory.self).first(where: \.isTransfer) {
                check("a transfer category cannot join a normal group", !model.moveCategories([move.uid], to: .into(food.uid)) && !model.moveCategories([home.uid], to: .into(move.uid)))
            }
            for category in model.fetch(SpendCategory.self) { category.rank = 0 }
            model.save()
        }

        // Groups.
        let group = model.saveGroup(nil, name: "Fixkosten", symbol: "folder", slot: 1, members: [home.uid, deals.uid, food.uid])
        check("a group takes its categories", named("Wohnen")?.parentID == group && named("Verträge")?.parentID == group)
        check("a group never goes below a group", named("Lebensmittel")?.parentID == nil)
        model.saveGroup(group, name: "Fixes", symbol: "folder", slot: 1, members: [home.uid])
        check("a category leaves its group", named("Verträge")?.parentID == nil && named("Fixes")?.uid == group && named("Wohnen")?.parentID == group)
        model.deleteCategory(group, withChildren: false)
        check("deleting only the group keeps its categories", named("Fixes") == nil && named("Wohnen") != nil && named("Wohnen")?.parentID == nil)
        let bookings = model.fetch(Booking.self).count
        let extra = SpendCategory(name: "Testkategorie", symbol: "tag", colorSlot: 0)
        model.context.insert(extra)
        let second = model.saveGroup(nil, name: "Testgruppe", symbol: "folder", slot: 0, members: [extra.uid])
        model.fetch(Booking.self).first { $0.categoryID == nil }?.categoryID = extra.uid
        model.deleteCategory(second, withChildren: true)
        check("a group can go with its categories", named("Testgruppe") == nil && named("Testkategorie") == nil)
        check("the bookings stay without a category", model.fetch(Booking.self).count == bookings && !model.fetch(Booking.self).contains { $0.categoryID == extra.uid })
    }

    private static func budgetChecks(_ model: AppModel) async {
        func ledger() -> Ledger { Ledger(model.fetch(Booking.self), model.fetch(SpendCategory.self)) }
        guard let account = model.fetch(Account.self).first else { return }
        let trip = SpendCategory(name: "Testurlaub", symbol: "airplane", colorSlot: 1, budgetCents: 200_000)
        trip.isTotalBudget = true
        let hotel = SpendCategory(name: "Testhotel", symbol: "airplane", colorSlot: 1)
        hotel.parentID = trip.uid
        [trip, hotel].forEach(model.context.insert)
        for (day, cents, category) in [("05.01.2025", -30_000, trip), ("06.03.2026", -15_000, hotel)] {
            model.context.insert(Booking(ImportedBooking(date: Day.parse(day)!, payee: "Reise", purpose: "", cents: cents), account: account.uid, category: category.uid))
        }
        model.save()
        check("a total budget counts everything paid so far", ledger().spentOfBudget(trip, month: [:]) == 45_000)
        trip.budgetStart = Day.parse("01.01.2026")!
        check("or only from a day on", ledger().spentOfBudget(trip, month: [:]) == 15_000)
        model.lock()
        try? await model.unlock(password: TestRun.password)
        let read = model.fetch(SpendCategory.self).first { $0.name == "Testurlaub" }
        // Locking saves, so the date set last is in the file too.
        check("a total budget is saved", read?.isTotalBudget == true && read?.budgetCents == 200_000 && read?.budgetStart == Day.parse("01.01.2026")!)
        if let read {
            read.isTotalBudget = false
            check("a monthly budget still counts the month", ledger().spentOfBudget(read, month: [read.uid: 77]) == 77)
            model.delete(Set(model.fetch(Booking.self).filter { $0.payee == "Reise" }.map(\.uid)), undo: nil)
            model.deleteCategory(read.uid, withChildren: true)
        }
    }

    private static func loanChecks(_ model: AppModel) async {
        let count = model.fetch(Loan.self).count
        model.openLoan(nil)
        check("a new loan opens inside the window", model.place == .page(.loans) && model.sheet == nil && model.loanDraft?.isDirty == false)
        model.loanDraft?.fields.name = "Testkredit"
        model.loanDraft?.fields.principal = "1.200,00"
        check("an unfinished loan cannot be saved", model.loanDraft?.isValid == false)
        model.saveLoan()
        check("and nothing was saved", model.fetch(Loan.self).count == count)
        model.loanDraft?.fields.installment = "100"
        model.saveLoan()
        guard let loan = model.fetch(Loan.self).first(where: { $0.name == "Testkredit" }) else { check("a loan is saved", false); return }
        check("a loan is saved", loan.principalCents == 120_000 && loan.installmentCents == 10_000 && model.loanDraft?.id == loan.uid && model.loanDraft?.isDirty == false)
        model.loanDraft?.fields.installment = "200"
        check("typing changes nothing before saving", loan.installmentCents == 10_000)
        model.place = .page(.overview)
        try? await Task.sleep(for: .seconds(0.3))
        model.openLoan(nil)
        check("unsaved changes are kept", model.loanDraft?.id == loan.uid && model.loanDraft?.fields.installment == "200" && model.message != nil)
        model.message = nil
        model.saveLoan()
        check("the change is saved", loan.installmentCents == 20_000)
        // The window has to see the loans page before it is left.
        try? await Task.sleep(for: .seconds(0.3))
        model.place = .page(.overview)
        try? await Task.sleep(for: .seconds(0.3))
        check("a saved loan closes with its page", model.loanDraft == nil)
        // Bookings tick the installments.
        let account = Account(name: "Kreditkonto", bank: "", kind: .giro, openingCents: 0)
        model.context.insert(account)
        let first = Day.parse("01.02.2024")!, debts = SpendCategory(name: "Kredittest", symbol: "tag", colorSlot: 0)
        model.context.insert(debts)
        (loan.first, loan.lender) = (first, "Radhaus")
        model.add([.init(date: Day.parse("02.02.2024")!, payee: "Radhaus", purpose: "Rate 1", cents: -20_000), .init(date: Day.parse("04.04.2024")!, payee: "Radhaus", purpose: "Rate 3", cents: -20_000),
                   .init(date: Day.parse("20.05.2024")!, payee: "Jemand", purpose: "", cents: -7_700)], to: account.uid)
        let schedule = loan.terms([]).schedule() ?? []
        func state(_ n: Int) -> LoanPayments.State? { model.loanStates(loan, schedule)[n] }
        func isPaid(_ n: Int) -> Bool { if case .paid = state(n) { true } else { false } }
        check("bookings tick installments, a missing one stays open", isPaid(1) && state(2) == .open && isPaid(3) && state(4) == .open)
        let odd = model.fetch(Booking.self).first { $0.accountID == account.uid && $0.cents == -7_700 }
        if let odd { model.mark(loan, schedule[3].date, .booking(odd.uid)) }
        let second = Loan(name: "Zweitkredit", lender: "", principalCents: 60_000, yearlyRate: 0, installmentCents: 20_000, first: first)
        model.context.insert(second)
        if let odd {
            model.mark(second, first, .booking(odd.uid))
            check("a booking belongs to one loan only", !isPaid(4) && second.payMarks.bookings == [odd.uid])
            model.mark(loan, schedule[3].date, .booking(odd.uid))
            check("and can be given back", isPaid(4) && second.marks.isEmpty)
        }
        model.context.delete(second)
        model.mark(loan, schedule[1].date, .paid)
        check("a booking can be chosen, an installment ticked by hand", isPaid(4) && state(2) == .ticked)
        let month = PlanMonth(month: Day.parse("01.05.2024")!, posts: [], loans: [loan], extras: [], bookings: [], ledger: model.ledger, loanStates: model.allLoanStates([loan], []))
        check("the month plan knows the booking", month.expenses.first?.items.first?.booking == odd?.uid && odd != nil)
        let stored = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }?.loans.first { $0.uid == loan.uid }
        check("what was ticked is saved", stored?.marks == loan.marks && !loan.marks.isEmpty && stored?.usesBookings == true)
        model.mark(loan, schedule[1].date, nil)
        loan.categoryID = debts.uid
        check("a category narrows the search", state(1) == .assumed && isPaid(4))
        model.fetch(Booking.self).first { $0.accountID == account.uid && $0.purpose == "Rate 1" }?.categoryID = debts.uid
        model.save()
        check("and finds its bookings", isPaid(1))
        model.deleteCategory(debts.uid)
        check("without its category a loan takes all bookings again", loan.categoryID == nil && isPaid(1) && isPaid(3))
        loan.usesBookings = false
        check("switched off, the day decides", state(1) == .assumed && state(3) == .assumed)
        model.deleteAccount(account.uid)
        model.openLoan(loan.uid)
        model.deleteLoan(loan.uid)
        check("a deleted loan closes", model.loanDraft == nil && model.fetch(Loan.self).count == count)
        await smallLoanChecks(model)
        contractChecks(model)
        check("the tour moves softly from start to end", TourScene.progress(0, 1, 2) == 0 && TourScene.progress(2, 1, 2) == 0.5 && TourScene.progress(9, 1, 2) == 1 && TourPage.allCases.allSatisfy { TourScene.still($0) < TourScene.length - 0.4 })
        check("every page of the tour says something", TourPage.allCases.allSatisfy { !$0.title.isEmpty && !$0.text.isEmpty } && Set(TourPage.allCases.map(\.title)).count == TourPage.allCases.count)
        check("the sidebar counts entries", model.entries(on: .loans) == model.fetch(Loan.self).count && model.entries(on: .bookings) == model.fetch(Booking.self).count && model.entries(on: .rules) == model.fetch(Rule.self).count && model.entries(on: .overview) == nil)
        let extra = Loan(name: "Zähler", lender: "", principalCents: 100, yearlyRate: 0, installmentCents: 100, first: .now), loansBefore = model.entries(on: .loans) ?? 0
        model.context.insert(extra); model.save()
        check("a new entry counts at once", model.entries(on: .loans) == loansBefore + 1)
        model.deleteLoan(extra.uid)
        check("a deleted one no longer", model.entries(on: .loans) == loansBefore)
        check("tests stay out of the menu bar", !MenuBar.isOn)
        let place = model.place
        check("the window is found", MenuBar.window?.isVisible == true)
        MenuBar.window?.close()
        try? await Task.sleep(for: .seconds(0.8))
        check("a closed window leaves the app running and unlocked", MenuBar.window?.isVisible != true && model.phase == .unlocked)
        MenuBar.shared.showWindow()
        try? await Task.sleep(for: .seconds(1.2))
        check("the menu bar opens it again", MenuBar.window?.isVisible == true && model.place == place, "\(NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") \($0.isVisible)" }) \(model.place == place)")
        model.offerTour()
        check("tests are not interrupted by the tour", model.sheet == nil)
    }

    /// Another device is played by changing the shared file directly.
    private static func syncChecks(_ model: AppModel, _ account: UUID) async {
        guard let url = SyncFile.testURL, let vault = model.vault else { check("the sync test has a file", false); return }
        func other(_ vault: Vault, _ change: (inout Archive) -> Void) throws {
            guard let content = try vault.openSibling(Data(contentsOf: url)) else { throw VaultError.wrongPassword }
            var archive = try Archive.read(content)
            change(&archive)
            try vault.seal(JSONEncoder().encode(archive)).write(to: url, options: .atomic)
        }
        func shared(_ vault: Vault) -> Archive? { (try? vault.openSibling(Data(contentsOf: url))).flatMap { $0 }.flatMap { try? Archive.read($0) } }
        func isDone() -> Bool { if case .done = model.syncState { true } else { false } }
        do {
            await model.connect(to: url)
            let count = model.fetch(Booking.self).count
            check("sync writes the file", isDone() && shared(vault)?.bookings.count == count, "\(model.syncState)")
            check("the file is encrypted", (try? Data(contentsOf: url)).map { $0.range(of: Data("Supermarkt".utf8)) == nil } == true)
            let written = try Data(contentsOf: url)
            await model.sync()
            check("nothing new writes nothing", try Data(contentsOf: url) == written)

            // Both sides change something.
            let mine = model.fetch(Booking.self).sorted { $0.date < $1.date }
            let a = mine[0].uid, b = mine[1].uid, c = mine[2].uid
            mine[0].note = "vom Mac"
            model.save()
            try other(vault) { archive in
                for i in archive.bookings.indices where archive.bookings[i].uid == a { archive.bookings[i].isDone = true }
                for i in archive.bookings.indices where archive.bookings[i].uid == b { archive.bookings[i].tags = "Handy" }
                archive.bookings.removeAll { $0.uid == c }
                archive.accounts.append(.init(uid: UUID(), name: "Vom iPhone", bank: "", kind: "cash", openingCents: 5, createdAt: .now, provider: nil, limitCents: nil, billingDay: nil, dueDay: nil, payFrom: nil, iban: nil))
            }
            model.place = .account(account)
            // The page clears the selection when it opens.
            try await Task.sleep(for: .seconds(0.3))
            model.selection = [a]
            await model.sync()
            let now = Dictionary(uniqueKeysWithValues: model.fetch(Booking.self).map { ($0.uid, $0) })
            check("changes of both sides stay", now[a]?.note == "vom Mac" && now[a]?.isDone == true && now[b]?.tags == "Handy", "\(model.syncState)")
            check("a deletion elsewhere arrives", now[c] == nil && now.count == count - 1)
            check("a new account arrives", model.fetch(Account.self).contains { $0.name == "Vom iPhone" })
            check("the page and selection stay", model.place == .account(account) && model.selection == [a])
            check("the other side gets the change", shared(vault)?.bookings.first { $0.uid == a }?.note == "vom Mac")

            // An older version writes the file without pending transactions, which it does not know.
            model.replacePending(of: account, with: [.init(date: .now, payee: "Vorgemerkt", purpose: "", cents: -700)])
            model.save()
            await model.sync()
            check("pending transactions reach other devices", shared(vault)?.pending?.count == 1)
            try other(vault) { archive in
                archive.pending = nil
                for i in archive.bookings.indices where archive.bookings[i].uid == b { archive.bookings[i].note = "alte Version" }
            }
            await model.sync()
            check("an older version does not delete them", model.fetch(Pending.self).count == 1 && model.fetch(Booking.self).first { $0.uid == b }?.note == "alte Version" && shared(vault)?.pending?.count == 1)
            try other(vault) { $0.pending = [] }
            await model.sync()
            check("a newer one can", model.fetch(Pending.self).isEmpty)

            // Nothing is pulled away under an open form.
            try other(vault) { $0.accounts.removeAll { $0.name == "Vom iPhone" } }
            model.sheet = .booking
            await model.sync()
            check("an open form waits", model.fetch(Account.self).contains { $0.name == "Vom iPhone" } && model.syncState == .waiting)
            model.sheet = nil
            await model.sync()
            check("and then the change arrives", !model.fetch(Account.self).contains { $0.name == "Vom iPhone" })

            // The last change is handed over when locking.
            model.fetch(Booking.self).first { $0.uid == a }?.note = "kurz vor dem Sperren"
            model.lock()
            check("locking hands over the last change", shared(vault)?.bookings.first { $0.uid == a }?.note == "kurz vor dem Sperren")
            try await model.unlock(password: TestRun.password)
            check("the change is in the database too", model.fetch(Booking.self).first { $0.uid == a }?.note == "kurz vor dem Sperren")

            await accessChecks(model, url.deletingLastPathComponent().appending(path: AccessShare.fileName))

            // The password changes here, then on another device.
            try await model.changePassword(old: TestRun.password, new: "ein-anderes-passwort")
            await model.sync()
            check("a new password reaches the file", isDone() && model.vault.flatMap(shared)?.bookings.count == count - 1, "\(model.syncState)")
            let content = try JSONEncoder().encode(Archive(from: model.context))
            let theirs = try await Task.detached { try Vault(newPassword: TestRun.password) }.value
            try theirs.seal(content).write(to: url, options: .atomic)
            model.fetch(Booking.self).first { $0.uid == b }?.note = "bleibt"
            await model.sync()
            check("a password from elsewhere is asked for", model.syncState == .needsPassword)
            check("the wrong one changes nothing", await { do { try await model.adopt(password: "ganz-falsches-wort"); return false } catch { return true } }())
            try await model.adopt(password: TestRun.password)
            check("the right one joins again", isDone() && shared(theirs)?.bookings.first { $0.uid == b }?.note == "bleibt", "\(model.syncState)")
            model.lock()
            try await model.unlock(password: TestRun.password)
            check("the database has the new password", model.phase == .unlocked && model.fetch(Booking.self).count == count - 1)
            await model.sync()
            await model.finishAccess()
            let access = try? AccessFile.open(Data(contentsOf: url.deletingLastPathComponent().appending(path: AccessShare.fileName)), with: theirs)
            check("the bank access follows the new password", access?.share?.bank?.user == "erika.geheim" && BankSafe.access?.login.user == "erika.geheim", AccessBook.shared.problem ?? "")
            await model.stopSharing(AccessShare.self, everywhere: false)
            (BankSafe.access, BankSafe.pin, OpenBankingAccess.saved) = (nil, nil, nil)

            // A device that was connected to a backup takes over the shared file.
            let backup = url.deletingLastPathComponent().appending(path: "FinanzVault 23.12.2026.fvault")
            try Data(contentsOf: url).write(to: backup)
            check("a backup next to the file is never taken for it", SyncFile.file(in: url.deletingLastPathComponent()) == url
                  && SyncFile.file(in: url.deletingLastPathComponent().deletingLastPathComponent()).lastPathComponent == SyncFile.name)
            await model.sync()
            model.disconnect()
            let old = model.fetch(Booking.self).sorted { $0.date < $1.date }, gone = old[3].uid
            old[0].note = "alter Stand"
            model.save()
            let rule = UUID()
            try other(theirs) { archive in
                archive.bookings.removeAll { $0.uid == gone }
                archive.rules = (archive.rules ?? []) + [.init(uid: rule, rank: 99, isActive: true, categoryID: nil, needsAll: true, conditions: "", name: "Vom Mac")]
            }
            try model.prepareTakeover()
            try SyncPlace.remember(url)
            model.syncState = .waiting
            await model.sync()
            let taken = model.fetch(Booking.self)
            check("taking over brings everything from the other side", isDone() && model.fetch(Rule.self).contains { $0.uid == rule } && !taken.contains { $0.uid == gone }
                  && taken.count == shared(theirs)?.bookings.count && !taken.contains { $0.note == "alter Stand" }, "\(model.syncState)")
            check("and leaves the shared file as it is", shared(theirs)?.rules?.contains { $0.uid == rule } == true && shared(theirs)?.bookings.contains { $0.note == "alter Stand" } == false)
            check("the old state is kept as a copy", (try FileManager.default.contentsOfDirectory(atPath: Store.url.deletingLastPathComponent().path)).contains { $0.hasPrefix("Vor Abgleich") })

            try Data("kaputt".utf8).write(to: url)
            let kept = model.fetch(Booking.self).count
            await model.sync()
            let failed = if case .failed = model.syncState { true } else { false }
            check("a damaged file changes nothing", failed && model.fetch(Booking.self).count == kept && (try? Data(contentsOf: url)) == Data("kaputt".utf8))
            model.disconnect()
            check("switching off keeps the data", model.syncState == .off && !SyncPlace.isOn && model.fetch(Booking.self).count == kept)
        } catch { check("the sync test runs through", false, error.localizedDescription) }
    }

    /// Two devices share the bank access. The other one is played by emptying the keychain of the test.
    private static func accessChecks(_ model: AppModel, _ file: URL) async {
        guard let vault = model.vault, let own = model.fetch(Account.self).first?.uid else { return check("the access test can start", false) }
        func round() async { await model.sync(); await model.finishAccess() }
        func shared() -> AccessFile? { (try? Data(contentsOf: file)).flatMap { try? AccessFile.open($0, with: vault) } }
        /// The keychain of a device and what it last had in common.
        typealias Device = (access: BankAccess?, pin: String?, psd2: OpenBankingAccess?, base: AccessShare?)
        func swap(_ device: Device) -> Device {
            let old: Device = (BankSafe.access, BankSafe.pin, OpenBankingAccess.saved, BankSafe.item("accessbase"))
            (BankSafe.access, BankSafe.pin, OpenBankingAccess.saved) = (device.access, device.pin, device.psd2)
            if let base = device.base { _ = BankSafe.keep("accessbase", base) } else { BankSafe.drop("accessbase") }
            return old
        }
        var access = BankAccess()
        (access.login.product, access.login.address, access.login.bankCode, access.login.user, access.login.system) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika.geheim", "system-mac")
        (access.links, access.keepsPIN) = ([PracticeBank.iban: .init(account: own, fetched: .now, name: "Giro")], true)
        var psd2 = OpenBankingAccess()
        (psd2.app, psd2.pem) = (UUID().uuidString, "geheimer-schluessel")
        psd2.connections = [.init(id: "s1", bank: "Übungsbank", country: "DE", until: .now.addingTimeInterval(86_400), links: [.init(account: .init(uid: "u", iban: "", name: "Konto"), target: own, fetched: .now)])]
        (BankSafe.access, BankSafe.pin, OpenBankingAccess.saved) = (access, "98765", psd2)

        await round()
        check("without the switch no access leaves", !FileManager.default.fileExists(atPath: file.path))
        await model.share(AccessShare.self)
        let raw = (try? Data(contentsOf: file)) ?? Data(), plain = (try? vault.openSibling(raw)).flatMap { $0 } ?? Data()
        check("the access is shared", shared()?.share?.bank?.user == "erika.geheim" && shared()?.share?.key?.pem == "geheimer-schluessel", AccessBook.shared.problem ?? "")
        check("sealed", !raw.isEmpty && !["erika.geheim", "geheimer-schluessel", "bank.example"].contains { raw.range(of: Data($0.utf8)) != nil })
        check("never with the PIN or what the bank knows the device by", !plain.isEmpty && !["98765", "system-mac"].contains { plain.range(of: Data($0.utf8)) != nil })
        await round()
        check("nothing new writes no access", (try? Data(contentsOf: file)) == raw)

        // Paperless has its own switch and file.
        let paperFile = file.deletingLastPathComponent().appending(path: PaperlessShare.fileName)
        var paper = Paperless()
        (paper.address, paper.token, paper.type, paper.isAutomatic) = ("http://192.168.1.20:8000", "geheimer-token", 4, true)
        PaperlessSafe.access = paper
        await round()
        check("Paperless is not shared with the banks", !FileManager.default.fileExists(atPath: paperFile.path) && !AccessBook.paperless.isOn)
        await model.share(PaperlessShare.self)
        check("its own switch shares it, sealed", ((try? Data(contentsOf: paperFile)).map { $0.range(of: Data("geheimer-token".utf8)) == nil }) == true && AccessBook.paperless.problem == nil && (try? Data(contentsOf: file)) == raw)
        AccessBook.paperless.end()
        PaperlessSafe.access = nil
        await round()
        check("another device is told about Paperless", AccessBook.paperless.isOffered && PaperlessSafe.access == nil)
        await model.share(PaperlessShare.self)
        check("and takes it, but sends nothing by itself", PaperlessSafe.access?.token == "geheimer-token" && PaperlessSafe.access?.type == 4 && PaperlessSafe.access?.isAutomatic == false, AccessBook.paperless.problem ?? "")
        PaperlessSafe.access?.tag = 7
        await round()
        let sharedPaper = (try? Data(contentsOf: paperFile)).flatMap { try? ShareFile<PaperlessShare>.open($0, with: vault) }
        check("a changed choice is shared", sharedPaper?.share?.tag == 7)
        await model.stopSharing(PaperlessShare.self, everywhere: true)
        check("switching it off leaves the banks on", AccessBook.shared.isOn && !AccessBook.paperless.isOn && PaperlessSafe.access?.tag == 7)
        PaperlessSafe.access = nil

        // The iPhone.
        AccessBook.shared.end()
        let mac = swap((nil, nil, nil, nil))
        await round()
        check("the other device is told", AccessBook.shared.isOffered)
        check("but takes nothing by itself", BankSafe.access == nil && OpenBankingAccess.saved == nil)
        await model.share(AccessShare.self)
        check("then the offer is gone", !AccessBook.shared.isOffered)
        check("it takes the access over", BankSafe.access?.login.isComplete == true && BankSafe.access?.links[PracticeBank.iban]?.account == own && OpenBankingAccess.saved?.connections.first?.links.first?.target == own, AccessBook.shared.problem ?? "")
        check("with an own start and without a PIN", BankSafe.pin == nil && BankSafe.access?.keepsPIN == false && BankSafe.access?.login.system == nil && BankSafe.access?.links[PracticeBank.iban]?.fetched == nil)
        check("taking over writes nothing", (try? Data(contentsOf: file)) == raw)
        BankSafe.access?.links["neu"] = .init(account: nil)
        OpenBankingAccess.saved?.connections[0].id = "s2"
        await round()

        // Back on the Mac, with a window open first.
        var phone = swap(mac)
        model.sheet = .about
        await round()
        check("an open window keeps its access", BankSafe.access == access)
        model.sheet = nil
        await round()
        check("changes come back", BankSafe.access?.links.count == 2 && OpenBankingAccess.saved?.connections.first?.id == "s2", AccessBook.shared.problem ?? "")
        check("and leave PIN and start of this device", BankSafe.pin == "98765" && BankSafe.access?.login.system == "system-mac" && BankSafe.access?.links[PracticeBank.iban]?.fetched != nil && BankSafe.access?.keepsPIN == true)

        // Removing one of the two reaches the other device, the rest stays.
        OpenBankingAccess.saved = nil
        await round()
        let mac2 = swap(phone)
        await round()
        check("a removed access goes everywhere", OpenBankingAccess.saved == nil && BankSafe.access?.login.isComplete == true)

        // Switched off everywhere.
        await model.stopSharing(AccessShare.self, everywhere: true)
        check("switching off everywhere empties the file", shared().map { $0.share == nil } == true && !AccessBook.shared.isOn && BankSafe.access?.login.isComplete == true)
        phone = swap(mac2)
        AccessBook.shared.resume()
        await round()
        check("the others stop and keep theirs", !AccessBook.shared.isOn && BankSafe.access?.login.user == "erika.geheim" && BankSafe.pin == "98765")
        try? Data("kaputt".utf8).write(to: file)
        await model.share(AccessShare.self)
        check("a damaged file changes no access", AccessBook.shared.problem != nil && BankSafe.access?.login.user == "erika.geheim" && (try? Data(contentsOf: file)) == Data("kaputt".utf8))
        await model.stopSharing(AccessShare.self, everywhere: true)
        await model.share(AccessShare.self)
        check("switching on again shares again", shared()?.share?.bank?.user == "erika.geheim" && AccessBook.shared.problem == nil, AccessBook.shared.problem ?? "")
    }

    private static func trailChecks(_ model: AppModel) {
        let before = model.place, gone = Account(name: "Weg", bank: "", kind: .giro, openingCents: 0)
        model.context.insert(gone)
        model.place = .page(.rules); model.place = .page(.loans); model.place = .account(gone.uid); model.place = .page(.plan)
        model.context.delete(gone)
        model.goBack()
        check("back leads to the page before, not to a deleted account", model.place == .page(.loans))
        model.goBack()
        check("and further back", model.place == .page(.rules))
        model.goForward()
        check("forward leads to where back came from", model.place == .page(.loans))
        model.goBack()
        model.place = .page(.plan)
        check("a new page ends the way forward", model.ahead.isEmpty)
        do {
            let first = Account(name: "Eins", bank: "", kind: .giro, openingCents: 0), second = Account(name: "Zwei", bank: "", kind: .giro, openingCents: 0), saved = BankSafe.access
            model.context.insert(first); model.context.insert(second)
            var access = BankAccess()
            access.links = [PracticeBank.iban: .init(account: first.uid), PracticeBank.savings: .init(account: second.uid)]
            BankSafe.access = access
            let run = PaymentRun(model: model)
            check("a payment starts from the account that is open", run.source([first, second], open: second.uid) == PracticeBank.savings && run.source([first, second], open: nil) == PracticeBank.iban && run.source([first, second], open: UUID()) == PracticeBank.iban)
            BankSafe.access = saved
            model.context.delete(first); model.context.delete(second)
        }
        do {
            let before = (model.showInspector, model.detailsWait)
            (model.showInspector, model.detailsWait) = (true, false)
            model.fitDetails(900)
            let isClosed = !model.showInspector
            model.fitDetails(1_300)
            check("the details give way in a narrow window and come back", isClosed && model.showInspector)
            model.showInspector = false
            model.fitDetails(900); model.fitDetails(1_300)
            check("closed by the person they stay closed", !model.showInspector)
            (model.showInspector, model.detailsWait) = before
        }
        // What the toolbar offers must fit the page.
        let card = Account(name: "Karte", bank: "", kind: .card, openingCents: 0), club = Account(name: "Punkte", bank: "", kind: .payback, openingCents: 0), own = Account(name: "Giro", bank: "", kind: .giro, openingCents: 0)
        for account in [card, club, own] { model.context.insert(account) }
        model.place = .account(card.uid)
        check("no money goes out of a card, but its bookings can be printed", !model.canPayHere && model.canPrint)
        model.place = .account(club.uid)
        check("points can be neither paid nor printed", !model.canPayHere && !model.canPrint)
        model.place = .account(own.uid)
        check("a giro account can pay", model.canPayHere && MenuState.shared.prints)
        model.place = .page(.rules)
        check("a page without bookings prints none", !model.canPrint && !MenuState.shared.prints)
        for account in [card, club, own] { model.context.delete(account) }
        model.place = before
    }

    /// Tags on several bookings at once.
    private static func tagChecks(_ model: AppModel) {
        let some = model.fetch(Booking.self).prefix(2), ids = Set(some.map(\.uid)), old = some.map(\.tags), undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        do {
            let own = UndoManager(), some = Set(model.fetch(Booking.self).prefix(3).map(\.uid)), old = model.fetch(Booking.self).map(\.tags).sorted()
            own.groupsByEvent = false
            @MainActor func step(_ work: () -> Void) { own.beginUndoGrouping(); work(); own.endUndoGrouping() }
            step { model.setTag("Reise, Prüfung", true, for: some, undo: own) }
            check("tags are listed with their bookings", model.tagLines.value.first { $0.name == "Reise" }?.count == some.count)
            step { model.renameTag("reise", to: "#Urlaub Nord", undo: own) }
            check("a tag gets a new name everywhere", !model.tagLines.value.contains { $0.name == "Reise" } && model.tagLines.value.first { $0.name == "Urlaub Nord" }?.count == some.count)
            step { model.renameTag("Urlaub Nord", to: "prüfung", undo: own) }
            check("the name of another tag joins both", model.tagLines.value.filter { $0.name.lowercased() == "prüfung" }.map(\.count) == [some.count] && !model.tagLines.value.contains { $0.name == "Urlaub Nord" })
            step { model.deleteTag("Prüfung", undo: own) }
            check("a deleted tag leaves the bookings", !model.tagLines.value.contains { $0.name.lowercased() == "prüfung" } && model.fetch(Booking.self).map(\.tags).sorted() == old)
            own.undo()
            check("and undo brings it back", model.tagLines.value.first { $0.name.lowercased() == "prüfung" }?.count == some.count)
            model.deleteTag("Prüfung", undo: nil)
        }
        model.setTag("#Testtag, Zweiter", true, for: ids, undo: undo)
        undo.endUndoGrouping()
        check("a tag goes on several bookings", ids.count == 2 && some.allSatisfy { Tags.has("testtag", in: $0.tags) && Tags.has("Zweiter", in: $0.tags) } && model.tags.value.contains("Testtag"))
        undo.undo()
        check("and undo takes it away", some.map(\.tags) == old)
    }

    /// The numbers for the widgets, only while they are allowed.
    private static func widgetChecks(_ model: AppModel) {
        defer { UserDefaults.standard.removeObject(forKey: WidgetFeed.key) }
        model.setWidgets(false)
        model.updateWidgets()
        check("widgets get nothing by default", WidgetFeed.url.map { !FileManager.default.fileExists(atPath: $0.path) } == true && WidgetFeed.url != WidgetStore.url)
        model.setWidgets(true)
        let read = WidgetStore.read(WidgetFeed.url), ledger = Ledger(model.fetch(Booking.self), model.fetch(SpendCategory.self))
        check("widgets get the balances", read?.total == model.fetch(Account.self).reduce(0) { $0 + ledger.balance(of: $1) } && read?.accounts.count == model.fetch(Account.self).count && read?.bookings.count == 10)
        check("the month plan is part of it", read?.planFree != nil)
        // Loans and budgets, one by one.
        let old = WidgetFeed.hidden
        WidgetFeed.hidden = []
        defer { WidgetFeed.hidden = old }
        let loan = Loan(name: "Widgetkredit", lender: "", principalCents: 120_000, yearlyRate: 0, installmentCents: 10_000, first: Day.calendar.date(byAdding: .month, value: 2, to: .now)!)
        let food = SpendCategory(name: "Widgetbudget", symbol: "tag", colorSlot: 0, budgetCents: 5_000)
        model.context.insert(loan); model.context.insert(food)
        model.updateWidgets()
        let all = WidgetStore.read(WidgetFeed.url)
        check("widgets get loans and budgets", all?.loans?.first { $0.name == "Widgetkredit" }.map { $0.cents == 120_000 && $0.whole == 120_000 && $0.end != nil } == true
              && all?.budgets?.first { $0.name == "Widgetbudget" }.map { $0.cents == 0 && $0.whole == 5_000 } == true)
        model.setWidget(loan.uid, shown: false); model.setWidget(food.uid, shown: false)
        let fewer = WidgetStore.read(WidgetFeed.url)
        check("one that is not chosen leaves the file", fewer?.loans?.count == (all?.loans?.count ?? 0) - 1 && fewer?.budgets?.count == (all?.budgets?.count ?? 0) - 1
              && !(fewer?.loans ?? []).contains { $0.name == "Widgetkredit" })
        model.setWidget(loan.uid, shown: true)
        check("and comes back", WidgetStore.read(WidgetFeed.url)?.loans == all?.loans)
        model.context.delete(loan); model.context.delete(food)

        model.setWidgets(false)
        check("switching widgets off deletes the numbers", WidgetStore.read(WidgetFeed.url) == nil)
    }

    /// Bookings on paper.
    private static func printChecks() {
        let first = Day.parse("01.01.2026")!
        let rows = (0..<100).map { i in
            BookingPrint.Row(date: Day.calendar.date(byAdding: .day, value: i, to: first)!, name: "Laden \(i)", purpose: "Zweck Übung", category: "Test", account: "Alltag", cents: i == 0 ? 50_000 : -101)
        }
        let print = BookingPrint(title: "Umsätze: Prüfung", note: "Gefiltert: Test", rows: rows)
        let pages = print.pages, document = PDFDocument(data: print.pdf()), text = (document?.string ?? "").replacing("\u{A0}", with: " ")
        let lonely = pages.contains { if case .month = $0.last { true } else { false } }
        check("printing splits into pages", pages.count == 6 && pages.joined().count == 105 && document?.pageCount == pages.count && !lonely, "\(pages.count)")
        check("every booking is on paper", (0..<100).allSatisfy { text.contains("Laden \($0)") } && text.contains("Seite 1 von \(pages.count)"))
        check("the paper has the sum", text.contains("Summe aus 100 Umsätzen") && text.contains(Money.format(50_000 - 99 * 101).replacing("\u{A0}", with: " ")))
        check("an empty list prints one page", BookingPrint(title: "", note: "", rows: []).pages.count == 1)
    }

    /// Rules with conditions, before the keywords.
    private static func ruleChecks(_ model: AppModel) {
        guard let account = model.fetch(Account.self).first?.uid else { check("there is an account for rules", false); return }
        let a = SpendCategory(name: "Regel A", symbol: "tag", colorSlot: 0, keywords: "regelladen"), b = SpendCategory(name: "Regel B", symbol: "tag", colorSlot: 1)
        model.context.insert(a)
        model.context.insert(b)
        model.save()
        let day = Day.parse("05.03.2019")!
        @MainActor func mine() -> [Booking] { model.fetch(Booking.self).filter { $0.payee.hasPrefix("Regelladen") }.sorted { $0.cents > $1.cents } }
        model.add([.init(date: day, payee: "Regelladen Nord", purpose: "", cents: -1_001)], to: account)
        check("without rules the keyword decides", mine().first?.categoryID == a.uid)
        let big: [BookingRule.Condition] = [.init(field: .name, text: "regelladen"), .init(field: .amount, test: .above, low: 5_000)]
        check("a new rule leaves sorted bookings alone", model.saveRule(nil, category: b.uid, needsAll: true, conditions: big, sorting: true) == 0 && mine().first?.categoryID == a.uid)
        model.add([.init(date: day, payee: "Regelladen Nord", purpose: "", cents: -2_002), .init(date: day, payee: "Regelladen Nord", purpose: "", cents: -9_009)], to: account)
        check("a rule wins over a keyword", mine().map(\.categoryID) == [a.uid, a.uid, b.uid])
        model.saveRule(nil, category: a.uid, needsAll: true, conditions: [big[0]], sorting: false)
        model.moveRule(model.sortedRules[1].uid, by: -1)
        let undo = UndoManager()
        check("the first rule decides", model.sortedRules.first?.categoryID == a.uid && model.applyRules(everything: true, undo: undo) == 1 && mine().allSatisfy { $0.categoryID == a.uid })
        undo.undo()
        check("applying to all can be undone", mine().last?.categoryID == b.uid)
        model.setActive(model.sortedRules[0], false)
        check("a rule that is off does nothing", model.applyRules(everything: true) == 0)
        mine().forEach { $0.categoryID = nil }
        check("saving a rule can sort bookings without a category", model.saveRule(model.sortedRules[1].uid, name: "Große Einkäufe", category: b.uid, needsAll: true, conditions: big, sorting: true) == 1 && mine().map(\.categoryID) == [nil, nil, b.uid])
        let copy = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }
        check("rules are saved", copy?.rules?.count == 2 && copy?.rules?.contains { $0.isActive == false } == true && copy?.rules?.contains { BookingRule.read($0.conditions) == big } == true)
        check("rule names are saved", copy?.rules?.map(\.name).contains("Große Einkäufe") == true)
        if let id = model.sortedRules.first(where: { !$0.name.isEmpty })?.uid, let twin = model.duplicateRule(id) {
            let list = model.sortedRules, i = list.firstIndex { $0.uid == id } ?? 0
            check("a rule can be duplicated, right below", list.count == 3 && list[i + 1].uid == twin && list[i + 1].conditions == list[i].conditions && list[i + 1].categoryID == list[i].categoryID && list[i + 1].name == "\(list[i].name) Kopie")
            model.deleteRule(twin)
        }
        check("a rule without a name shows its words", Set(model.sortedRules.map { $0.title([]) }) == ["regelladen", "Große Einkäufe"])
        let older = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { data -> Archive? in
            guard var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], var rules = json["rules"] as? [[String: Any]] else { return nil }
            for i in rules.indices { rules[i]["name"] = nil }
            (json["rules"], json["version"]) = (rules, 12)
            return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? Archive.read($0) }
        }
        check("rules from version 12 have an empty name", older?.rules?.count == 2 && older?.rules?.allSatisfy { $0.name == "" } == true)
        check("a rule can start from a booking", mine().first.map { RuleSheet.start($0).isComplete && BookingRule(category: b.uid, needsAll: true, conditions: [RuleSheet.start($0)]).fits($0.subject) } == true)
        model.deleteCategory(b.uid)
        check("a rule rests when its category is gone", model.sortedRules.count == 2 && model.categorizer().rules.isEmpty)
        model.sortedRules.map(\.uid).forEach(model.deleteRule)
        mine().forEach(model.context.delete)
        model.deleteCategory(a.uid)
        check("rules can be deleted", model.sortedRules.isEmpty)
    }

    /// Contracts found in the bookings, their terms, and the numbers in the sidebar.
    private static func contractChecks(_ model: AppModel) {
        let before = model.fetch(Contract.self).count, account = Account(name: "Vertragskonto", bank: "", kind: .giro, openingCents: 0)
        model.context.insert(account)
        let today = Day.calendar.startOfDay(for: .now)
        func ago(_ months: Int) -> Date { Day.calendar.date(byAdding: .month, value: -months, to: today)! }
        model.add((0..<8).map { .init(date: ago($0), payee: "Testfunk Mobil GmbH", purpose: "Mobilfunk", cents: $0 < 3 ? -1_999 : -1_799) }, to: account.uid)
        model.add([.init(date: ago(1), payee: "Einmalladen", purpose: "", cents: -5_000)], to: account.uid)
        func mine() -> [ContractFinder.Found] { model.newContracts(model.fetch(Contract.self)).filter { $0.key.contains("testfunk") } }
        check("a contract is found in the bookings", mine().count == 1 && mine().first?.cents == 1_999 && mine().first?.months == 1 && mine().first?.kind == .phone, "\(mine().map(\.cents))")
        check("a single purchase is none", !model.foundContracts.value.contains { $0.key.contains("einmalladen") })
        guard let found = mine().first else { return }
        let contract = model.take(found)
        check("it is offered only once", mine().isEmpty && model.fetch(Contract.self).count == before + 1 && contract.accountID == account.uid)
        let paid = model.payments(of: contract, among: model.fetch(Contract.self))
        check("its payments and the new price are known", paid.list.count == 8 && paid.total == 3 * 1_999 + 5 * 1_799 && paid.changes.count == 1 && paid.next == Day.calendar.date(byAdding: .month, value: 1, to: today), "\(paid.list.count) \(paid.total)")
        check("the cost per year", contract.perYear == 23_988 && contract.perMonth == 1_999)
        check("without a term it says so", contract.termText() == "Laufzeit noch nicht eingetragen" && !contract.isUrgent())
        (contract.ends, contract.after, contract.notice) = (Day.calendar.date(byAdding: .day, value: 100, to: today), "12", 3)
        (contract.reference, contract.note) = ("V-1", "Tarif M")
        model.save()
        check("a notice period that ends soon calls", contract.isUrgent() && model.calls(on: .contracts) == model.contractsToDecide().count && model.contractsToDecide().contains { $0.uid == contract.uid }, contract.termText())
        let record = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }?.contracts?.first { $0.uid == contract.uid }
        check("a contract is stored", record.map { Contract($0).termText() } == contract.termText() && record?.reference == "V-1" && record?.note == "Tarif M" && record?.key == contract.key)
        // Without an end, and a kind of one's own.
        let kept = (contract.ends, contract.after, contract.notice, contract.kind)
        (contract.ends, contract.after, contract.notice, contract.kind) = (nil, "until", 0, ContractSort(own: " Leasing ").raw)
        check("a contract can run until it is cancelled", contract.termText() == "läuft, bis du kündigst, jederzeit kündbar" && !contract.isUrgent() && !contract.term.isOver() && contract.term.currentEnd() == nil)
        contract.notice = 1
        check("with a notice period it says when it could end", contract.termText().hasPrefix("läuft, bis du kündigst, heute kündbar zum "), contract.termText())
        check("a kind of one's own has its name and place", contract.sort.title == "Leasing" && ContractSort.inOrder([contract.sort]).map(\.title).suffix(2) == ["Leasing", "Weitere Verträge"] && ContractSort("phone").title == "Handy und Internet" && ContractSort("own:").title == "Weitere Verträge")
        (contract.ends, contract.after, contract.notice, contract.kind) = kept
        check("an app with another signature is never installed", !AppSignature.isOurs(Bundle.main.bundleURL) && !AppSignature.isOurs(URL(fileURLWithPath: "/System/Applications/Calculator.app")))
        check("this is the app for development, apart from the published one", Variant.isDevelopment && Variant.folder == "FinanzVault Dev" && BankSafe.home.hasSuffix(".dev") && SyncFile.standard.path.contains("FinanzVault Dev/") && Updater.shared.looksByItself == false)
        check("the day of the build is read", AppFacts.built("202612261759") == "26.12.2026" && AppFacts.built("7") == nil && AppFacts.built(nil) == nil)
        contract.cancelled = Day.calendar.date(byAdding: .day, value: 100, to: today)
        check("a cancelled one no longer calls", !contract.isUrgent() && contract.termText().hasPrefix("gekündigt, läuft bis"))
        model.deleteContract(contract.uid)
        check("a deleted one is offered again", mine().count == 1)
        if let again = mine().first { model.take(again, ignoring: true) }
        check("no contract means never again", mine().isEmpty && model.entries(on: .contracts) == before)
        model.fetch(Contract.self).filter(\.isIgnored).forEach(model.context.delete)
        model.deleteAccount(account.uid)
        check("nothing is left of it", model.fetch(Contract.self).count == before && mine().isEmpty)

        let counts = SidebarCounts.shared
        counts.set([SidebarItem.loans.rawValue], false)
        check("a number in the sidebar can be switched off", !counts.shows("loans") && counts.shows("rules"))
        counts.set(["loans"], true)
        check("and on again", counts.shows("loans") && SidebarCounts.pages.count == SidebarItem.allCases.count - 2)
    }

    /// Purchases in payments, from the empty form to the last payment.
    private static func smallLoanChecks(_ model: AppModel) async {
        let count = model.fetch(Loan.self).count
        model.newSmallLoan("PayPal")
        check("the form for a purchase opens", model.loanDraft?.fields.isSmall == true && model.loanDraft?.fields.lender == "PayPal" && model.loanDraft?.isDirty == false && model.loanDraft?.isValid == false)
        model.openLoan(nil)
        check("an empty form makes room for a loan", model.loanDraft?.fields.isSmall == false)
        model.newSmallLoan("PayPal")
        let account = Account(name: "Ratenkonto", bank: "", kind: .giro, openingCents: 0), other = Account(name: "Anderes", bank: "", kind: .giro, openingCents: 0)
        model.context.insert(account); model.context.insert(other)
        let first = Day.parse("10.01.2025")!
        model.loanDraft?.fields.principal = "90"
        model.loanDraft?.fields.first = first
        model.loanDraft?.fields.step = 14
        model.loanDraft?.fields.reference = "B-4711"
        model.loanDraft?.fields.customer = "K-99"
        model.loanDraft?.fields.note = "Rückgabe"
        model.loanDraft?.fields.account = account.uid
        check("price and number of payments are enough", model.loanDraft?.isValid == true)
        model.newSmallLoan("Klarna")
        check("a second form does not wipe the first", model.loanDraft?.fields.lender == "PayPal" && model.loanDraft?.fields.reference == "B-4711")
        model.message = nil
        model.saveLoan()
        guard let loan = model.fetch(Loan.self).first(where: { $0.reference == "B-4711" }) else { check("a purchase is saved", false); return }
        check("a purchase is saved, named after its provider", loan.isSmall && loan.name == "PayPal" && loan.count == 3 && loan.feeCents == nil && loan.installmentCents == 0 && model.loanDraft?.id == loan.uid && model.loanDraft?.isDirty == false)
        let schedule = loan.terms([]).schedule() ?? []
        check("it has its own plan", schedule.map(\.amount) == [3_000, 3_000, 3_000] && schedule.map { Day.text($0.date) } == ["10.01.2025", "24.01.2025", "07.02.2025"])
        model.add([.init(date: Day.parse("11.01.2025")!, payee: "PayPal", purpose: "Lastschrift", cents: -3_000), .init(date: Day.parse("25.01.2025")!, payee: "PayPal", purpose: "Anderer Kauf", cents: -2_900)], to: account.uid)
        model.add([.init(date: Day.parse("24.01.2025")!, payee: "PayPal", purpose: "Lastschrift", cents: -3_000)], to: other.uid)
        func paid(_ loan: Loan) -> [Int] { model.loanStates(loan, schedule).filter { if case .paid = $0.value { true } else { false } }.keys.sorted() }
        check("only the exact amount from its account counts", paid(loan) == [1] && model.sum(of: loan, []).left == 6_000 && model.sum(of: loan, []).whole == 9_000)
        model.mark(loan, schedule[1].date, .paid)
        check("payments every two weeks are ticked one by one", model.loanStates(loan, schedule)[2] == .ticked && model.loanStates(loan, schedule)[3] == .open && model.sum(of: loan, []).left == 3_000)
        let twin = Loan(name: "Zweiter Kauf", lender: "PayPal", principalCents: 9_000, yearlyRate: 0, installmentCents: 0, first: first.addingTimeInterval(86_400))
        (twin.isSmall, twin.count, twin.stepDays) = (true, 3, 14)
        model.context.insert(twin)
        check("two purchases do not share a booking", paid(loan) == [1] && !paid(twin).contains(1) && paid(twin) == [2])
        let month = PlanMonth(month: Day.parse("01.01.2025")!, posts: [], loans: [loan], extras: [], bookings: [], ledger: model.ledger, loanStates: model.allLoanStates([loan], []))
        check("the month plan adds up several payments", month.expenses.first?.items.count == 1 && month.expense == 6_000 && month.paid == 6_000)
        let record = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }?.loans.first { $0.uid == loan.uid }
        check("everything about it is stored", record?.isSmall == true && record?.count == 3 && record?.stepDays == 14 && record?.reference == "B-4711" && record?.customer == "K-99" && record?.note == "Rückgabe" && record?.accountID == account.uid && record?.boughtOn != nil && record?.marks == loan.marks)
        model.deleteAccount(account.uid); model.deleteAccount(other.uid)
        check("without its account it takes any", loan.accountID == nil)
        model.deleteLoan(twin.uid); model.deleteLoan(loan.uid)
        model.newSmallLoan("o2 My Handy")
        check("a phone starts with 24 payments", model.loanDraft?.fields.count == "24")
        model.loanDraft?.fields.principal = "720"
        model.loanDraft?.fields.first = first
        model.saveLoan()
        let shop = Account(name: "Handykonto", bank: "", kind: .giro, openingCents: 0)
        model.context.insert(shop)
        model.add([.init(date: Day.parse("12.01.2025")!, payee: "Telefónica Germany GmbH", purpose: "Rechnung", cents: -3_000)], to: shop.uid)
        if let phone = model.fetch(Loan.self).first(where: { $0.lender == "o2 My Handy" }) {
            let plan = phone.terms([]).schedule() ?? []
            check("o2 is found under its name at the bank", plan.count == 24 && model.loanStates(phone, plan)[1].map { if case .paid = $0 { true } else { false } } == true)
            model.deleteLoan(phone.uid)
        } else { check("a phone is saved", false) }
        model.deleteAccount(shop.uid)
        check("purchases can be deleted", model.fetch(Loan.self).count == count && model.loanDraft == nil)
    }

    /// Taking a category off all bookings, and the boxes of the statements.
    private static func clearChecks(_ model: AppModel) {
        let before = Dictionary(model.fetch(Booking.self).map { ($0.uid, $0.categoryID) }) { a, _ in a }
        let top = SpendCategory(name: "Leertest", symbol: "tag", colorSlot: 0), sub = SpendCategory(name: "Leertest Kind", symbol: "tag", colorSlot: 0)
        sub.parentID = top.uid
        model.context.insert(top); model.context.insert(sub)
        let ids = Array(before.filter { $0.value != nil }.keys.prefix(3))
        model.setCategory(Set(ids.prefix(2)), top.uid)
        model.setCategory(Set(ids.suffix(1)), sub.uid)
        check("a category knows its bookings", model.bookings(carrying: [top.uid]).count == 2 && model.bookings(carrying: Set(model.fetchCategories(for: .one(top.uid)).map(\.uid))).count == 3)
        let undo = UndoManager()
        model.setCategory(model.bookings(carrying: [top.uid]), nil, undo: undo)
        check("one category leaves all its bookings and stays itself", model.bookings(carrying: [top.uid]).isEmpty && model.bookings(carrying: [sub.uid]).count == 1 && model.fetchCategories(for: .one(top.uid)).count == 2)
        undo.undo()
        check("that can be undone", model.bookings(carrying: [top.uid]).count == 2)
        let number = model.fetch(Booking.self).count, all = UndoManager()
        model.setCategory(model.bookings(carrying: nil), nil, undo: all)
        check("all categories can go, no booking does", model.fetch(Booking.self).count == number && model.fetch(Booking.self).allSatisfy { $0.categoryID == nil || $0.isFunding })
        all.undo()
        check("all of them come back", model.bookings(carrying: [top.uid]).count == 2)
        model.setCategories(before, undo: nil)
        model.context.delete(top); model.context.delete(sub); model.save()

        let a = Account(name: "A", bank: "", kind: .giro, openingCents: 0), b = Account(name: "B", bank: "", kind: .giro, openingCents: 0)
        func item(_ account: UUID?, _ name: String, _ day: String) -> StatementInfo { var i = StatementInfo(); (i.account, i.accountName, i.to) = (account, name, Day.parse(day)); return i }
        let list = [item(b.uid, "B", "31.01.2026"), item(nil, "", "31.05.2026"), item(a.uid, "A", "31.01.2026"), item(UUID(), "Alt", "31.01.2020"), item(a.uid, "A", "31.03.2026"), item(a.uid, "A", "28.02.2026")]
        let groups = StatementGroup.make(list, accounts: [a, b])
        check("every account has its own statements", groups.map(\.title) == ["A", "B", "Alt", "Ohne Konto"] && groups.map(\.items.count) == [3, 1, 1, 1])
        check("the newest statement comes first", groups[0].items.map { Day.text($0.day) } == ["31.03.2026", "28.02.2026", "31.01.2026"])
        func go(_ from: UUID?, _ across: Int, _ down: Int) -> UUID? { StatementGroup.next(from: from, in: groups, columns: 2, across: across, down: down) }
        let own = groups[0].items.map(\.id), next = groups[1].items[0].id
        check("arrow keys go from box to box", go(nil, 0, 1) == own[0] && go(own[1], 0, 1) == own[2] && go(own[2], 0, 1) == next && go(next, 0, -1) == own[2] && go(own[2], 1, 0) == next && go(own[0], -1, 0) == nil)
    }

    /// Account groups in the sidebar.
    private static func groupChecks(_ model: AppModel) {
        @MainActor func all() -> [Account] { model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt } }
        guard all().count >= 3 else { check("there are accounts to group", false); return }
        let start = all().map(\.uid), a = start[0], b = start[1], c = start[2]
        model.saveAccountGroup(nil, name: "Sparbücher", members: [a, c])
        check("a group takes its accounts", model.accountGroups.groups.map(\.name) == ["Sparbücher"] && model.accountGroups.groups.first?.accounts == [a, c] && model.accountGroups.loose.contains(b))
        model.setGroup("Karten", of: b)
        model.moveGroup("Karten", by: -1)
        check("groups change places", model.accountGroups.groups.map(\.name) == ["Karten", "Sparbücher"])
        model.moveAccount(c, by: -1)
        check("accounts move inside their group", model.accountGroups.groups.last?.accounts == [c, a] && all().count == start.count)
        let copy = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }
        check("groups are saved", copy?.accounts.first { $0.uid == a }?.group == "Sparbücher")
        model.saveAccountGroup("Sparbücher", name: "Sparen", members: [c])
        check("a changed group lets accounts go", all().first { $0.uid == c }?.group == "Sparen" && all().first { $0.uid == a }?.group == "")
        model.saveAccountGroup("Sparen", name: "", members: [])
        model.saveAccountGroup("Karten", name: "", members: [])
        check("dissolving keeps all accounts", model.accountGroups.groups.isEmpty && Set(all().map(\.uid)) == Set(start))
    }

    /// Bank statements: fetch, shelf, export, Paperless, backup, and a new password.
    static func statements(_ model: AppModel) async {
        let files = SampleStatement.list(3), practice = PracticeBank(statement: "", balance: 0, documents: files, documentVersion: 1), shelf = StatementBook.shelf
        BankRun.testSend = await practice.send
        defer { BankRun.testSend = nil; PaperlessSafe.testSend = nil; PaperlessSafe.access = nil; BankSafe.access = nil; BankSafe.pin = nil }
        var login = BankLogin()
        (login.product, login.address, login.bankCode, login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika")
        let account = Account(name: "Auszugskonto", bank: "Sparkasse", kind: .giro, openingCents: 0)
        account.iban = PracticeBank.iban
        model.context.insert(account)
        model.save()
        model.fetchStatements()
        check("the fetch window opens for statements", model.sheet?.id == "bank" && model.fetchesStatements)
        model.sheet = nil
        let run = BankRun(model: model)
        run.wantsStatements = true
        run.saveSetup(login)
        run.start(pin: PracticeBank.pin, keep: false)
        var results: [StatementResult] = []
        for _ in 0..<400 { if case .statements(let r) = run.step { results = r; break }; try? await Task.sleep(for: .seconds(0.02)) }
        check("all statements arrive", results.first?.fresh == 3 && model.statements.list.count == 3, run.problem ?? "\(results.map(\.notes))")
        check("the bank was told", await practice.documents?.isEmpty == true)
        check("an account without statements says so", results.contains { $0.fresh == 0 && !$0.notes.isEmpty })
        check("they belong to the account", model.statements.list.allSatisfy { $0.account == account.uid } && model.statements.chosen.count == 3)
        check("number and month come from the PDF", model.statements.list.map { "\($0.number ?? 0) \(Day.text($0.day))" } == ["11 30.11.2026", "10 31.10.2026", "9 30.09.2026"], "\(model.statements.list.map(\.day))")
        check("they can be read again", model.statements.list.first.flatMap { model.statements.pdf($0.id) }.map(files.contains) == true)

        // The bank hides the order for the accounts. Asking for one works there, and is refused elsewhere.
        for refuses in [true, false] {
            let hidden = PracticeBank(statement: "", balance: 0, documents: files, hidesDocuments: true, refusesHidden: refuses, documentVersion: 1)
            BankRun.testSend = await hidden.send
            let run = BankRun(model: model)
            run.wantsStatements = true
            run.saveSetup(login)
            func results() async -> [StatementResult] {
                for _ in 0..<400 { if case .statements(let r) = run.step, !run.isBusy { return r }; try? await Task.sleep(for: .seconds(0.02)) }
                return []
            }
            run.start(pin: PracticeBank.pin, keep: false)
            let first = await results()
            guard let giro = first.first(where: \.mayAsk) else { check("the bank can be asked all the same", false, "\(first)"); continue }
            check("nothing is asked before the click", await hidden.orders.contains("HKEKP") == false)
            run.ask(for: giro)
            if case .pin = run.step {} else { check("asking needs the PIN again", false) }
            run.start(pin: PracticeBank.pin, keep: false)
            let second = await results(), answer = second.first { $0.id == giro.id }
            check("asking keeps the other accounts", second.map(\.id) == first.map(\.id))
            if refuses {
                check("a refusal shows the words of the bank", answer?.notes.first?.contains("nicht zugelassen") == true && BankSafe.access?.asksForStatements == nil, "\(answer?.notes ?? [])")
            } else {
                check("asking brings the statements", answer?.known == 3 && BankSafe.access?.asksForStatements == [giro.id], "\(second)")
                check("the bank hears that they arrived", await hidden.documents?.isEmpty == true)
            }
        }

        let folder = Store.url.deletingLastPathComponent().appending(path: "auszug-test")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Konto_1234-Auszug_2026_0008.PDF")
        try? SampleStatement.pdf(number: 8, year: 2026, month: 8, opening: 100, lines: []).write(to: file)
        model.addStatements([file])
        let added = model.statements.chosen.first
        check("a PDF is recognized", added?.number == 8 && added?.year == 2026 && added?.account == account.uid && added.map { Day.text($0.day) } == "31.08.2026")
        model.addStatements([file])
        check("the same PDF is not added twice", model.statements.list.count == 4 && model.message?.contains("schon vorhanden") == true)
        model.message = nil
        try? model.exportStatements(model.statements.list, into: folder)
        try? model.exportStatements(Array(model.statements.list.prefix(1)), into: folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        check("export writes files and replaces none", names.count == 6 && names.contains("2026-08-31 Kontoauszug Nr. 8 Auszugskonto.pdf"), "\(names)")

        // Paperless: the second upload is a duplicate there.
        var paper = Paperless()
        (paper.address, paper.token) = ("http://nas:8000", "abc")
        PaperlessSafe.access = paper
        PaperlessSafe.testSend = { request in
            let isUpload = request.httpMethod == "POST", isSecond = request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("Nr. 10 ") } == true
            let text = isUpload ? (isSecond ? "\"zwei\"" : "\"eins\"") : request.url!.absoluteString.contains("zwei") ? #"[{"status":"FAILURE","result":"It is a duplicate of x"}]"# : #"[{"status":"SUCCESS"}]"#
            return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        model.sendStatements(model.statements.list)
        for _ in 0..<300 where model.message == nil { try? await Task.sleep(for: .seconds(0.02)) }
        check("Paperless takes them", model.message == "3 Kontoauszüge sind jetzt in Paperless. 1 war dort schon vorhanden.", model.message ?? "")
        check("sent ones are marked", model.statements.list.allSatisfy { $0.sent != nil })
        model.message = nil

        // With a real connection: APP_PAPERLESS=http://<address>:<port>, a practice server.
        if let address = ProcessInfo.processInfo.environment["APP_PAPERLESS"], let first = model.statements.list.first, let pdf = model.statements.pdf(first.id) {
            paper.address = address
            do {
                let types = try await paper.list(.types), job = try await paper.upload(StatementFile(info: first, pdf: pdf)), outcome = try await paper.outcome(job)
                check("a real server is reached", types.count == 1 && outcome == .done)
            } catch { check("a real server is reached", false, error.localizedDescription) }
            paper.address = address + "/moved"
            do { _ = try await paper.list(.tags); check("a redirect is not followed", false) } catch { check("a redirect is not followed", error as? PaperlessError == .moved, "\(error)") }
        }

        // Downloads: found, taken, and tidied up. Other files stay.
        let downloads = StatementBook.downloads, fresh = downloads.appending(path: "Konto_1-Auszug_2026_0007.PDF"), bill = downloads.appending(path: "Rechnung.pdf")
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try? SampleStatement.pdf(number: 7, year: 2026, month: 7, opening: 5, lines: []).write(to: fresh)
        try? SampleStatement.pdf(number: 6, year: 2026, month: 6, opening: 5, lines: []).write(to: bill)
        try? files[0].write(to: downloads.appending(path: "Kontoauszug alt.pdf"))
        model.lookForStatements()
        check("downloads are left alone unless wanted", model.statements.waiting.isEmpty)
        model.statements.watches = true
        model.lookForStatements()
        check("only new statements are found", model.statements.waiting.map(\.lastPathComponent) == ["Konto_1-Auszug_2026_0007.PDF"], "\(model.statements.waiting)")
        model.statements.tidies = true
        model.takeWaiting(send: false)
        check("one click takes them", model.statements.waiting.isEmpty && model.statements.chosen.first?.number == 7 && model.statements.list.count == 5)
        check("only the taken file is tidied up", !FileManager.default.fileExists(atPath: fresh.path) && FileManager.default.fileExists(atPath: bill.path))
        (model.statements.watches, model.statements.tidies) = (false, false)
        try? model.statements.remove(Set(model.statements.chosen.map(\.id)))

        // The shared folder, with another device played by a second shelf.
        if let url = SyncFile.testURL, let key = model.vault, let shared = StatementPlace.folder {
            await model.connect(to: url, replacing: true)
            await model.finishStatements()
            let sealed = (try? FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil)) ?? []
            check("statements reach the shared folder, encrypted", sealed.filter { $0.pathExtension == "fvdoc" }.count == model.statements.list.count
                  && sealed.allSatisfy { ((try? Data(contentsOf: $0)) ?? Data("%PDF".utf8)).range(of: Data("%PDF".utf8)) == nil }, "\(model.syncState) \(model.statements.syncProblem ?? "")")
            let phone = StatementShelf(folder: Store.url.deletingLastPathComponent().appending(path: "handy/a")), other = StatementSync()
            var info = StatementInfo()
            (info.year, info.number, info.to) = (2026, 5, Day.parse("31.05.2026"))
            let new = StatementFile(info: info, pdf: SampleStatement.pdf(number: 5, year: 2026, month: 5, opening: 1, lines: []))
            try? phone.write(new, with: key)
            _ = try? other.run(phone, with: key, folder: shared)
            await model.sync()
            await model.finishStatements()
            check("a statement from another device arrives", model.statements.list.contains { $0.id == info.id } && phone.open(with: key).files.count == model.statements.list.count)
            // The same PDF from both sides stays once.
            var twin = StatementInfo()
            twin.to = info.to
            try? phone.write(StatementFile(info: twin, pdf: new.pdf), with: key)
            _ = try? other.run(phone, with: key, folder: shared)
            await model.sync()
            await model.finishStatements()
            _ = try? other.run(phone, with: key, folder: shared)
            await model.sync()
            await model.finishStatements()
            _ = try? other.run(phone, with: key, folder: shared)
            check("the same PDF stays once", model.statements.list.filter { $0.hash == StatementFile.hash(new.pdf) }.count == 1 && phone.open(with: key).files.count == model.statements.list.count)
            for item in model.statements.list where item.number == 5 || item.id == twin.id { try? model.statements.remove([item.id]) }
            await model.sync()
            await model.finishStatements()
            _ = try? other.run(phone, with: key, folder: shared)
            check("a deleted one goes everywhere", !phone.open(with: key).files.contains { $0.hash == StatementFile.hash(new.pdf) } && phone.open(with: key).files.count == model.statements.list.count)

            // A statement that iCloud does not bring for a long time, played by somebody who holds the file.
            var slow = StatementInfo()
            (slow.year, slow.number) = (2025, 11)
            try? phone.write(StatementFile(info: slow, pdf: SampleStatement.pdf(number: 11, year: 2025, month: 11, opening: 1, lines: [])), with: key)
            _ = try? other.run(phone, with: key, folder: shared)
            let held = shared.appending(path: StatementShelf.name(slow.id)), release = DispatchSemaphore(value: 0), before = model.statements.list.count
            Thread.detachNewThread { NSFileCoordinator().coordinate(writingItemAt: held, options: [], error: nil) { _ in _ = release.wait(timeout: .now() + 20) } }
            try? await Task.sleep(for: .seconds(0.3))
            let clock = ContinuousClock(), start = clock.now
            model.fetch(Booking.self).first?.note = "waehrend geladen wird"
            await model.syncNow()
            try? await Task.sleep(for: .seconds(0.3))
            await model.syncNow()
            let isDone = if case .done = model.syncState { true } else { false }
            check("a slow statement does not hold up the sync", isDone && start.duration(to: clock.now) < .seconds(4), "\(model.syncState) \(start.duration(to: clock.now))")
            check("the person sees what is still to come", model.statements.left == 1 && model.statements.list.count == before, "\(model.statements.left)")
            let locking = clock.now
            model.lock()
            check("locking does not wait for it", locking.duration(to: clock.now) < .seconds(1) && model.statements.left == 0)
            release.signal()
            await model.finishStatements()
            check("nothing is written after locking", !StatementBook.shelf.names().contains(StatementShelf.name(slow.id)))
            try? await model.unlock(password: TestRun.password)
            model.openStatements()
            await model.sync()
            await model.finishStatements()
            check("after unlocking it arrives", model.statements.list.contains { $0.id == slow.id } && model.statements.left == 0, "\(model.statements.list.count) \(before)")
            try? model.statements.remove([slow.id])
            model.disconnect()
            // The next test starts without a shared file.
            for place in [url, shared] { try? FileManager.default.removeItem(at: place) }
        }

        // Shared with the app while it is locked.
        let late = folder.appending(path: "geteilt.pdf")
        try? SampleStatement.pdf(number: 4, year: 2026, month: 4, opening: 1, lines: []).write(to: late)
        model.lock()
        model.receive([late, folder.appending(path: "bild.png")])
        check("a shared PDF waits for unlocking", model.statements.incoming.count == 1 && model.phase == .locked)
        try? await model.unlock(password: TestRun.password)
        for _ in 0..<100 where !model.statements.incoming.isEmpty { try? await Task.sleep(for: .seconds(0.05)) }
        check("then it is on the shelf and open", model.place == .page(.statements) && model.statements.chosen.first?.number == 4 && model.statements.list.count == 5)
        try? model.statements.remove(Set(model.statements.chosen.map(\.id)))

        // Password, lock, and backup.
        do {
            try await model.changePassword(old: TestRun.password, new: "ein neues Passwort")
            check("a new password keeps the statements", model.statements.list.first.flatMap { model.statements.pdf($0.id) } != nil)
            let backup = try model.backupData()
            try await model.changePassword(old: "ein neues Passwort", new: TestRun.password)
            model.lock()
            check("locking forgets the statements", model.statements.list.isEmpty)
            try await model.unlock(password: TestRun.password)
            model.openStatements()
            check("they are back after unlocking", model.statements.list.count == 4 && model.statements.foreign == 0)
            try model.statements.remove(Set(model.statements.list.map(\.id)))
            check("statements can be deleted", shelf.open(with: model.vault!).files.isEmpty)
            model.lock()
            model.phase = .restoring(backup)
            try await model.restore(backup, password: "ein neues Passwort")
            check("a backup brings them back", model.statements.list.count == 4)
            let stored = try Vault.open(Data(contentsOf: Store.url), password: "ein neues Passwort").content
            check("the database stays small", try Archive.read(stored).documents == nil)
            try await model.changePassword(old: "ein neues Passwort", new: TestRun.password)
        } catch { check("password and backup work with statements", false, "\(error)") }
        try? model.statements.remove(Set(model.statements.list.map(\.id)))
        if let old = model.fetch(Account.self).first(where: { $0.name == "Auszugskonto" }) { model.deleteAccount(old.uid) }
    }

    /// The tiles above the accounts.
    private static func tileChecks(_ model: AppModel) {
        let tiles = SidebarTiles()
        check("seven tiles, and every other page is under Mehr", tiles.pages == SidebarTiles.standard && Set(tiles.pages + tiles.rest.flatMap(\.pages)) == Set(SidebarItem.allCases) && tiles.pages.count + tiles.rest.flatMap(\.pages).count == SidebarItem.allCases.count)
        tiles.replace(.loans, with: .contracts)
        tiles.replace(.plan, with: .overview)
        check("a tile can be another page, but no page twice", tiles.pages.last == .contracts && tiles.pages.contains(.plan) && tiles.rest.flatMap(\.pages).contains(.loans))
        tiles.move(.contracts, by: 1)
        tiles.move(.bookings, by: -1)
        check("tiles change places", Array(tiles.pages.prefix(2)) == [.bookings, .overview] && tiles.pages.last == .contracts)
        check("a broken setting still gives seven tiles", SidebarTiles.clean([.tags, .tags]).count == 7 && SidebarTiles.clean([.tags, .tags]).first == .tags && SidebarTiles.clean(SidebarItem.allCases).count == 7)
        tiles.reset()
        check("they can be reset", tiles.pages == SidebarTiles.standard)
        let mosaic = SidebarMosaic()
        mosaic.resize(.loans, .large); mosaic.replace(.reports, with: .contracts); mosaic.replace(.plan, with: .overview); mosaic.add(.tags); mosaic.remove(.statements)
        check("tiles of the mosaic change size and page, none is there twice", mosaic.tiles.map(\.page) == [.overview, .bookings, .plan, .loans, .contracts, .tags] && mosaic.tiles[3].size == .large && mosaic.rest.flatMap(\.pages).contains(.statements)
              && Set(mosaic.tiles.map(\.page) + mosaic.rest.flatMap(\.pages)) == Set(SidebarItem.allCases))
        check("the mosaic is read as it was written", SidebarMosaic.read(SidebarMosaic.text(mosaic.tiles)) == mosaic.tiles && SidebarMosaic.read("quatsch:9,plan:4") == SidebarMosaic.standard && SidebarMosaic.read("tags:2,tags:6").count == 1)
    }

    /// A picture of the person's own for a bank.
    private static func logoChecks(_ model: AppModel) {
        func picture(_ width: Int, _ height: Int, clear: Bool) -> Data {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if !clear { context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
            return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        }
        func corner(_ data: Data?) -> [Int] {
            guard let data, let color = NSBitmapImageRep(data: data)?.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB) else { return [] }
            return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { Int(($0 * 10).rounded()) }
        }
        // English is complete in what it puts in, and German stays what is in the source.
        let english = Language.read()
        check("the English texts are in the app", english.count > 2_000 && english["Umsätze"] == "Transactions" && english["Verträge"] == "Contracts", "\(english.count)")
        check("each keeps its places", english.allSatisfy { $0.key.components(separatedBy: "%@").count == $0.value.components(separatedBy: "%@").count })
        check("the tests run in German", !Language.isEnglish && loc("Umsätze") == "Umsätze" && loc("\(3) Konten, 5 %") == "3 Konten, 5 %")
        // The public app has no logos. With Logos/Firmen.xcassets each belongs to an id, and an unknown one keeps its letters or symbol.
        let shipped = (Provider.all + Provider.companies).compactMap { ProviderLogo.name(for: $0) }
        check("the app has all logos or none", shipped.isEmpty || shipped.count >= 118 && Provider.companies.allSatisfy { ProviderLogo.name(for: $0) == "Contract_\($0.id)" }, "\(shipped.count)")
        check("a bank without a logo keeps its letters", ProviderLogo.name(for: Provider.with(id: "gls-bank")!) == nil && ProviderLogo.name(for: Provider.with(id: "sparkasse")!) == (shipped.isEmpty ? nil : "Bank_sparkasse"))
        let see = corner(LogoBook.prepare(picture(400, 200, clear: true))), own = corner(LogoBook.prepare(picture(400, 200, clear: false)))
        // The color space of the picture shifts blue a little.
        check("a see-through logo gets a white ground, another keeps its own", see == [10, 10, 10, 10] && own.count == 4 && own[0] < 3 && own[1] < 3 && own[2] > 8 && own[3] == 10, "\(see) \(own)")
        check("what is no picture is refused", !model.setLogo(Data("kein Bild".utf8), for: "sparkasse") && model.fetch(BankLogo.self).isEmpty)
        model.setLogo(picture(400, 200, clear: true), for: "sparkasse")
        model.setLogo(picture(200, 200, clear: false), for: "sparkasse")
        check("a bank has one picture", model.fetch(BankLogo.self).count == 1 && LogoBook.shared.pictures["sparkasse"]?.width == 160)
        let data = try? JSONEncoder().encode(Archive(from: model.context)), copy = data.flatMap { try? Archive.read($0) }
        check("it is saved in the database and stays small", copy?.logos?.first?.provider == "sparkasse" && (copy?.logos?.first?.picture.count ?? .max) < 60_000)
        if let copy { try? model.replaceContents(with: copy) }
        check("it comes back from a sync", LogoBook.shared.pictures["sparkasse"] != nil && model.fetch(BankLogo.self).first?.uid == BankLogo.uid("sparkasse"))
        model.setLogo(nil, for: "sparkasse")
        check("without it the tile of the app is back", LogoBook.shared.pictures.isEmpty && model.fetch(BankLogo.self).isEmpty)
    }

    /// "Konto hinzufügen": what a number means and where it leads.
    private static func addAccountChecks(_ model: AppModel) {
        let access = BankSafe.access, own = Account(name: "Schon da", bank: "Übungssparkasse", kind: .giro, openingCents: 0)
        own.iban = "DE89370400440532013000"
        model.context.insert(own); model.save()
        defer { BankSafe.access = access; model.deleteAccount(own.uid); (model.sheet, model.accountDraft, model.startBank) = (nil, nil, nil) }
        BankSafe.access = nil
        func read(_ text: String) -> BankNumber { BankNumber.read(text, model) }
        check("a number is read while it is typed", read("") == .empty && read("DE8937") == .unfinished && read("3704") == .unfinished && read("DE00370400440532013000") == .wrong && read("123456789") == .wrong && read("FR1420041010050500013M02606") == .foreign)
        check("an account that is here is found", read("DE89 3704 0044 0532 0130 00") == .known("Schon da"))
        let iban = PracticeBank.iban
        check("an IBAN and a bank code name the bank", read(iban) == .bank(code: PracticeBank.bankCode, iban: iban, connected: false) && read(PracticeBank.bankCode) == .bank(code: PracticeBank.bankCode, iban: "", connected: false))
        model.addAccount(read(iban))
        check("a new bank opens its window with the code", model.sheet?.id == "bank" && model.startBank == .code(PracticeBank.bankCode))
        var other = BankAccess()
        (other.login.product, other.login.address, other.login.bankCode, other.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika")
        BankSafe.access = other
        model.addAccount(read(iban))
        check("the bank with an access asks which accounts", model.startBank == .links)
        if case .other(let code, _, _) = read("37040044") { check("another bank is told apart", code == "37040044") } else { check("another bank is told apart", false) }
        let count = model.fetch(Account.self).count
        model.addAccount(.card("visa"))
        check("a card starts the form", model.accountDraft?.kind == .card && model.accountDraft?.provider == "visa" && model.fetch(Account.self).count == count)
        check("every offer is a known one", AccountOffer.cards.allSatisfy { Provider.with(id: $0) != nil })
    }

    /// The points at payback.de: the person signs in, the app only reads, and stops once it is signed out.
    static func payback(_ model: AppModel) async {
        let practice = PracticePayback()
        guard let server = try? PracticeSite([:], answer: { practice.answer($0) }) else { check("the practice points start", false); return }
        await server.start()
        BankSite.testPayback = server.url
        let before = model.payback == nil && model.fetch(Account.self).allSatisfy { !$0.isPoints }
        model.lookAtPayback()
        check("nothing looks at points before the person connected them", before && model.payback == nil)
        let club = Account(name: "PAYBACK", bank: "", kind: .payback, openingCents: 0)
        model.context.insert(club); model.save()
        defer { model.closePayback(); SiteLogin.remove(PaybackState.host); BankSite.testPayback = nil; PaybackState.saved = PaybackState(); model.deleteAccount(club.uid); server.stop() }
        @MainActor func done() async -> PaybackRun? {
            for _ in 0..<400 where model.payback?.phase == .working { try? await Task.sleep(for: .seconds(0.05)) }
            return model.payback
        }
        // Signed out: the example on the page is no state.
        model.fetchPayback()
        let out = await done()
        check("signed out it asks for the person", out?.phase == .needsPerson && club.points == nil && PaybackState.saved.needsPerson, out?.text ?? "")

        let browser = BankBrowser(site: BankSite(url: server.url, name: "PAYBACK", accounts: [club.uid]), model: model)
        if let view = browser.top {
            let window = NSWindow.unseen(view), watch = Task { await browser.watchPayback() }
            try? await Task.sleep(for: .seconds(1.2))
            check("before the sign-in nothing is taken", club.points == nil && !PaybackState.saved.isOn)
            check("without stored data the fields stay empty", (try? await view.evaluateJavaScript("document.forms[0].elements[0].value")) as? String == "")
            _ = try? await view.evaluateJavaScript("document.getElementById('go').click()")
            for _ in 0..<100 where practice.state.withLock({ $0.sent.count }) < 1 || view.isLoading { try? await Task.sleep(for: .seconds(0.05)) }
            try? await Task.sleep(for: .seconds(0.3))
            _ = try? await view.evaluateJavaScript("document.getElementById('go').click()")
            for _ in 0..<200 where club.points == nil { try? await Task.sleep(for: .seconds(0.05)) }
            check("after the sign-in the points come by themselves", club.points == 12_345 && club.pointsDay != nil && PaybackState.saved.isOn && !PaybackState.saved.needsPerson, "\(club.points ?? -1) \(browser.news)")
            @MainActor func entries() -> [PointEntry] { model.fetch(PointEntry.self).sorted { $0.date > $1.date } }
            for _ in 0..<200 where entries().isEmpty { try? await Task.sleep(for: .seconds(0.05)) }
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<600 where PaybackState.saved.hasAll != true { try? await Task.sleep(for: .seconds(0.05)) }
            check("the whole list comes by itself: the longest time, every page, no offers", entries().map(\.points) == [45, 45, 120, -1_500, 31, 77, 9, 8] && PaybackState.saved.hasAll == true && view.title == "Punktekonto", "\(entries().map { "\($0.title) \($0.points) \($0.detail)" }) \(browser.news)")
            browser.gatherPoints()
            for _ in 0..<400 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
            check("a click reads it again, nothing comes twice", entries().count == 8 && entries().first { $0.points == 31 }?.detail.contains("31,90") == true && view.title == "Punktekonto", "\(entries().map(\.points)) \(entries().last?.detail ?? "") \(view.title ?? "")")
            check("points are in no sum of money", model.fetch(Booking.self).allSatisfy { $0.accountID != club.uid } && model.ledger.balance(of: club) == 0)
            let copy = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }
            check("they are saved with the database", copy?.pointEntries?.count == 8)
            watch.cancel()
            browser.end()
            window.orderOut(nil)
        }
        model.lookAtPayback()
        check("once a day is enough for points", model.payback == nil)
        practice.state.withLock { $0.points = "12.900" }
        var state = PaybackState.saved
        state.tried = Date.now.addingTimeInterval(-86_400 * 2); PaybackState.saved = state
        model.lookAtPayback()
        let next = await done()
        check("the next day it reads them without a window", next?.phase == .done && club.points == 12_900 && next?.text.contains("keine neuen Umsätze") == true && model.fetch(PointEntry.self).count == 8, next?.text ?? "")
        // Not whole yet: the look without a window gets everything, too.
        model.fetch(PointEntry.self).forEach(model.context.delete); model.save()
        state = PaybackState.saved
        state.hasAll = nil; PaybackState.saved = state
        model.fetchPayback()
        let whole = await done()
        check("the daily look brings the whole list the first time", whole?.phase == .done && whole?.text.contains("8 neue") == true && PaybackState.saved.hasAll == true, whole?.text ?? "")
        // From a short list to the whole one, which is built quite differently.
        practice.state.withLock { $0.isShort = true }
        model.fetch(PointEntry.self).forEach(model.context.delete); model.save()
        state = PaybackState.saved
        (state.hasAll, state.list) = (nil, nil); PaybackState.saved = state
        model.refreshPayback()
        let long = await done(), all = model.fetch(PointEntry.self).sorted { $0.date > $1.date }
        check("a short list leads to the whole one, with every line", all.count == 44 && all.prefix(4).map(\.points) == [45, 12, 7, 110] && all.allSatisfy { $0.title.hasSuffix("Übung") }, "\(all.count) \(all.prefix(6).map { "\($0.title) \($0.points)" }) \(long?.text ?? "")")
        check("the next look goes straight there", PaybackState.saved.list?.hasSuffix("/alle") == true && PaybackState.saved.hasAll == true, PaybackState.saved.list ?? "")
        model.refreshPayback()
        _ = await done()
        check("read again, nothing comes twice", model.fetch(PointEntry.self).count == 44)
        // What the reader of 6.0 called differently stays one line.
        if let first = all.first { first.title = "Supermarkt"; first.uid = UUID(); model.save() }
        model.readPaybackAgain()
        _ = await done()
        check("a line with an older name is not added again", model.fetch(PointEntry.self).count == 44 && model.fetch(PointEntry.self).contains { $0.title == "Supermarkt Übung" && $0.points == 45 }, "\(model.fetch(PointEntry.self).count)")
        practice.state.withLock { $0.isShort = false }
        state = PaybackState.saved
        (state.isManual, state.tried) = (true, nil); PaybackState.saved = state
        model.closePayback()
        model.lookAtPayback()
        check("set to never, nothing looks by itself", model.payback == nil)
        state.isManual = nil; PaybackState.saved = state
        let way = model.refreshWays.first { $0.id == club.uid }
        check("the settings know the way of the points", way?.kind == .payback && way?.problem == nil && way?.canRefresh == true && model.refreshWays.count == model.fetch(Account.self).count)
        // Stored name and password are filled in, but nothing is sent before the person clicks.
        practice.state.withLock { ($0.isInside, $0.sent) = (false, []) }
        SiteLogin(host: PaybackState.host, user: "erika@example.org", pin: "geheim").save()
        let again = BankBrowser(site: BankSite(url: server.url, name: "PAYBACK", accounts: [club.uid]), model: model)
        if let view = again.top {
            let window = NSWindow.unseen(view), watch = Task { await again.watchPayback() }
            @MainActor func value(_ field: String) async -> String { (try? await view.evaluateJavaScript("document.querySelector('[name=\(field)]')?.value ?? ''")) as? String ?? "" }
            for _ in 0..<100 { if await value("loginAlias") != "" { break }; try? await Task.sleep(for: .seconds(0.05)) }
            try? await Task.sleep(for: .seconds(1.5))
            check("the name is filled in and nothing is sent", await value("loginAlias") == "erika@example.org" && practice.state.withLock { $0.sent.isEmpty }, again.news)
            _ = try? await view.evaluateJavaScript("document.getElementById('go').click()")
            for _ in 0..<100 { if await value("password") != "" { break }; try? await Task.sleep(for: .seconds(0.05)) }
            try? await Task.sleep(for: .seconds(1.5))
            check("so is the password, and the person signs in", await value("password") == "geheim" && practice.state.withLock { $0.sent.count } == 1, again.news)
            watch.cancel(); again.end(); window.orderOut(nil)
        }
        var gone = PaybackState.saved
        (gone.isOn, gone.needsPerson, gone.tried, gone.opensItself) = (true, true, nil, true); PaybackState.saved = gone
        model.lookAtPayback()
        check("signed out, the window opens by itself", model.sheet?.id.hasPrefix("site") == true)
        model.sheet = nil
        model.lookAtPayback()
        check("but only once a day", model.sheet == nil)
        SiteLogin.remove(PaybackState.host)
        (gone.needsPerson, gone.opensItself) = (false, nil); PaybackState.saved = gone
        practice.state.withLock { ($0.isInside, $0.wall) = (true, true) }
        model.fetchPayback()
        let wall = await done()
        check("a check for people is left to the person", wall?.phase == .needsPerson && club.points == 12_900)
        state = PaybackState.saved
        state.tried = nil; PaybackState.saved = state
        let visits = practice.state.withLock { $0.visits }
        model.closePayback()
        model.lookAtPayback()
        model.deleteAccount(club.uid)
        check("without the account its points are gone", model.fetch(PointEntry.self).isEmpty)
        check("after that nothing starts by itself", model.payback == nil && practice.state.withLock { $0.visits } == visits)
    }

    /// The postbox of a savings bank: sign in by itself, statements and letters apart, and never a second wrong PIN.
    static func postbox(_ model: AppModel) async {
        let before = Set(model.statements.list.map(\.id)), plans = model.statements.plans
        let giro = Account(name: "Postfachgiro", bank: "Berliner Sparkasse", kind: .giro, openingCents: 0), card = Account(name: "Postfachkarte", bank: "Berliner Sparkasse", kind: .card, openingCents: 0)
        giro.iban = PracticeBank.iban
        model.context.insert(giro); model.context.insert(card); model.save()
        func pdf(_ n: Int) -> Data { SampleStatement.pdf(number: n, year: 2026, month: n, opening: n * 7, lines: []) }
        let pdfs = ["Konto_1-Auszug_2026_0012.PDF": pdf(12), "Konto_1-Auszug_2026_0010.PDF": pdf(10), "Bedingungen.pdf": SampleStatement.letter("Neue Geschäftsbedingungen. Den nächsten Kontoauszug bekommst du im Januar."), "Preise.pdf": SampleStatement.letter("Preise ab Februar")]
        BankSite.testsPostbox = true
        defer {
            BankSite.testsPostbox = false
            model.closePostbox()
            TakenLetters.forget()
            SiteLogin.remove("127.0.0.1")
            try? model.statements.remove(Set(model.statements.list.map(\.id)).subtracting(before))
            model.statements.plans = plans
            model.deleteAccount(giro.uid); model.deleteAccount(card.uid)
        }
        check("every savings bank has its postbox at the same place", StatementPlan.postbox(of: URL(string: "https://www.berliner-sparkasse.de")!)?.absoluteString == "https://www.berliner-sparkasse.de/de/home/onlinebanking/e_postfach.html" && StatementPlan.postbox(of: URL(string: "https://www.paypal.com")!) == nil)

        @MainActor func visit(_ bank: PracticePostbox, _ login: SiteLogin?, byItself: Bool = false) async -> (run: PostboxRun, server: PracticeSite)? {
            guard let server = try? PracticeSite([:], answer: { bank.answer($0) }) else { check("the practice postbox starts", false); return nil }
            await server.start()
            if let login { login.save() }
            model.fetchPostbox(BankSite(url: server.url, name: "Übungssparkasse", accounts: [giro.uid, card.uid]), byItself: byItself)
            guard let run = model.postbox else { check("the visit starts", false); return nil }
            for _ in 0..<1_600 where !run.isOver { try? await Task.sleep(for: .seconds(0.05)) }
            return (run, server)
        }
        let good = SiteLogin(host: "127.0.0.1", user: PracticePostbox.user, pin: PracticePostbox.pin)

        let bank = PracticePostbox(pdfs: pdfs, approvals: 2)
        guard let (run, server) = await visit(bank, good) else { return }
        let new = model.statements.list.filter { !before.contains($0.id) }, seen = bank.state.withLock { $0 }
        check("it signs in and takes everything", run.phase == .done && new.count == 4, "\(run.text) \(run.browser.trace) \(run.browser.report ?? "")")
        check("name and PIN were sent once", seen.names == [PracticePostbox.user] && seen.pins == [PracticePostbox.pin], "\(seen.names) \(seen.pins.count)")
        check("no wrong button was touched", seen.wrong.isEmpty, "\(seen.wrong)")
        check("it signs off again", seen.signedOff == 1)
        check("statements and letters are told apart", new.filter { !$0.isNotice }.compactMap(\.number).sorted() == [10, 12] && Set(new.filter(\.isNotice).compactMap(\.subject)) == ["Neue Fassung unserer Geschäftsbedingungen", "Preisinformation zum Girokonto"], "\(new.map { "\($0.isNotice) \($0.title)" })")
        check("letters belong to the giro account and have the day of the postbox", new.filter(\.isNotice).allSatisfy { $0.account == giro.uid } && Set(new.filter(\.isNotice).map { Day.text($0.day) }) == ["22.12.2026", "01.12.2026"], "\(new.map { Day.text($0.day) })")
        let group = StatementGroup.make(new, accounts: [giro, card]).first { $0.account === giro }
        check("each account keeps them apart", group?.parts.map(\.title) == ["Kontoauszüge", "Mitteilungen"] && StatementGroup.count(new) == "2 Auszüge, 2 Mitteilungen")
        check("the login is proven now", SiteLogin.load("127.0.0.1")?.isUnproven == nil && SiteLogin.load("127.0.0.1")?.tried != nil)

        // The next time nothing is loaded or opened again, also not what was deleted here.
        if let one = new.first(where: \.isNotice) { try? model.statements.remove([one.id]) }
        model.fetchPostbox(run.site)
        if let again = model.postbox { for _ in 0..<1_600 where !again.isOver { try? await Task.sleep(for: .seconds(0.05)) }; check("a second visit finds nothing new", again.phase == .done && again.text == "Nichts Neues im Postfach." && bank.state.withLock { $0.opened.count } == seen.opened.count, again.text) }
        check("deleted letters stay deleted", model.statements.list.count == before.count + 3)
        server.stop()

        // A wrong PIN goes out once, and never again by itself.
        let strict = PracticePostbox(pdfs: pdfs)
        var bad = good
        bad.pin = "99999"
        if let (run, server) = await visit(strict, bad) {
            check("a refused PIN says so", run.phase == .failed && run.text.contains("nicht angenommen") && run.text.contains("fehlgeschlagen"), run.text)
            check("it is kept in mind", SiteLogin.load("127.0.0.1")?.isUnproven == true)
            model.fetchPostbox(run.site)
            if let again = model.postbox { for _ in 0..<800 where !again.isOver { try? await Task.sleep(for: .seconds(0.05)) } }
            check("the wrong PIN is not sent again", strict.state.withLock { $0.pins } == ["99999"], "\(strict.state.withLock { $0.pins.count })")
            server.stop()
        }
        // A form that leads somewhere else gets nothing.
        let trap = PracticePostbox(pdfs: pdfs, isTrap: true)
        if let (run, server) = await visit(trap, good) {
            check("a form to another place gets no PIN", run.phase == .failed && run.text.contains("keine PIN eingetragen") && trap.state.withLock { $0.names.isEmpty && $0.pins.isEmpty }, run.text)
            server.stop()
        }
        // By itself: only when due, once a day, not after a refusal.
        var plan = StatementPlan()
        (plan.isOn, plan.address, plan.rhythm) = (true, "https://127.0.0.1", .daily)
        model.statements.plans = [giro.uid: plan]
        model.closePostbox()
        var slow = plan, other = plan
        (slow.address, slow.rhythm, other.address, other.rhythm) = ("https://www.berliner-sparkasse.de", .monthly, "https://www.americanexpress.com", .weekly)
        model.statements.plans = [giro.uid: slow, card.uid: other]
        model.speedUp(["www.berliner-sparkasse.de"])
        check("a stored login brings the postbox every day, other sites stay", model.statements.plans[giro.uid]?.rhythm == .daily && model.statements.plans[card.uid]?.rhythm == .weekly)
        model.statements.plans = [giro.uid: plan]
        var login = good
        login.tried = .now; login.save()
        model.lookIntoPostboxes()
        check("once a day is enough", model.postbox == nil)
        login.tried = nil; login.isUnproven = true; login.save()
        model.lookIntoPostboxes()
        check("nothing starts by itself after a refusal", model.postbox == nil)
        login.isUnproven = nil; login.save()
        model.lookIntoPostboxes()
        check("what is due starts by itself", model.postbox?.isByItself == true)
        model.closePostbox()
    }

    /// The window with the website of a bank, against a practice site on this Mac.
    static func bankSite(_ model: AppModel) async {
        let before = Set(model.statements.list.map(\.id))
        let giro = Account(name: "Seitengiro", bank: "Berliner Sparkasse", kind: .giro, openingCents: 0), card = Account(name: "Seitenkarte", bank: "Berliner Sparkasse", kind: .card, openingCents: 0)
        giro.iban = "DE89370400440532013000"
        model.context.insert(giro); model.context.insert(card); model.save()
        func pdf(_ n: Int) -> Data { SampleStatement.pdf(number: n, year: 2026, month: n, opening: n, lines: []) }
        let folder = URL.temporaryDirectory.appending(path: "FinanzVault-zip-\(UUID().uuidString)"), zip = folder.appendingPathExtension("zip")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: zip) }
        for n in [6, 7] { try? pdf(n).write(to: folder.appending(path: "Konto_1-Auszug_2026_000\(n).PDF")) }
        let pack = Process()
        (pack.executableURL, pack.arguments) = (URL(fileURLWithPath: "/usr/bin/ditto"), ["-c", "-k", folder.path, zip.path])
        try? pack.run(); pack.waitUntilExit()
        guard let server = try? PracticeSite([
            "/": ("text/html", nil, PracticeSite.page), "/karte.pdf": ("application/pdf", "Kreditkartenabrechnung.pdf", pdf(5)),
            "/Konto_1-Auszug_2026_0008.PDF": ("application/pdf", nil, pdf(8)), "/Konto_1-Auszug_2026_0009.PDF": ("application/pdf", nil, pdf(9)),
            "/Konto_1-Auszug_2026_0010.PDF": ("application/octet-stream", nil, pdf(10)), "/alle.zip": ("application/zip", "alle.zip", (try? Data(contentsOf: zip)) ?? Data()),
            "/liste": ("text/html", nil, PracticeSite.list), "/aktivitaeten": ("text/html", nil, PracticeSite.activity()), "/karte": ("text/html", nil, PracticeSite.cards(bookings: true, statements: true)), "/start": ("text/html", nil, PracticeSite.start), "/myaccount/summary": ("text/html", nil, Data("<!doctype html><html lang=\"de\"><meta charset=\"utf-8\"><body><div><h2>PayPal-Guthaben</h2><p>7,30 €</p><small>Verfügbar</small></div><ul><li><span>28. Dez.</span> <b>Musterladen</b> <span>−1,00 €</span></li></ul></body></html>".utf8)),
            "/transaktionen": ("text/html", nil, PracticeSite.cards(bookings: true, statements: false)), "/abrechnungen": ("text/html", nil, PracticeSite.cards(bookings: false, statements: true)), "/vergangen": ("text/html", nil, PracticeSite.cards(bookings: false, statements: false, older: true)), "/Konto_1-Auszug_2026_0013.PDF": ("application/pdf", nil, pdf(13)), "/Konto_1-Auszug_2026_0014.PDF": ("application/pdf", nil, pdf(14)), "/aktuell": ("text/html", nil, PracticeSite.folding), "/activity.csv": ("text/csv", nil, Data("Datum,Beschreibung,Betrag\n06/12/2026,HOTEL UEBUNG,\"64,40\"\n09/12/2026,CAFE UEBUNG,\"6,99\"\n".utf8)), "/Konto_1-Auszug_2026_0011.PDF": ("application/pdf", nil, pdf(11)), "/Konto_1-Auszug_2026_0012.PDF": ("application/pdf", nil, pdf(12)), "/umsaetze.csv": ("text/csv", "umsaetze.csv", Data("Datum;Beschreibung;Betrag\n01.12.2026;Hotel Übung;120,50\n03.12.2026;Café Übung;9,80\n05.12.2026;Zahlung erhalten;-50,00\n".utf8)),
            "/Konto_1-Auszug_2026_0001.PDF": ("application/pdf", nil, pdf(1)), "/Konto_1-Auszug_2026_0002.PDF": ("application/pdf", nil, pdf(2)), "/Konto_1-Auszug_2026_0003.PDF": ("application/pdf", nil, pdf(3)),
            "/hinweis.bin": ("application/octet-stream", "hinweis.bin", Data("nur Text".utf8))]) else { check("the practice site starts", false); return }
        await server.start()
        defer { server.stop() }

        var plan = StatementPlan()
        (plan.isOn, plan.address, plan.rhythm) = (true, StatementPlan.suggestion(for: "Berliner Sparkasse"), .monthly)
        model.statements.plans = [giro.uid: plan, card.uid: plan]
        check("one site stands for both accounts", model.bankSites.map(\.accounts) == [[giro.uid, card.uid]] && Set(model.dueStatements.map(\.uid)) == [giro.uid, card.uid])

        let browser = BankBrowser(site: BankSite(url: server.url, name: "Übungsbank", accounts: [giro.uid, card.uid]), model: model)
        @MainActor func wait(_ fits: () -> Bool) async -> Bool {
            for _ in 0..<200 { if fits() { return true }; try? await Task.sleep(for: .seconds(0.05)) }
            return false
        }
        // Real mouse clicks: a page may only start a download by script after one.
        let window = NSWindow(contentRect: CGRect(x: -3_000, y: -3_000, width: 800, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = browser.views.first
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        @MainActor func click(_ id: String) async {
            guard let view = browser.views.first,
                  let place = try? await view.evaluateJavaScript("(()=>{const r=document.getElementById('\(id)').getBoundingClientRect();return [r.x+20,r.y+r.height/2]})()") as? [Double] else { return }
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: kind, location: CGPoint(x: place[0], y: view.bounds.height - place[1]), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { return }
                if kind == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
        }
        func number(_ n: Int) -> StatementInfo? { model.statements.list.first { !before.contains($0.id) && $0.number == n } }
        _ = await wait { !browser.isLoading && browser.host == "127.0.0.1" }
        try? await Task.sleep(for: .seconds(0.3))
        await click("direct")
        check("a PDF on the page goes to the shelf", await wait { number(8) != nil }, browser.problem ?? browser.news)
        await click("card")
        check("a card statement finds the card", await wait { model.statements.list.contains { $0.account == card.uid } }, browser.problem ?? browser.news)
        // The page is still ending the visit that became a download, and would drop the request.
        try? await Task.sleep(for: .seconds(1))
        await click("script")
        check("a download by script works", await wait { number(10) != nil }, "\(browser.views.first?.title ?? "") \(browser.problem ?? browser.news)")
        await click("zip")
        check("a ZIP brings all of them", await wait { number(6) != nil && number(7) != nil }, browser.problem ?? browser.news)
        await click("window")
        check("a new window works and closes again", await wait { number(9) != nil && browser.views.count == 1 }, "\(browser.views.count) \(browser.problem ?? browser.news)")
        let count = model.statements.list.count
        await click("direct")
        check("the same one is not added twice", await wait { browser.news.contains("schon vorhanden") } && model.statements.list.count == count)
        await click("text")
        check("other files are thrown away", await wait { browser.news.contains("kein PDF") } && model.statements.list.count == count)
        await click("bad")
        check("an unsafe page stays closed", await wait { browser.problem?.contains("https") == true } && browser.host == "127.0.0.1")
        // Bookings as a file open the import, for the card, with the signs turned.
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "umsaetze.csv")))
        check("a file with bookings goes to the import", await wait { browser.imports.count == 1 }, browser.problem ?? browser.news)
        if let draft = browser.imports.first {
            let plans = model.plans(for: draft.file, likely: draft.account)
            check("it finds the card and its signs", plans.first?.target == .existing(card.uid) && plans.first?.bookings.map(\.cents) == [-12_050, -980, 5_000], "\(plans.first?.bookings.map(\.cents) ?? [])")
        }
        browser.imports = []

        // All statements of a list, and nothing else.
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "liste")))
        _ = await wait { browser.top?.url?.path == "/liste" && !browser.isLoading }
        try? await Task.sleep(for: .seconds(0.5))
        await browser.scan()
        check("the list shows exactly the statements", browser.found?.map(\.label) == ["Kontoauszug 1/2026", "Kontoauszug 2/2026", "Kontoauszug 3/2026"], "\(browser.found?.map(\.label) ?? [])")
        browser.loadAll(browser.found ?? [])
        for _ in 0..<600 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        check("one click loads them all", number(1) != nil && number(2) != nil && number(3) != nil, browser.news)
        check("no other button was touched", browser.top?.title == "Postfach", browser.top?.title ?? "")
        await browser.scan()
        browser.loadAll(browser.found ?? [])
        for _ in 0..<600 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        check("a second time adds nothing", browser.news.contains("0 neue Auszüge, 3 schon vorhanden"), browser.news)
        // The page of a card company: a menu with "PDF", plain boxes, and a question for the kind of file.
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "karte")))
        _ = await wait { browser.top?.url?.path == "/karte" && !browser.isLoading }
        try? await Task.sleep(for: .seconds(0.5))
        await browser.scan()
        check("menus are not taken for statements", browser.found?.map(\.label) == ["06 Dez. 2026", "06 Nov. 2026"], "\(browser.found?.map(\.label) ?? [])")
        let known = model.statements.list.count
        browser.loadAll(browser.found ?? [])
        for _ in 0..<900 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        check("a question for the kind of file is answered", model.statements.list.count == known + 2 && browser.top?.title == "Karte", "\(browser.news) \(browser.top?.title ?? "")")
        await browser.scan(.bookings)
        check("the button for bookings brings the file", await wait { browser.imports.count == 1 } && browser.top?.title == "Karte", "\(browser.news) \(browser.top?.title ?? "")")
        for _ in 0..<200 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        browser.imports = []
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "aktuell")))
        _ = await wait { browser.top?.url?.path == "/aktuell" && !browser.isLoading }
        try? await Task.sleep(for: .seconds(0.5))
        await browser.scan(.bookings)
        check("kinds that fold out work too", await wait { browser.imports.first?.name == "activity.csv" } && browser.top?.title == "Aktuell", "\(browser.news) \(browser.top?.title ?? "")")
        for _ in 0..<200 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }

        // From the first page after signing in, all by itself.
        browser.imports = []
        TakenStatements.forget()
        try? model.statements.remove(Set(model.statements.list.filter { !before.contains($0.id) && [11, 12].contains($0.number) }.map(\.id)))
        for round in 1...2 {
            browser.views.first?.load(URLRequest(url: server.url.appending(path: "start")))
            _ = await wait { browser.top?.url?.path == "/start" && !browser.isLoading }
            try? await Task.sleep(for: .seconds(0.5))
            browser.fetchEverything(bookings: true)
            for _ in 0..<1_200 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
            _ = await wait { browser.imports.count == round }
            check(round == 1 ? "it finds both pages by itself" : "the next time only what is new", browser.imports.count == round && number(11) != nil && number(12) != nil && browser.top?.title == "Karte"
                  && (round == 1 || !browser.trace.contains { $0.contains("Zeile 2") }), "\(browser.news) \(browser.top?.url?.path ?? "") \(browser.top?.title ?? "") \(browser.trace)")
        }
        check("older statements are loaded too, also behind a button for more", number(13) != nil && number(14) != nil && browser.news.contains("4 Auszüge sind schon vorhanden"), "\(browser.news) \(browser.trace)")
        check("the points of PAYBACK are read", card.points == 12_345 && browser.news.contains("12.345 PAYBACK"), "\(card.points ?? -1) \(browser.news)")
        let club = Account(name: "PAYBACK", bank: "", kind: .payback, openingCents: 0)
        model.context.insert(club); model.save()
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "abrechnungen")))
        _ = await wait { browser.top?.url?.path == "/abrechnungen" && !browser.isLoading }
        try? await Task.sleep(for: .seconds(0.5))
        await browser.readPoints(tells: true)
        check("an own account for points gets them", club.points == 12_345 && card.points == nil && model.ledger.balance(of: club) == 0, browser.news)
        check("points survive the file", (try? Archive.read(JSONEncoder().encode(Archive(from: model.context))))?.accounts.first { $0.uid == club.uid }?.points == 12_345)
        check("points are no place for money", model.plans(for: ImportFile(app: "", accounts: [ImportedAccount(name: "PAYBACK")])).first?.target == .new)
        model.deleteAccount(club.uid)
        check("with two accounts nobody guesses whose balance it is", browser.balanceAccount == nil)
        let chosen = browser.account
        browser.account = card.uid
        await browser.readBalance(tells: true)
        browser.account = chosen
        check("the balance of the card is read, not that of the bill", card.bankCents == -41_230 && model.ledger.balance(of: card) == -41_230, "\(card.bankCents) \(browser.news)")
        check("a site is never called by its address", AppModel.siteName(Account(name: "Amex", bank: "https://www.americanexpress.com/de", kind: .card, openingCents: 0)) == "American Express" && AppModel.siteName(Account(name: "AMEX", bank: "", kind: .card, openingCents: 0)) == "American Express" && AppModel.siteName(giro) == giro.bank, AppModel.siteName(Account(name: "AMEX", bank: "", kind: .card, openingCents: 0)))
        do {
            let file = ImportFile(app: "CSV-Datei", accounts: [ImportedAccount(name: "irgendwas", result: ImportResult(bookings: [.init(date: .now, payee: "Eins", purpose: "", cents: -100), .init(date: .now, payee: "Zwei", purpose: "", cents: -200)]))])
            let draft = ImportDraft(name: "a.csv", file: file, account: giro.uid, targets: [0: giro.uid]), before = model.fetch(Booking.self).count
            _ = try? model.take(model.plans(for: draft), categories: false)
            check("a file goes into the account it was opened for", model.fetch(Booking.self).filter { $0.accountID == giro.uid && ["Eins", "Zwei"].contains($0.payee) }.count == 2)
            check("the same file again brings nothing twice", model.plans(for: draft).first?.fresh.isEmpty == true && model.fetch(Booking.self).count == before + 2)
        }
        check("the report holds no digits of the page", { let r = browser.report ?? ""; return !r.components(separatedBy: "\n").dropFirst(2).contains { $0.contains("2026") } }())
        TakenStatements.forget()

        // No file at all: the list on the page is read, also what comes only after scrolling.
        browser.imports = []
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "aktivitaeten")))
        _ = await wait { browser.top?.url?.path == "/aktivitaeten" && !browser.isLoading }
        browser.readList()
        for _ in 0..<600 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        let page = browser.imports.first?.file.accounts.first?.result, read = page?.bookings ?? []
        check("a list on a page is read", read.map(\.cents) == [-1_299, -1_299, 2_000, -100_350] && read.map(\.payee) == ["Musterladen", "Musterladen", "Erika Beispiel", "Kiosk Übung"], "\(read) \(browser.news) \(browser.report ?? "")")
        check("with the right days", read.map { Day.calendar.dateComponents([.day], from: $0.date, to: Day.calendar.startOfDay(for: .now)).day } == [1, 1, 4, 20])
        check("pending and foreign ones are only counted", page?.pending == 1 && page?.foreign == 1 && page?.unreadable == 0, "\(page?.pending ?? -1) \(page?.foreign ?? -1) \(page?.unreadable ?? -1)")
        check("reading clicks nothing", browser.top?.url?.path == "/aktivitaeten" && browser.imports.first?.isPage == true)
        browser.imports = []
        browser.views.first?.load(URLRequest(url: server.url.appending(path: "start")))
        _ = await wait { browser.top?.url?.path == "/start" && !browser.isLoading }
        browser.readList()
        for _ in 0..<600 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
        check("a page without a list says so", browser.imports.isEmpty && browser.report?.contains("keine Beträge gefunden") == true)
        let wallet = model.addWebAccount(.paypal), amex = model.addWebAccount(.amex)
        check("PayPal and American Express can be fetched from their sites", model.webAccounts.suffix(2).map(\.uid) == [wallet.uid, amex.uid] && wallet.kind == AccountKind.wallet.rawValue && amex.kind == AccountKind.card.rawValue
              && Set(model.bankSites.suffix(2).compactMap { $0.url.host() }) == ["www.paypal.com", "www.americanexpress.com"])
        let shown = model.place
        model.sheet = nil
        @MainActor func opened(_ account: Account) -> String? {
            model.place = .account(account.uid)
            model.fetchFromBank()
            defer { model.sheet = nil }
            if case .bankSite(let site) = model.sheet { return site.url.host() }
            return model.sheet?.id
        }
        check("PayPal is fetched from PayPal, a card from American Express", opened(wallet) == "www.paypal.com" && opened(amex) == "www.americanexpress.com", "\(opened(wallet) ?? "") \(opened(amex) ?? "")")
        model.statements.plans[wallet.uid] = nil
        check("also when it is not switched on in the settings", opened(wallet) == "www.paypal.com" && model.statements.plans[wallet.uid] == nil)
        BankSafe.access = { var a = BankAccess(); a.links["x"] = .init(account: wallet.uid); return a }()
        check("an account that the bank delivers stays with the bank", opened(wallet) == ActiveSheet.bank.id)
        BankSafe.access = nil
        model.place = .page(.overview)
        model.fetchFromBank()
        check("everywhere else it is the bank", model.sheet?.id == ActiveSheet.bank.id)
        (model.sheet, model.place) = (nil, shown)
        do {
            let payment = ImportedBooking(date: .now.addingTimeInterval(-86_400), payee: "Musterladen", purpose: "", cents: -4_321)
            @MainActor func credit() -> Int { model.ledger.balance(of: wallet) }
            @MainActor func own() -> [Booking] { model.fetch(Booking.self).filter { $0.accountID == wallet.uid } }
            model.add([payment], to: wallet.uid)
            check("PayPal does not fall below zero", credit() == 0 && own().count == 2 && own().count(where: \.isFunding) == 1)
            model.save()
            check("saving again adds nothing", own().count == 2)
            check("the other side is no known booking", BankMatch.fresh([ImportedBooking(date: payment.date, payee: "Erstattung", purpose: "", cents: 4_321)], known: model.knownBookings(of: wallet.uid)).count == 1)
            let sorted = model.fetch(SpendCategory.self).first { !$0.isTransfer }?.uid, before = model.transferPairs().count
            model.add([ImportedBooking(date: .now, payee: "PayPal Europe", purpose: "Lastschrift", cents: -4_321), ImportedBooking(date: .now, payee: "Anderer Laden", purpose: "", cents: -4_321)], to: giro.uid)
            let debit = model.fetch(Booking.self).first { $0.accountID == giro.uid && $0.payee == "PayPal Europe" }
            debit?.categoryID = sorted
            own().first { !$0.isFunding }?.categoryID = nil
            model.save()
            let pair = model.transferPairs().first { $0.out.id == debit?.uid }
            check("the debit of the bank is offered as a transfer, others are not", pair != nil && model.transferPairs().count == before + 1)
            if let pair { model.confirm(pair) }
            check("then it counts once, in the same category", debit.map { model.ledger.transfers.contains($0.categoryID ?? UUID()) } == true && own().first { !$0.isFunding }?.categoryID == sorted && model.transferPairs().count == before)
            let undo = UndoManager()
            model.delete(Set(own().map(\.uid)), undo: undo)
            check("deleting takes both sides", own().isEmpty)
            undo.undo()
            check("and undo brings back both, once", own().count == 2 && credit() == 0)
            wallet.openingCents = 5_000
            model.save()
            check("credit pays when there is enough", own().count == 1 && credit() == 679)
            // The credit the page names counts, whatever the payments add up to.
            let window = BankBrowser(site: BankSite(url: server.url.appending(path: "aktivitaeten"), name: "PayPal", accounts: [wallet.uid]), model: model)
            // Without a size nothing on the page can be seen.
            let place = window.views.first.map { NSWindow.unseen($0) }
            defer { place?.orderOut(nil) }
            _ = await wait { window.top?.url?.path == "/aktivitaeten" && !window.isLoading }
            window.fetchByReading()
            for _ in 0..<600 where window.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
            check("PayPal tells its credit, and the list is read, too", credit() == 1_520 && window.news.contains("15,20") && window.imports.first?.file.accounts.first?.result.bookings.count == 4, "\(credit()) \(window.news)")
            if let draft = window.imports.first { _ = try? model.take(model.plans(for: draft), categories: false) }
            model.save()
            check("new payments and their other side do not move it", credit() == 1_520 && wallet.openingCents == 5_000 && own().count > 4 && wallet.bankText?.contains("Guthaben vom") == true, "\(credit()) \(wallet.openingCents) \(own().count)")
            let count = own().count
            model.save()
            check("and saving again changes nothing", own().count == count && credit() == 1_520)
            // Signed in on the start page: it has the credit, but only a short list.
            (window.lastCredit, window.imports) = (nil, [])
            wallet.bankDay = nil
            window.views.first?.load(URLRequest(url: server.url.appending(path: "start")))
            _ = await wait { window.top?.url?.path == "/start" && !window.isLoading }
            window.fetchByReading()
            for _ in 0..<900 where window.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
            check("from any page it goes to the credit and then to the list", credit() == 730 && window.top?.url?.path == "/aktivitaeten" && window.imports.count == 1, "\(credit()) \(window.top?.url?.path ?? "") \(window.news)")
            window.end()
            model.delete(Set(model.fetch(Booking.self).filter { $0.accountID == giro.uid && $0.cents == -4_321 }.map(\.uid)), undo: nil)
        }
        for new in [wallet, amex] { model.statements.plans[new.uid] = nil; model.deleteAccount(new.uid) }
        check("PayPal is no giro account", AppModel.isWallet("Mein PayPal") && AppModel.isWallet("Privat", "PayPal") && !AppModel.isWallet("Alltag", "Sparkasse")
              && model.plans(for: ImportFile(app: "", accounts: [ImportedAccount(name: "PayPal")])).first?.kind == .wallet && AccountKind.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
        check("only PayPal is read by itself", BankSite(url: URL(string: "https://www.paypal.com/myaccount/activities/")!, name: "", accounts: []).isRead && !BankSite(url: URL(string: "https://paypal.com.example.org/")!, name: "", accounts: []).isRead
              && StatementPlan.suggestion(for: "Mein PayPal").contains("paypal.com"))
        browser.end()
        let left = (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("FinanzVault-") && !$0.lastPathComponent.hasPrefix("FinanzVault-zip") } ?? []
        check("no plain PDF is left on the disk", !left.contains { !((try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []).filter { $0.lowercased().hasSuffix("pdf") }.isEmpty }, left.map(\.lastPathComponent).joined(separator: " "))
        model.markLooked([giro.uid, card.uid])
        check("then nothing is due", model.dueStatements.isEmpty)

        (model.statements.status, model.statements.period) = (.open, .year(2026))
        check("filters work together", !model.statements.shown.isEmpty && model.statements.shown.allSatisfy { $0.sent == nil })
        model.statements.status = .sent
        check("and hide the rest", !model.statements.shown.contains { !before.contains($0.id) })
        model.statements.clearFilters()
        let whole = model.statements.shown.count, newest = model.statements.shown.first?.day ?? .now
        model.statements.period = .own(.span(newest, nil))
        let late = model.statements.shown.count
        model.statements.period = .own(.span(nil, Day.calendar.date(byAdding: .day, value: -1, to: newest)))
        check("statements can be limited to typed days", late > 0 && late + model.statements.shown.count == whole)
        model.statements.clearFilters()
        let fresh = model.statements.list.filter { !before.contains($0.id) }
        check("what came in is marked as new", !fresh.isEmpty && fresh.allSatisfy(model.statements.isNew))
        model.markSeen([fresh[0].id])
        model.statements.status = .new
        check("opening takes the dot away", !model.statements.isNew(model.statements.list.first { $0.id == fresh[0].id }!) && !model.statements.shown.contains { $0.id == fresh[0].id } && model.statements.shown.contains { $0.id == fresh[1].id })
        model.markSeen([fresh[0].id], false)
        check("and it can come back", model.statements.isNew(model.statements.list.first { $0.id == fresh[0].id }!))
        model.statements.clearFilters()
        let first = model.statements.list.first { !before.contains($0.id) }
        let picture = if let first { await model.statements.picture(of: first) } else { CGImage?.none }
        check("a page has a small picture", picture?.width == 264 && (picture?.height ?? 0) > 300)
        try? model.statements.remove(Set(model.statements.list.map(\.id)).subtracting(before))
        model.statements.plans = [:]
        model.deleteAccount(giro.uid); model.deleteAccount(card.uid)
    }

    /// Transfers against the practice bank: the usual way, a wrong name, stopping, and a lost connection.
    static func payments(_ model: AppModel) async {
        let practice = PracticeBank(statement: "", balance: 0, openChecks: 1)
        BankRun.testSend = await practice.send
        defer { BankRun.testSend = nil; BankSafe.access = nil; BankSafe.pin = nil; BankSafe.payments = []; for name in ["templates", "outbox", "planned"] { BankSafe.drop(name) }; model.desk.load() }
        let account = Account(name: "Zahlkonto", bank: "Sparkasse", kind: .giro, openingCents: 100_000)
        model.context.insert(account)
        model.save()
        var access = BankAccess()
        (access.login.product, access.login.address, access.login.bankCode, access.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika")
        access.links = [PracticeBank.iban: .init(account: account.uid), PracticeBank.savings: .init()]
        BankSafe.access = access
        let id = account.uid
        @MainActor func wait(_ run: PaymentRun, _ fits: (PaymentRun.Step) -> Bool) async -> Bool {
            for _ in 0..<300 { if fits(run.step) { return true }; try? await Task.sleep(for: .seconds(0.05)) }
            return false
        }
        func new(_ cents: Int) -> Payment { Payment(payee: "Bäckerei Übung", iban: PracticeBank.savings, cents: cents, purpose: "Brötchen") }
        func isReview(_ s: PaymentRun.Step) -> Bool { switch s { case .review, .refused: true; default: false } }
        func isUnclear(_ s: PaymentRun.Step) -> Bool { if case .unclear = s { true } else { false } }
        func isApproval(_ s: PaymentRun.Step) -> Bool { if case .approve = s { true } else { false } }

        let run = PaymentRun(model: model)
        check("only fetched accounts can pay", run.sources(model.fetch(Account.self)).map(\.iban) == [PracticeBank.iban])
        run.start(new(100), from: PracticeBank.iban, pin: PracticeBank.pin)
        _ = await wait(run, isReview)
        check("a bank without transfers says so", run.problem?.contains("Überweisungen") == true && PaymentLog.entries.isEmpty)

        await practice.pay(.init())
        run.start(new(1_250), from: PracticeBank.iban, pin: PracticeBank.pin)
        check("a transfer goes through", await wait(run) { if case .done = $0 { true } else { false } }, run.problem ?? "")
        check("the bank got it once", await practice.transfers.count == 1 && run.isMatch)
        check("it is noted and pending", PaymentLog.entries.first?.state == .sent && model.fetch(Pending.self).contains { $0.accountID == id && $0.cents == -1_250 } && !model.fetch(Booking.self).contains { $0.accountID == id })
        check("the same again is noticed", PaymentLog.twin(of: new(1_250))?.state == .sent && PaymentLog.twin(of: new(1_251)) == nil)
        // Its record: printed, or sent to Paperless.
        if let entry = PaymentLog.entries.first {
            let record = model.record(of: entry), text = StatementBook.text(record.pdf())
            check("the record says what was sent", ["Bäckerei", "12,50", IBAN.format(PracticeBank.savings), "kein Beleg der Bank"].allSatisfy { part in text.contains(part) || text.contains(part.replacingOccurrences(of: "ä", with: "ae")) } && record.file.hasSuffix(".pdf"), text)
            let none = await model.fileTransfer(entry)
            check("without Paperless it says so", !none.isThere && none.text == AppModel.needsPaperless)
            var paper = Paperless()
            (paper.address, paper.token, paper.type, paper.transferType) = ("http://nas:8000", "abc", 1, 7)
            PaperlessSafe.access = paper
            PaperlessSafe.testSend = { request in
                let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let isRight = body.contains("name=\"document_type\"\r\n\r\n7\r\n") && body.contains("%PDF")
                return (Data((request.httpMethod == "POST" ? isRight ? "\"eins\"" : "" : #"[{"status":"SUCCESS"}]"#).utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let sent = await model.fileTransfer(entry)
            check("Paperless takes the record", sent.isThere && PaymentLog.entries.first?.filed != nil && model.desk.sent.first?.filed != nil, sent.text)
            (PaperlessSafe.access, PaperlessSafe.testSend) = (nil, nil)
        }
        check("the payee is known next time", PaymentLog.payees.map(\.iban) == [PracticeBank.savings])

        var rules = PracticeBank.Paying(check: "RVNM")
        await practice.pay(rules)
        for (answer, count) in [("no", 1), ("yes", 2)] {
            run.start(new(2_000), from: PracticeBank.iban, pin: PracticeBank.pin)
            check("a wrong name asks first", await wait(run) { if case .payee(let c) = $0 { c.result == .different } else { false } })
            if answer == "no" {
                // On a phone, the approval happens in another app.
                model.sheet = .payment
                model.lockAfterLeaving(120)
                check("the app does not lock in the middle of a transfer", model.phase == .unlocked && model.locksLater && model.isBanking)
                (model.locksLater, model.sheet) = (false, nil)
            }
            run.reply(answer)
            _ = await wait(run) { if case .done = $0 { true } else { isReview($0) } }
            check("and \(answer) counts", await practice.transfers.count == count && PaymentLog.entries.first?.state == (answer == "no" ? .refused : .sent))
        }

        // Refused in the bank's app: a clear no.
        var no = PracticeBank.Paying()
        no.refuses = true
        await practice.pay(no)
        run.start(new(2_500), from: PracticeBank.iban, pin: PracticeBank.pin)
        check("a refused transfer says so", await wait(run) { if case .refused = $0 { true } else { false } } && PaymentLog.entries.first?.state == .refused)
        let missing = (CategorySymbols.groups.flatMap(\.symbols) + SidebarItem.allCases.flatMap { page in IconPack.allCases.map { $0.symbol(for: page) } }).filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        check("every symbol exists", missing.isEmpty, missing.joined(separator: ", "))

        // Instant, later, and again and again.
        await practice.pay(.init())
        check("the bank's offer is known", run.offer.instant || BankSafe.access?.offers?[PracticeBank.iban]?.instant == true)
        let soon = Day.calendar.date(byAdding: .day, value: 5, to: Day.calendar.startOfDay(for: .now))!, fifteenth = Day.calendar.nextDate(after: soon, matching: DateComponents(day: 15), matchingPolicy: .nextTime)!
        for (kind, code, isPending) in [(PaymentKind.instant, "HKIPZ", true), (.on(soon), "HKCSE", false), (.standing(.init(first: fifteenth, rhythm: .monthly)), "HKCDE", false)] {
            let waiting = model.fetch(Pending.self).count
            run.start(Payment(payee: "Bäckerei", iban: PracticeBank.savings, cents: 700, purpose: "", kind: kind), from: PracticeBank.iban, pin: PracticeBank.pin)
            check("\(code) goes through", await wait(run) { if case .done(let r) = $0 { r.hasArrived == isPending } else { isReview($0) && run.problem != nil } } && run.problem == nil, run.problem ?? "")
            check("\(code) reached the bank", await practice.kinds.last?.hasPrefix(code) == true)
            check("\(code) is pending only when the money moves now", model.fetch(Pending.self).count == waiting + (isPending ? 1 : 0))
        }

        // Outbox, templates, and what waits at the bank.
        let desk = model.desk
        desk.load()
        check("orders for later show at once", desk.next.count == 2 && desk.next.allSatisfy { !$0.order.isConfirmed })
        try? desk.save(PaymentTemplate(payee: "Vermieter", iban: PracticeBank.savings, purpose: "Miete", cents: 85_000))
        try? desk.save(PaymentTemplate(payee: "Arzt", iban: PracticeBank.savings, purpose: "Rechnung"))
        check("templates are kept in order", desk.templates.map(\.payee) == ["Arzt", "Vermieter"])
        let others = desk.payees.count
        try? desk.savePayee(" Oma ", IBAN.format(PracticeBank.savings))
        try? desk.savePayee("Oma Erika", PracticeBank.savings)
        try? desk.savePayee("Falsch", "DE00123")
        check("a payee is saved once per IBAN", desk.payees.count == others + 1 && desk.savedPayee(PracticeBank.savings)?.payee == "Oma Erika")
        if let saved = desk.savedPayee(PracticeBank.savings) {
            let draft = PaymentRun.Draft(saved)
            check("and fills only name and IBAN", draft.payee == "Oma Erika" && IBAN.clean(draft.iban) == PracticeBank.savings && draft.amount.isEmpty && draft.purpose.isEmpty)
            try? desk.remove(template: saved.id)
        }
        await slips(model)
        check("removing it leaves the templates", desk.templates.map(\.payee) == ["Arzt", "Vermieter"])
        let already = await practice.transfers.count
        try? desk.save(OutboxItem(payment: Payment(payee: "Später", iban: PracticeBank.savings, cents: 1_111, purpose: "Korb", kind: .on(soon)), from: PracticeBank.iban))
        let parked = desk.outbox[0], count = await practice.transfers.count
        check("the outbox sends nothing by itself", desk.outbox.count == 1 && count == already && PaymentLog.entries.first?.payment.cents != 1_111, "\(count)")
        let draft = PaymentRun.Draft(parked)
        check("a parked payment comes back as it was", draft.payment.isTwin(of: parked.payment) && draft.payment.purpose == "Korb" && draft.from == PracticeBank.iban)
        run.outbox = parked.id
        run.start(draft.payment, from: draft.from, pin: PracticeBank.pin)
        _ = await wait(run) { if case .done = $0 { true } else { isReview($0) } }
        run.outbox = nil
        check("once sent it leaves the outbox", desk.outbox.isEmpty && run.problem == nil, run.problem ?? "")

        let fetch = BankRun(model: model)
        fetch.wantsPlanned = true
        fetch.start(pin: PracticeBank.pin, keep: false)
        for _ in 0..<200 where !fetch.isOver && fetch.problem == nil { try? await Task.sleep(for: .seconds(0.05)) }
        check("the bank's list replaces ours", desk.planned.count == 3 && desk.planned.allSatisfy(\.isConfirmed) && desk.asked != nil, fetch.problem ?? "\(desk.planned.count)")
        check("each order knows its next day", desk.next.map(\.day) == [soon, soon, fifteenth])
        model.lock()
        check("locking empties the desk", desk.templates.isEmpty && desk.next.isEmpty)
        try? await model.unlock(password: TestRun.password)
        check("unlocking brings it back", desk.templates.count == 2 && desk.next.count == 3)

        // Stopped while the approval waits.
        rules = .init()
        await practice.pay(rules)
        await practice.setOpenChecks(1_000)
        run.start(new(3_000), from: PracticeBank.iban, pin: PracticeBank.pin)
        check("the first approval is the sign-in", await wait(run, isApproval) && !run.isSending)
        await practice.setOpenChecks(0)
        _ = await wait(run) { _ in run.isSending }
        await practice.setOpenChecks(1_000)
        _ = await wait(run, isApproval)
        check("the entry is there before the end", PaymentLog.entries.first?.state == .sending)
        run.cancel()
        check("stopping then is unclear", await wait(run, isUnclear) && PaymentLog.unclear.count == 1)
        check("and is remembered", PaymentLog.twin(of: new(3_000))?.state == .unclear)
        PaymentLog.tidy()
        check("removing the access keeps it", PaymentLog.unclear.count == 1)

        // The last answer gets lost although the money is gone.
        await practice.setOpenChecks(0)
        (rules.breaks, rules.recovers) = ("approval", true)
        await practice.pay(rules)
        let before = await practice.transfers.count
        let other = PaymentRun(model: model)
        other.start(new(4_000), from: PracticeBank.iban, pin: PracticeBank.pin)
        check("a lost answer is unclear, not repeated", await wait(other, isUnclear) && PaymentLog.unclear.count == 2)
        check("the bank got that one once", await practice.transfers.count == before + 1)

        // Left behind by a crash.
        try? PaymentLog.begin(new(5_000), from: PracticeBank.iban)
        _ = PaymentRun(model: model)
        check("after a crash it is unclear", PaymentLog.entries.first?.state == .unclear)
        check("the PIN and the payments are not in the database", (try? JSONEncoder().encode(Archive(from: model.context))).map { !String(decoding: $0, as: UTF8.self).contains(PracticeBank.savings) } == true)
        model.deleteAccount(id)
    }

    /// Fills the slip from pictures made here: a bill with text, a QR code, and a PDF.
    static func slips(_ model: AppModel) async {
        let run = PaymentRun(model: model), scan = SlipScan(), iban = PracticeBank.savings
        func png(_ image: NSImage) -> Data { image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) ?? Data() }
        let bill = NSImage(size: NSSize(width: 1000, height: 600), flipped: true) { box in
            NSColor.white.setFill(); box.fill()
            for (i, line) in ["Empfänger: Handwerk Muster", "IBAN: \(IBAN.format(iban))", "Gesamtbetrag 249,90 €", "Verwendungszweck: Rechnung 118"].enumerated() {
                (line as NSString).draw(at: NSPoint(x: 40, y: 60 + 110 * i), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            }
            return true
        }
        await scan.read(.file(png(bill)), into: run)
        let d = run.draft
        check("a photo of a bill fills the slip", d.payee == "Handwerk Muster" && IBAN.clean(d.iban) == iban && d.payment.cents == 24_990 && d.purpose == "Rechnung 118", "\(d.payee) | \(d.iban) | \(d.amount) | \(d.purpose)")
        check("and sends nothing", { if case .form = run.step { !run.isBusy } else { false } }())
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(Data("BCD\n002\n1\nSCT\n\nMuster GmbH\n\(iban)\nEUR12.34\n\n\nBeitrag\n".utf8), forKey: "inputMessage")
        let code = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { box in
            NSColor.white.setFill(); box.fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            if let out = filter?.outputImage { NSImage(cgImage: CIContext().createCGImage(out, from: out.extent)!, size: .zero).draw(in: box.insetBy(dx: 100, dy: 100)) }
            return true
        }
        await scan.read(.file(png(code)), into: run)
        check("so does the code on a bill", run.draft.payee == "Muster GmbH" && run.draft.payment.cents == 1_234 && run.draft.purpose == "Beitrag", scan.news)
        let pdf = PDFDocument()
        if let page = PDFPage(image: bill) { pdf.insert(page, at: 0) }
        run.draft = .init()
        await scan.read(.file(pdf.dataRepresentation() ?? Data()), into: run)
        check("and a scanned PDF", IBAN.clean(run.draft.iban) == iban && run.draft.payment.cents == 24_990, "\(run.draft.iban) | \(run.draft.amount)")
        let before = run.draft.payment.cents
        await scan.read(.text("Nur ein Gruß"), into: run)
        check("a text without details changes nothing", scan.isWarning && run.draft.payment.cents == before)
    }

    /// A bank through PSD2, with a service made up here: connecting, fetching, fetching again.
    static func openBanking(_ model: AppModel) async {
        let kind: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let key = SecKeyCreateRandomKey(kind as CFDictionary, nil), let der = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return check("a test key is made", false) }
        let iban = "DE02120300000000202051", day = Day.text(.now.addingTimeInterval(-3 * 86_400)).split(separator: ".").reversed().joined(separator: "-")
        let entry = "{\"status\":\"BOOK\",\"credit_debit_indicator\":\"DBIT\",\"transaction_amount\":{\"currency\":\"EUR\",\"amount\":\"12.99\"},\"booking_date\":\"\(day)\",\"creditor\":{\"name\":\"Musterladen\"},\"remittance_information\":[\"Einkauf\"]}"
        OpenBankingLine.testSend = { request in
            let path = request.url?.path() ?? ""
            let text = path.hasSuffix("aspsps") ? "{\"aspsps\":[{\"name\":\"Übungsbank PSD2\",\"country\":\"DE\",\"maximum_consent_validity\":15552000}]}"
                : path.hasSuffix("auth") ? "{\"url\":\"https://bank.example/anmelden\"}"
                : path.hasSuffix("sessions") ? "{\"session_id\":\"s1\",\"access\":{\"valid_until\":\"2099-01-01T00:00:00Z\"},\"accounts\":[{\"uid\":\"u1\",\"product\":\"PSD2-Konto\",\"account_id\":{\"iban\":\"\(iban)\"}}]}"
                : path.hasSuffix("balances") ? "{\"balances\":[{\"balance_type\":\"CLBD\",\"balance_amount\":{\"currency\":\"EUR\",\"amount\":\"100.00\"}}]}" : "{\"transactions\":[\(entry)],\"continuation_key\":null}"
            return (Data(text.utf8), 200)
        }
        defer { OpenBankingLine.testSend = nil; OpenBankingAccess.saved = nil; model.sheet = nil }
        var access = OpenBankingAccess()
        (access.app, access.pem) = (UUID().uuidString.lowercased(), "-----BEGIN RSA PRIVATE KEY-----\n\(der.base64EncodedString())\n-----END RSA PRIVATE KEY-----")
        OpenBankingAccess.saved = access
        @MainActor func wait(_ run: OpenBankingRun, _ fits: (OpenBankingRun.Step) -> Bool) async -> Bool {
            for _ in 0..<200 { if fits(run.step) { return true }; try? await Task.sleep(for: .seconds(0.02)) }
            return false
        }
        let run = OpenBankingRun(model: model)
        run.loadBanks()
        var bank: OpenBank?
        check("the banks for PSD2 are listed", await wait(run) { if case .banks(let list) = $0 { bank = list.first; return true } else { return false } })
        for _ in 0..<100 where run.isBusy { try? await Task.sleep(for: .seconds(0.01)) }
        guard let bank else { return }
        run.open(bank)
        check("the page of the bank opens", await wait(run) { if case .page = $0 { true } else { false } })
        try? await Task.sleep(for: .seconds(0.1))
        check("other pages are left alone", !run.leads(to: URL(string: "https://bank.example/weiter?code=x")!))
        check("the way back is recognized", run.leads(to: URL(string: "\(OpenBankingAccess.standardAddress)?state=\(run.state)&code=c1")!))
        check("the bank is connected", await wait(run) { if case .connected = $0 { true } else { false } } && OpenBankingAccess.saved?.connections.first?.links.first?.account.iban == iban)
        try? await Task.sleep(for: .seconds(0.1))
        run.fetch("s1")
        for _ in 0..<200 where model.sheet == nil { try? await Task.sleep(for: .seconds(0.02)) }
        guard case .importing(let draft) = model.sheet else { return check("the preview comes", false) }
        model.sheet = nil
        let plans = model.plans(for: draft)
        check("the preview has the booking and the balance", plans.count == 1 && plans[0].fresh.map(\.cents) == [-1_299] && plans[0].balance == "100,00", "\(plans.first?.balance ?? "")")
        _ = try? model.take(plans, categories: false)
        model.noteOpenBanking("s1", plans)
        let made = model.fetch(Account.self).first { $0.iban == iban }
        check("the account has the balance of the bank", made.map { model.ledger.balance(of: $0) } == 10_000 && OpenBankingAccess.saved?.connections.first?.links.first?.target == made?.uid)
        let again = OpenBankingRun(model: model)
        again.fetch("s1")
        check("fetching again brings nothing twice", await wait(again) { if case .done = $0 { true } else { false } } && model.sheet == nil)
        if let made {
            let before = model.place
            model.place = .account(made.uid)
            model.fetchFromBank()
            check("this account is fetched there, not from the savings bank", model.sheet?.id.hasPrefix("openBanking") == true)
            model.sheet = nil
            // The savings bank has it, too: FinTS goes first until the person says otherwise.
            var bank = BankAccess()
            (bank.login.product, bank.login.address, bank.login.bankCode, bank.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika")
            bank.links = [iban: .init(account: made.uid)]
            BankSafe.access = bank
            defer { BankSafe.access = nil; model.fetchQueue = [] }
            check("the account says nothing when both ways are ready", model.routeNote(.bank, for: made) == nil && model.routeNote(.psd2, for: made) == nil)
            check("both ways are there, and FinTS goes first", model.routes.map(\.hasBoth) == [true] && !model.usesPSD2(made) && model.openConnection == nil)
            let quiet = OpenBankingRun(model: model)
            quiet.fetch("s1")
            check("then PSD2 leaves the account alone", await wait(quiet) { if case .done(let text) = $0 { text.contains("FinTS") } else { false } } && model.sheet == nil)
            model.setRoute(.psd2, of: [made.uid])
            model.fetchFromBank()
            check("chosen, it comes by PSD2", model.sheet?.id.hasPrefix("openBanking") == true && model.usesPSD2(made))
            model.sheet = nil
            let copy = (try? JSONEncoder().encode(Archive(from: model.context))).flatMap { try? Archive.read($0) }
            check("the choice is saved for all devices", copy?.accounts.first { $0.uid == made.uid }?.route == "psd2" && copy?.accounts.filter { $0.route != nil }.count == 1)
            model.place = .page(.overview)
            model.fetchFromBank()
            check("with nothing left for FinTS only PSD2 is asked", model.sheet?.id.hasPrefix("openBanking") == true && model.fetchQueue.isEmpty, model.sheet?.id ?? "")
            model.sheet = nil
            let other = Account(name: "Nur FinTS", bank: "", kind: .giro, openingCents: 0)
            model.context.insert(other); model.save()
            bank.links["DE89370400440532013000"] = .init(account: other.uid); BankSafe.access = bank
            model.fetchFromBank()
            check("with both, one comes after the other", model.sheet?.id == "bank" && model.fetchQueue == ["s1"])
            model.sheet = nil
            model.setRoute(.psd2, of: [other.uid])
            check("PSD2 without a connection is said, and FinTS goes on", !model.usesPSD2(other) && model.routeNote(.psd2, for: other)?.text.contains("Bis dahin läuft FinTS") == true)
            model.setRoute(.bank, of: [other.uid])
            model.nextFetch()
            check("and then PSD2", model.sheet?.id.hasPrefix("openBanking") == true && model.fetchQueue.isEmpty)
            model.sheet = nil
            model.fetchEverything(byItself: true)
            check("a start of the app does not use up the looks of a day", model.sheet?.id == "bank" && model.fetchQueue.isEmpty)
            model.sheet = nil
            if var late = OpenBankingAccess.saved {
                late.connections[0].until = .now.addingTimeInterval(-60); OpenBankingAccess.saved = late
                check("when the approval is over, FinTS steps in", model.routeNote(.psd2, for: made)?.text.contains("abgelaufen") == true && !model.usesPSD2(made) && model.routes.first?.isOver == true)
                late.connections[0].until = .now.addingTimeInterval(86_400); OpenBankingAccess.saved = late
            }
            let share = try? AccessShare.here()
            check("key and connection go to the other devices, the PIN does not", share?.key?.pem.contains("PRIVATE KEY") == true && share?.connections.count == 1 && share?.links.count == 2)
            model.deleteAccount(other.uid)
            (model.sheet, model.place) = (nil, before)
            model.deleteAccount(made.uid)
        }
        check("the key is in no file", (try? JSONEncoder().encode(Archive(from: model.context))).map { !String(decoding: $0, as: UTF8.self).contains("PRIVATE KEY") } == true)
    }

    /// The whole fetch against the practice bank: approval, accounts, duplicates, and a refused PIN.
    static func bank(_ model: AppModel) async {
        let day = Day.calendar.startOfDay(for: Day.calendar.date(byAdding: .day, value: -3, to: .now)!)
        let one = ImportedBooking(date: day, payee: "Bäckerei Übung", purpose: "Zwei Brote", cents: -1_251)
        let two = ImportedBooking(date: day, payee: "Arbeit AG", purpose: "Gehalt", cents: 200_003)
        let practice = PracticeBank(statement: PracticeBank.mt940([one, one, two], opening: 0), balance: 197_501)
        BankRun.testSend = await practice.send
        defer { BankRun.testSend = nil; BankSafe.access = nil; BankSafe.pin = nil }
        let account = Account(name: "Übungskonto", bank: "Sparkasse", kind: .giro, openingCents: 0)
        account.iban = PracticeBank.iban
        model.context.insert(account)
        // Known from FinanzView with another text, and one typed in by hand.
        model.add([ImportedBooking(date: day, payee: "BAECKEREI", purpose: "", cents: -1_251)], to: account.uid)
        @MainActor func bookings() -> [Booking] { model.fetch(Booking.self).filter { $0.accountID == account.uid } }
        var login = BankLogin()
        (login.product, login.address, login.bankCode, login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika")

        @MainActor func wait(_ run: BankRun, _ fits: (BankRun.Step) -> Bool) async -> Bool {
            for _ in 0..<200 { if fits(run.step) { return true }; try? await Task.sleep(for: .seconds(0.05)) }
            return false
        }
        let run = BankRun(model: model)
        if case .setup = run.step { check("without an access the bank asks for one", true) } else { check("without an access the bank asks for one", false) }
        run.saveSetup(login)
        run.start(pin: "falsch", keep: true)
        _ = await wait(run) { if case .pin = $0 { true } else { false } }
        check("a wrong PIN is told and not kept", run.problem?.contains("9942") == true && BankSafe.pin == nil)
        run.start(pin: PracticeBank.pin, keep: true)
        check("the approval is shown", await wait(run) { if case .approve(let c) = $0 { c.isDecoupled && c.medium == "iPhone" } else { false } })
        check("new accounts are asked for", await wait(run) { if case .link(let list) = $0 { list.count == 2 } else { false } })
        check("the IBAN finds the account", run.choices[PracticeBank.iban] == .existing(account.uid) && run.choices[PracticeBank.savings] == .skip)
        run.choices[PracticeBank.savings] = .new
        check("a new account is called as at the bank", run.names[PracticeBank.savings] == "Sparkonto")
        guard case .link(let list) = run.step, let first = list.first(where: { $0.iban == PracticeBank.savings }) else { return check("the accounts are there", false) }
        var twin = first
        twin.iban = "DE02120300000000202051"
        check("two with one name get the end of their number", BankRun.names([first, twin]).values.sorted() == ["Sparkonto 2051", "Sparkonto 5678"])
        run.names[PracticeBank.savings] = "Urlaubskasse"
        run.reply("")
        var results: [BankResult] = []
        for _ in 0..<200 where model.fetching.isEmpty { if case .preview = run.step { break }; try? await Task.sleep(for: .milliseconds(1)) }
        check("the account turns while it is fetched", model.fetching == [account.uid])
        check("the preview comes", await wait(run) { if case .preview(let r) = $0 { results = r; return true } else { return false } })
        check("known bookings are left out", results.first?.fresh.count == 2 && results.first?.skipped == 1, "\(results.first?.fresh.count ?? -1)")
        try? await Task.sleep(for: .seconds(0.1))
        check("then it stands still", model.fetching.isEmpty)
        check("nothing is saved before", bookings().count == 1)
        check("the balances agree", results.first?.bank == 197_501 && results.first?.ours == 197_501)
        let accounts = model.fetch(Account.self).count
        run.take(results)
        check("taking over adds the new ones", bookings().count == 3 && bookings().map(\.cents).reduce(0, +) == 197_501)
        check("what the bank says is stored, also for the booking from before", bookings().allSatisfy { $0.valueDay != nil && $0.bankKind == "Buchung" }, bookings().map { "\($0.bankKind) \($0.valueDay != nil)" }.joined(separator: ", "))
        if let one = bookings().first { check("and it survives the file", Booking(Archive.BookingRecord(one)).details == one.details) }
        let saved = model.fetch(Account.self).first { $0.iban == PracticeBank.savings }
        check("a new account starts with the bank's balance", model.fetch(Account.self).count == accounts + 1 && saved?.openingCents == 250_000)
        check("the person can give it another name", saved?.name == "Urlaubskasse" && saved?.kind == AccountKind.savings.rawValue && saved?.bank.isEmpty == false, "\(saved?.name ?? "") \(saved?.kind ?? "") \(saved?.bank ?? "")")
        check("the name at the bank is remembered", saved.flatMap(model.originalName) == "Sparkonto" && model.originalName(of: account) == "Girokonto")
        check("the PIN is kept on request", BankSafe.pin == PracticeBank.pin)

        // A clean start: only the bookings go, and the next fetch brings back all of them, not two weeks.
        let others = model.fetch(Booking.self).count - bookings().count, categories = model.fetch(SpendCategory.self).count
        account.openingCents = 77
        BankSafe.access?.links[PracticeBank.iban]?.fetched = .now
        check("bookings of one account are deleted", (try? model.deleteBookings(of: [account.uid])) == 3 && bookings().isEmpty)
        check("everything else stays", model.fetch(Booking.self).count == others && model.fetch(Account.self).count == accounts + 1 && model.fetch(SpendCategory.self).count == categories)
        check("a copy was kept before", (try? FileManager.default.contentsOfDirectory(atPath: Store.url.deletingLastPathComponent().path))?.contains { $0.hasPrefix("Vor dem Löschen") } == true)
        _ = try? model.deleteBookings(of: [account.uid], resetsBalance: true)
        check("the opening balance goes to zero on request", account.openingCents == 0 && Ledger(model.fetch(Booking.self), []).balance(of: account) == 0)
        account.openingCents = 77
        let restart = BankRun(model: model)
        restart.start(pin: PracticeBank.pin, keep: true)
        var refetched: [BankResult] = []
        _ = await wait(restart) { if case .preview(let r) = $0 { refetched = r; return true } else { return false } }
        check("an emptied account is fetched from the start", refetched.first?.fresh.count == 3 && refetched.first?.ours == 197_501, "\(refetched.first?.fresh.count ?? -1)")
        restart.take(refetched)
        check("its opening balance fits the bank", model.ledger.opening(of: account) == 0 && account.openingCents == 0 && bookings().count == 3)

        // The opening balance is off, as after a file that begins in the middle.
        func again() async -> (BankRun, BankResult?) {
            let run = BankRun(model: model)
            run.start(pin: PracticeBank.pin, keep: true)
            var found: BankResult?
            _ = await wait(run) { if case .preview(let r) = $0 { found = r.first; return true } else { return false } }
            return (run, found)
        }
        func balance() -> Int { Ledger(model.fetch(Booking.self), []).balance(of: account) }
        (account.bankDay, account.openingCents) = (nil, -8_054)
        model.save()
        let (low, lowResult) = await again()
        check("a wrong opening balance is noticed", lowResult?.differs == true && lowResult?.ours == 189_447 && lowResult?.doubts.isEmpty == true, "\(lowResult?.ours ?? 0) \(lowResult?.doubts.count ?? -1)")
        if case .preview(let r) = low.step { low.take(r) }
        check("the balance of the bank is taken without asking", account.openingCents == 0 && balance() == 197_501 && bookings().count == 3)
        // A booking the bank does not know.
        if let last = bookings().map(\.date).max() {
            let extra = Booking(ImportedBooking(date: last, payee: "Doppelt", purpose: "", cents: -8_054), account: account.uid, category: nil)
            model.context.insert(extra); model.save()
            let (run, found) = await again()
            check("a booking the bank does not know is found", found?.doubts.first?.id == extra.uid && found?.doubts.first?.solves == true && balance() == 197_501, "\(found?.doubts.map(\.booking.name) ?? [])")
            run.change(PracticeBank.iban) { $0.removing = [extra.uid] }
            if case .preview(let r) = run.step { run.take(r) }
            check("it goes, the others stay, and a copy is kept", bookings().count == 3 && balance() == 197_501 && account.openingCents == 0
                && (try? FileManager.default.contentsOfDirectory(atPath: Store.url.deletingLastPathComponent().path))?.contains { $0.hasPrefix("Vor Angleichen") } == true)
        }

        // A credit card at the same bank: first the bank refuses, then it answers.
        let paid = ImportedBooking(date: day, payee: "Hotel Übung", purpose: "Wien", cents: -12_345)
        for (answer, works) in [("", false), (PracticeBank.cards([paid], balance: -20_000), true)] {
            // Pending ones come along, and each fetch replaces the ones before.
            let open = works ? [ImportedBooking(date: .now, payee: "Neu", purpose: "Karte", cents: -200)] : [one, two]
            BankRun.testSend = await PracticeBank(statement: PracticeBank.mt940([one, one, two], opening: 0), balance: 197_501, card: answer, pending: PracticeBank.mt942(open)).send
            let cards = BankRun(model: model)
            cards.start(pin: PracticeBank.pin, keep: true)
            var card: BankAccount?
            check("a new card is asked for", await wait(cards) { if case .link(let list) = $0 { card = list.last; return true } else { return false } } && card?.isCard == true)
            if let card { cards.choices[card.id] = .new }
            cards.reply("")
            var found: [BankResult] = []
            _ = await wait(cards) { if case .preview(let r) = $0 { found = r; return true } else { return false } }
            if works {
                check("a card brings bookings and balance", found.last?.fresh == [paid] && found.last?.bank == -20_000)
                cards.take(found)
                let new = model.fetch(Account.self).first { $0.name == "Visa Karte" }
                check("a card becomes a credit card account", new?.kind == AccountKind.card.rawValue && new?.openingCents == -7_655)
                check("a fetch replaces the pending ones", model.fetch(Pending.self).map(\.payee) == ["Neu"])
                check("the card number is not in the database", (try? JSONEncoder().encode(Archive(from: model.context))).map { !String(decoding: $0, as: UTF8.self).contains(PracticeBank.cardNumber) } == true)
            } else {
                check("a refused card does not stop the accounts", found.first?.isFetched == true && found.last?.isFetched == false && found.last?.notes.isEmpty == false)
                BankSafe.access?.links[PracticeBank.cardNumber] = nil
                let before = model.ledger.balance(of: account)
                cards.take(found)
                check("pending transactions are kept apart", model.fetch(Pending.self).map(\.cents).sorted() == [-1_251, 200_003] && model.ledger.balance(of: account) == before && bookings().count == 3)
            }
        }
        BankRun.testSend = await practice.send

        // The bank list from the settings.
        let file = Store.url.deletingLastPathComponent().appending(path: "liste.csv"), book = BankBook.shared
        try? Data("BLZ;Institut;PIN/TAN-Zugang URL\r\n99999999;Übungssparkasse;https://bank.example/fints30\r\n".utf8).write(to: file)
        book.load(file)
        check("the bank list is read and kept", book.list?.search("übungs").first?.address == login.address && BankBook().list == book.list)
        try? Data("Datum;Betrag".utf8).write(to: file)
        book.load(file)
        check("another file keeps the list", book.problem != nil && book.list?.banks.count == 1)
        var moved = BankSafe.access ?? BankAccess()
        let before = moved
        moved.take(before.login)
        check("saving the same access keeps its accounts", moved == before && !moved.links.isEmpty)
        moved.login.product = "NEU"
        moved.take(moved.login)
        check("a new number keeps them too", moved.links == before.links && moved.login.system == before.login.system)
        moved.take({ var l = before.login; l.user = "max"; return l }())
        func name(_ code: String) -> String? { var l = BankLogin(); l.bankCode = code; return BankBook.shared.name(for: l, model) }
        check("the bank has a name, an unknown one has none", name(PracticeBank.bankCode) != nil && name("00000000") == nil)
        check("another user starts anew", moved.links.isEmpty && moved.login.system == nil && BankSafe.pin == nil)
        BankSafe.access = before

        let again = BankRun(model: model)
        again.start(pin: PracticeBank.pin, keep: false)
        check("a second time nothing is new", await wait(again) { if case .preview(let r) = $0 { r.allSatisfy(\.fresh.isEmpty) && r.count == 2 } else { false } })
        check("and the PIN is gone when not wanted", BankSafe.pin == nil)
        check("the bank only got reading requests", Set(await practice.orders).isSubset(of: ["HKIDN", "HKVVB", "HKSYN", "HKTAN", "HKTAB", "HKSPA", "HKSAL", "HKKAZ", "HKEND"]))
        // Fetching after the start.
        @MainActor func start() async { model.didFetchAtStart = false; await model.fetchAtStart() }
        @MainActor func closed() async -> Bool {
            for _ in 0..<200 { if model.sheet == nil { return true }; try? await Task.sleep(for: .seconds(0.05)) }
            return false
        }
        let old = try? JSONDecoder().decode(BankAccess.self, from: Data((try? JSONEncoder().encode(before)) ?? Data()))
        check("an access from before has no start setting", old?.atStart == nil && old?.login == before.login)
        await start()
        check("manual means nothing happens at the start", model.sheet == nil)
        BankSafe.access?.atStart = true
        await start()
        // The window makes its run when it appears.
        try? await Task.sleep(for: .seconds(0.8))
        let asks = await wait(BankRun.current ?? run) { if case .pin = $0 { true } else { false } }
        check("without a PIN the start asks for it", asks && model.sheet?.id == "bank")
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.8))
        BankSafe.access?.keepsPIN = true
        BankSafe.pin = PracticeBank.pin
        let ordersBefore = await practice.orders.count
        await start()
        let opened = model.sheet?.id == "bank"
        check("nothing new closes the window by itself", opened ? await closed() : false)
        check("and the bank was asked", await practice.orders.count > ordersBefore)
        await model.fetchAtStart()
        check("only once per start", model.sheet == nil)
        if let gone = bookings().first(where: { $0.cents == 200_003 }) { model.context.delete(gone) }
        await start()
        try? await Task.sleep(for: .seconds(0.8))
        let shows = await wait(BankRun.current ?? run) { if case .preview(let r) = $0 { r.first?.fresh.count == 1 } else { false } }
        check("something new waits for the person", shows && model.sheet != nil && bookings().count == 2)
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.8))
        let stopped = BankRun(model: model)
        stopped.start(pin: PracticeBank.pin, keep: false)
        stopped.cancel()
        try? await Task.sleep(for: .seconds(0.3))
        if case .preview = stopped.step { check("cancelling stops", false) } else { check("cancelling stops", stopped.problem == nil) }
        let content = (try? JSONEncoder().encode(Archive(from: model.context))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        // A kept PIN: the click fetches at once, and the window stays open to show the result.
        try? await Task.sleep(for: .seconds(0.8))
        BankSafe.access?.keepsPIN = true
        BankSafe.pin = PracticeBank.pin
        model.openBank()
        var direct = false
        for _ in 0..<200 { if let step = BankRun.current?.step, case .preview = step, model.sheet != nil { direct = true; break }; try? await Task.sleep(for: .seconds(0.05)) }
        check("with a kept PIN one click is enough", direct)
        try? await Task.sleep(for: .seconds(0.5))
        check("and the result stays on the screen", model.sheet?.id == "bank")
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.8))
        // A kept PIN that the bank refuses is tried once and never again.
        BankSafe.pin = "falsch"
        model.openBank()
        for _ in 0..<200 { if BankRun.current?.problem != nil { break }; try? await Task.sleep(for: .seconds(0.05)) }
        check("a refused PIN is forgotten", BankSafe.pin == nil && BankRun.current?.problem != nil)
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.8))
        model.openBank()
        try? await Task.sleep(for: .seconds(0.8))
        var waits = false
        if let step = BankRun.current?.step, case .pin = step { waits = BankRun.current?.isBusy == false && BankRun.current?.problem == nil }
        check("then the window waits for the person", waits)
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.6))
        check("the database has no bank access", !content.isEmpty && !content.contains("erika") && !content.contains(PracticeBank.pin))
        if let saved { model.context.delete(saved) }
        bookings().forEach(model.context.delete)
        model.context.delete(account)
        model.save()
    }

    /// The balance of the bank counts, whatever the bookings add up to.
    private static func bankBalance(_ model: AppModel, _ account: Account) {
        let was = model.ledger.balance(of: account), opening = account.openingCents, today = Day.calendar.startOfDay(for: .now)
        @MainActor func now() -> Int { model.ledger.balance(of: account) }
        model.setBankBalance(123_456, of: account.uid); model.save()
        check("the balance of the bank is taken over", now() == 123_456 && account.bankText != nil)
        model.add([.init(date: Day.parse("01.03.2019")!, payee: "Nachgetragen", purpose: "", cents: -5_000)], to: account.uid)
        check("an older booking does not move it", now() == 123_456)
        let ends = Analysis.monthEnds(model.ledger.list(of: account.uid).map(\.entry), opening: model.ledger.opening(of: account))
        check("the course ends at the balance of the bank", ends.last?.cents == 123_456)
        account.bankDay = Day.calendar.date(byAdding: .day, value: -1, to: today); model.save()
        model.add([.init(date: today, payee: "Heute", purpose: "", cents: -1_000)], to: account.uid)
        check("what comes later still counts", now() == 122_456)
        check("it survives the file", (try? Archive.read(JSONEncoder().encode(Archive(from: model.context))))?.accounts.first { $0.uid == account.uid }?.bankCents == 123_456)
        model.setBankBalance(DayBalance(date: Day.parse("01.01.2019")!, cents: 1), of: account.uid, newest: nil)
        check("an old file does not replace it", account.bankCents == 123_456)
        for booking in model.fetch(Booking.self) where booking.accountID == account.uid && ["Nachgetragen", "Heute"].contains(booking.payee) { model.context.delete(booking) }
        (account.bankCents, account.bankDay, account.openingCents) = (0, nil, opening)
        model.save()
        check("without the bank the bookings count again", now() == was)
    }

    /// Without a day typed in, the bookings tell when the card bills.
    private static func recognized(_ model: AppModel, _ card: Account, _ bills: [CardTerms.Statement]) {
        let days = (card.billingDay, card.dueDay)
        var added: [Booking] = []
        for bill in bills.dropFirst() {
            let paid = Day.calendar.date(byAdding: .day, value: 7, to: bill.period.end)!
            guard paid <= .now, bill.cents > 0 else { continue }
            let new = Booking(ImportedBooking(date: paid, payee: "ZAHLUNG ERHALTEN. BESTEN DANK", purpose: "", cents: bill.cents), account: card.uid, category: nil)
            model.context.insert(new); added.append(new)
        }
        (card.billingDay, card.dueDay) = (0, 0)
        model.save()
        let plan = card.plan(model.ledger), found = card.statements(model.ledger, count: 3)
        check("the bills are recognized from the bookings", !added.isEmpty && plan.isDetected && found.last?.cents == bills.last?.cents && found.last?.isSettled == true, "\(plan.terms?.billingDay ?? 0) \(found.map(\.cents)) \(bills.map(\.cents))")
        added.forEach(model.context.delete)
        (card.billingDay, card.dueDay) = days
        model.save()
    }

    /// Files from other apps, through the same steps as the window.
    private static func files(_ model: AppModel) async {
        @MainActor func bookings(_ id: UUID?) -> [Booking] { model.fetch(Booking.self).filter { $0.accountID == id } }
        let day = Day.parse("03.03.2019")!, old = Set(model.fetch(Account.self).map(\.uid)), oldCategories = Set(model.fetch(SpendCategory.self).map(\.uid))
        let own = Account(name: "Importtest", bank: "", kind: .giro, openingCents: 500)
        own.iban = "DE02 1203 0000 0000 2020 51"
        model.context.insert(own)
        // Already there with the text another source gave it.
        model.add([ImportedBooking(date: day, payee: "MARKT AM ECK//KOELN", purpose: "Karte", cents: -1000)], to: own.uid)

        let outbank = "#;Konto;Datum;Valuta;Betrag;Währung;Name;Zweck;Kategorie;Unterkategorie;Tags;Notiz\n"
            + "1;DE02120300000000202051;03.03.19;03.03.19;-10,00;EUR;Markt;Brot;Essenstest;Marktstand;#eins #zwei;\n"
            + "2;DE02120300000000202051;04.03.19;04.03.19;-20,00;EUR;Markt;Käse;Essenstest;Marktstand;#eins #zwei;Hinweis\n"
            + "3;DE02500105170137075030;04.03.19;04.03.19;30,00;EUR;Ich;Sparen;Finanzen;Umbuchung;;\n"
        let read = await AppModel.read([(name: "Export.csv", data: Data(outbank.utf8))])
        guard let file = read.file else { check("a file from Outbank can be read", false, read.problems.joined()); return }
        var plans = model.plans(for: file)
        check("the IBAN finds the account", plans.map(\.target) == [.existing(own.uid), .new])
        check("a booking from another source is not doubled", plans.map(\.fresh.count) == [1, 1])
        plans[1].name = "Importtest zwei"
        plans[1].balance = "100,00"
        let done = (try? model.take(plans, categories: true)) ?? []
        check("import adds to both accounts", done.count == 2 && bookings(own.uid).count == 2)
        let new = model.fetch(Account.self).first { $0.name == "Importtest zwei" }
        check("a new account ends at the given balance", new.map { $0.openingCents + bookings($0.uid).reduce(0) { $0 + $1.cents } } == 10_000)
        check("a new account keeps its IBAN", new?.iban == "DE02500105170137075030")
        let categories = model.fetch(SpendCategory.self), cheese = bookings(own.uid).first { $0.cents == -2000 }
        check("import creates both category levels", CategoryTree(categories).path(of: cheese?.categoryID ?? UUID()) == "Essenstest › Marktstand")
        check("import keeps tags and notes", cheese?.tags == "eins, zwei" && cheese?.note == "Hinweis")
        check("a transfer stays a transfer", categories.first { $0.uid == bookings(new?.uid).first?.categoryID }?.isTransfer == true)
        check("the same file again brings nothing", model.plans(for: file).allSatisfy { $0.fresh.isEmpty && $0.filled == 0 })
        cheese?.valueDay = nil
        let again = model.plans(for: file)
        check("a file can bring a missing value day", again.map(\.filled) == [1, 0])
        _ = try? model.take(again, categories: false)
        check("the value day is filled in without a double", cheese?.valueDay.map(Day.text) == "04.03.2019" && bookings(own.uid).count == 2)

        let year = "Datum;Wertstellung;Kategorie;Name;Verwendungszweck;Konto;Bank;Betrag;Währung\n"
        func money(_ days: ClosedRange<Int>) -> (name: String, data: Data) {
            ("Alltag \(days.lowerBound).csv", Data((year + days.map { "\($0).05.2018;\($0).05.2018;Ganz anders;A;b;;;-\($0),00;EUR\n" }.joined()).utf8))
        }
        let two = await AppModel.read([money(1...4), money(3...6), (name: "bild.pdf", data: Data("%PDF".utf8))])
        check("a bad file among good ones is only a note", two.file?.accounts.count == 2 && two.file?.notes.count == 1)
        if let file = two.file {
            var plans = model.plans(for: file)
            check("the file gives a new account its name", plans.map(\.name) == ["Alltag 1", "Alltag 3"] && plans.allSatisfy { $0.target == .new })
            for i in plans.indices { plans[i].target = .existing(own.uid) }
            model.refresh(&plans)
            check("overlapping files do not double bookings", plans.map(\.fresh.count) == [4, 2])
            plans[1].target = .skip
            model.refresh(&plans)
            _ = try? model.take(plans, categories: false)
            check("skipped accounts add nothing", bookings(own.uid).count == 6)
            check("categories can stay out", !model.fetch(SpendCategory.self).contains { $0.name == "Ganz anders" })
            check("the bookings find their account again", model.plans(for: file).first?.target == .existing(own.uid))
        }
        let backup = await AppModel.read([(name: "backup.json", data: Data(SeedData.finanzView.utf8))])
        check("a FinanzView backup opens its own window", backup.backup != nil && backup.file == nil)

        for a in model.fetch(Account.self) where !old.contains(a.uid) { bookings(a.uid).forEach(model.context.delete); model.context.delete(a) }
        for c in model.fetch(SpendCategory.self) where !oldCategories.contains(c.uid) { model.context.delete(c) }
        model.save()
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if !ok { failures += 1 }
        print(ok ? "PASS \(name)" : "FAIL \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    /// Quits through NSApp.terminate, never exit(), and closes sheets first:
    /// an open sheet refuses terminate, and the run would wait forever.
    static func finish(code: Int32) {
        exitCode = code
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApp.terminate(nil)
    }
}
#endif

import FinanzVaultKit
#if os(macOS)
import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Screenshot mode for agents.
///   APP_STORE=/tmp/test.store APP_SNAPSHOT=/tmp/shots "~/Applications/FinanzVault Dev.app"/Contents/MacOS/FinanzVault
/// writes <page>-light.png and <page>-dark.png for every sidebar page, and
/// settings-<tab>-light.png and settings-<tab>-dark.png for every Settings tab, then quits.
/// Each PNG gets a <page>-<mode>-layout.json with the grid probes (tools/check-layout.swift).
/// APP_SNAPSHOT_PAGES=all,starred limits the pages. Add "settings" to include Settings.
/// Add APP_ACCENT=<id> to see the pages in another accent.
enum Snapshot {
    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["APP_SNAPSHOT"], !dir.isEmpty else { return }
        // Snapshots never run against the real database.
        guard Store.isOverridden else {
            print("SNAPSHOT refused: set APP_STORE to a file in /tmp")
            NSApp.terminate(nil)
            return
        }
        let only = env["APP_SNAPSHOT_PAGES"].map { Set($0.split(separator: ",").map(String.init)) }
        Task {
            // A sleeping display gives screencapture nothing. Declaring user
            // activity wakes it; the assertion keeps it on until the run quits.
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Snapshots" as CFString, kIOPMUserActiveLocal, &activity)
            var awake: IOPMAssertionID = 0
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Snapshots" as CFString, &awake)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? await Task.sleep(for: .seconds(1.5))
            // APP_SNAPSHOT_SIZE=960x640 shows how pages fit a small window.
            let size = (env["APP_SNAPSHOT_SIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
            if size.count == 2, let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                window.setFrameAutosaveName("")
                window.setContentSize(NSSize(width: size[0], height: size[1]))
                try? await Task.sleep(for: .seconds(0.5))
            }
            if only?.contains("rules") == true {
                NSApp.appearance = NSAppearance(named: .aqua)
                model.sidebar = .rules
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/rules-empty.png")
                @MainActor func id(_ name: String) -> UUID { model.fetch(SpendCategory.self).first { $0.name == name }?.uid ?? UUID() }
                model.saveRule(nil, name: "Tanken unterwegs", category: id("Tanken"), needsAll: true, conditions: [.init(field: .name, text: "Tankstelle, Aral"), .init(field: .amount, test: .above, low: 2_000)], sorting: false)
                model.saveRule(nil, category: id("Supermarkt"), needsAll: true, conditions: [.init(field: .text, text: "Supermarkt"), .init(field: .direction, test: .expense)], sorting: false)
                model.saveRule(nil, name: "Gehalt und Bonus", category: id("Einkommen"), needsAll: false, conditions: [.init(field: .purpose, test: .begins, text: "Gehalt"), .init(field: .amount, test: .between, low: 100_000, high: 500_000)], sorting: false)
                model.saveRule(nil, category: id("Freizeit"), needsAll: true, conditions: [.init(field: .account, test: .is, account: model.fetch(Account.self).first { $0.kind == "card" }?.uid), .init(field: .name, test: .lacks, text: "Hotel")], sorting: false)
                if let last = model.sortedRules.last { model.setActive(last, false) }
                try? await Task.sleep(for: .seconds(0.8))
                model.sheet = .rule(model.sortedRules.first?.uid, from: nil)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/rules-sheet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                try? await Task.sleep(for: .seconds(0.6))
            }
            if only?.contains("clearing") == true {
                for (name, what) in [("one", CategoryClearing.one(model.ledger.tree.roots.first { !model.ledger.tree.children(of: $0).isEmpty } ?? UUID())), ("all", .all)] {
                    model.clearing = what
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/clearing-\(name).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                    model.clearing = nil
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            if only == nil || only?.contains("statements") == true {
                model.sidebar = .statements
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/statements-empty.png")
                let account = model.fetch(Account.self).first
                for (i, pdf) in SampleStatement.list(14).enumerated() {
                    let index = 2026 * 12 + 10 - 13 + i
                    var info = StatementInfo()
                    (info.account, info.accountName, info.year, info.number) = (account?.uid, account?.name ?? "", index / 12, index % 12 + 1)
                    info.to = Day.calendar.date(from: DateComponents(year: index / 12, month: index % 12 + 2, day: 0))
                    if i < 11 { info.sent = .now }
                    _ = try? model.statements.add(StatementFile(info: info, pdf: pdf))
                }
                model.statements.selection = Set(model.statements.list.prefix(1).map(\.id))
                try? FileManager.default.createDirectory(at: StatementBook.downloads, withIntermediateDirectories: true)
                try? SampleStatement.pdf(number: 12, year: 2026, month: 12, opening: 9, lines: []).write(to: StatementBook.downloads.appending(path: "Konto_0012345678-Auszug_2026_0012.PDF"))
                var paper = Paperless()
                (paper.address, paper.token) = ("http://192.168.1.20:8000", "abc")
                PaperlessSafe.access = paper
                model.statements.watches = true
                model.lookForStatements()
            }
            if only?.contains("pending") == true {
                let accounts = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
                if let giro = accounts.first, let card = accounts.last {
                    model.replacePending(of: giro.uid, with: [.init(date: .now, payee: "Tankstelle Süd", purpose: "Kartenzahlung, Vormerkung", cents: -6_140), .init(date: .now, payee: "Stadtwerke", purpose: "Abschlag Januar", cents: -8_900)])
                    model.replacePending(of: card.uid, with: [.init(date: .now, payee: "Hotel Seeblick", purpose: "", cents: -18_900)])
                    model.save()
                    for (mode, place) in [("light", Place.page(.bookings)), ("dark", .account(giro.uid))] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        model.place = place
                        try? await Task.sleep(for: .seconds(1))
                        capture(to: "\(dir)/pending-\(mode).png")
                    }
                }
            }
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                for page in SidebarItem.allCases where !SidebarItem.payments.contains(page) && only?.contains(page.rawValue) ?? true {
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/\(page.rawValue)-\(mode).png")
                }
            }
            if only == nil || only?.contains("sheets") == true || only?.contains("import") == true {
                NSApp.appearance = NSAppearance(named: .aqua)
                model.sidebar = .bookings
                model.selection = Set(model.fetch(Booking.self).filter { $0.cents < 0 }.max { $0.date < $1.date }.map { [$0.uid] } ?? [])
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/selected-light.png")
                let rows = (1...24).map { ImportedBooking(date: .now.addingTimeInterval(Double(-$0) * 86_400), payee: "Blumenladen", purpose: "Kartenzahlung", cents: -1850 - $0, category: "Garten › Blumen") }
                let single = ImportDraft(name: "Alltag.csv", file: ImportFile(app: "MoneyMoney", accounts: [.init(name: "Alltag", result: ImportResult(bookings: rows, unreadable: 1))]))
                let several = ImportDraft(name: "Umsätze.xlsx", file: ImportFile(app: "Finanzguru", accounts: [
                    .init(name: "Alltag", result: ImportResult(bookings: rows, pending: 2)),
                    .init(number: "DE02120300000000202051", name: "Tagesgeld", result: ImportResult(bookings: Array(rows.prefix(5))), closing: nil)]))
                let sheets: [(String, ActiveSheet)] = [("add-account", .addAccount), ("account", .account(nil)), ("booking", .booking),
                    ("category", .category(model.fetch(SpendCategory.self).first { $0.name == "Supermarkt" }?.uid)), ("import", .importing(single)), ("import-several", .importing(several)), ("import-guide", .importGuide), ("post", .post(nil)), ("group", .group(model.fetch(SpendCategory.self).first { $0.name == "Lebensmittel" }?.uid)),
                    ("transfers", .transfers),
                    ("assign", .assign), ("recurring", .recurring(model.fetch(Recurring.self).first?.uid)), ("finanzview", .finanzView(FinanzViewDraft(name: "finanzview-backup.json", backup: try! FinanzViewBackup(Data(SeedData.finanzView.utf8)))))]
                for (name, sheet) in sheets where only?.contains("import") != true || name.hasPrefix("import") {
                    model.sheet = sheet
                    try? await Task.sleep(for: .seconds(1.2))
                    let window = NSApp.windows.compactMap(\.attachedSheet).first
                    capture(to: "\(dir)/sheet-\(name)-light.png", window: window)
                    model.sheet = nil
                    try? await Task.sleep(for: .seconds(0.8))
                }
            }
            // Shown in Settings and on the lock screen.
            try? await model.setPIN("204816")
            if QuickUnlock.touchIsAvailable { try? model.setTouch(true) }
            if only == nil || only?.contains("settings") == true {
                bankSettings()
                var paper = Paperless()
                (paper.address, paper.token, paper.type, paper.isAutomatic) = ("http://192.168.1.20:8000", "abc", 1, true)
                PaperlessSafe.access = paper
                PaperlessSafe.testSend = { r in (Data(#"{"results":[{"id":1,"name":"Kontoauszug"},{"id":2,"name":"Rechnung"}]}"#.utf8), HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                let clear = NSWindow(contentViewController: NSHostingController(rootView: ClearSheet(chosen: Set(model.fetch(Account.self).prefix(1).map(\.uid))).environment(model).font(.app(.body))))
                clear.isReleasedWhenClosed = false
                clear.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/settings-clear.png", window: clear)
                clear.close()
                // On, so the choice of loans and budgets shows.
                model.setWidgets(true)
                defer { model.setWidgets(false); UserDefaults.standard.removeObject(forKey: WidgetFeed.key) }
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for tab in SettingsTab.allCases {
                        model.settingsTab = tab
                        try? await Task.sleep(for: .seconds(0.8))
                        let settings = NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet }
                        capture(to: "\(dir)/settings-\(tab.rawValue)-\(mode).png", window: settings)
                    }
                }
            }
            if only?.contains("update") == true {
                let news = "## Neu\n- FinanzVault sucht und installiert neue Versionen selbst, wenn du es erlaubst\n- Freie Software unter der GPLv3"
                let release = (try? AppRelease.read(Data("{\"tag_name\":\"v9.9\",\"draft\":false,\"prerelease\":false,\"body\":\"\(news.replacing("\n", with: "\\n"))\",\"assets\":[{\"name\":\"FinanzVault.dmg\",\"size\":23757964,\"digest\":\"sha256:\(String(repeating: "a", count: 64))\",\"browser_download_url\":\"https://github.com/alexanderschubert/finanzvault/releases/download/v9.9/FinanzVault.dmg\"}]}".utf8))).flatMap { $0 }
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for (name, step) in [("ask", Updater.Step.asking), ("current", .current), ("failed", .failed(UpdateProblem.foreign.localizedDescription))] + (release.map { [("found", .found($0)), ("loading", .loading($0, 0.4)), ("installing", .installing($0))] } ?? []) {
                        Updater.shared.pretend(step)
                        UpdateWindow.show()
                        try? await Task.sleep(for: .seconds(0.7))
                        capture(to: "\(dir)/update-\(name)-\(mode).png", window: UpdateWindow.current)
                    }
                }
                UpdateWindow.close()
            }
            if only?.contains("access") == true {
                bankSettings()
                await model.pretendSharedAccess()
                let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                openSettings()
                for (name, takes) in [("offer", false), ("taken", true)] {
                    if takes { await model.share(AccessShare.self); await model.share(PaperlessShare.self) }
                    for tab in SettingsTab.allCases where ["general", "paperless"].contains(tab.rawValue.lowercased()) {
                        model.settingsTab = tab
                        try? await Task.sleep(for: .seconds(1))
                        capture(to: "\(dir)/access-\(name)-\(tab.rawValue).png", window: NSApp.windows.first { $0.isVisible && $0 !== main && !$0.isSheet })
                    }
                }
            }
            if only == nil || only?.contains("month") == true {
                model.showsMonthReport = true
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .reports
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/month-\(mode).png")
                }
            }
            if only?.contains("account") == true {
                UserDefaults.standard.setVolatileDomain(["bookings.dayBalance": true, "bookings.daily": false, "bookings.chart": true], forName: UserDefaults.argumentDomain)
                let wallet = Account(name: "PayPal", bank: "PayPal", kind: .wallet, openingCents: 1_520)
                model.context.insert(wallet); model.save()
                model.sheet = .account(wallet.uid)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/account-wallet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                if let id = model.fetch(Account.self).first(where: { $0.kind == "giro" })?.uid { model.place = .account(id) }
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/account-dark.png")
                UserDefaults.standard.setVolatileDomain(["bookings.dayBalance": true, "bookings.daily": false, "bookings.chart": true, BookingParts.categories: true, BookingParts.tags: true], forName: UserDefaults.argumentDomain)
                model.place = .page(.overview)
                try? await Task.sleep(for: .seconds(0.7))
                if let id = model.fetch(Account.self).first(where: { $0.kind == "giro" })?.uid { model.place = .account(id) }
                model.limits.period = .month(Analysis.startOfMonth(.now))
                NSApp.appearance = NSAppearance(named: .aqua)
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/account-month-light.png")
            }
            if only?.contains("payback") == true {
                let club = Account(name: "PAYBACK", bank: "", kind: .payback, openingCents: 0)
                (club.points, club.pointsDay) = (12_345, .now)
                model.context.insert(club); model.save()
                let practice = PracticePayback()
                if let server = try? PracticeSite([:], answer: { practice.answer($0) }) {
                    await server.start()
                    BankSite.testPayback = server.url
                    model.place = .account(club.uid)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/payback-light.png")
                    model.connectPayback()
                    try? await Task.sleep(for: .seconds(2))
                    capture(to: "\(dir)/payback-window.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                    model.sheet = nil
                    try? await Task.sleep(for: .seconds(0.7))
                    let access = NSWindow(contentViewController: NSHostingController(rootView: PaybackLoginSheet().environment(model)))
                    access.isReleasedWhenClosed = false
                    access.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/payback-login.png", window: access)
                    // All ways at once: both, only PSD2, by hand, and the points.
                    bankSettings()
                    PaybackState.saved.isOn = true
                    let refresh = NSWindow(contentViewController: NSHostingController(rootView: Form { RefreshSettings() }.formStyle(.grouped).frame(width: 540, height: 980).environment(model).font(.app(.body))))
                    refresh.isReleasedWhenClosed = false
                    refresh.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/payback-settings.png", window: refresh)
                    refresh.close()
                    PaybackState.saved = PaybackState()
                    access.close()
                    SiteLogin(host: PaybackState.host, user: "erika@example.org", pin: "geheim").save()
                    practice.state.withLock { $0.isInside = true }
                    var state = PaybackState()
                    state.isOn = true; PaybackState.saved = state
                    NSApp.appearance = NSAppearance(named: .darkAqua)
                    model.fetchPayback()
                    for _ in 0..<200 where model.payback?.phase == .working { try? await Task.sleep(for: .seconds(0.05)) }
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/payback-done-dark.png")
                    NSApp.appearance = NSAppearance(named: .aqua)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/payback-done-light.png")
                    server.stop()
                }
            }
            if only?.contains("tools") == true, let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                // What stands above each page, in the usual width and in the smallest.
                NSApp.appearance = NSAppearance(named: .darkAqua)
                let all = model.fetch(Account.self), old = window.frame
                let places: [(String, Place)] = [("overview", .page(.overview)), ("bookings", .page(.bookings)), ("giro", .account(all.first { $0.kind == "giro" }!.uid)), ("card", .account(all.first { $0.kind == "card" }!.uid)),
                                                 ("category", .category(model.ledger.tree.roots[0])), ("statements", .page(.statements)), ("outbox", .page(.outbox)), ("planned", .page(.planned)), ("templates", .page(.templates)),
                                                 ("plan", .page(.plan)), ("reports", .page(.reports)), ("categories", .page(.categories)), ("rules", .page(.rules))]
                for width in [1264.0, 984] {
                    window.setFrame(CGRect(x: old.minX, y: old.minY, width: width, height: 700), display: true)
                    for (name, place) in places {
                        model.place = place
                        try? await Task.sleep(for: .seconds(0.8))
                        capture(to: "\(dir)/tools-\(Int(width))-\(name).png")
                    }
                }
                window.setFrame(old, display: true)
            }
            if only?.contains("sidebar") == true {
                for (name, kind, cents) in [("Giro Übung", AccountKind.giro, -27_603), ("Visa Übung", .card, -31_840), ("Sparbuch 1", .savings, 620_000), ("Sparbuch 2", .savings, 329_900)] {
                    model.context.insert(Account(name: name, bank: "Übungssparkasse", kind: kind, openingCents: cents))
                }
                model.save()
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.place = mode == "light" ? .page(.overview) : .page(.bookings)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/sidebar-\(mode).png")
                }
                let more = NSWindow(contentViewController: NSHostingController(rootView: SidebarMore(rest: SidebarMosaic.shared.rest) {}.environment(model)))
                more.isReleasedWhenClosed = false
                more.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/sidebar-more.png", window: more)
                more.close()
                for style in [SidebarStyle.tiles, .list] {
                    SidebarMosaic.shared.style = style
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/sidebar-\(style.rawValue).png")
                }
                SidebarMosaic.shared.style = .mosaic
                if let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                    let old = window.frame
                    window.setFrame(CGRect(x: old.minX, y: old.minY, width: old.width, height: 640), display: true)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/sidebar-low.png")
                    window.setFrame(old, display: true)
                }
            }
            if only?.contains("carry") == true {
                // Below zero at the end of a month, and nothing booked in the running one.
                let low = Account(name: "Übungsgiro", bank: "Übungssparkasse", kind: .giro, openingCents: 20_000)
                model.context.insert(low)
                let start = Analysis.startOfMonth(.now)
                for (month, day, name, cents) in [(-2, 3, "Arbeit AG", 180_000), (-2, 9, "Hausverwaltung", -141_000), (-1, 2, "Arbeit AG", 180_000), (-1, 5, "Hausverwaltung", -141_000), (-1, 18, "Autowerkstatt", -125_603)] {
                    let first = Day.calendar.date(byAdding: .month, value: month, to: start)!
                    model.context.insert(Booking(ImportedBooking(date: Day.calendar.date(byAdding: .day, value: day, to: first)!, payee: name, purpose: "Beispiel", cents: cents), account: low.uid, category: nil))
                }
                model.save()
                for (name, place) in [("low", Place.account(low.uid)), ("all", .page(.bookings))] {
                    for mode in ["light", "dark"] {
                        NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                        model.place = place
                        try? await Task.sleep(for: .seconds(1))
                        capture(to: "\(dir)/carry-\(name)-\(mode).png")
                    }
                }
            }
            if only?.contains("bill") == true, let card = model.fetch(Account.self).first(where: { $0.kind == "card" }) {
                // No day entered: the bills come from the bookings, the balance from the bank.
                for bill in card.statements(model.ledger, count: 6).dropFirst() where bill.cents > 0 {
                    let paid = Day.calendar.date(byAdding: .day, value: 9, to: bill.period.end)!
                    if paid <= .now { model.context.insert(Booking(ImportedBooking(date: paid, payee: "Zahlung erhalten. Besten Dank", purpose: "", cents: bill.cents), account: card.uid, category: model.transferCategory().uid)) }
                }
                (card.billingDay, card.dueDay) = (0, 0)
                model.setBankBalance(-41_230, of: card.uid)
                model.save()
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .cards
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/bill-\(mode).png")
                }
                model.place = .account(card.uid)
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/bill-account.png")
                model.sheet = .account(card.uid)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/bill-sheet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                try? await Task.sleep(for: .seconds(0.6))
            }
            if only?.contains("loan") == true {
                SeedData.payLoan(model)
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.openLoan(model.fetch(Loan.self).first { $0.name == "Autokredit" }?.uid)
                    if mode == "dark" { model.loanDraft?.fields.installment = "400" }
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/loan-\(mode).png")
                }
                model.loanDraft = nil
            }
            if only?.contains("menubar") == true {
                for (name, dark, phase) in [("light", false, Phase.unlocked), ("dark", true, .unlocked), ("locked", false, .locked)] {
                    let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
                    panel.isReleasedWhenClosed = false
                    panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let old = model.phase
                    model.phase = phase
                    panel.contentView = NSHostingView(rootView: MenuBarPanel {}.environment(model).themed())
                    panel.setContentSize(panel.contentView?.fittingSize ?? .zero)
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/menubar-\(name).png", window: panel)
                    model.phase = old
                    panel.close()
                }
                MenuBar.isTried = true
                MenuBar.shared.update()
                try? await Task.sleep(for: .seconds(1))
                // As in daily use: another app is in front, and stays there.
                func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-" }
                NSApp.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.finder")
                NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate(from: .current)
                try? await Task.sleep(for: .seconds(1))
                print("MENUBAR in front before: \(front())")
                MenuBar.shared.toggle()
                try? await Task.sleep(for: .seconds(1))
                print("MENUBAR open \(MenuBar.shared.openPanel != nil), key \(MenuBar.shared.openPanel?.isKeyWindow == true), in front after: \(front())")
                if let window = MenuBar.shared.openPanel { capture(to: "\(dir)/menubar-real.png", window: window) }
                var before = rusage(), after = rusage()
                getrusage(RUSAGE_SELF, &before)
                try? await Task.sleep(for: .seconds(5))
                getrusage(RUSAGE_SELF, &after)
                let used = Double(after.ru_utime.tv_sec - before.ru_utime.tv_sec) + Double(after.ru_utime.tv_usec - before.ru_utime.tv_usec) / 1_000_000
                print("MENUBAR busy \(used) s of 5 s")
                MenuBar.isTried = false
                MenuBar.shared.update()
                print("MENUBAR gone \(MenuBar.shared.openPanel == nil)")
                if let tiff = MenuBar.icon.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) { try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/menubar-icon.png")) }
            }
            if only?.contains("tour") == true {
                // In the middle of the movement and at its end.
                for page in TourPage.allCases {
                    NSApp.appearance = NSAppearance(named: page.rawValue.isMultiple(of: 2) ? .aqua : .darkAqua)
                    model.sheet = .tour(page)
                    try? await Task.sleep(for: .seconds(2.6))
                    capture(to: "\(dir)/tour-\(page.rawValue)-a.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                    try? await Task.sleep(for: .seconds(2.6))
                    capture(to: "\(dir)/tour-\(page.rawValue)-b.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                    model.sheet = nil
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            if only?.contains("about") == true {
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    AboutWindow.show()
                    try? await Task.sleep(for: .seconds(1))
                    if let window = AboutWindow.current { capture(to: "\(dir)/about-\(mode).png", window: window) }
                    AboutWindow.close()
                }
            }
            if only?.contains("contract") == true {
                for (i, found) in model.newContracts([]).enumerated() where i % 2 == 0 {
                    let item = model.take(found), today = Day.calendar.startOfDay(for: .now)
                    if i == 0 { (item.ends, item.after, item.notice) = (Day.calendar.date(byAdding: .day, value: 100, to: today), "12", 3) }
                    if i == 2 { (item.ends, item.after, item.notice, item.reference, item.contact) = (Day.calendar.date(byAdding: .month, value: 8, to: today), "open", 1, "V-2026-118", "hilfe@example.com") }
                    if i == 2 { (item.kind, item.ends, item.after) = (ContractSort(own: "Fahrkarten").raw, nil, "until") }
                    if i == 4 { item.cancelled = Day.calendar.date(byAdding: .month, value: 2, to: today) }
                }
                model.save()
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = .contracts
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/contracts-\(mode).png")
                    model.sheet = .contract(model.fetch(Contract.self).first { mode == "dark" ? $0.after == "until" : $0.isUrgent() }?.uid, from: nil)
                    try? await Task.sleep(for: .seconds(1.2))
                    capture(to: "\(dir)/contract-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                    model.sheet = nil
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
            if only?.contains("small") == true {
                SeedData.payLoan(model)
                SeedData.buyInPayments(model)
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.loanDraft = nil
                    model.place = .page(.loans)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/small-list-\(mode).png")
                    model.openLoan(model.fetch(Loan.self).first { $0.name == "Notebook" }?.uid)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/small-\(mode).png")
                    model.loanDraft = nil
                    model.newSmallLoan("PayPal")
                    if mode == "dark" { model.loanDraft?.fields.principal = "300"; model.loanDraft?.fields.name = "Fahrradhelm" }
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/small-new-\(mode).png")
                }
                model.loanDraft = nil
            }
            if only?.contains("total") == true {
                if let trip = model.fetch(SpendCategory.self).first(where: { $0.name == "Freizeit" }) {
                    (trip.budgetCents, trip.isTotalBudget) = (250_000, true)
                }
                for (mode, page) in [("light", SidebarItem.categories), ("dark", .overview)] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/total-\(mode).png")
                }
                NSApp.appearance = NSAppearance(named: .aqua)
                model.sheet = .category(model.fetch(SpendCategory.self).first { $0.name == "Freizeit" }?.uid)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/total-sheet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
            }
            if only?.contains("overviewcards") == true {
                NSApp.appearance = NSAppearance(named: .darkAqua)
                for (name, shown, open) in [("open", true, true), ("closed", true, false), ("off", false, false)] {
                    UserDefaults.standard.setVolatileDomain([OverviewCards.shown: shown, OverviewCards.open: open], forName: UserDefaults.argumentDomain)
                    // The page reads the values when it appears.
                    model.sidebar = .plan
                    try? await Task.sleep(for: .seconds(0.5))
                    model.sidebar = .overview
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/overviewcards-\(name).png")
                }
            }
            if only?.contains("print") == true {
                let tree = CategoryTree(model.fetch(SpendCategory.self)), names = Dictionary(uniqueKeysWithValues: model.fetch(Account.self).map { ($0.uid, $0.name) })
                let rows = model.fetch(Booking.self).map { BookingPrint.Row(date: $0.date, name: $0.title, purpose: $0.purpose, category: $0.categoryID.map(tree.path) ?? "Ohne Kategorie", account: names[$0.accountID] ?? "", cents: $0.cents) }
                try? BookingPrint(title: "Umsätze: Alle Konten", note: "", rows: rows).pdf().write(to: URL(fileURLWithPath: "\(dir)/print.pdf"))
            }
            if only?.contains("groups") == true {
                let accounts = model.fetch(Account.self)
                let spare = Account(name: "Sparbuch Urlaub", bank: "Sparkasse", kind: .savings, openingCents: 125_000)
                model.context.insert(spare)
                model.saveAccountGroup(nil, name: "Sparbücher", members: Set(accounts.filter { $0.kind == "savings" }.map(\.uid) + [spare.uid]))
                NSApp.appearance = NSAppearance(named: .aqua)
                model.sheet = .accountGroup(nil, with: nil)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/groups-sheet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                model.saveAccountGroup(nil, name: "Kreditkarten", members: Set(accounts.filter { $0.kind == "card" }.map(\.uid)))
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/groups-\(mode).png")
                }
            }
            if only?.contains("views") == true {
                let club = Account(name: "PAYBACK", bank: "", kind: .payback, openingCents: 0)
                (club.points, club.pointsDay) = (12_345, .now)
                model.context.insert(club); model.save()
                let giro = model.fetch(Account.self).first { $0.kind == "giro" }?.uid ?? UUID()
                for (name, place, view, look) in [("bars", Place.account(giro), ViewChoice.bars, "light"), ("ring", .page(.bookings), .ring, "dark"), ("points", .account(club.uid), .list, "dark")] {
                    NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua)
                    (model.place, model.bookingsView) = (place, view)
                    try? await Task.sleep(for: .seconds(1.2))
                    capture(to: "\(dir)/views-\(name).png")
                }
                model.sheet = .account(club.uid)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/views-account.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                (model.sheet, model.bookingsView) = (nil, .list)
                model.deleteAccount(club.uid)
            }
            if only?.contains("psd2") == true {
                NSApp.appearance = NSAppearance(named: .aqua)
                model.settingsTab = .psd2
                @MainActor func below(_ name: String) async {
                    openSettings()
                    try? await Task.sleep(for: .seconds(1.2))
                    let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.title == "PSD2" }
                    @MainActor func find(_ view: NSView?) -> NSScrollView? {
                        if let scroll = view as? NSScrollView { return scroll }
                        for child in view?.subviews ?? [] { if let found = find(child) { return found } }
                        return nil
                    }
                    if let scroll = find(window?.contentView), let page = scroll.documentView { page.scroll(NSPoint(x: 0, y: page.isFlipped ? page.bounds.maxY : 0)) }
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/psd2-\(name).png", window: window)
                    window?.close()
                }
                await below("empty")
                var access = OpenBankingAccess()
                (access.app, access.pem) = ("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", "x")
                access.connections = [.init(id: "s1", bank: "Übungsbank", country: "DE", until: .now.addingTimeInterval(150 * 86_400), links: [.init(account: .init(uid: "u", iban: "", name: "Konto"), target: nil, fetched: nil)]),
                                      .init(id: "s2", bank: "Musterbank", country: "DE", until: .now.addingTimeInterval(-86_400), links: [])]
                // Two accounts that both ways can reach.
                let mine = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }.prefix(2)
                access.connections[0].links = mine.map { .init(account: .init(uid: $0.name, iban: "", name: $0.name), target: $0.uid, fetched: nil) }
                var bank = BankAccess()
                (bank.login.product, bank.login.address, bank.login.bankCode, bank.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika.muster")
                bank.links = Dictionary(uniqueKeysWithValues: mine.enumerated().map { ("DE0\($0)", .init(account: $1.uid)) })
                BankSafe.access = bank
                OpenBankingAccess.saved = access
                if let first = mine.first { model.setRoute(.psd2, of: [first.uid]) }
                await below("ready")
                model.sheet = .account(mine.first?.uid)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/psd2-account.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                try? await Task.sleep(for: .seconds(0.6))
                BankSafe.access = nil
                model.sheet = .openBanking(.connect)
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/psd2-sheet.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
                model.sheet = nil
                OpenBankingAccess.saved = nil
            }
            if only?.contains("fetching") == true {
                let all = model.fetch(Account.self)
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    model.fetching = Set(all.prefix(2).map(\.uid))
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/fetching-\(mode).png")
                }
                model.fetching = []
            }
            if only?.contains("wallet") == true {
                let wallet = model.addWebAccount(.paypal)
                model.add([("Musterladen", -4_999), ("Videodienst", -1_299), ("Erika Beispiel", 2_000), ("Kiosk Übung", -650)].enumerated().map { .init(date: .now.addingTimeInterval(-86_400 * Double($0.offset + 1)), payee: $0.element.0, purpose: "", cents: $0.element.1) }, to: wallet.uid)
                NSApp.appearance = NSAppearance(named: .darkAqua)
                let empty = SpendCategory(name: "Leere Übung", symbol: "tag", colorSlot: 1)
                model.context.insert(empty); model.save()
                for (name, place) in [("account", Place.account(wallet.uid)), ("category", .category(empty.uid))] {
                    model.place = place
                    try? await Task.sleep(for: .seconds(1))
                    capture(to: "\(dir)/wallet-\(name).png")
                }
            }
            if only?.contains("bank") == true { await bank(model, dir) }
            if only?.contains("logos") == true { await logos(model, dir) }
            if only?.contains("providers") == true { await providers(model, dir) }
            if only?.contains("desk") == true { await desk(model, dir) }
            if only?.contains("shelf") == true { await shelf(model, dir) }
            if only?.contains("payment") == true { await payment(model, dir) }
            if only?.contains("tree") == true {
                if let id = model.fetch(SpendCategory.self).first(where: { $0.name == "Wohnen" })?.uid { model.setHidden([id], true) }
                if let id = model.fetch(SpendCategory.self).first(where: { $0.name == "Lebensmittel" })?.uid { model.place = .category(id) }
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/tree-dark.png")
            }
            if only?.contains("empty") == true {
                model.deleteEverything()
                for page in SidebarItem.allCases {
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/empty-\(page.rawValue).png")
                }
            }
            if only == nil || only?.contains("lock") == true {
                for mode in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for (name, phase) in [("lock", Phase.locked), ("setup", .setup)] {
                        model.phase = phase
                        try? await Task.sleep(for: .seconds(0.8))
                        capture(to: "\(dir)/\(name)-\(mode).png")
                    }
                }
            }
            print("SNAPSHOT done \(dir)")
            // An open sheet refuses terminate, and the run would wait forever.
            for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
            NSApp.terminate(nil)
        }
    }

    /// A made-up list and access, so the settings page has something to show.
    static func bankSettings() {
        let list = "BLZ;BIC;Institut;Ort;PIN/TAN-Zugang URL\r\n12345678;MUSTDEFF;Mustersparkasse;Musterstadt;https://banking.example/fints30\r\n99999999;UEBUDE99;Übungssparkasse;Übungsstadt;https://bank.example/fints30\r\n"
        let file = Store.url.deletingLastPathComponent().appending(path: "liste.csv")
        try? Data(list.utf8).write(to: file)
        BankBook.shared.load(file)
        var access = BankAccess()
        (access.login.product, access.login.address, access.login.bankCode, access.login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika.muster")
        access.atStart = true
        access.links = [PracticeBank.iban: .init(account: AppModel.current?.fetch(Account.self).first?.uid, fetched: .now), PracticeBank.savings: .init()]
        access.offers = [PracticeBank.iban: .unknown]
        if ProcessInfo.processInfo.environment["APP_BANK"] != "empty" { (BankSafe.access, BankSafe.pin) = (access, "x") }
    }

    /// Outbox, planned orders, and templates.
    static func desk(_ model: AppModel, _ dir: String) async {
        bankSettings()
        if let own = model.fetch(Account.self).min(by: { $0.createdAt < $1.createdAt }) { own.iban = PracticeBank.iban }
        let desk = model.desk, day = { (n: Int) in Day.calendar.date(byAdding: .day, value: n, to: Day.calendar.startOfDay(for: .now))! }
        func pay(_ name: String, _ cents: Int, _ text: String, _ kind: PaymentKind = .now) -> Payment { Payment(payee: name, iban: PracticeBank.savings, cents: cents, purpose: text, kind: kind) }
        for page in SidebarItem.payments {
            model.sidebar = page
            try? await Task.sleep(for: .seconds(0.8))
            capture(to: "\(dir)/desk-\(page.rawValue)-empty.png")
        }
        try? PaymentLog.begin(pay("Stadtwerke Musterstadt", 8_900, "Abschlag"), from: PracticeBank.iban)
        try? desk.save(OutboxItem(payment: pay("Handwerker Muster", 24_990, "Rechnung 2026-118"), from: PracticeBank.iban))
        try? desk.save(OutboxItem(payment: pay("Finanzamt", 31_200, "Steuer 2025", .on(day(12))), from: PracticeBank.iban))
        try? desk.replace([pay("Vermieter Beispiel", 85_000, "Miete", .standing(.init(first: day(8), rhythm: .monthly))), pay("Sparplan", 10_000, "Rücklage", .standing(.init(first: day(3), rhythm: .quarterly, last: day(700)))), pay("Kfz-Versicherung", 41_230, "Beitrag 2027", .on(day(9)))].compactMap { var o = PlannedOrder($0, from: PracticeBank.iban); o?.isConfirmed = true; return o }, of: [PracticeBank.iban])
        for (name, text, cents) in [("Deutsche Musterklinik", "Rechnungsnummer 34570", 12_000 as Int?), ("Sportverein Übungsstadt", "Beitrag", 1_500), ("Oma", "", nil)] { try? desk.save(PaymentTemplate(payee: name, iban: PracticeBank.savings, purpose: text, cents: cents)) }
        let sent = pay("Bäckerei Übung", 8_900, "Rechnung 4711")
        try? PaymentLog.begin(sent, from: PracticeBank.iban)
        PaymentLog.set(sent.id, .sent); PaymentLog.setFiled(sent.id); desk.load()
        for mode in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            for page in SidebarItem.payments {
                model.sidebar = page
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/desk-\(page.rawValue)-\(mode).png")
            }
        }
        model.pay(.init(desk.templates[0]))
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(dir)/desk-slip.png", window: NSApp.windows.compactMap(\.attachedSheet).first)
        model.sheet = nil
    }

    /// Every logo of the app in the sizes it is used in, and contracts with and without one.
    static func providers(_ model: AppModel, _ dir: String) async {
        SeedData.companies(model)
        for mode in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            for (name, page) in [("overview", Place.page(.overview)), ("contracts", .page(.contracts)), ("bookings", .page(.bookings))] {
                model.place = page
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/providers-\(name)-\(mode).png")
            }
            let all = (Provider.all + Provider.companies).filter { ProviderLogo.name(for: $0) != nil }
            let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(160), alignment: .leading), count: 5), alignment: .leading, spacing: Space.md) {
                ForEach(all) { one in HStack { BankTile(provider: one, size: 40); BankTile(provider: one); Text(one.name).lineLimit(1) } }
            }
            let accounts = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
            let cards = HStack(alignment: .top) { ForEach(accounts) { AccountTile(account: $0, cents: 123_456) }; if let card = accounts.last { BankCard(account: card, cents: -4_200) } }
            let window = NSWindow(contentViewController: NSHostingController(rootView: VStack(alignment: .leading, spacing: Space.lg) { grid; cards }.environment(model).padding(Space.lg).frame(width: 900).font(.app(.callout))))
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(1))
            capture(to: "\(dir)/providers-all-\(mode).png", window: window)
            window.close()
        }
    }

    /// Own pictures for banks. Made up, never a real logo.
    static func logos(_ model: AppModel, _ dir: String) async {
        for (i, provider) in model.ownProviders.prefix(2).enumerated() {
            let context = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if i == 1 { context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.4, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
            context.setFillColor(CGColor(srgbRed: 1, green: 0.6, blue: 0, alpha: 1))
            context.fillEllipse(in: CGRect(x: 40, y: 40, width: 220, height: 220))
            context.setFillColor(CGColor(srgbRed: 0, green: 0.5, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 110, y: 110, width: 80, height: 80))
            if let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:]) { model.setLogo(png, for: provider.id) }
        }
        for mode in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            model.sidebar = .overview
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: "\(dir)/logos-overview-\(mode).png")
            model.sheet = .account(model.fetch(Account.self).min { $0.createdAt < $1.createdAt }?.uid)
            try? await Task.sleep(for: .seconds(1))
            capture(to: "\(dir)/logos-account-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
            model.sheet = nil
            try? await Task.sleep(for: .seconds(0.7))
        }
        let settings = NSWindow(contentViewController: NSHostingController(rootView: Form { LogoSettings() }.formStyle(.grouped).frame(width: 520, height: 420).environment(model).font(.app(.body))))
        settings.isReleasedWhenClosed = false
        settings.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(dir)/logos-settings.png", window: settings)
        settings.close()
    }

    /// The gallery, a statement, the settings per account, and the window with the bank's page.
    static func shelf(_ model: AppModel, _ dir: String) async {
        model.openStatements()
        let accounts = model.fetch(Account.self).sorted { $0.createdAt < $1.createdAt }
        for (i, pdf) in SampleStatement.list(28).enumerated() {
            let index = 2026 * 12 + 11 - 27 + i, account = accounts[i % accounts.count]
            var info = StatementInfo()
            (info.account, info.accountName, info.year, info.number) = (account.uid, account.name, index / 12, index % 12 + 1)
            info.to = Day.calendar.date(from: DateComponents(year: index / 12, month: index % 12 + 2, day: 0))
            if i < 20 { info.sent = .now }
            if i < 25 { info.seen = .now }
            _ = try? model.statements.add(StatementFile(info: info, pdf: pdf))
        }
        for (i, text) in ["Neue Geschäftsbedingungen", "Preisinformation", "Änderung beim Sparbuch", "Jahressteuerbescheinigung"].enumerated() {
            var info = StatementInfo()
            (info.account, info.accountName, info.notice, info.subject, info.to) = (accounts[i % 2].uid, accounts[i % 2].name, true, text, Day.calendar.date(byAdding: .day, value: -9 * i, to: .now))
            if i > 1 { info.seen = .now }
            _ = try? model.statements.add(StatementFile(info: info, pdf: SampleStatement.letter(text)))
        }
        model.statements.selection = Set(model.statements.list.prefix(1).map(\.id))
        var plan = StatementPlan()
        (plan.isOn, plan.address, plan.looked) = (true, "https://www.berliner-sparkasse.de", Date.now.addingTimeInterval(-40 * 86_400))
        model.statements.plans[accounts[0].uid] = plan
        (plan.rhythm, plan.looked) = (.weekly, .now)
        model.statements.plans[accounts[2].uid] = plan
        model.sidebar = .statements
        let server = try? PracticeSite(["/": ("text/html", nil, PracticeSite.page), "/liste": ("text/html", nil, PracticeSite.list), "/aktivitaeten": ("text/html", nil, PracticeSite.activity())])
        await server?.start()
        // A visit to the postbox that waits for the phone.
        let bank = PracticePostbox(pdfs: [:], approvals: 40)
        BankSite.testsPostbox = true
        if let box = try? PracticeSite([:], answer: { bank.answer($0) }) {
            await box.start()
            SiteLogin(host: "127.0.0.1", user: PracticePostbox.user, pin: PracticePostbox.pin).save()
            model.fetchPostbox(BankSite(url: box.url, name: "Übungssparkasse", accounts: accounts.map(\.uid)))
            for _ in 0..<200 where model.postbox?.phase != .approval { try? await Task.sleep(for: .seconds(0.05)) }
            try? await Task.sleep(for: .seconds(0.5))
            capture(to: "\(dir)/shelf-postbox.png")
            model.postbox?.cancel()
            try? await Task.sleep(for: .seconds(0.5))
            capture(to: "\(dir)/shelf-postbox-stopped.png")
            model.closePostbox()
            box.stop()
        }
        BankSite.testsPostbox = false
        for mode in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: "\(dir)/shelf-gallery-\(mode).png")
            if mode == "light" {
                model.statements.account = accounts[0].uid
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/shelf-one.png")
                model.statements.account = nil
                UserDefaults.standard.setVolatileDomain(["statements.gallery": false], forName: UserDefaults.argumentDomain)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/shelf-list.png")
                UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
                try? await Task.sleep(for: .seconds(0.8))
            }
            model.sheet = .statementPlans
            try? await Task.sleep(for: .seconds(1))
            capture(to: "\(dir)/shelf-plans-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
            SiteLogin(host: "www.berliner-sparkasse.de", user: "erika.muster", pin: "12345").save()
            let access = NSWindow(contentViewController: NSHostingController(rootView: SiteAccessSheet(account: accounts[0], plan: .constant(model.statements.plans[accounts[0].uid] ?? plan)).environment(model)))
            access.isReleasedWhenClosed = false
            access.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(1))
            capture(to: "\(dir)/shelf-access-\(mode).png", window: access)
            access.close()
            model.sheet = nil
            try? await Task.sleep(for: .seconds(0.7))
            if let server { model.sheet = .bankSite(BankSite(url: server.url, name: "Übungsbank", accounts: accounts.map(\.uid))) }
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: "\(dir)/shelf-site-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
            if let server, let browser = BankBrowser.current {
                browser.top?.load(URLRequest(url: server.url.appending(path: "liste")))
                try? await Task.sleep(for: .seconds(1))
                await browser.scan()
                try? await Task.sleep(for: .seconds(1))
                capture(to: "\(dir)/shelf-all-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).last)
                browser.found = nil
                try? await Task.sleep(for: .seconds(0.7))
                browser.top?.load(URLRequest(url: server.url.appending(path: "aktivitaeten")))
                try? await Task.sleep(for: .seconds(1))
                browser.readList()
                for _ in 0..<200 where browser.loop != nil { try? await Task.sleep(for: .seconds(0.05)) }
                try? await Task.sleep(for: .seconds(1.2))
                capture(to: "\(dir)/shelf-read-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).last)
                browser.imports = []
                try? await Task.sleep(for: .seconds(0.7))
            }
            model.sheet = nil
            try? await Task.sleep(for: .seconds(0.7))
        }
        server?.stop()
    }

    /// Every step of a transfer, against the practice bank.
    static func payment(_ model: AppModel, _ dir: String) async {
        @MainActor func shot(_ name: String) async {
            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                try? await Task.sleep(for: .seconds(0.8))
                capture(to: "\(dir)/payment-\(name)-\(mode).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
            }
        }
        bankSettings()
        capture(to: "\(dir)/payment-toolbar.png")
        model.place = .page(.bookings)
        try? await Task.sleep(for: .seconds(0.8))
        capture(to: "\(dir)/payment-toolbar-bookings.png")
        let practice = PracticeBank(statement: "", balance: 0, openChecks: 0)
        BankRun.testSend = await practice.send
        var rules = PracticeBank.Paying(check: "RVMC")
        rules.name = "Bäckerei Übung GmbH"
        await practice.pay(rules)
        try? PaymentLog.begin(Payment(payee: "Stadtwerke Übung", iban: PracticeBank.savings, cents: 8_900, purpose: "Abschlag"), from: PracticeBank.iban)
        model.sheet = .payment
        try? await Task.sleep(for: .seconds(0.5))
        guard let run = PaymentRun.current else { return }
        await shot("unclear-form")
        PaymentLog.set(PaymentLog.entries[0].id, .sent)
        (run.draft.payee, run.draft.iban, run.draft.amount, run.draft.purpose) = ("Bäckerei Übung", IBAN.format(PracticeBank.savings), "89,00", "Rechnung 4711")
        await shot("form")
        run.draft.isLater = true
        await shot("form-later")
        run.draft.action = .instant
        await shot("form-instant")
        run.draft.action = .standing
        await shot("form-standing")
        run.step = .review(run.draft.payment)
        await shot("review-standing")
        (run.draft.action, run.draft.isLater) = (.transfer, false)
        run.step = .review(run.draft.payment)
        await shot("review")
        run.start(run.draft.payment, from: PracticeBank.iban, pin: PracticeBank.pin)
        for _ in 0..<200 { if case .payee = run.step { break }; try? await Task.sleep(for: .seconds(0.05)) }
        await shot("name")
        await practice.setOpenChecks(1_000)
        run.reply("yes")
        for _ in 0..<200 { if case .approve = run.step { break }; try? await Task.sleep(for: .seconds(0.05)) }
        await shot("approve")
        run.step = .unclear("Die Bank ist nicht erreichbar: Zeitüberschreitung")
        await shot("unclear")
        run.step = .refused("Auftrag in der App abgelehnt. (9941)")
        await shot("refused")
        if let entry = PaymentLog.entries.first {
            PaymentLog.set(entry.id, .sent)
            try? model.record(of: PaymentLog.entries[0]).pdf().write(to: URL(fileURLWithPath: "\(dir)/record.pdf"))
        }
        run.step = .done(TransferReceipt())
        await shot("done")
        // Now the payee and the way to approve are known.
        run.cancel()
        model.sheet = nil
        try? await Task.sleep(for: .seconds(1))
        for entry in PaymentLog.entries { PaymentLog.set(entry.id, .sent) }
        model.sheet = .payment
        try? await Task.sleep(for: .seconds(0.5))
        if let next = PaymentRun.current { (next.draft.payee, next.draft.iban) = ("Stadtwerke Übung", IBAN.format(PracticeBank.savings)) }
        await shot("again")
        model.sheet = nil
    }

    /// Every step of the fetch, against the practice bank.
    static func bank(_ model: AppModel, _ dir: String) async {
        @MainActor func shot(_ name: String) async {
            try? await Task.sleep(for: .seconds(1))
            capture(to: "\(dir)/bank-\(name).png", window: NSApp.windows.compactMap(\.attachedSheet).first)
        }
        let list = [("REWE Markt", "Kartenzahlung", -4_312), ("Stadtwerke Übung", "Abschlag Dezember", -8_900), ("Arbeit AG", "Gehalt Dezember", 245_000)].map {
            ImportedBooking(date: Day.calendar.date(byAdding: .day, value: -2, to: .now)!, payee: $0.0, purpose: $0.1, cents: $0.2)
        }
        BankRun.testSend = await PracticeBank(statement: PracticeBank.mt940(list, opening: 0), balance: 231_788, openChecks: 4).send
        model.sheet = .bank
        await shot("setup")
        guard let run = BankRun.current else { return }
        var login = BankLogin()
        (login.product, login.address, login.bankCode, login.user) = ("0123456789ABCDEF012345678", "https://bank.example/fints30", PracticeBank.bankCode, "erika.muster")
        run.saveSetup(login)
        await shot("pin")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        run.start(pin: PracticeBank.pin, keep: false)
        await shot("approve")
        for _ in 0..<200 { if case .link = run.step { break }; try? await Task.sleep(for: .seconds(0.1)) }
        run.choices[PracticeBank.iban] = .existing(model.fetch(Account.self)[0].uid)
        run.choices[PracticeBank.savings] = .new
        await shot("link")
        NSApp.appearance = NSAppearance(named: .aqua)
        run.reply("")
        for _ in 0..<200 { if case .preview = run.step { break }; try? await Task.sleep(for: .seconds(0.1)) }
        await shot("preview")
        // Two months ago one from a file and one from the bank, and an opening balance that is off.
        if case .preview(let list) = run.step, let first = list.first, let bank = first.bank {
            let day = Day.calendar.date(byAdding: .day, value: -70, to: .now)!
            func one(_ days: Int, _ name: String, _ cents: Int) -> DoubtfulBookings.Stored { .init(id: UUID(), date: Day.calendar.date(byAdding: .day, value: days, to: day)!, cents: cents, name: name, key: "x") }
            run.change(first.id) {
                $0.ours = bank - 8_054
                $0.doubts = [.init(booking: one(2, "Stadtwerke Übung", -8_054), reason: .twin(day), solves: true), .init(booking: one(20, "Café Übung", -450), reason: .notAtBank, solves: false)]
            }
            await shot("differs")
            run.change(first.id) { $0.removing = [$0.doubts[1].id] }
            await shot("open")
        }
        model.sheet = nil
        try? await Task.sleep(for: .seconds(0.8))
        capture(to: "\(dir)/bank-toolbar.png")
        // The bank does not list the order for the accounts.
        BankRun.testSend = await PracticeBank(statement: "", balance: 0, openChecks: 0, documents: [Data("%PDF-1.4".utf8)], hidesDocuments: true, refusesHidden: true, documentVersion: 1).send
        BankSafe.pin = nil
        model.fetchStatements()
        try? await Task.sleep(for: .seconds(1))
        guard let ask = BankRun.current else { return }
        func answered() async { for _ in 0..<100 { if case .statements = ask.step, !ask.isBusy { return }; try? await Task.sleep(for: .seconds(0.1)) } }
        ask.start(pin: PracticeBank.pin, keep: false)
        await answered()
        await shot("statements")
        if case .statements(let list) = ask.step, let one = list.first(where: \.mayAsk) {
            ask.ask(for: one)
            ask.start(pin: PracticeBank.pin, keep: false)
            await answered()
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await shot("asked")
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        model.sheet = nil
    }

    /// Captures the real window with screencapture, so glass, sidebars, and
    /// materials look exactly as on screen. That needs Screen Recording
    /// permission for the app that started this one (your terminal, or Claude).
    /// Without it, falls back to drawing the view hierarchy, which leaves
    /// sidebars and glass blank.
    private static func capture(to path: String, window: NSWindow? = nil) {
        // Another app can hide this one while snapshots run (computer use hides
        // apps it does not control). Hidden windows cannot be captured.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        // Active, like a window someone is using: real accent colors and focus rings.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        let size = window.contentView?.bounds.size ?? .zero
        GridProbes.shared.write(to: path.replacingOccurrences(of: ".png", with: "-layout.json"), window: size)
        try? FileManager.default.removeItem(atPath: path)
        // The first capture of a run sometimes misses the window. Try three times.
        for _ in 1...3 {
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try? shot.run()
            shot.waitUntilExit()
            if FileManager.default.fileExists(atPath: path) {
                print("SNAPSHOT \(path)")
                return
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (fallback: no Screen Recording permission, sidebars and glass are blank)")
        }
    }
}
#endif

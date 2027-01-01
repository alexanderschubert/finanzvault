import FinanzVaultKit
#if os(macOS)
import AppKit

/// Measures how long the main thread works after each click in the sidebar,
/// with years of made-up bookings: tools/speed.sh
@MainActor
enum SpeedTest {
    static var requested: Bool { CommandLine.arguments.contains("--speed") }

    /// Adds up the time between waking and sleeping of the main run loop.
    private final class Meter {
        var busy = 0.0, longest = 0.0, idleSince = CFAbsoluteTimeGetCurrent(), woke: Double?
        private var observer: CFRunLoopObserver?

        init() {
            let all = CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue
            observer = CFRunLoopObserverCreateWithHandler(nil, all, true, .max) { [weak self] _, activity in
                MainActor.assumeIsolated { self?.note(activity) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        private func note(_ activity: CFRunLoopActivity) {
            let now = CFAbsoluteTimeGetCurrent()
            if activity == .afterWaiting { woke = now; return }
            if let start = woke { busy += now - start; longest = max(longest, now - start) }
            (woke, idleSince) = (nil, now)
        }

        /// Runs the action and waits until nothing is left to do.
        func measure(_ action: () -> Void) async -> (busy: Double, longest: Double) {
            (busy, longest) = (0, 0)
            action()
            repeat { try? await Task.sleep(for: .milliseconds(30)) } while CFAbsoluteTimeGetCurrent() - idleSince > 1 || busy == 0
            try? await Task.sleep(for: .milliseconds(450))
            return (busy * 1000, longest * 1000)
        }
    }

    static func runIfRequested(model: AppModel) {
        guard requested, Store.isOverridden else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        Task {
            seed(model)
            let accounts = model.fetch(Account.self), categories = model.fetch(SpendCategory.self)
            print("SPEED \(model.fetch(Booking.self).count) bookings, \(accounts.count) accounts, \(categories.count) categories")
            try? await Task.sleep(for: .seconds(2))
            let meter = Meter()
            var steps: [(String, Place)] = [.overview, .bookings, .plan, .reports, .categories, .cards, .recurring, .rules, .loans, .contracts].map { ("page \($0.rawValue)", .page($0)) }
            steps += accounts.prefix(3).map { ("account", .account($0.uid)) }
            steps += categories.prefix(3).map { ("category", .category($0.uid)) } + [("uncategorized", .uncategorized)]
            var sums: [String: [(Double, Double)]] = [:], order: [String] = []
            for _ in 0..<3 {
                for (name, place) in steps {
                    let time = await meter.measure { model.place = place }
                    if sums[name] == nil { order.append(name) }
                    sums[name, default: []].append(time)
                }
            }
            model.place = .page(.bookings)
            try? await Task.sleep(for: .seconds(1))
            for booking in model.fetch(Booking.self).prefix(6) { sums["select booking", default: []].append(await meter.measure { model.selection = [booking.uid] }) }
            for text in ["s", "su", "sup", "supe"] { sums["type in search", default: []].append(await meter.measure { model.search = text }) }
            model.search = ""
            try? await Task.sleep(for: .seconds(1))
            let some = model.fetch(Booking.self).prefix(4).map(\.uid)
            for id in some { sums["assign category", default: []].append(await meter.measure { model.setCategory([id], categories[1].uid) }) }
            for name in order + ["select booking", "type in search", "assign category"] {
                let list = sums[name]!.sorted { $0.0 < $1.0 }, middle = list[list.count / 2]
                print("SPEED \(name.padding(toLength: 18, withPad: " ", startingAt: 0)) busy \(Int(middle.0)) ms, longest \(Int(list.map(\.1).max()!)) ms")
            }
            NSApp.terminate(nil)
        }
    }

    private static func seed(_ model: AppModel) {
        SeedData.insert(into: model)
        for i in 1...5 { model.context.insert(Account(name: loc("Konto \(i)"), bank: loc("Bank"), kind: .giro, openingCents: 10_000)) }
        for i in 1...30 {
            let new = SpendCategory(name: "Kategorie \(i)", symbol: "tag", colorSlot: i % CategoryColor.count, budgetCents: i % 3 == 0 ? 20_000 : 0)
            if i % 10 == 0 { new.isTotalBudget = true }
            model.context.insert(new)
        }
        let accounts = model.fetch(Account.self).map(\.uid), categories = model.fetch(SpendCategory.self).filter { !$0.isTransfer }.map(\.uid)
        for i in 0..<4_800 {
            let b = ImportedBooking(date: Date.now.addingTimeInterval(-Double(i) * 86_400 / 3), payee: "Supermarkt \(i % 90)", purpose: "Kartenzahlung \(i)", cents: i % 12 == 0 ? 90_000 : -500 - i % 7_000)
            model.context.insert(Booking(b, account: accounts[i % accounts.count], category: i % 25 == 0 ? nil : categories[i % categories.count]))
        }
        model.save()
    }
}
#endif

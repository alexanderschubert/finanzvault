import Foundation

/// The few numbers the widgets show. They cannot open the encrypted database,
/// so the app writes this file for them, and only when the person allows it.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public let name: String, cents: Int, date: Date?
        public init(name: String, cents: Int, date: Date? = nil) { self.name = name; self.cents = cents; self.date = date }
    }
    /// Part of a whole: what is paid off of a loan, or spent of a budget.
    public struct Meter: Codable, Equatable, Sendable {
        public let name: String
        /// What is left to pay of a loan, or what was spent of a budget.
        public let cents: Int
        /// The amount of the loan, or the budget.
        public let whole: Int
        /// The last installment of a loan.
        public let end: Date?
        public init(name: String, cents: Int, whole: Int, end: Date? = nil) { self.name = name; self.cents = cents; self.whole = whole; self.end = end }
    }
    /// The first day of the month that income and expense belong to.
    public var month: Date
    public var total: Int, accounts: [Line]
    public var income: Int, expense: Int
    /// What the month plan leaves over, nil without a plan.
    public var planFree: Int?
    public var bookings: [Line]
    /// Only what the person chose. nil in a file from before version 2.8.
    public var loans: [Meter]?, budgets: [Meter]?
    public var updated: Date
    /// The language chosen in the app. nil in a file from before version 6.0.
    public var language: String? = Language.isEnglish ? "en" : "de"

    public init(month: Date, total: Int, accounts: [Line], income: Int, expense: Int, planFree: Int?, bookings: [Line], loans: [Meter] = [], budgets: [Meter] = [], updated: Date = .now) {
        self.month = month; self.total = total; self.accounts = accounts; self.income = income; self.expense = expense
        self.planFree = planFree; self.bookings = bookings; self.loans = loans; self.budgets = budgets; self.updated = updated
    }

    /// The same numbers, whenever they were written.
    public func sameContent(as other: Self?) -> Bool {
        guard var other else { return false }
        other.updated = updated
        return self == other
    }

    public static let sample = WidgetSnapshot(
        month: Analysis.startOfMonth(.now), total: 1_254_030,
        accounts: [.init(name: "Girokonto", cents: 234_010), .init(name: "Sparkonto", cents: 1_050_000), .init(name: "Kreditkarte", cents: -29_980)],
        income: 284_000, expense: -161_250, planFree: 68_971,
        bookings: [.init(name: "Supermarkt", cents: -4_312, date: .now), .init(name: "Tankstelle", cents: -5_283, date: .now), .init(name: "Gehalt", cents: 284_000, date: .now)],
        loans: [.init(name: "Autokredit", cents: 842_000, whole: 1_500_000, end: Day.calendar.date(byAdding: .month, value: 29, to: .now)), .init(name: "Küche", cents: 120_000, whole: 480_000, end: Day.calendar.date(byAdding: .month, value: 8, to: .now))],
        budgets: [.init(name: "Lebensmittel", cents: 27_099, whole: 45_000), .init(name: "Mobilität", cents: 13_183, whole: 15_000), .init(name: "Freizeit", cents: 13_250, whole: 12_000)])
}

/// The folder that the app and its widgets share on one device.
public enum WidgetStore {
    /// From the Info.plist, where the build puts the values of `local.env`. Nil without a developer team.
    static let group: String? = (Bundle.main.object(forInfoDictionaryKey: "FinanzVaultGroup") as? String).flatMap { $0.isEmpty || $0.hasPrefix(".") ? nil : $0 }

    public static var url: URL? {
        group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }?.appending(path: "Widget.json")
    }

    public static func read(_ url: URL? = url) -> WidgetSnapshot? {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    /// nil removes the file.
    public static func write(_ snapshot: WidgetSnapshot?, to url: URL? = url) throws {
        guard let url else { return }
        guard let snapshot else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(macOS)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        #else
        // Readable once the device was unlocked after its start, because widgets also refresh in the background.
        try JSONEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

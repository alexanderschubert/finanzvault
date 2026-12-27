import Foundation
import Testing
@testable import FinanzVaultKit

struct PeriodTextTests {
    /// First and last day.
    private func days(_ text: String) -> String? {
        guard let period = BookingPeriod.parse(text, now: Day.parse("26.12.2026")!) else { return nil }
        guard let range = period.range() else { return "alles" }
        return "\(range.lowerBound == .distantPast ? "" : Day.text(range.lowerBound))|\(range.upperBound == .distantFuture ? "" : Day.text(range.upperBound.addingTimeInterval(-3600)))"
    }

    @Test(arguments: [
        ("2024", "01.01.2024|31.12.2024"), (" 2024 ", "01.01.2024|31.12.2024"), ("03.2024", "01.03.2024|31.03.2024"), ("2/2024", "01.02.2024|29.02.2024"),
        ("März 2024", "01.03.2024|31.03.2024"), ("maerz 24", "01.03.2024|31.03.2024"), ("Dez. 2025", "01.12.2025|31.12.2025"),
        ("15.03.2024", "15.03.2024|15.03.2024"), ("5.3.24", "05.03.2024|05.03.2024"), ("15.03.", "15.03.2026|15.03.2026"), ("2024-03-15", "15.03.2024|15.03.2024"), ("2024-03", "01.03.2024|31.03.2024"),
        ("2022-2024", "01.01.2022|31.12.2024"), ("2024 – 2022", "01.01.2022|31.12.2024"), ("01.03.2024 bis 15.04.2024", "01.03.2024|15.04.2024"),
        ("von 03.2024 - 05.2024", "01.03.2024|31.05.2024"), ("ab 2023", "01.01.2023|"), ("seit 15.03.2024", "15.03.2024|"), ("bis 03.2024", "|31.03.2024"),
    ]) func understood(_ text: String, _ expected: String) { #expect(days(text) == expected) }

    @Test(arguments: ["", "abc", "24", "31.02.2024", "13.2024", "0", "99999", "ab", "bis morgen", "1.2.3.4", "2024-", "-", "20244"])
    func notUnderstood(_ text: String) { #expect(days(text) == nil) }
}

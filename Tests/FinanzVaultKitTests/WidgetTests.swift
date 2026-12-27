import Foundation
import Testing
@testable import FinanzVaultKit

/// The app of version 2.7 wrote no loans and no budgets.
@Test func widgetReadsAnOlderFile() throws {
    var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetSnapshot.sample)) as? [String: Any])
    fields["loans"] = nil; fields["budgets"] = nil
    let old = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: fields))
    #expect(old.loans == nil && old.budgets == nil && old.total == WidgetSnapshot.sample.total)
}

@Test func widgetFileComesAndGoes() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "widget-\(UUID().uuidString)/Widget.json")
    var one = WidgetSnapshot.sample
    try WidgetStore.write(one, to: url)
    let read = try #require(WidgetStore.read(url))
    #expect(read.total == one.total && read.accounts == one.accounts && read.sameContent(as: read))
    one.updated = .distantPast
    one.total += 1
    #expect(!one.sameContent(as: read) && !one.sameContent(as: nil))
    try WidgetStore.write(nil, to: url)
    #expect(WidgetStore.read(url) == nil)
    try WidgetStore.write(nil, to: url)
}

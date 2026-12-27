import FinanzVaultKit
import Foundation
import Observation
import SwiftData

/// A value made from the database, kept until something it was made from changes.
/// Reading thousands of models takes far longer than reading the finished value.
@Observable
final class Tracked<Value> {
    /// Views that read the value follow this number.
    private(set) var version = 0
    @ObservationIgnored private var kept: Value?
    @ObservationIgnored private let make: () -> Value

    init(_ make: @escaping () -> Value) { self.make = make }

    var value: Value {
        _ = version
        if let kept { return kept }
        let new = withObservationTracking(make) { [weak self] in
            // Called just before the change, on the thread that makes it: always the main one.
            MainActor.assumeIsolated { self?.reset() }
        }
        kept = new
        return new
    }

    /// For what observation cannot see: new and deleted models, another database, the next day.
    func reset() {
        guard kept != nil else { return }
        kept = nil
        version += 1
    }
}

/// Keeps one result until its key changes. For lists that a view would sort again with every click.
final class Memo<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?
    func callAsFunction(_ key: Key, _ make: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = make()
        last = (key, value)
        return value
    }
}

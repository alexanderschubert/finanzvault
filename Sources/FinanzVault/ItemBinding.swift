import SwiftUI

extension Binding {
    /// One entry, found by its id. `ForEach($list)` goes by position instead: a text field of a
    /// removed row reads once more, and the app crashes when that position is gone.
    func item<Item: Identifiable>(_ item: Item) -> Binding<Item> where Value == [Item] {
        Binding<Item>(
            get: { wrappedValue.first { $0.id == item.id } ?? item },
            set: { new in
                guard let index = wrappedValue.firstIndex(where: { $0.id == item.id }) else { return }
                wrappedValue[index] = new
            })
    }
}

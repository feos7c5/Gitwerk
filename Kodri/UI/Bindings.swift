import SwiftUI

extension Binding where Value == Bool {
    /// Zeigt etwas, solange es einen Wert gibt, und leert ihn beim Schließen.
    init<Item>(isPresent item: Binding<Item?>) {
        self.init(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

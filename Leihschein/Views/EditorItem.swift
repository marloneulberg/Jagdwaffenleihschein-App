import Foundation

/// Wraps a value for `sheet(item:)` so that each presentation gets a fresh identity,
/// even for unsaved models that do not have a database id yet.
struct EditorItem<Value>: Identifiable {
    let id = UUID()
    var value: Value
}

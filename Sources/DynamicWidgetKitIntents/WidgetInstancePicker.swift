import AppIntents
import DynamicWidgetKit
import Foundation

/// Choices for widget configuration pickers when a store keeps state for each placed widget
/// (`WidgetStore.perWidgetState`). The `DynamicOptionsProvider` types stay in your widget
/// extension, since a provider that depends on another parameter names your intent type.
public enum WidgetInstancePicker {
    /// The value a "Copy" parameter stores to use a document's shared, default state.
    public static let sharedCopy = ""

    /// Choices for a "Copy" parameter shown next to a document picker: the shared state, each
    /// existing copy of `documentID`, and a new copy. Empty without `perWidgetState` or a document.
    /// Pass the parameter's value to `WidgetStore.address(document:instance:)`.
    public static func items(for documentID: String?, in store: WidgetStore) throws -> IntentItemCollection<String> {
        guard store.perWidgetState, let documentID, let document = try store.document(id: documentID) else {
            return IntentItemCollection(sections: [])
        }
        var items = [IntentItem(sharedCopy, title: "Shared")]
        items += try store.instances(of: document.id).map { IntentItem($0.id, title: "\(document.title) \($0.number)") }
        items.append(IntentItem(defaultCopy(), title: "New copy"))
        return IntentItemCollection(sections: [IntentItemSection(items: items)])
    }

    /// A new copy's value, for a "Copy" parameter's `defaultResult()`, so each newly placed widget
    /// starts with its own state. If the system reuses one default for several placements, they share.
    public static func defaultCopy() -> String { UUID().uuidString }

    /// Choices for a single picker that stores a document id. Without `perWidgetState`, one item for
    /// each document. With it, a section per document holding its shared state, each copy and a new
    /// copy, each valued with the address to store.
    public static func documents(in store: WidgetStore) throws -> IntentItemCollection<String> {
        let documents = try store.documents()
        guard store.perWidgetState else {
            return IntentItemCollection(sections: [IntentItemSection(items: documents.map { IntentItem($0.id, title: "\($0.title)") })])
        }
        return IntentItemCollection(sections: try documents.map { document in
            var items = [IntentItem(document.id, title: "\(document.title)")]
            items += try store.instances(of: document.id).map {
                IntentItem($0.address, title: "\(document.title) \($0.number)")
            }
            let new = WidgetStore.address(document: document.id, instance: defaultCopy())
            items.append(IntentItem(new, title: "\(document.title) – new copy"))
            return IntentItemSection("\(document.title)", items: items)
        })
    }
}

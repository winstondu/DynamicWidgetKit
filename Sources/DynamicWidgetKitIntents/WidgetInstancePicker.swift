import AppIntents
import DynamicWidgetKit
import Foundation

/// One choice for a "Widget Instance" parameter: the value to store and the title to show.
public struct WidgetInstanceChoice: Hashable, Sendable {
    /// Pass to `WidgetStore.address(document:instance:)`. Empty for the shared state.
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// Choices for widget configuration pickers when a store keeps state for each placed widget
/// (`WidgetStore.perWidgetState`). The entity, query and provider types stay in your widget
/// extension, since a query that depends on another parameter names your intent type.
public enum WidgetInstancePicker {
    /// The value a "Widget Instance" parameter stores to use a document's shared, default state.
    public static let sharedInstance = ""
    public static let sharedTitle = "Shared"
    public static let newTitle = "New"

    /// An instance that does not exist yet, for a "Widget Instance" parameter's default, so each newly placed
    /// widget starts with its own state. If the system reuses one default for several placements,
    /// they share. Give the parameter an entity built from this, not a bare string: a string
    /// default shows its raw id.
    public static func newInstance() -> WidgetInstanceChoice { WidgetInstanceChoice(id: UUID().uuidString, title: newTitle) }

    /// The default for a "Widget Instance" parameter: a new instance with `perWidgetState`, otherwise
    /// none, so a summary can hide the row with `When(\.$instance, .hasAnyValue)`.
    public static func defaultChoice(in store: WidgetStore) -> WidgetInstanceChoice? {
        store.perWidgetState ? newInstance() : nil
    }

    /// Choices for a "Widget Instance" parameter shown next to a document picker: the shared state, each
    /// existing instance of `documentID`, and a new one. Empty without a document. Without
    /// `perWidgetState`, only the shared state, for a widget placed while the option was on.
    /// Pass the parameter's current value as `current`: while it names an instance not yet created,
    /// the new instance reuses it, so the picker shows it selected.
    public static func choices(for documentID: String?, current: String? = nil,
                               in store: WidgetStore) throws -> [WidgetInstanceChoice] {
        guard let documentID, let document = try store.document(id: documentID) else { return [] }
        guard store.perWidgetState else { return [WidgetInstanceChoice(id: sharedInstance, title: sharedTitle)] }
        let copies = try store.instances(of: document.id)
        let unused = current.flatMap { current in
            current.isEmpty || copies.contains { $0.id == current } ? nil : current
        }
        return [WidgetInstanceChoice(id: sharedInstance, title: sharedTitle)]
            + copies.map { WidgetInstanceChoice(id: $0.id, title: "\(document.title) \($0.number)") }
            + [unused.map { WidgetInstanceChoice(id: $0, title: newTitle) } ?? newInstance()]
    }

    /// The title for a stored "Widget Instance" value: the shared state, an existing instance, or a new one.
    /// Without `perWidgetState` every value reads as the shared state, since the store ignores it. A
    /// widget placed while the option was on keeps its Widget Instance row, and it then says so.
    public static func choice(for instanceID: String, in store: WidgetStore) throws -> WidgetInstanceChoice {
        if instanceID == sharedInstance || !store.perWidgetState {
            return WidgetInstanceChoice(id: instanceID, title: sharedTitle)
        }
        guard let instance = try store.instance(id: instanceID),
              let document = try store.document(id: instance.document) else {
            return WidgetInstanceChoice(id: instanceID, title: newTitle)
        }
        return WidgetInstanceChoice(id: instanceID, title: "\(document.title) \(instance.number)")
    }

    /// Choices for a single picker that stores a document id. Without `perWidgetState`, one item for
    /// each document. With it, a section per document holding its shared state, each instance and a new
    /// one, each valued with the address to store.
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
            let new = WidgetStore.address(document: document.id, instance: newInstance().id)
            items.append(IntentItem(new, title: "\(document.title) – \(newTitle)"))
            return IntentItemSection("\(document.title)", items: items)
        })
    }
}

import AppIntents
import DynamicWidgetKit
import DynamicWidgetKitIntents
import WidgetKit

// Compiled only into the widget extension, so widget buttons and the Display picker
// run there and read the store the widgets use, with or without an App Group.
struct BrowseIntent: AppIntent {
    static let title: LocalizedStringResource = "Browse catalog"
    static let isDiscoverable = false
    @Parameter(title: "Direction") var direction: String

    init() {}
    init(_ direction: CatalogBrowser.Direction) { self.direction = direction.rawValue }

    func perform() async throws -> some IntentResult {
        if let move = CatalogBrowser.Direction(rawValue: direction) {
            try? await Demo.browser().navigate(move)
            WidgetCenter.shared.reloadTimelines(ofKind: Demo.console)
        }
        return .result()
    }
}

struct DownloadIntent: AppIntent {
    static let title: LocalizedStringResource = "Download widget"
    static let isDiscoverable = false
    @Parameter(title: "Program") var key: String
    @Parameter(title: "Revision") var revision: Int

    init() {}
    init(_ item: CatalogItem) {
        key = item.id
        revision = item.revision
    }

    func perform() async throws -> some IntentResult {
        try? await Demo.download(key: key, revision: revision)
        return .result()
    }
}

struct WidgetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget"
    static let defaultQuery = WidgetQuery()

    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ document: WidgetDocument) {
        id = document.id
        title = document.title
    }
}

struct WidgetQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetEntity] {
        let store = try Demo.store()
        return try identifiers.compactMap { try store.document(id: $0).map(WidgetEntity.init) }
    }

    func suggestedEntities() async throws -> [WidgetEntity] {
        try Demo.store().documents().map(WidgetEntity.init)
    }
}

// Older systems can display the native entity picker but may deserialize a
// selected entity as nil. Present the same documents by stable ID there. With
// Demo.perWidgetState the list also offers each copy, valued by its address.
struct WidgetOptions: DynamicOptionsProvider {
    func results() async throws -> IntentItemCollection<String> {
        try WidgetInstancePicker.documents(in: Demo.store())
    }
}

struct SelectWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget") var widget: WidgetEntity?
    var documentID: String? { widget?.id }
}

struct SelectDocumentIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget", optionsProvider: WidgetOptions()) var documentID: String?
}

/// The Display configuration used when `Demo.perWidgetState` is on: a widget plus which copy of its state.
struct SelectWidgetCopyIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget") var widget: WidgetEntity?
    @Parameter(title: "Copy", optionsProvider: CopyOptions()) var copy: String?
    var documentID: String? { widget.map { WidgetStore.address(document: $0.id, instance: copy) } }

    struct CopyOptions: DynamicOptionsProvider {
        @IntentParameterDependency<SelectWidgetCopyIntent>(\.$widget) var selection

        func results() async throws -> IntentItemCollection<String> {
            try WidgetInstancePicker.items(for: selection?.widget.id, in: Demo.store())
        }

        func defaultResult() async -> String? { WidgetInstancePicker.defaultCopy() }
    }
}

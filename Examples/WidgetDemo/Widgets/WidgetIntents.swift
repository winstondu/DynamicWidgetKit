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
// Demo.perWidgetState the list also offers each instance, valued by its address.
struct WidgetOptions: DynamicOptionsProvider {
    func results() async throws -> IntentItemCollection<String> {
        try WidgetInstancePicker.documents(in: Demo.store())
    }
}

/// The Display configuration on iOS 27 and later. It keeps one type whichever way
/// `Demo.perWidgetState` is set: WidgetKit cannot load a placed widget whose saved intent type
/// differs from the kind's, and shows it as a placeholder. The Widget Instance row shows only when
/// it has a value, and it gets a default only while the switch is on.
struct SelectWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget") var widget: WidgetEntity?
    @Parameter(title: "Widget Instance") var instance: WidgetInstanceEntity?

    // Without the option, the store ignores the instance part of the address.
    var documentID: String? { widget.map { WidgetStore.address(document: $0.id, instance: instance?.id) } }

    static var parameterSummary: some ParameterSummary {
        When(\.$instance, .hasAnyValue) {
            Summary {
                \.$widget
                \.$instance
            }
        } otherwise: {
            Summary {
                \.$widget
            }
        }
    }
}

struct SelectDocumentIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget", optionsProvider: WidgetOptions()) var documentID: String?
}

/// Which instance of a widget's state a placement uses. An entity rather than a string, so a new
/// instance shows as "New" instead of its id.
struct WidgetInstanceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Instance"
    static let defaultQuery = WidgetInstanceQuery()

    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ choice: WidgetInstanceChoice) {
        id = choice.id
        title = choice.title
    }
}

// Depends only on the Widget parameter: a query that depends on its own parameter leaves the
// configuration screen without options.
struct WidgetInstanceQuery: EntityQuery {
    @IntentParameterDependency<SelectWidgetIntent>(\.$widget) var widget

    func entities(for identifiers: [String]) async throws -> [WidgetInstanceEntity] {
        let store = try Demo.store()
        return try identifiers.map { WidgetInstanceEntity(try WidgetInstancePicker.choice(for: $0, in: store)) }
    }

    func suggestedEntities() async throws -> [WidgetInstanceEntity] {
        try WidgetInstancePicker.choices(for: widget?.widget.id, in: Demo.store())
            .map(WidgetInstanceEntity.init)
    }

    func defaultResult() async -> WidgetInstanceEntity? {
        (try? WidgetInstancePicker.defaultChoice(in: Demo.store())).map(WidgetInstanceEntity.init)
    }
}

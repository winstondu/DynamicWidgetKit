import Foundation
import WidgetKit
import AppIntents

public struct DynamicWidgetIntents: AppIntentsPackage {}

/// Register in both the app and WidgetBundle initializers. The provider resolves
/// the active account and App Group locally on each invocation.
public struct WidgetHost: Sendable {
    public let store: WidgetStore
    public let displayKind: String
    public let station: @Sendable () async throws -> String

    public init(store: WidgetStore, displayKind: String,
                station: @escaping @Sendable () async throws -> String = { throw WidgetFailure.unavailable }) {
        self.store = store
        self.displayKind = displayKind
        self.station = station
    }

    @MainActor static var resolve: () throws -> WidgetHost = { throw WidgetFailure.unavailable }

    @MainActor public static func register(_ makeHost: @escaping () throws -> WidgetHost) {
        resolve = makeHost
    }

    /// The potentially asynchronous capability runs before acquiring the writer.
    /// Inside the transaction the interpreter checks revision, visibility and
    /// enabled state again and evaluates against the latest committed values.
    @discardableResult
    public func execute(documentKey: String, revision: Int, actionKey: String) async throws -> WidgetDocument {
        guard let document = try store.document(id: documentKey) else { throw WidgetFailure.missing }
        guard document.program.revision == revision else { throw WidgetFailure.changed }
        let runtime = try WidgetRuntime(program: document.program)
        let needsLocation = try runtime.requiresLocation(actionKey: actionKey, state: document.state)
        let result = needsLocation ? try await station() : nil
        return try store.mutate(id: documentKey, revision: revision) { current in
            guard current.program == document.program else { throw WidgetFailure.changed }
            if needsLocation, current.stateVersion != document.stateVersion {
                throw WidgetFailure.changed
            }
            return try runtime.apply(actionKey: actionKey, state: current.state, station: result)
        }
    }

    @discardableResult
    public func save(_ state: WidgetState, for document: WidgetDocument) throws -> WidgetDocument {
        try store.mutate(id: document.id, revision: document.program.revision) { current in
            guard current.stateVersion == document.stateVersion else { throw WidgetFailure.changed }
            _ = try WidgetRuntime(program: current.program).render(state: state)
            return state
        }
    }
}

public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentKey: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Action") public var actionKey: String

    public init() {}
    public init(documentKey: String, revision: Int, actionKey: String) {
        self.documentKey = documentKey
        self.revision = revision
        self.actionKey = actionKey
    }

    public func perform() async throws -> some IntentResult {
        let host = try await WidgetHost.resolve()
        defer { WidgetCenter.shared.reloadTimelines(ofKind: host.displayKind) }
        try await host.execute(documentKey: documentKey, revision: revision, actionKey: actionKey)
        return .result()
    }
}

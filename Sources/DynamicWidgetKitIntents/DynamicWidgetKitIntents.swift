import AppIntents
import DynamicWidgetKit
import SwiftUI

public struct DynamicWidgetIntents: AppIntentsPackage {}

public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentKey: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Action") public var actionKey: String
    @Parameter(title: "Family") public var family: String

    public init() {}

    public init(documentKey: String, revision: Int, actionKey: String, family: String = "medium") {
        self.documentKey = documentKey
        self.revision = revision
        self.actionKey = actionKey
        self.family = family
    }

    public func perform() async throws -> some IntentResult {
        try await WidgetHost.perform(WidgetActionRequest(
            documentKey: documentKey,
            revision: revision,
            actionKey: actionKey,
            family: family
        ))
        return .result()
    }
}

public extension View {
    func executesWidgetActionsInExtension() -> some View {
        widgetActionHandler(.intent {
            ExecuteWidgetAction(
                documentKey: $0.documentKey,
                revision: $0.revision,
                actionKey: $0.actionKey,
                family: $0.family
            )
        })
    }
}

import AppIntents
import DynamicWidgetKit
import SwiftUI

public struct DynamicWidgetIntents: AppIntentsPackage {}

/// Runs a layout button through `WidgetHost.current()`.
public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentID: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Action") public var actionID: String
    @Parameter(title: "Family") public var family: String

    public init() {}

    init(_ request: WidgetActionRequest) {
        documentID = request.documentID
        revision = request.revision
        actionID = request.actionID
        family = request.family.rawValue
    }

    public func perform() async throws -> some IntentResult {
        let request = WidgetActionRequest(documentID: documentID, revision: revision, actionID: actionID,
                                          family: WidgetProgram.Family(rawValue: family) ?? .medium)
        try await WidgetHost.current().perform(request)
        return .result()
    }
}

extension View {
    /// Makes layout buttons run `ExecuteWidgetAction`. Apply it in the widget extension.
    public func executesWidgetActionsInExtension() -> some View {
        widgetActionHandler(.intent { ExecuteWidgetAction($0) })
    }
}

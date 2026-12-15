import AppIntents
import DynamicWidgetKit
import SwiftUI

/// App Intents used by DynamicWidgetKit widget extensions.
public struct DynamicWidgetIntents: AppIntentsPackage {}

/// Runs a layout button through `WidgetHost.current()`.
public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentID: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Press") public var press: String
    @Parameter(title: "Family") public var family: String
    @Parameter(title: "Entry time") public var now: Double
    @Parameter(title: "State digest") public var stateDigest: String

    public init() {}

    init(_ request: WidgetActionRequest) {
        documentID = request.documentID
        revision = request.revision
        press = request.press
        family = request.family.rawValue
        now = request.now
        stateDigest = request.stateDigest
    }

    public func perform() async throws -> some IntentResult {
        guard let family = WidgetProgram.Family(rawValue: family) else { throw WidgetError.unknownAction }
        let request = WidgetActionRequest(documentID: documentID, revision: revision, press: press,
                                          family: family, now: now, stateDigest: stateDigest)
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

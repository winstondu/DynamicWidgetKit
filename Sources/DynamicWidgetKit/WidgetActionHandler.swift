import AppIntents
import SwiftUI
import DynamicWidgetCore

/// A tap on a layout button, addressed to the document and revision that rendered it.
public struct WidgetActionRequest: Sendable, Hashable {
    public let documentID: String
    public let revision: Int
    public let actionID: String
    public let family: WidgetProgram.Family

    public init(documentID: String, revision: Int, actionID: String, family: WidgetProgram.Family) {
        self.documentID = documentID
        self.revision = revision
        self.actionID = actionID
        self.family = family
    }
}

/// How `DynamicWidgetView` turns layout buttons into controls. Without a handler buttons are inert.
public enum WidgetActionHandler: Sendable {
    /// For widget extensions: each button runs the returned intent.
    case intent(@Sendable (WidgetActionRequest) -> any AppIntent)
    /// For in-app previews: each button calls the closure.
    case perform(@Sendable (WidgetActionRequest) async -> Void)
}

extension EnvironmentValues {
    @Entry public var widgetActionHandler: WidgetActionHandler? = nil
}

extension View {
    public func widgetActionHandler(_ handler: WidgetActionHandler?) -> some View {
        environment(\.widgetActionHandler, handler)
    }
}

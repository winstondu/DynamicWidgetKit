import AppIntents
import SwiftUI

public struct WidgetActionRequest: Sendable, Hashable {
    public let documentKey: String
    public let revision: Int
    public let actionKey: String
    public let family: String

    public init(documentKey: String, revision: Int, actionKey: String, family: String) {
        self.documentKey = documentKey
        self.revision = revision
        self.actionKey = actionKey
        self.family = family
    }
}

public enum WidgetActionHandler: Sendable {
    case intent(@Sendable (WidgetActionRequest) -> any AppIntent)
    case perform(@Sendable (WidgetActionRequest) async -> Void)
}

private struct WidgetActionHandlerKey: EnvironmentKey {
    static let defaultValue: WidgetActionHandler? = nil
}

public extension EnvironmentValues {
    var widgetActionHandler: WidgetActionHandler? {
        get { self[WidgetActionHandlerKey.self] }
        set { self[WidgetActionHandlerKey.self] = newValue }
    }
}

public extension View {
    func widgetActionHandler(_ handler: WidgetActionHandler?) -> some View {
        environment(\.widgetActionHandler, handler)
    }
}

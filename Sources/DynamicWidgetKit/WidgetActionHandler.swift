import AppIntents
import SwiftUI
import DynamicWidgetCore

/// A button press or field write, addressed to the document and revision that rendered it.
public struct WidgetActionRequest: Sendable, Hashable {
    public let documentID: String
    public let revision: Int
    /// The encoded OpenUI press, including its element address.
    public let press: String
    public let family: WidgetProgram.Family
    /// The timeline entry's Unix timestamp in milliseconds.
    public let now: Double
    /// The rendered state digest, used to reject stale list positions.
    public let stateDigest: String

    /// Reconstitutes a request from the values carried by an App Intent.
    public init(documentID: String, revision: Int, press: String, family: WidgetProgram.Family,
                now: Double, stateDigest: String) {
        self.documentID = documentID
        self.revision = revision
        self.press = press
        self.family = family
        self.now = now
        self.stateDigest = stateDigest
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
    /// The destination for presses in this widget, or nil for a read-only preview.
    @Entry public var widgetActionHandler: WidgetActionHandler? = nil
}

extension View {
    /// Installs the handler for widget buttons and bound fields below this view.
    public func widgetActionHandler(_ handler: WidgetActionHandler?) -> some View {
        environment(\.widgetActionHandler, handler)
    }
}

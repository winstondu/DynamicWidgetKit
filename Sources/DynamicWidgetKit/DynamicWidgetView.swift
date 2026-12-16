import AppIntents
import DynamicWidgetCore
import OpenUI
import OpenUIIntelligentUI
import SwiftUI
import WidgetKit

extension EnvironmentValues {
    /// Outside WidgetKit, extend the root's background through the simulated content margin.
    @Entry var widgetPreviewMargin: CGFloat? = nil
}

/// Draws a prepared OpenUI snapshot for the current widget family.
public struct DynamicWidgetView: View {
    private let widget: DynamicWidget
    private let familyOverride: WidgetFamily?
    private let displaySize: CGSize?
    @Environment(\.widgetFamily) private var environmentFamily
    @Environment(\.widgetActionHandler) private var handler
    @State private var cache = SnapshotCache()

    /// Supply the timeline context's display size for viewport-relative layout.
    /// Passing a family explicitly simulates WidgetKit's content margins for an in-app preview.
    public init(widget: DynamicWidget, family: WidgetFamily? = nil, displaySize: CGSize? = nil) {
        self.widget = widget
        self.familyOverride = family
        self.displaySize = displaySize
    }

    public var body: some View {
        if familyOverride == nil {
            content
        } else {
            let margin: CGFloat = 16
            content
                .environment(\.widgetPreviewMargin, margin)
                .padding(margin)
                .background(.background)
        }
    }

    private var family: WidgetProgram.Family {
        switch familyOverride ?? environmentFamily {
        case .systemSmall: .small
        case .systemLarge: .large
        default: .medium
        }
    }

    private var nominalSize: CGSize {
        switch family {
        case .small: CGSize(width: 170, height: 170)
        case .medium: CGSize(width: 364, height: 170)
        case .large: CGSize(width: 364, height: 382)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = widget.failure {
            errorCard(failure)
        } else if let state = widget.states[family] {
            if let snapshot = try? snapshot(state), snapshot.hasRoot {
                OpenUISnapshotView(snapshot)
                    .environment(\.intelligentTextSelectionEnabled, false)
                    .environment(\.intelligentContainerCompositingEnabled, false)
                    // Animate changed text between entries, such as a counter's value.
                    .contentTransition(.numericText())
                    .openUIPressDelivery(delivery)
                    .intelligentUIViewport(displaySize ?? nominalSize)
                    .privacySensitive(widget.sensitive)
            } else {
                errorCard("This layout could not be displayed.")
            }
        } else {
            errorCard("This size is not supported.")
        }
    }

    private func snapshot(_ state: JSONValue) throws -> OpenUISnapshot {
        let key = SnapshotCache.Key(source: widget.source, digest: widget.stateDigest, family: family, now: widget.now)
        return try cache.snapshot(key: key) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let json = String(decoding: try encoder.encode(state), as: UTF8.self)
            return try OpenUISnapshot(library: KitLibrary.library, source: widget.source, state: OpenUIState(json: json))
        }
    }

    private var delivery: OpenUIPressDelivery {
        .view { [widget, family, handler] press, label in
            let request = WidgetActionRequest(documentID: widget.documentID, revision: widget.revision,
                                              press: press.encoded, family: family,
                                              now: widget.now.timeIntervalSince1970 * 1_000,
                                              stateDigest: widget.stateDigest)
            switch handler {
            case .intent(let make):
                return AnyView(Button(intent: make(request)) { label })
            case .perform(let perform):
                return AnyView(Button { Task { await perform(request) } } label: { label })
            case nil:
                // Keep the component's button style in a read-only preview.
                return AnyView(Button(action: {}) { label }.allowsHitTesting(false))
            }
        }
    }

    private func errorCard(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange)
            Text("Couldn’t show this widget").font(.system(.headline, design: .rounded, weight: .bold))
            Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .containerBackground(Color.clear, for: .widget)
    }
}

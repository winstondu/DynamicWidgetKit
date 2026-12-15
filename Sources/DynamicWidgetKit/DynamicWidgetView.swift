import AppIntents
import SwiftUI
import WidgetKit
import DynamicWidgetCore

/// Draws a `DynamicWidget` for the current widget family.
///
/// Every node and style value maps directly onto SwiftUI; anything the layout leaves unset keeps the
/// SwiftUI and WidgetKit default. The root node's `background` becomes the widget's container background.
public struct DynamicWidgetView: View {
    private let widget: DynamicWidget
    private let familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    @Environment(\.colorScheme) private var colorScheme

    /// A non-nil family marks preview rendering outside WidgetKit.
    public init(widget: DynamicWidget, family: WidgetFamily? = nil) {
        self.widget = widget
        self.familyOverride = family
    }

    @ViewBuilder
    public var body: some View {
        if familyOverride == nil {
            content
        } else {
            // Stands in for the content margins that WidgetKit adds around a real widget.
            content
                .padding(16)
                .background(previewBackground)
        }
    }

    private var family: WidgetProgram.Family {
        switch familyOverride ?? environmentFamily {
        case .systemSmall: .small
        case .systemLarge: .large
        default: .medium
        }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = widget.failure {
            errorCard(failure)
        } else if let root = widget.layouts[family] {
            rootView(root)
        } else {
            errorCard("This size is not supported.")
        }
    }

    private func rootView(_ root: WidgetNode) -> some View {
        var node = root
        // The root background (and the radius that shapes it) is the container background instead.
        if root.style.background != nil {
            node.style.background = nil
            node.style.radius = nil
        }
        let scope = ActionScope(documentID: widget.documentID, revision: widget.revision, family: family)
        return NodeView(node: node, scope: scope)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: root.style.align?.swiftUI ?? .topLeading)
            .privacySensitive(widget.sensitive)
            .containerBackground(root.style.background?.shapeStyle ?? AnyShapeStyle(Color.clear), for: .widget)
    }

    /// The root background, or the system background where the layout sets none.
    private var previewBackground: AnyShapeStyle {
        if widget.failure == nil, let background = widget.layouts[family]?.style.background {
            return background.shapeStyle
        }
        return AnyShapeStyle(colorScheme == .dark ? Color.black : Color.white)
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

/// What a button needs to address its request.
private struct ActionScope {
    let documentID: String
    let revision: Int
    let family: WidgetProgram.Family
}

private struct NodeView: View {
    let node: WidgetNode
    let scope: ActionScope
    @Environment(\.widgetActionHandler) private var handler

    var body: some View {
        content.modifier(StyleModifier(style: node.style))
    }

    @ViewBuilder
    private var content: some View {
        switch node.kind {
        case let .stack(axis, gap: gap, alignment: alignment, children: children):
            switch axis {
            case .col:
                VStack(alignment: alignment.horizontal, spacing: points(gap)) { items(children) }
            case .row:
                HStack(alignment: alignment.vertical, spacing: points(gap)) { items(children) }
            case .layers:
                ZStack(alignment: alignment.layered) { items(children) }
            }
        case .text(let text):
            Text(verbatim: text)
        case let .time(date, format):
            Text(date, style: format.dateStyle)
        case .icon(let name):
            Image(systemName: name)
        case .progress(let value):
            ProgressView(value: value)
                .progressViewStyle(.linear)
        case let .button(actionID: actionID, isEnabled: isEnabled, label: label, content: face):
            button(actionID: actionID, isEnabled: isEnabled, label: label, face: face)
        case .spacer(minLength: let minLength):
            Spacer(minLength: points(minLength))
        case .divider:
            Divider()
        }
    }

    private func items(_ nodes: [WidgetNode]) -> some View {
        ForEach(Array(nodes.enumerated()), id: \.offset) { item in
            NodeView(node: item.element, scope: scope)
        }
    }

    @ViewBuilder
    private func button(actionID: String, isEnabled: Bool, label: String?, face: WidgetNode) -> some View {
        let request = WidgetActionRequest(documentID: scope.documentID, revision: scope.revision,
                                          actionID: actionID, family: scope.family)
        let faceView = NodeView(node: face, scope: scope)
        switch handler {
        case .intent(let makeIntent)?:
            intentButton(makeIntent(request), face: faceView)
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .with(label) { $0.accessibilityLabel($1) }
        case .perform(let perform)?:
            Button {
                Task { await perform(request) }
            } label: {
                faceView
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .with(label) { $0.accessibilityLabel($1) }
        case nil:
            faceView
        }
    }

    /// Opens the `any AppIntent` existential. The result type does not mention `Intent`, so the
    /// opened type is not erased at the call site.
    private func intentButton<Intent: AppIntent>(_ intent: Intent, face: NodeView) -> Button<NodeView> {
        Button(intent: intent) { face }
    }
}

/// Applies a `WidgetStyle`: text, then padding, frame, background and opacity, then environment.
private struct StyleModifier: ViewModifier {
    let style: WidgetStyle

    func body(content: Content) -> some View {
        let font = content
            .with(style.size) { $0.font(.system(size: CGFloat($1))) }
            .with(style.weight) { $0.fontWeight($1.swiftUI) }
            .with(style.design) { $0.fontDesign($1.swiftUI) }
            .with(style.color) { $0.foregroundStyle($1.shapeStyle) }
        let text = font
            .with(style.maxLines) { $0.lineLimit($1) }
            .with(style.minScale) { $0.minimumScaleFactor(CGFloat($1)) }
            .when(style.tabularNums == true) { $0.monospacedDigit() }
            .with(style.tracking) { $0.tracking(CGFloat($1)) }
            .with(style.textAlign) { $0.multilineTextAlignment($1.swiftUI) }
        let padded = AnyView(text)
            .with(style.padding) { $0.padding(CGFloat($1)) }
            .with(style.paddingX) { $0.padding(.horizontal, CGFloat($1)) }
            .with(style.paddingY) { $0.padding(.vertical, CGFloat($1)) }

        let alignment = style.align?.swiftUI ?? .center
        let width = style.width?.fixed
        let height = style.height?.fixed
        let maxWidth: CGFloat? = style.width == .fill ? .infinity : nil
        let maxHeight: CGFloat? = style.height == .fill ? .infinity : nil
        let minWidth = points(style.minWidth)
        let minHeight = points(style.minHeight)
        let framed = padded
            .when(width != nil || height != nil) {
                $0.frame(width: width, height: height, alignment: alignment)
            }
            .when(maxWidth != nil || maxHeight != nil || minWidth != nil || minHeight != nil) {
                $0.frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: minHeight, maxHeight: maxHeight,
                         alignment: alignment)
            }

        let shape = (style.radius ?? .points(0)).shape
        let boxed = AnyView(framed)
            .with(style.background) { $0.background($1.shapeStyle, in: shape) }
            .when(style.background == nil && style.radius != nil) { $0.clipShape(shape) }
            .with(style.opacity) { $0.opacity($1) }
        return boxed
            .with(style.tint) { $0.tint($1.color) }
            .with(style.scheme) { $0.environment(\.colorScheme, $1.swiftUI) }
    }
}

private extension View {
    /// Applies `modify` only when `value` is set, so an unset style value leaves the inherited one alone.
    @ViewBuilder
    func with<Value, Modified: View>(_ value: Value?, _ modify: (Self, Value) -> Modified) -> some View {
        if let value {
            modify(self, value)
        } else {
            self
        }
    }

    @ViewBuilder
    func when<Modified: View>(_ condition: Bool, _ modify: (Self) -> Modified) -> some View {
        if condition {
            modify(self)
        } else {
            self
        }
    }
}

private func points(_ value: Double?) -> CGFloat? {
    value.map { CGFloat($0) }
}

private extension WidgetNode.StackAlignment {
    var horizontal: HorizontalAlignment {
        switch self {
        case .start: .leading
        case .center, .baseline: .center
        case .end: .trailing
        }
    }

    var vertical: VerticalAlignment {
        switch self {
        case .start: .top
        case .center: .center
        case .end: .bottom
        case .baseline: .firstTextBaseline
        }
    }

    var layered: SwiftUI.Alignment {
        switch self {
        case .start: .leading
        case .center, .baseline: .center
        case .end: .trailing
        }
    }
}

private extension WidgetNode.TimeFormat {
    var dateStyle: Text.DateStyle {
        switch self {
        case .relative: .relative
        case .timer: .timer
        case .offset: .offset
        case .time: .time
        case .date: .date
        }
    }
}

private extension WidgetStyle.Weight {
    var swiftUI: Font.Weight {
        switch self {
        case .light: .light
        case .normal: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
}

private extension WidgetStyle.Design {
    var swiftUI: Font.Design {
        switch self {
        case .default: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

private extension WidgetStyle.TextAlignment {
    var swiftUI: SwiftUI.TextAlignment {
        switch self {
        case .start: .leading
        case .center: .center
        case .end: .trailing
        }
    }
}

private extension WidgetStyle.Scheme {
    var swiftUI: ColorScheme {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }
}

private extension WidgetStyle.Alignment {
    var swiftUI: SwiftUI.Alignment {
        switch self {
        case .topStart: .topLeading
        case .top: .top
        case .topEnd: .topTrailing
        case .start: .leading
        case .center: .center
        case .end: .trailing
        case .bottomStart: .bottomLeading
        case .bottom: .bottom
        case .bottomEnd: .bottomTrailing
        }
    }
}

private extension WidgetStyle.Length {
    var fixed: CGFloat? {
        if case .points(let value) = self { CGFloat(value) } else { nil }
    }
}

private extension WidgetStyle.Radius {
    var shape: AnyShape {
        switch self {
        case .points(let value): AnyShape(RoundedRectangle(cornerRadius: CGFloat(value), style: .continuous))
        case .full: AnyShape(Capsule(style: .continuous))
        }
    }
}

private extension WidgetColor {
    var shapeStyle: AnyShapeStyle {
        switch self {
        case .ink: AnyShapeStyle(.primary)
        case .muted: AnyShapeStyle(.secondary)
        case .faint: AnyShapeStyle(.tertiary)
        case .surface: AnyShapeStyle(.quaternary)
        case .tint: AnyShapeStyle(.tint)
        case .transparent, .rgba: AnyShapeStyle(color)
        }
    }

    /// For `tint`, which takes a `Color`: `faint` and `surface` have none and fall back to the
    /// accent color, like `tint` itself.
    var color: Color {
        switch self {
        case .ink: .primary
        case .muted: .secondary
        case .faint, .surface, .tint: .accentColor
        case .transparent: .clear
        case let .rgba(red: red, green: green, blue: blue, alpha: alpha):
            Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
        }
    }
}

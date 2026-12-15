import AppIntents
import SwiftUI
import WidgetKit
import OpenUILang

public struct DynamicWidget: Sendable {
    public let documentKey: String
    public let revision: Int
    public let programKey: String
    public let trees: [String: ElementNode]
    public let families: [String]
    public let sensitive: Bool
    public let background: String
    public let tint: String?
    public let familyBackgrounds: [String: String]
    public let familyTints: [String: String]
    public let failureReason: String?
    public let refresh: String?

    public init(document: WidgetDocument, now: Date = .now) {
        self.documentKey = document.id
        self.revision = document.program.revision
        self.programKey = document.program.programKey
        self.families = document.program.families
        self.sensitive = document.program.permissions.contains("location")
        self.refresh = document.program.refresh
        do {
            let runtime = try WidgetRuntime(program: document.program)
            var rendered = [String: ElementNode]()
            for family in document.program.families {
                rendered[family] = try runtime.render(state: document.state, family: family, now: now)
            }
            self.trees = rendered
            self.familyBackgrounds = rendered.mapValues { $0.props["background"]?.widgetString ?? "system" }
            self.familyTints = rendered.compactMapValues { $0.props["tint"]?.widgetString }
            self.background = rendered["small"]?.props["background"]?.widgetString
                ?? rendered["medium"]?.props["background"]?.widgetString
                ?? rendered["large"]?.props["background"]?.widgetString ?? "system"
            self.tint = rendered["small"]?.props["tint"]?.widgetString
                ?? rendered["medium"]?.props["tint"]?.widgetString
                ?? rendered["large"]?.props["tint"]?.widgetString
            self.failureReason = nil
        } catch {
            self.trees = [:]
            self.background = "system"
            self.tint = nil
            self.familyBackgrounds = [:]
            self.familyTints = [:]
            self.failureReason = error.localizedDescription
        }
    }
}

public struct DynamicWidgetView: View {
    private let widget: DynamicWidget
    private let date: Date
    private let familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetActionHandler) private var widgetActionHandler
    private var familyKey: String {
        switch familyOverride ?? family {
        case .systemSmall: "small"
        case .systemLarge: "large"
        default: "medium"
        }
    }
    private var small: Bool { familyKey == "small" }
    private var large: Bool { familyKey == "large" }
    private var containerBackgroundColor: Color {
        let background = widget.familyBackgrounds[familyKey] ?? widget.background
        guard background != "system" else { return .clear }
        return color(background) ?? .black
    }
    private var previewBackgroundColor: Color {
        let background = widget.familyBackgrounds[familyKey] ?? widget.background
        guard background == "system" else { return containerBackgroundColor }
        return colorScheme == .dark ? .black : .white
    }

    /// A non-nil family marks preview rendering outside WidgetKit.
    public init(widget: DynamicWidget, date: Date, family: WidgetFamily? = nil) {
        self.widget = widget
        self.date = date
        self.familyOverride = family
    }

    @ViewBuilder
    public var body: some View {
        let background = widget.familyBackgrounds[familyKey] ?? widget.background
        let backgroundScheme = colorScheme(for: background)
        let content = Group {
            if let reason = widget.failureReason {
                errorCard(reason)
            } else if widget.families.contains(familyKey), let tree = widget.trees[familyKey] {
                element(tree)
                    .foregroundStyle(backgroundScheme == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.primary))
                    .environment(\.colorScheme, backgroundScheme ?? colorScheme)
                    .privacySensitive(widget.sensitive)
            } else {
                errorCard("This size is not supported.")
            }
        }.tint(color(widget.familyTints[familyKey] ?? widget.tint))
        if familyOverride != nil {
            content
                .containerBackground(for: .widget) { containerBackgroundColor }
                .padding(16)
                .background(previewBackgroundColor)
        } else {
            content.containerBackground(for: .widget) { containerBackgroundColor }
        }
    }

    private func colorScheme(for background: String) -> ColorScheme? {
        guard background.first == "#", let rgb = UInt32(background.dropFirst(), radix: 16) else { return nil }
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        return luminance < 0.179 ? .dark : .light
    }

    private func element(_ element: ElementNode) -> AnyView {
        switch element.typeName {
        case "Widget":
            let spacing: Double = large ? 16 : familyKey == "medium" ? 6 : 8
            return AnyView(stack(children(element), direction: "vertical", spacing: spacing, alignment: "leading")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        case "Stack":
            return AnyView(stack(children(element), direction: element.string("direction") ?? "vertical",
                                 spacing: element.number("spacing") ?? 8,
                                 alignment: element.string("align") ?? "leading"))
        case "Text":
            return AnyView(text(element.string("text") ?? "", style: element.string("style") ?? "body",
                                weight: element.string("weight") ?? "regular")
                .foregroundStyle(color(element.string("color")) ?? Color.primary))
        case "Metric":
            let value = element.number("value") ?? 0
            return AnyView(VStack(alignment: large ? .center : .leading, spacing: 2) {
                Text(element.string("label") ?? "").font(large ? .headline : .caption2.weight(.semibold)).tracking(1.1)
                    .foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
                Text(value.formatted(.number.precision(.fractionLength(0...2))))
                    .font(.system(size: large ? 96 : small ? 37 : 46, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
            }.frame(maxWidth: large ? .infinity : nil, maxHeight: large ? .infinity : nil))
        case "Progress":
            let value = min(1, max(0, element.number("value") ?? 0))
            return AnyView(GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.tint).frame(width: geometry.size.width * value)
                }
            }.frame(height: 4))
        case "Badge":
            let label = element.string("text") ?? ""
            let fill = color(element.string("color")) ?? .secondary
            let foreground = color(element.string("textColor")) ?? .white
            let diameter: CGFloat = large ? 24 : 18
            return AnyView(Text(label).font(.caption2.weight(.bold)).lineLimit(1)
                .frame(minWidth: label.count <= 2 ? diameter : nil, minHeight: diameter)
                .padding(.horizontal, label.count <= 2 ? 0 : 9)
                .foregroundStyle(foreground)
                .background(fill, in: label.count <= 2 ? AnyShape(Circle()) : AnyShape(Capsule())))
        case "Countdown":
            let timestamp = element.number("at") ?? date.timeIntervalSince1970
            let minimumTimestamp = Date.distantPast.timeIntervalSince1970
            let maximumTimestamp = Date.distantFuture.timeIntervalSince1970
            let font = Font.system(.caption, design: .rounded).weight(.semibold)
            let foreground = color(element.string("color")) ?? Color.primary
            guard timestamp.isFinite,
                  timestamp >= minimumTimestamp,
                  timestamp <= maximumTimestamp else {
                return AnyView(Text("—").font(font).monospacedDigit().foregroundStyle(foreground))
            }
            let target = Date(timeIntervalSince1970: timestamp)
            let style = element.string("style")
            if style == "elapsed" {
                return AnyView(Text(target, style: .relative)
                    .font(font).monospacedDigit().foregroundStyle(foreground))
            }
            if style == "compact" {
                let remaining = target.timeIntervalSince(date)
                guard let value = compactCountdownLabel(remaining: remaining) else {
                    return AnyView(Text("—").font(font).monospacedDigit().foregroundStyle(foreground))
                }
                if value == "Now" {
                    return AnyView(Text(value).font(font).monospacedDigit().foregroundStyle(foreground))
                }
                return AnyView(HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value).font(font)
                    Text("m").font(.system(.caption2, design: .rounded).weight(.semibold))
                }.monospacedDigit().foregroundStyle(foreground))
            }
            if element.string("style") == "minutes" {
                let remaining = target.timeIntervalSince(date)
                guard remaining.isFinite else {
                    return AnyView(Text("—").font(font).monospacedDigit().foregroundStyle(foreground))
                }
                let label: String
                if remaining <= 30 {
                    label = "Now"
                } else {
                    let minutes = (remaining / 60).rounded(.up)
                    guard minutes.isFinite, minutes <= Double(Int.max / 2) else {
                        return AnyView(Text("—").font(font).monospacedDigit().foregroundStyle(foreground))
                    }
                    label = "\(Int(minutes)) min"
                }
                return AnyView(Text(label)
                    .font(font).monospacedDigit().foregroundStyle(foreground))
            }
            if target <= date {
                return AnyView(Text("Now")
                    .font(font).monospacedDigit().foregroundStyle(foreground))
            }
            if element.string("style") == "timer" {
                return AnyView(Text(timerInterval: date...target, countsDown: true)
                    .font(font).monospacedDigit().foregroundStyle(foreground))
            }
            return AnyView(Text(target, style: .relative)
                .font(font).monospacedDigit().foregroundStyle(foreground))
        case "Icon":
            return AnyView(Image(systemName: element.string("name") ?? "questionmark")
                .font(.system(size: small ? 16 : 20, weight: .semibold))
                .foregroundStyle(color(element.string("color")) ?? Color.primary))
        case "Button":
            return AnyView(button(element))
        case "Spacer":
            return AnyView(Spacer(minLength: 0))
        case "Divider":
            return AnyView(Divider())
        default:
            return AnyView(errorCard("Unsupported widget component."))
        }
    }

    private func stack(_ children: [ElementNode], direction: String, spacing: Double, alignment: String) -> AnyView {
        let views = children.map(element)
        let horizontalAlignment: HorizontalAlignment = alignment == "center" ? .center : alignment == "trailing" ? .trailing : .leading
        let verticalAlignment: VerticalAlignment = alignment == "center" ? .center : alignment == "trailing" ? .bottom : .top
        if direction == "horizontal" {
            let frameAlignment: Alignment = children.contains { $0.typeName == "Spacer" }
                ? alignment == "center" ? .center : alignment == "trailing" ? .trailing : .leading
                : .leading
            return AnyView(HStack(alignment: verticalAlignment, spacing: spacing) {
                ForEach(views.indices, id: \.self) { views[$0] }
            }.frame(maxWidth: .infinity, alignment: frameAlignment))
        }
        return AnyView(VStack(alignment: horizontalAlignment, spacing: spacing) {
            ForEach(views.indices, id: \.self) { views[$0] }
        }.frame(maxWidth: .infinity, alignment: alignment == "center" ? .center : alignment == "trailing" ? .trailing : .leading))
    }

    @ViewBuilder
    private func button(_ item: ElementNode) -> some View {
        let label = item.string("label") ?? ""
        let key = item.actionKey ?? "invalid"
        let style = item.string("style") ?? "secondary"
        let selected = item.boolean("selected") ?? false
        let enabled = item.boolean("enabled") ?? true
        let request = WidgetActionRequest(
            documentKey: widget.documentKey,
            revision: widget.revision,
            actionKey: key,
            family: familyKey
        )
        if style == "icon" {
            iconButton(item, request: request, label: label, diameter: small ? 29 : 36,
                       prominent: selected || style == "primary", enabled: enabled)
        } else if style == "glyph" {
            glyphButton(item, request: request, label: label, enabled: enabled)
        } else {
            let isToggle = style == "toggle"
            let prominent = style == "primary" || selected
            let layout = isToggle && !large ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
            actionButton(request: request) {
                layout {
                    if let icon = item.string("icon") { Image(systemName: icon) }
                    Text(label).lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.system(size: small ? 12 : large ? 17 : 14, weight: .semibold))
                .padding(.vertical, isToggle ? 4 : 0)
                .frame(maxWidth: .infinity, minHeight: small ? 29 : 36, idealHeight: large ? 54 : nil,
                       maxHeight: large ? 54 : nil)
                .padding(.horizontal, isToggle ? 6 : 10)
                .foregroundStyle(prominent ? AnyShapeStyle(Color.black) : AnyShapeStyle(.primary))
                .background(prominent ? AnyShapeStyle(Color.accentColor.opacity(0.9)) : AnyShapeStyle(.primary.opacity(0.1)),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .disabled(!enabled)
        }
    }

    private func iconButton(
        _ item: ElementNode,
        request: WidgetActionRequest,
        label: String,
        diameter: CGFloat,
        prominent: Bool,
        enabled: Bool
    ) -> some View {
        actionButton(request: request) {
            iconLabel(item, diameter: diameter)
                .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)),
                            in: Circle())
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(!enabled)
    }

    private func glyphButton(
        _ item: ElementNode,
        request: WidgetActionRequest,
        label: String,
        enabled: Bool
    ) -> some View {
        actionButton(request: request) {
            Image(systemName: item.string("icon") ?? "questionmark")
                .font(.system(size: small ? 14 : 16, weight: .semibold))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(!enabled)
    }

    @ViewBuilder
    private func actionButton<Label: View>(
        request: WidgetActionRequest,
        @ViewBuilder label: @escaping () -> Label
    ) -> some View {
        if let widgetActionHandler {
            switch widgetActionHandler {
            case .intent(let makeIntent):
                appIntentButton(makeIntent(request), label: label)
            case .perform(let perform):
                Button {
                    Task { await perform(request) }
                } label: {
                    label()
                }
            }
        } else {
            label()
        }
    }

    private func appIntentButton<Intent: AppIntent, Label: View>(
        _ intent: Intent,
        @ViewBuilder label: @escaping () -> Label
    ) -> AnyView {
        AnyView(Button(intent: intent, label: label))
    }

    private func iconLabel(_ item: ElementNode, diameter: CGFloat) -> some View {
        ZStack {
            if let icon = item.string("icon") { Image(systemName: icon) }
        }
        .font(.system(size: small ? 12 : 14, weight: .semibold))
        .frame(width: diameter, height: diameter)
    }

    private func children(_ element: ElementNode) -> [ElementNode] {
        element.childElements
    }

    private func text(_ value: String, style: String, weight: String) -> some View {
        let size: CGFloat = switch style {
        case "title": small ? 19 : large ? 23 : 18
        case "headline": 16
        case "caption": 12
        case "footnote": 11
        case "display": large ? 34 : 26
        default: 14
        }
        let fontWeight: Font.Weight = switch weight {
        case "bold": .bold
        case "semibold": .semibold
        default: .regular
        }
        let lineLimit = switch style {
        case "headline", "title": 1
        case "caption", "footnote": 2
        default: 3
        }
        return Text(value).font(.system(size: size, weight: fontWeight, design: .rounded))
            .lineLimit(lineLimit).minimumScaleFactor(0.7)
    }

    private func color(_ hex: String?) -> Color? {
        guard let hex, hex.count == 7, hex.first == "#" else { return nil }
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255,
                     blue: Double(value & 255) / 255)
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
    }
}

func compactCountdownLabel(remaining: TimeInterval) -> String? {
    guard remaining.isFinite else { return nil }
    if remaining <= 30 { return "Now" }
    let minutes = (remaining / 60).rounded(.up)
    guard minutes.isFinite, minutes <= Double(Int.max / 2) else { return nil }
    return String(Int(minutes))
}

private extension ElementNode {
    func string(_ key: String) -> String? { props[key]?.widgetString }
    func number(_ key: String) -> Double? {
        guard case .number(let value)? = props[key]?.kind else { return nil }
        return value
    }
    func boolean(_ key: String) -> Bool? {
        guard case .bool(let value)? = props[key]?.kind else { return nil }
        return value
    }
}

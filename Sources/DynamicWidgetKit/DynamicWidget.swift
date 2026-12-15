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
    private var familyKey: String {
        switch familyOverride ?? family {
        case .systemSmall: "small"
        case .systemLarge: "large"
        default: "medium"
        }
    }
    private var small: Bool { familyKey == "small" }
    private var large: Bool { familyKey == "large" }

    public init(widget: DynamicWidget, date: Date, family: WidgetFamily? = nil) {
        self.widget = widget
        self.date = date
        self.familyOverride = family
    }

    public var body: some View {
        Group {
            if let reason = widget.failureReason {
                errorCard(reason)
            } else if widget.families.contains(familyKey), let tree = widget.trees[familyKey] {
                element(tree).privacySensitive(widget.sensitive)
            } else {
                errorCard("This size is not supported.")
            }
        }
        .tint(color(widget.familyTints[familyKey] ?? widget.tint))
        .containerBackground(for: .widget) {
            let background = widget.familyBackgrounds[familyKey] ?? widget.background
            if background == "system" {
                Color.clear
            } else {
                color(background) ?? Color.black
            }
        }
    }

    private func element(_ element: ElementNode) -> AnyView {
        switch element.typeName {
        case "Widget":
            return AnyView(stack(children(element), direction: "vertical", spacing: 8, alignment: "leading")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(small ? 12 : 16))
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
            return AnyView(VStack(alignment: .leading, spacing: 2) {
                Text(element.string("label") ?? "").font(.caption2.weight(.semibold)).tracking(1.1)
                    .foregroundStyle(.secondary).lineLimit(1)
                Text(value.formatted(.number.precision(.fractionLength(0...2))))
                    .font(.system(size: large ? 58 : small ? 37 : 46, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
            })
        case "Progress":
            return AnyView(ProgressView(value: min(1, max(0, element.number("value") ?? 0))))
        case "Badge":
            let label = element.string("text") ?? ""
            let fill = color(element.string("color")) ?? .secondary
            let foreground = color(element.string("textColor")) ?? .white
            return AnyView(Text(label).font(.caption2.weight(.bold)).lineLimit(1)
                .frame(minWidth: label.count <= 2 ? 24 : nil, minHeight: 24)
                .padding(.horizontal, label.count <= 2 ? 0 : 9)
                .foregroundStyle(foreground)
                .background(fill, in: label.count <= 2 ? AnyShape(Circle()) : AnyShape(Capsule())))
        case "Countdown":
            let target = Date(timeIntervalSince1970: element.number("at") ?? date.timeIntervalSince1970)
            if target <= date {
                return AnyView(Text("Now")
                    .font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit())
            }
            if element.string("style") == "timer" {
                return AnyView(Text(timerInterval: date...target, countsDown: true)
                    .font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit())
            }
            return AnyView(Text(target, style: .relative)
                .font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit())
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
            return AnyView(HStack(alignment: verticalAlignment, spacing: spacing) {
                ForEach(views.indices, id: \.self) { views[$0] }
            }.frame(maxWidth: .infinity, alignment: alignment == "center" ? .center : alignment == "trailing" ? .trailing : .leading))
        }
        return AnyView(VStack(alignment: horizontalAlignment, spacing: spacing) {
            ForEach(views.indices, id: \.self) { views[$0] }
        }.frame(maxWidth: .infinity, alignment: alignment == "center" ? .center : alignment == "trailing" ? .trailing : .leading))
    }

    @ViewBuilder
    private func button(_ item: ElementNode) -> some View {
        let label = item.string("label") ?? ""
        let key = item.statementId ?? "invalid"
        let style = item.string("style") ?? "secondary"
        let selected = item.boolean("selected") ?? false
        let enabled = item.boolean("enabled") ?? true
        let intent = ExecuteWidgetAction(documentKey: widget.documentKey, revision: widget.revision,
                                         actionKey: key, family: familyKey)
        if style == "icon" {
            iconButton(item, intent: intent, label: label, diameter: small ? 29 : 36,
                       prominent: selected || style == "primary", enabled: enabled)
        } else {
            Button(intent: intent) {
                HStack(spacing: 6) {
                    if let icon = item.string("icon") { Image(systemName: icon) }
                    Text(label).lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.system(size: small ? 12 : 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: small ? 29 : 36)
                .padding(.horizontal, 10)
                .foregroundStyle(style == "primary" || selected ? Color.black : Color.primary)
                .background(style == "primary" || selected ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .disabled(!enabled)
        }
    }

    @ViewBuilder
    private func iconButton(
        _ item: ElementNode,
        intent: ExecuteWidgetAction,
        label: String,
        diameter: CGFloat,
        prominent: Bool,
        enabled: Bool
    ) -> some View {
        if prominent {
            Button(intent: intent) {
                iconLabel(item, diameter: diameter)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .frame(width: diameter, height: diameter)
            .accessibilityLabel(label)
            .disabled(!enabled)
        } else {
            Button(intent: intent) {
                iconLabel(item, diameter: diameter)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .frame(width: diameter, height: diameter)
            .accessibilityLabel(label)
            .disabled(!enabled)
        }
    }

    private func iconLabel(_ item: ElementNode, diameter: CGFloat) -> some View {
        Group {
            if let icon = item.string("icon") { Image(systemName: icon) }
        }
        .font(.system(size: small ? 12 : 14, weight: .semibold))
        .frame(width: diameter, height: diameter)
    }

    private func children(_ element: ElementNode) -> [ElementNode] {
        guard case .array(let values)? = element.props["children"]?.kind else { return [] }
        return values.items.compactMap { value in
            guard case .element(let child) = value.kind else { return nil }
            return child
        }
    }

    private func text(_ value: String, style: String, weight: String) -> some View {
        let size: CGFloat = switch style {
        case "title": small ? 19 : 23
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
        return Text(value).font(.system(size: size, weight: fontWeight, design: .rounded))
            .lineLimit(style == "caption" || style == "footnote" ? 2 : 3).minimumScaleFactor(0.7)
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

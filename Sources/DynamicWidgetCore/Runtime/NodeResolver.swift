import Foundation
import OpenUILang

/// Turns an evaluated OpenUILang element tree into a `WidgetNode`, validating every prop, and
/// collects the buttons' actions in the same pass.
struct NodeResolver {
    typealias Action = (plan: ActionPlan, isEnabled: Bool)

    /// The declared state variables that actions may write, with their `$`.
    let writableState: Set<String>
    private(set) var actions: [String: Action] = [:]
    /// The functions that `@Execute` steps name.
    private(set) var scriptFunctions: Set<String> = []
    private var occurrences: [String: Int] = [:]

    init(writableState: Set<String>) {
        self.writableState = writableState
    }

    mutating func resolveRoot(_ root: ElementNode) throws -> WidgetNode {
        guard root.typeName == "Widget" else { throw WidgetError.invalidLayout("\(root.typeName): not a Widget root") }
        return try resolve(root, isRoot: true)
    }

    private mutating func resolve(_ element: ElementNode, isRoot: Bool = false) throws -> WidgetNode {
        let props = Props(component: element.typeName, object: element.props)
        let style = try props.style()
        let kind: WidgetNode.Kind
        switch element.typeName {
        case "Widget" where isRoot:
            kind = .stack(.col, gap: try props.steps("gap"), alignment: try props.choice("align") ?? .start,
                          children: try children(of: props))
        case "Col":
            // OpenUI's Col defaults to "stretch", which `Align` does not have; "start" is its look.
            kind = .stack(.col, gap: try props.steps("gap"), alignment: try props.choice("align") ?? .start,
                          children: try children(of: props))
        case "Row":
            // OpenUI's Row centres its items vertically by default.
            kind = .stack(.row, gap: try props.steps("gap"), alignment: try props.choice("align") ?? .center,
                          children: try children(of: props))
        case "Layers":
            kind = .stack(.layers, gap: nil, alignment: try props.choice("align") ?? .start,
                          children: try children(of: props))
        case "Text":
            kind = .text(try props.required(props.string("text"), "text"))
        case "Time":
            let at = try props.required(props.number("at"), "at")
            guard let date = widgetDate(milliseconds: at) else { throw props.invalid("at") }
            kind = .time(date, try props.choice("format") ?? .relative)
        case "Icon":
            kind = .icon(try props.required(props.string("name"), "name"))
        case "Progress":
            kind = .progress(min(max(try props.required(props.number("value"), "value"), 0), 1))
        case "Button":
            kind = try button(element, props)
        case "Spacer":
            kind = .spacer(minLength: try props.number("minLength"))
        case "Divider":
            kind = .divider
        default:
            throw WidgetError.invalidLayout("\(element.typeName): unsupported component")
        }
        return WidgetNode(kind, style: style)
    }

    /// `children` with nested arrays (from `@Each`) flattened and nulls (from ternaries) skipped.
    private mutating func children(of props: Props) throws -> [WidgetNode] {
        var nodes: [WidgetNode] = []
        func collect(_ value: PropValue) throws {
            switch value.kind {
            case .null: break
            case .array(let items): try items.items.forEach(collect)
            case .element(let element): nodes.append(try resolve(element))
            default: throw props.invalid("children")
            }
        }
        try collect(props.object["children"] ?? .null)
        return nodes
    }

    private mutating func button(_ element: ElementNode, _ props: Props) throws -> WidgetNode.Kind {
        guard case .action(let plan)? = props.value("action")?.kind else { throw props.invalid("action") }
        try validate(plan)
        guard let key = element.statementId ?? element.componentId else { throw props.invalid("id") }
        let occurrence = occurrences[key, default: 0]
        occurrences[key] = occurrence + 1
        let actionID = occurrence == 0 ? key : "\(key)#\(occurrence)"
        let isEnabled = !(try props.bool("disabled") ?? false)
        actions[actionID] = (plan, isEnabled)
        let content: WidgetNode
        switch props.value("content")?.kind {
        case .string(let text)?: content = WidgetNode(.text(text.string))
        case .element(let child)?: content = try resolve(child)
        default: throw props.invalid("content")
        }
        return .button(actionID: actionID, isEnabled: isEnabled, label: try props.string("label"), content: content)
    }

    private mutating func validate(_ plan: ActionPlan) throws {
        for step in plan.steps {
            switch step {
            case .set(let target, _) where writableState.contains(target): break
            case .reset(let targets) where !targets.isEmpty && targets.allSatisfy(writableState.contains): break
            case .custom("Execute", let params):
                guard case .string(let function)? = params["function"]?.kind, isIdentifier(function.string) else {
                    throw WidgetError.unknownAction
                }
                scriptFunctions.insert(function.string)
            default: throw WidgetError.unknownAction
            }
        }
    }
}

/// Typed reads of one element's props, or of its `style` object.
private struct Props {
    let component: String
    let object: PropObject
    var prefix = ""

    func invalid(_ key: String) -> WidgetError { .invalidLayout("\(component): invalid \(prefix)\(key)") }

    /// The value, or nil when it is missing or null.
    func value(_ key: String) -> PropValue? {
        guard let value = object[key] else { return nil }
        if case .null = value.kind { return nil }
        return value
    }

    func required<T>(_ value: T?, _ key: String) throws -> T {
        guard let value else { throw WidgetError.invalidLayout("\(component): missing \(prefix)\(key)") }
        return value
    }

    func number(_ key: String) throws -> Double? {
        guard let value = value(key) else { return nil }
        guard case .number(let number) = value.kind, number.isFinite else { throw invalid(key) }
        return number
    }

    func string(_ key: String) throws -> String? {
        guard let value = value(key) else { return nil }
        guard case .string(let text) = value.kind else { throw invalid(key) }
        return text.string
    }

    func bool(_ key: String) throws -> Bool? {
        guard let value = value(key) else { return nil }
        guard case .bool(let flag) = value.kind else { throw invalid(key) }
        return flag
    }

    func choice<T: RawRepresentable<String>>(_ key: String) throws -> T? {
        guard let text = try string(key) else { return nil }
        guard let value = T(rawValue: text) else { throw invalid(key) }
        return value
    }

    func color(_ key: String) throws -> WidgetColor? {
        guard let text = try string(key) else { return nil }
        guard let color = WidgetColor(text) else { throw invalid(key) }
        return color
    }

    /// OpenUI's spacing: a number of 4-point steps, negatives clamped to 0, as points.
    func steps(_ key: String) throws -> Double? {
        guard let steps = try number(key) else { return nil }
        let points = max(0, steps) * 4
        guard points.isFinite else { throw invalid(key) }
        return points
    }

    func length(_ key: String) throws -> WidgetStyle.Length? {
        if case .string(let text)? = value(key)?.kind, text.string == "100%" { return .fill }
        return try number(key).map { .points($0) }
    }

    func radius(_ key: String) throws -> WidgetStyle.Radius? {
        if case .string(let text)? = value(key)?.kind, text.string == "full" { return .full }
        return try number(key).map { .points($0) }
    }

    func style() throws -> WidgetStyle {
        var style = WidgetStyle()
        guard let value = value("style") else { return style }
        guard case .object(let object) = value.kind else { throw invalid("style") }
        let props = Props(component: component, object: object, prefix: "style.")
        for (key, value) in object.entries {
            if case .null = value.kind { continue }
            switch key {
            case "size": style.size = try props.number(key)
            case "weight": style.weight = try props.choice(key)
            case "design": style.design = try props.choice(key)
            case "color": style.color = try props.color(key)
            case "maxLines":
                guard let lines = try props.number(key), let count = Int(exactly: lines) else { throw props.invalid(key) }
                style.maxLines = count
            case "minScale": style.minScale = try props.number(key)
            case "tabularNums": style.tabularNums = try props.bool(key)
            case "tracking": style.tracking = try props.number(key)
            case "textAlign": style.textAlign = try props.choice(key)
            case "padding": style.padding = try props.steps(key)
            case "paddingX": style.paddingX = try props.steps(key)
            case "paddingY": style.paddingY = try props.steps(key)
            case "width": style.width = try props.length(key)
            case "height": style.height = try props.length(key)
            case "minWidth": style.minWidth = try props.number(key)
            case "minHeight": style.minHeight = try props.number(key)
            case "align": style.align = try props.choice(key)
            case "background": style.background = try props.color(key)
            case "radius": style.radius = try props.radius(key)
            case "opacity": style.opacity = try props.number(key)
            case "tint": style.tint = try props.color(key)
            case "scheme": style.scheme = try props.choice(key)
            default: throw WidgetError.invalidLayout("\(component): unknown style.\(key)")
            }
        }
        return style
    }
}

/// Unix milliseconds as a date, or nil when not finite or outside `Date.distantPast...Date.distantFuture`.
func widgetDate(milliseconds: Double) -> Date? {
    let bounds = Date.distantPast.timeIntervalSince1970 ... Date.distantFuture.timeIntervalSince1970
    let seconds = milliseconds / 1000
    return bounds.contains(seconds) ? Date(timeIntervalSince1970: seconds) : nil
}

/// An ASCII JavaScript-style identifier: a letter, `_` or `$`, then letters, digits, `_` or `$`.
func isIdentifier(_ text: String) -> Bool {
    func isStart(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c == "_" || c == "$") }
    guard let first = text.first, isStart(first) else { return false }
    return text.allSatisfy { isStart($0) || ($0.isASCII && $0.isNumber) }
}

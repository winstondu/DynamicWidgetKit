import Foundation
import OpenUILang

extension Layout {
    func stateKey(_ name: String) -> String? {
        guard name.first == "$" else { return nil }
        let key = String(name.dropFirst())
        return declared[key] == nil ? nil : key
    }
}

/// Widget-specific rules on the evaluated tree. The shared library owns visual interpretation.
struct Validation {
    let layout: Layout
    private(set) var scriptFunctions: Set<String> = []

    mutating func validate(_ root: ElementNode) throws {
        guard root.typeName == "Widget" else { throw WidgetError.invalidLayout("expected Widget root") }
        let elements = root.addressedElements()
        guard !elements.isEmpty else { throw WidgetError.invalidLayout("layout exceeds the walk limit") }
        for (_, node) in elements {
            let props = node.props
            switch node.typeName {
            case "Button", "IconButton", "Pressable":
                guard case .action(let plan)? = props["action"]?.kind, !plan.steps.isEmpty else {
                    throw WidgetError.invalidLayout("\(node.typeName): missing action")
                }
            case "Checkbox", "RadioGroup", "SegmentedControl":
                let prop = node.typeName == "Checkbox" ? "checked" : "value"
                guard case .binding(let binding)? = props[prop]?.kind, layout.stateKey(binding.target) != nil else {
                    throw WidgetError.invalidLayout("\(node.typeName): \(prop) must bind declared state")
                }
            case "Time":
                guard case .number(let at)? = props["at"]?.kind, widgetDate(milliseconds: at) != nil else {
                    throw WidgetError.invalidLayout("Time: invalid at")
                }
            default: break
            }
            let checkLinks = ["Text", "Markdown", "ListItem", "Quote", "Label", "Caption"].contains(node.typeName)
            for (_, value) in props.entries {
                try validate(value, checkLinks: checkLinks)
            }
        }
    }

    private mutating func validate(_ value: PropValue, checkLinks: Bool) throws {
        switch value.kind {
        case .array(let array):
            for item in array.items { try validate(item, checkLinks: checkLinks) }
        case .object(let object):
            for (_, item) in object.entries { try validate(item, checkLinks: checkLinks) }
        case .string(let text) where checkLinks:
            if text.string.range(of: #"\]\(\s*<?[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil {
                throw WidgetError.invalidLayout("inline links are unsupported")
            }
        case .binding(let binding):
            guard layout.stateKey(binding.target) != nil else { throw WidgetError.invalidState }
        case .action(let plan):
            try validate(plan)
        default: break
        }
    }

    private mutating func validate(_ plan: ActionPlan) throws {
        var executing = false
        for step in plan.steps {
            switch step {
            case .set(let target, _) where !executing && layout.stateKey(target) != nil: break
            case .reset(let targets) where !executing && !targets.isEmpty && targets.allSatisfy({ layout.stateKey($0) != nil }):
                break
            case .custom("Execute", let params):
                guard case .string(let function)? = params["function"]?.kind, isIdentifier(function.string) else {
                    throw WidgetError.unknownAction
                }
                executing = true
                scriptFunctions.insert(function.string)
            default: throw WidgetError.unknownAction
            }
        }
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

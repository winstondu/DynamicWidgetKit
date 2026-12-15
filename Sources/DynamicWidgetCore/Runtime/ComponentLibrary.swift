import Foundation
import OpenUILang

/// The component library of kit version 3 (`WidgetProgram.kitVersion`), its `@Execute` action and its
/// host formatting functions.
enum ComponentLibrary {
    struct Param: Sendable {
        let name: String
        let schema: PropValue
        var required = false
    }

    /// A component, function or action: its prompt signature and its positional params.
    struct Entry: Sendable {
        let name: String
        let signature: String
        let description: String
        let params: [Param]
        var implementation: LibraryFunction?
    }

    static let components: [Entry] = [
        Entry(name: "Widget",
              signature: "Widget(children: any[], spacing?: number, align?: StackAlign, style?: Style)",
              description: "The widget root, a vertical stack.",
              params: [Param(name: "children", schema: children, required: true),
                       Param(name: "spacing", schema: type("number")),
                       Param(name: "align", schema: stackAlign),
                       Param(name: "style", schema: style)]),
        Entry(name: "Stack",
              signature: #"Stack(children: any[], direction?: "vertical" | "horizontal" | "layered", spacing?: number, align?: StackAlign, style?: Style)"#,
              description: "A vertical, horizontal or layered stack.",
              params: [Param(name: "children", schema: children, required: true),
                       Param(name: "direction", schema: choice(["vertical", "horizontal", "layered"])),
                       Param(name: "spacing", schema: type("number")),
                       Param(name: "align", schema: stackAlign),
                       Param(name: "style", schema: style)]),
        Entry(name: "Text", signature: "Text(text: string, style?: Style)", description: "Text.",
              params: [Param(name: "text", schema: type("string"), required: true),
                       Param(name: "style", schema: style)]),
        Entry(name: "Time",
              signature: #"Time(at: number, format?: "relative" | "timer" | "offset" | "time" | "date", style?: Style)"#,
              description: "A date in Unix seconds that keeps updating.",
              params: [Param(name: "at", schema: type("number"), required: true),
                       Param(name: "format", schema: choice(["relative", "timer", "offset", "time", "date"])),
                       Param(name: "style", schema: style)]),
        Entry(name: "Icon", signature: "Icon(name: string, style?: Style)", description: "An SF Symbol.",
              params: [Param(name: "name", schema: type("string"), required: true),
                       Param(name: "style", schema: style)]),
        Entry(name: "Progress", signature: "Progress(value: number, style?: Style)",
              description: "A progress bar from 0 through 1.",
              params: [Param(name: "value", schema: type("number"), required: true),
                       Param(name: "style", schema: style)]),
        Entry(name: "Button",
              signature: "Button(content: any, action: ActionExpression, style?: Style, label?: string, enabled?: boolean)",
              description: "A button showing one element or a string.",
              params: [Param(name: "content", schema: .record([]), required: true),
                       Param(name: "action", schema: .record([("$ref", .string("#/$defs/ActionExpression"))]), required: true),
                       Param(name: "style", schema: style),
                       Param(name: "label", schema: type("string")),
                       Param(name: "enabled", schema: type("boolean"))]),
        Entry(name: "Spacer", signature: "Spacer(minLength?: number)", description: "Flexible empty space.",
              params: [Param(name: "minLength", schema: type("number"))]),
        Entry(name: "Divider", signature: "Divider(style?: Style)", description: "A divider.",
              params: [Param(name: "style", schema: style)])
    ]

    static let functions: [Entry] = [
        Entry(name: "FormatNumber", signature: "FormatNumber(value: number, decimals?: number) → string",
              description: "The number with grouping and at most `decimals` fraction digits (default 0).",
              params: [Param(name: "value", schema: type("number"), required: true),
                       Param(name: "decimals", schema: type("number"))],
              implementation: LibraryFunction { args in
                  guard case .number(let value)? = args["value"]?.kind else { throw WidgetError.invalidLayout("@FormatNumber: value") }
                  var decimals = 0.0
                  if case .number(let n)? = args["decimals"]?.kind, n.isFinite { decimals = min(max(n, 0), 20) }
                  let formatter = NumberFormatter()
                  formatter.locale = .current
                  formatter.numberStyle = .decimal
                  formatter.usesGroupingSeparator = true
                  formatter.maximumFractionDigits = Int(decimals)
                  return .string(formatter.string(from: NSNumber(value: value)) ?? "")
              }),
        Entry(name: "FormatDate", signature: "FormatDate(at: number, pattern: string) → string",
              description: "The Unix time `at` formatted with a date format pattern.",
              params: [Param(name: "at", schema: type("number"), required: true),
                       Param(name: "pattern", schema: type("string"), required: true)],
              implementation: LibraryFunction { args in
                  guard case .number(let at)? = args["at"]?.kind, let date = widgetDate(at),
                        case .string(let pattern)? = args["pattern"]?.kind else {
                      throw WidgetError.invalidLayout("@FormatDate: at")
                  }
                  let formatter = DateFormatter()
                  formatter.locale = .current
                  formatter.timeZone = .current
                  formatter.dateFormat = pattern.string
                  return .string(formatter.string(from: date))
              })
    ]

    static let execute = Entry(name: "Execute", signature: "Execute(function: string, args?: any)",
                               description: "Run a function from the program's actions.js.",
                               params: [Param(name: "function", schema: type("string"), required: true),
                                        Param(name: "args", schema: .record([]))])

    static let library: Library = {
        func summary(_ entry: Entry) -> (String, PropValue) {
            (entry.name, .record([("signature", .string(entry.signature)), ("description", .string(entry.description))]))
        }
        func params(_ entry: Entry) -> PropValue {
            .record([("type", .string("object")),
                     ("properties", .record(entry.params.map { ($0.name, $0.schema) })),
                     ("required", .list(entry.params.filter(\.required).map { .string($0.name) })),
                     ("additionalProperties", .bool(false)),
                     ("description", .string(entry.description))])
        }
        let spec = PropValue.record([
            ("root", .string("Widget")),
            ("components", .record(components.map(summary))),
            ("functions", .record(functions.map(summary))),
            ("actions", .record([summary(execute)])),
            ("schema", .record([
                ("type", .string("object")),
                ("properties", .record(components.map { ($0.name, .record([("$ref", .string("#/$defs/" + $0.name))])) })),
                ("additionalProperties", .bool(false)),
                ("$defs", .record(components.map { ($0.name, params($0)) } + [("ActionExpression", actionExpression)])),
                ("functions", .record(functions.map { ($0.name, .record([("params", params($0)), ("returns", type("string"))])) })),
                ("actions", .record([(execute.name, .record([("params", params(execute))]))]))
            ]))
        ])
        let implementations = Dictionary(uniqueKeysWithValues: functions.compactMap { entry in
            entry.implementation.map { (entry.name, $0) }
        })
        do {
            return try Library(json: spec.json(), functions: implementations)
        } catch {
            fatalError("Invalid component library: \(error)")
        }
    }()

    private static func type(_ name: String) -> PropValue { .record([("type", .string(name))]) }
    private static func choice(_ values: [String]) -> PropValue {
        .record([("type", .string("string")), ("enum", .list(values.map { .string($0) }))])
    }
    private static let children = PropValue.record([("type", .string("array")), ("items", .record([]))])
    private static let stackAlign = choice(["leading", "center", "trailing", "baseline"])
    /// `NodeResolver` validates style keys and values.
    private static let style = type("object")

    /// OpenUILang's action shapes; a library action (`@Execute`) is the `type`/`params` form.
    private static let actionExpression: PropValue = {
        func object(_ properties: [(String, PropValue)], required: [String]) -> PropValue {
            .record([("type", .string("object")), ("properties", .record(properties)),
                     ("required", .list(required.map { .string($0) })), ("additionalProperties", .bool(false))])
        }
        func constant(_ value: String) -> PropValue { .record([("type", .string("string")), ("const", .string(value))]) }
        return .record([
            ("anyOf", .list([
                object([("type", constant("open_url")), ("url", type("string"))], required: ["type", "url"]),
                object([("type", constant("continue_conversation")), ("context", type("string"))], required: ["type"]),
                object([("type", type("string")),
                        ("params", .record([("type", .string("object")), ("propertyNames", type("string")),
                                            ("additionalProperties", .record([]))]))], required: ["type"])
            ])),
            ("id", .string("ActionExpression"))
        ])
    }()
}

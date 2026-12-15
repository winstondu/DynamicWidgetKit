import Foundation
import OpenUILang

/// The component library of kit version 4 (`WidgetProgram.kitVersion`), its `@Execute` action and its
/// formatting functions. Names, parameters and units follow OpenUI's library: `gap` and the padding
/// style keys count 4-point steps, other lengths are points, and times are Unix milliseconds.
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
        container("Widget", "The widget root, a column filling the widget."),
        container("Col", "A vertical layout."),
        container("Row", "A horizontal layout; items are vertically centered."),
        Entry(name: "Layers", signature: "Layers(children: any[], align?: Align, style?: Style)",
              description: "Children layered front to back, the last in front.",
              params: [Param(name: "children", schema: children, required: true),
                       Param(name: "align", schema: align),
                       Param(name: "style", schema: style)]),
        Entry(name: "Text", signature: "Text(text: string, style?: Style)", description: "Text.",
              params: [Param(name: "text", schema: type("string"), required: true),
                       Param(name: "style", schema: style)]),
        Entry(name: "Time",
              signature: #"Time(at: number, format?: "relative" | "timer" | "offset" | "time" | "date", style?: Style)"#,
              description: "A date in Unix milliseconds that keeps updating.",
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
              signature: "Button(content: any, action: ActionExpression, style?: Style, label?: string, disabled?: boolean)",
              description: "A button showing one element or a string.",
              params: [Param(name: "content", schema: .record([]), required: true),
                       Param(name: "action", schema: .record([("$ref", .string("#/$defs/ActionExpression"))]), required: true),
                       Param(name: "style", schema: style),
                       Param(name: "label", schema: type("string")),
                       Param(name: "disabled", schema: type("boolean"))]),
        Entry(name: "Spacer", signature: "Spacer(minLength?: number)", description: "Flexible empty space, at least minLength points.",
              params: [Param(name: "minLength", schema: type("number"))]),
        Entry(name: "Divider", signature: "Divider(style?: Style)", description: "A divider.",
              params: [Param(name: "style", schema: style)])
    ]

    /// OpenUI's own signatures and descriptions; the text is in the device's locale instead of en-US.
    static let functions: [Entry] = [
        Entry(name: "Format",
              signature: #"Format(value: number, kind?: "number" | "currency" | "percent" | "compact", decimals?: number, currency?: string) → string"#,
              description: #"Number as text: "number" 12,345.6, "currency" $12,345.68 (currency is a code like "EUR"), "percent" 45 -> 45%, "compact" 1.2M ($1.2M with a currency)"#,
              params: [Param(name: "value", schema: type("number"), required: true),
                       Param(name: "kind", schema: choice(["number", "currency", "percent", "compact"])),
                       Param(name: "decimals", schema: type("number")),
                       Param(name: "currency", schema: type("string"))],
              implementation: LibraryFunction { args in
                  guard case .number(let value)? = args["value"]?.kind else { throw WidgetError.invalidLayout("value is not a number") }
                  var kind: Formatting.Kind?
                  if case .string(let text)? = args["kind"]?.kind { kind = Formatting.Kind(rawValue: text.string) }
                  var decimals: Double?
                  if case .number(let number)? = args["decimals"]?.kind { decimals = number }
                  var currency: String?
                  if case .string(let text)? = args["currency"]?.kind { currency = text.string }
                  return .string(try Formatting.format(value, kind: kind, decimals: decimals, currency: currency, locale: .current))
              }),
        Entry(name: "FormatDate",
              signature: #"FormatDate(date: string | number, style?: "date" | "short" | "long" | "weekday" | "month" | "time" | "datetime" | "iso") → string"#,
              description: #"A date as text: "date" Oct 9, 2026 (default), "short" Oct 9, "long" Friday, October 9, 2026, "weekday" Fri, "month" Oct 2026, "time" 9:30 PM, "datetime", "iso" 2026-10-09. Dates are "YYYY-MM-DD", ISO or a timestamp; "time" and "datetime" need a timestamp or an ISO date-time, as a plain date has no time"#,
              params: [Param(name: "date", schema: .record([("anyOf", .list([type("string"), type("number")]))]), required: true),
                       Param(name: "style", schema: choice(["date", "short", "long", "weekday", "month", "time", "datetime", "iso"]))],
              implementation: LibraryFunction { args in
                  let date: Formatting.DateInput
                  switch args["date"]?.kind {
                  case .string(let text)?: date = .text(text.string)
                  case .number(let number)?: date = .number(number)
                  default: throw WidgetError.invalidLayout("date is not a string or a number")
                  }
                  var style: Formatting.DateStyle?
                  if case .string(let text)? = args["style"]?.kind { style = Formatting.DateStyle(rawValue: text.string) }
                  return .string(try Formatting.formatDate(date, style: style, locale: .current, timeZone: .current))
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
    private static let align = choice(["start", "center", "end", "baseline"])

    /// `Widget`, `Col` or `Row`.
    private static func container(_ name: String, _ description: String) -> Entry {
        Entry(name: name, signature: "\(name)(children: any[], gap?: number, align?: Align, style?: Style)",
              description: description,
              params: [Param(name: "children", schema: children, required: true),
                       Param(name: "gap", schema: type("number")),
                       Param(name: "align", schema: align),
                       Param(name: "style", schema: style)])
    }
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

import Foundation
import OpenUILang
import OpenUIExecute

enum RuntimeError: LocalizedError {
    case manifest
    case syntax(String)
    case state
    case action
    case limit
    case component

    var errorDescription: String? {
        switch self {
        case .manifest: "This widget uses an unsupported manifest."
        case .syntax(let message): message
        case .state: "Widget state does not match its declared variables."
        case .action: "This action is unavailable. Refresh the widget."
        case .limit: "The widget exceeds a supported size limit."
        case .component: "This widget contains an unsupported component value."
        }
    }
}

public struct WidgetRuntime: Sendable {
    public let defaults: WidgetState
    public let program: WidgetProgram
    private let parsed: ParseResult
    private let declaredDefaults: WidgetState

    private static let library = try! Library(json: LangText(librarySource))

    public init(program: WidgetProgram) throws {
        guard program.languageVersion == "1.3", program.libraryVersion == 2,
              program.revision > 0, !program.programKey.isEmpty, program.families.count > 0,
              program.families.count <= 3, Set(program.families).count == program.families.count,
              program.families.allSatisfy({ ["small", "medium", "large"].contains($0) }),
              program.permissions.allSatisfy({ $0 == "location" }),
              Set(program.network).count == program.network.count,
              program.network.allSatisfy(Self.validHost),
              program.layout.utf8.count <= 32 * 1024, program.actions.utf8.count <= 128 * 1024,
              try JSONEncoder().encode(program.initialState).count <= 64 * 1024 else {
            throw RuntimeError.manifest
        }
        guard try JSONEncoder().encode(program).count <= 256 * 1024 else { throw RuntimeError.limit }
        guard !Self.assignsReservedState(program.layout), !Self.eachContainsButton(program.layout) else {
            throw RuntimeError.state
        }

        let parsed = Self.library.parse(LangText(program.layout))
        guard !parsed.meta.incomplete, parsed.meta.errors.isEmpty, parsed.meta.unresolved.isEmpty,
              parsed.meta.orphaned.isEmpty, parsed.queryStatements.isEmpty, parsed.mutationStatements.isEmpty,
              parsed.root != nil || parsed.rootExpression != nil else {
            throw RuntimeError.syntax(parsed.meta.errors.first?.message ?? "Check the widget's layout.openui file.")
        }
        if let root = parsed.root, root.typeName != "Widget" { throw RuntimeError.component }

        let declared = Dictionary(uniqueKeysWithValues: parsed.stateDeclarations.entries.map { ($0.key, $0.value) })
        let declarations = declared.filter { $0.key != "$family" && $0.key != "$now" }
        for reserved in ["$family", "$now"] {
            if let value = declared[reserved] {
                guard case .null = value.kind else { throw RuntimeError.state }
            }
        }
        let declarationNames = Set(declarations.keys.map { String($0.dropFirst()) })
        guard declarations.keys.allSatisfy({ $0.hasPrefix("$") }),
              program.initialState.keys.allSatisfy({ declarationNames.contains($0) }),
              !program.initialState.keys.contains(where: { $0.hasPrefix("$") }) else {
            throw RuntimeError.state
        }
        let encodedState = try JSONEncoder().encode(program.initialState)
        guard encodedState.count <= 64 * 1024 else { throw RuntimeError.limit }
        self.program = program
        self.parsed = parsed
        let declaredDefaults = try Dictionary(uniqueKeysWithValues: declarations.map {
            (String($0.key.dropFirst()), try JSON($0.value))
        })
        self.declaredDefaults = declaredDefaults
        self.defaults = declaredDefaults.merging(program.initialState) { _, state in state }

        _ = try JavaScriptActions.containsFunction(script: program.actions, function: "__widget_validation_probe")
        for family in program.families {
            let tree = try Self.evaluate(parsed, defaults: self.defaults,
                                         family: family, now: .now)
            try Self.validateTree(tree, source: program.actions, declaredDefaults: declaredDefaults)
        }
        if let refresh = program.refresh {
            guard Self.validFunctionName(refresh),
                  try JavaScriptActions.containsFunction(script: program.actions, function: refresh) else {
                throw RuntimeError.action
            }
        }
    }

    public func render(state: WidgetState, family: String = "medium", now: Date = .now) throws -> ElementNode {
        guard program.families.contains(family) else { throw RuntimeError.manifest }
        let merged = defaults.merging(state) { _, saved in saved }
        guard Set(merged.keys).isSubset(of: Set(defaults.keys)) else { throw RuntimeError.state }
        let tree = try Self.evaluate(parsed, defaults: merged, family: family, now: now)
        try Self.validateTree(tree, source: program.actions, declaredDefaults: declaredDefaults)
        return tree
    }

    func supportsState(_ key: String) -> Bool { declaredDefaults[key] != nil }

    public func action(actionKey: String, state: WidgetState, family: String = "medium",
                       now: Date = .now) throws -> ActionPlan {
        let root = try render(state: state, family: family, now: now)
        let buttons = Self.buttons(in: root)
        guard let button = buttons.first(where: { $0.statementId == actionKey }),
              button.boolean("enabled") != false,
              case .action(let plan)? = button.props["action"]?.kind else {
            throw RuntimeError.action
        }
        return plan
    }

    public func apply(
        actionKey: String,
        state: WidgetState,
        family: String = "medium",
        now: Date = .now,
        execute: (String, JSON, WidgetState) async throws -> WidgetState
    ) async throws -> (state: WidgetState, containsExecute: Bool) {
        let plan = try action(actionKey: actionKey, state: state, family: family, now: now)
        var values = defaults.merging(state) { _, saved in saved }
        var store = Self.store(defaults: declaredDefaults, values: values)
        var containedExecute = false
        for step in plan.steps {
            switch step {
            case .set(let target, let ast):
                guard Self.validStateTarget(target),
                      declaredDefaults[Self.stateKey(target)] != nil else { throw RuntimeError.state }
                let context = Self.context(store.snapshot, family: family, now: now)
                let errors = RuntimeErrorCollector()
                let evaluated = parsed.evaluate(ast, EvaluationContext(
                    state: context, reportError: { errors.append($0) }
                ))
                guard errors.values.isEmpty else { throw RuntimeError.action }
                store.set(target, evaluated)
                values = try Self.state(from: store.snapshot, allowed: Set(defaults.keys))
            case .reset(let targets):
                for target in targets {
                    guard let value = declaredDefaults[Self.stateKey(target)] else { throw RuntimeError.state }
                    store.set(target, value.openUIValue, pristine: true)
                }
                values = try Self.state(from: store.snapshot, allowed: Set(defaults.keys))
            case .custom(let name, let params) where name == "Execute":
                containedExecute = true
                let function = params["function"]?.widgetString
                guard let function, Self.validFunctionName(function) else { throw RuntimeError.action }
                let args = try params["args"].map(JSON.init) ?? .object([:])
                values = try await execute(function, args, values)
                guard Set(values.keys).isSubset(of: Set(declaredDefaults.keys)) else { throw RuntimeError.state }
                store = Self.store(defaults: declaredDefaults, values: values)
            case .run, .continueConversation, .openURL, .unknown, .custom:
                throw RuntimeError.action
            }
        }
        _ = try render(state: values, family: family, now: now)
        guard try JSONEncoder().encode(values).count <= 64 * 1024 else { throw RuntimeError.limit }
        return (values, containedExecute)
    }

    func applyBuiltIn(actionKey: String, state: WidgetState, family: String) throws -> WidgetState {
        let plan = try action(actionKey: actionKey, state: state, family: family)
        var values = defaults.merging(state) { _, saved in saved }
        var store = Self.store(defaults: declaredDefaults, values: values)
        for step in plan.steps {
            switch step {
            case .set(let target, let ast):
                guard Self.validStateTarget(target),
                      declaredDefaults[Self.stateKey(target)] != nil else { throw RuntimeError.state }
                let errors = RuntimeErrorCollector()
                let evaluated = parsed.evaluate(ast, EvaluationContext(
                    state: Self.context(store.snapshot, family: family, now: .now),
                    reportError: { errors.append($0) }
                ))
                guard errors.values.isEmpty else { throw RuntimeError.action }
                store.set(target, evaluated)
                values = try Self.state(from: store.snapshot, allowed: Set(defaults.keys))
            case .reset(let targets):
                for target in targets {
                    guard let value = declaredDefaults[Self.stateKey(target)] else { throw RuntimeError.state }
                    store.set(target, value.openUIValue, pristine: true)
                }
                values = try Self.state(from: store.snapshot, allowed: Set(defaults.keys))
            default: throw RuntimeError.action
            }
        }
        _ = try render(state: values, family: family)
        return values
    }

    public func runRefresh(host: any ExecuteHost, state: WidgetState) async throws -> WidgetState {
        guard let refresh = program.refresh else { return state }
        let result = try await JavaScriptActions.run(
            script: program.actions,
            function: refresh,
            state: OpenUIExecute.JSON.object(state.mapValues(\.executeJSON)),
            host: host
        )
        guard case .object(let output) = result else { throw RuntimeError.state }
        let values = try output.mapValues(JSON.init(executeJSON:))
        guard Set(values.keys).isSubset(of: Set(defaults.keys)) else { throw RuntimeError.state }
        let merged = defaults.merging(values) { _, saved in saved }
        _ = try render(state: merged, family: program.families.first ?? "medium")
        return merged
    }

    private static func evaluate(_ result: ParseResult, defaults: WidgetState, family: String, now: Date) throws -> ElementNode {
        var store = Store()
        store.initialize(defaults: result.stateDeclarations, persisted: props(defaults))
        let errors = RuntimeErrorCollector()
        let context = EvaluationContext(state: context(store.snapshot, family: family, now: now)) { error in
            errors.append(error)
        }
        guard let root = result.evaluateRoot(context), errors.values.isEmpty else {
            throw RuntimeError.syntax(errors.values.first?.message ?? "Could not evaluate widget layout.")
        }
        guard root.typeName == "Widget" else { throw RuntimeError.component }
        return root
    }

    private static func validateTree(_ root: ElementNode, source: String,
                                     declaredDefaults: WidgetState) throws {
        let buttons = buttons(in: root)
        var ids = Set<String>()
        for button in buttons {
            guard let id = button.statementId else {
                throw RuntimeError.action
            }
            guard ids.insert(id).inserted else {
                throw RuntimeError.action
            }
            guard case .action(let plan)? = button.props["action"]?.kind else {
                throw RuntimeError.action
            }
            for step in plan.steps {
                switch step {
                case .set(let target, _) where validStateTarget(target)
                    && declaredDefaults[stateKey(target)] != nil: break
                case .reset(let targets) where !targets.isEmpty
                    && targets.allSatisfy({ validStateTarget($0) && declaredDefaults[stateKey($0)] != nil }): break
                case .custom(let name, let params) where name == "Execute":
                    guard let function = params["function"]?.widgetString,
                          validFunctionName(function),
                          try JavaScriptActions.containsFunction(script: source, function: function) else {
                        throw RuntimeError.action
                    }
                default: throw RuntimeError.action
                }
            }
        }
        for element in elements(in: root) {
            for key in ["color", "textColor", "tint"] {
                guard let value = element.props[key]?.widgetString else { continue }
                guard validHex(value) else { throw RuntimeError.component }
            }
            if let background = element.props["background"]?.widgetString,
               background != "system", !validHex(background) {
                throw RuntimeError.component
            }
        }
    }

    private static func elements(in root: ElementNode) -> [ElementNode] {
        var output = [root]
        for (_, value) in root.props.entries {
            switch value.kind {
            case .element(let child): output += elements(in: child)
            case .array(let array):
                for item in array.items {
                    if case .element(let child) = item.kind { output += elements(in: child) }
                }
            default: break
            }
        }
        return output
    }

    private static func buttons(in root: ElementNode) -> [ElementNode] {
        elements(in: root).filter { $0.typeName == "Button" }
    }

    private static func props(_ state: WidgetState) -> PropObject {
        PropObject(state.map { ("$" + $0.key, $0.value.openUIValue) })
    }

    private static func context(_ snapshot: PropObject, family: String, now: Date) -> PropObject {
        PropObject(snapshot.entries + [
            ("$family", .string(family)),
            ("$now", .number(now.timeIntervalSince1970))
        ])
    }

    private static func store(defaults: WidgetState, values: WidgetState) -> Store {
        var store = Store()
        store.initialize(defaults: props(defaults), persisted: props(values))
        return store
    }

    private static func state(from snapshot: PropObject, allowed: Set<String>) throws -> WidgetState {
        try Dictionary(uniqueKeysWithValues: snapshot.entries.compactMap { key, value in
            guard key.hasPrefix("$") else { return nil }
            let name = String(key.dropFirst())
            guard allowed.contains(name) else { return nil }
            return (name, try JSON(value))
        })
    }

    private static func validHost(_ host: String) -> Bool {
        !host.isEmpty && host.utf8.count <= 253 && host == host.lowercased()
            && host.split(separator: ".").allSatisfy { label in
                !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }
    }

    private static func validFunctionName(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z_$][A-Za-z0-9_$]*$", options: .regularExpression) != nil
    }

    private static func validStateTarget(_ target: String) -> Bool {
        target.hasPrefix("$") && target != "$family" && target != "$now" && !target.dropFirst().isEmpty
    }

    private static func stateKey(_ target: String) -> String {
        target.hasPrefix("$") ? String(target.dropFirst()) : target
    }

    private static func assignsReservedState(_ source: String) -> Bool {
        source.range(of: "(?m)^\\s*\\$(family|now)\\s*=(?!=)", options: .regularExpression) != nil
    }

    private static func eachContainsButton(_ source: String) -> Bool {
        let characters = Array(source)
        var index = 0
        while index < characters.count {
            guard characters[index...].starts(with: Array("@Each")) else {
                index += 1
                continue
            }
            var open = index + 5
            while open < characters.count && characters[open].isWhitespace { open += 1 }
            guard open < characters.count, characters[open] == "(" else {
                index += 5
                continue
            }
            let start = open + 1
            var depth = 1
            var quote: Character?
            var escaped = false
            var cursor = start
            while cursor < characters.count && depth > 0 {
                let character = characters[cursor]
                if let activeQuote = quote {
                    if escaped { escaped = false }
                    else if character == "\\" { escaped = true }
                    else if character == activeQuote { quote = nil }
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == "(" {
                    depth += 1
                } else if character == ")" {
                    depth -= 1
                }
                cursor += 1
            }
            let body = String(characters[start..<max(start, cursor - 1)])
            if body.range(of: "(^|[^A-Za-z0-9_])Button\\s*\\(", options: .regularExpression) != nil {
                return true
            }
            index = cursor
        }
        return false
    }

    private static func validHex(_ value: String) -> Bool {
        value.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
    }
}

private final class RuntimeErrorCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var errors = [OpenUIError]()
    var values: [OpenUIError] { lock.withLock { errors } }
    func append(_ error: OpenUIError) { lock.withLock { errors.append(error) } }
}

private extension ElementNode {
    func boolean(_ key: String) -> Bool? {
        guard case .bool(let value)? = props[key]?.kind else { return nil }
        return value
    }
}

private let librarySource: String = {
    let names = ["Widget", "Stack", "Text", "Metric", "Progress", "Badge", "Countdown", "Icon", "Button", "Spacer", "Divider"]
    let signatures = [
        "Widget(children: any[], background?: string, tint?: string)",
        "Stack(children: any[], direction?: \"vertical\" | \"horizontal\", spacing?: number, align?: \"leading\" | \"center\" | \"trailing\")",
        "Text(text: string, style?: \"title\" | \"headline\" | \"body\" | \"caption\" | \"footnote\" | \"display\", color?: string, weight?: \"regular\" | \"semibold\" | \"bold\")",
        "Metric(label: string, value: number)",
        "Progress(value: number)",
        "Badge(text: string, color: string, textColor?: string)",
        "Countdown(at: number, style?: \"minutes\" | \"timer\")",
        "Icon(name: string, color?: string)",
        "Button(label: string, action: ActionExpression, style?: \"primary\" | \"secondary\" | \"toggle\" | \"icon\", icon?: string, selected?: boolean, enabled?: boolean)",
        "Spacer()",
        "Divider()"
    ]
    let descriptions = [
        "The widget root.",
        "A vertical or horizontal stack.",
        "Styled text.",
        "A prominent numeric metric.",
        "A progress indicator.",
        "A compact label.",
        "A live countdown.",
        "An SF Symbol.",
        "An interactive button.",
        "Flexible empty space.",
        "A divider."
    ]
    func string(_ value: String) -> PropValue { .string(value) }
    func object(_ entries: [(String, PropValue)]) -> PropValue { .record(entries) }
    func array(_ values: [PropValue]) -> PropValue { .list(values) }
    func typed(_ type: String) -> PropValue { object([("type", string(type))]) }
    func choice(_ values: [String]) -> PropValue {
        object([("type", string("string")), ("enum", array(values.map(string)))])
    }
    func children() -> PropValue {
        object([("type", string("array")), ("items", object([]))])
    }
    func reference(_ name: String) -> PropValue {
        object([("$ref", string("#/$defs/" + name))])
    }

    let properties: [[(String, PropValue)]] = [
        [("children", children()), ("background", typed("string")), ("tint", typed("string"))],
        [("children", children()), ("direction", choice(["vertical", "horizontal"])),
         ("spacing", typed("number")), ("align", choice(["leading", "center", "trailing"]))],
        [("text", typed("string")), ("style", choice(["title", "headline", "body", "caption", "footnote", "display"])),
         ("color", typed("string")), ("weight", choice(["regular", "semibold", "bold"]))],
        [("label", typed("string")), ("value", typed("number"))],
        [("value", typed("number"))],
        [("text", typed("string")), ("color", typed("string")), ("textColor", typed("string"))],
        [("at", typed("number")), ("style", choice(["minutes", "timer"]))],
        [("name", typed("string")), ("color", typed("string"))],
        [("label", typed("string")), ("action", reference("ActionExpression")),
         ("style", choice(["primary", "secondary", "toggle", "icon"])), ("icon", typed("string")),
         ("selected", typed("boolean")), ("enabled", typed("boolean"))],
        [],
        []
    ]
    let required: [[String]] = [
        ["children"], ["children"], ["text"], ["label", "value"], ["value"], ["text", "color"],
        ["at"], ["name"], ["label", "action"], [], []
    ]
    let definitions: [(String, PropValue)] = zip(names.indices, names).map { index, name in
        return (name, object([
            ("type", string("object")),
            ("properties", object(properties[index])),
            ("required", array(required[index].map(string))),
            ("additionalProperties", .bool(false)),
            ("id", string(name)),
            ("description", string(descriptions[index]))
        ]))
    }
    let openURL = object([
        ("type", string("object")),
        ("properties", object([
            ("type", object([("type", string("string")), ("const", string("open_url"))])),
            ("url", typed("string"))
        ])),
        ("required", array([string("type"), string("url")])),
        ("additionalProperties", .bool(false))
    ])
    let continueConversation = object([
        ("type", string("object")),
        ("properties", object([
            ("type", object([("type", string("string")), ("const", string("continue_conversation"))])),
            ("context", typed("string"))
        ])),
        ("required", array([string("type")])),
        ("additionalProperties", .bool(false))
    ])
    let customAction = object([
        ("type", string("object")),
        ("properties", object([
            ("type", typed("string")),
            ("params", object([
                ("type", string("object")),
                ("propertyNames", object([("type", string("string"))])),
                ("additionalProperties", object([]))
            ]))
        ])),
        ("required", array([string("type")])),
        ("additionalProperties", .bool(false))
    ])
    let actionExpression = object([
        ("anyOf", array([openURL, continueConversation, customAction])),
        ("id", string("ActionExpression"))
    ])
    var allDefinitions = definitions
    allDefinitions.append(("ActionExpression", actionExpression))

    let execute = try! PropValue(json: LangText(JavaScriptActions.libraryFragment))
    guard case .object(let executeObject) = execute.kind,
          let executeSchemaValue = executeObject["schema"],
          case .object(let executeSchema) = executeSchemaValue.kind,
          let actions = executeObject["actions"],
          let actionSchemas = executeSchema["actions"] else {
        fatalError("Invalid Execute library fragment.")
    }
    let components = zip(names.indices, names).map { index, name in
        (name, object([
            ("signature", string(signatures[index])),
            ("description", string(descriptions[index]))
        ]))
    }
    let componentReferences = names.map { ($0, reference($0)) }
    let schema = object([
        ("type", string("object")),
        ("properties", object(componentReferences)),
        ("additionalProperties", .bool(false)),
        ("$defs", object(allDefinitions)),
        ("actions", actionSchemas)
    ])
    return object([
        ("root", string("Widget")),
        ("components", object(components)),
        ("actions", actions),
        ("schema", schema)
    ]).json().string
}()

extension PropValue {
    var widgetString: String? {
        guard case .string(let value) = kind else { return nil }
        return value.string
    }
}

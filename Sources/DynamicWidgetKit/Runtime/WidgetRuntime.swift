import Foundation
import OpenUILang

enum RuntimeError: String, LocalizedError {
    case version = "Install a widget for OpenUI 1.3 and component library 1."
    case syntax = "Check the widget’s OpenUI syntax and complete each statement."
    case statement = "Use unique names and connect all components to root."
    case component = "Check the component names, argument types and button labels."
    case action = "Use named buttons with Set, Reset or a list of supported actions."
    case permission = "Refresh requires location permission and a station string."
    case station = "Refresh needs a nearby station. Try again."
    case unavailable = "This action is unavailable. Refresh the widget."
    case state = "Widget values must match the declared state schema."
    case limit = "The widget exceeds the supported size or calculation limit."
    case progress = "Use a progress value between 0 and 1."

    var errorDescription: String? { rawValue }
}

enum RuntimeLimits {
    // OpenUI uses JavaScript numbers. Keep integer operations exact on both sides.
    static func check(_ integer: Int) throws {
        guard integer.magnitude <= 9_007_199_254_740_991 else { throw RuntimeError.limit }
    }

    static func check(_ state: WidgetState, schema: [String: String]) throws {
        guard state.count <= schema.count else { throw RuntimeError.state }
        for (key, value) in state {
            guard key.utf8.count <= 64, schema[key] == value.schemaType else { throw RuntimeError.state }
            switch value {
            case .integer(let integer): try check(integer)
            case .string(let text):
                guard text.utf8.count <= 4096 else { throw RuntimeError.limit }
            case .boolean, .null: break
            }
        }
        guard try JSONEncoder().encode(state).count <= 16_384 else { throw RuntimeError.limit }
    }
}

extension WidgetValue {
    var schemaType: String {
        switch self {
        case .integer: return "integer"
        case .boolean: return "boolean"
        case .string: return "string"
        case .null: return "null"
        }
    }

    fileprivate var openUIValue: PropValue {
        switch self {
        case .integer(let value): return .number(Double(value))
        case .boolean(let value): return .bool(value)
        case .string(let value): return .string(value)
        case .null: return .null
        }
    }
}

public struct WidgetRuntime: Sendable {
    public let defaults: WidgetState
    private let schema: [String: String]
    private let root: WidgetRenderer
    private let actions: [String: [WidgetStep]]

    public init(program: WidgetProgram) throws {
        guard program.languageVersion == "1.3", program.libraryVersion == 1,
              program.revision > 0, !program.families.isEmpty, program.families.count <= 3,
              program.families.allSatisfy({ ["small", "medium", "large"].contains($0) }),
              Set(program.families).count == program.families.count else { throw RuntimeError.version }
        guard program.source.utf8.count <= 32_768, program.stateSchema.count <= 32 else {
            throw RuntimeError.limit
        }
        schema = program.stateSchema
        var parser = WidgetParser(program.source)
        let statements = try parser.parse()
        var values = WidgetState()
        for (name, syntax) in statements where name.hasPrefix("$") {
            guard case .literal(let value) = syntax else { throw RuntimeError.state }
            values[String(name.dropFirst())] = value
        }
        guard values.count == schema.count else { throw RuntimeError.state }
        try RuntimeLimits.check(values, schema: schema)
        defaults = values

        var compiler = WidgetCompiler(statements: statements, schema: schema)
        root = try compiler.component(.name("root"), depth: 0)
        guard compiler.used.count + defaults.count == statements.count else { throw RuntimeError.statement }
        let permissions = compiler.hasRefresh ? ["location"] : []
        guard program.permissions == permissions else { throw RuntimeError.permission }
        actions = compiler.actions
        try verifyOpenUI(program.source, count: statements.count)
        _ = try root(defaults)
    }

    public func render(state: WidgetState) throws -> WidgetNode {
        try root(hydrate(state))
    }

    public func requiresLocation(actionKey: String, state: WidgetState) throws -> Bool {
        let steps = try availableSteps(actionKey, in: hydrate(state))
        if case .refresh? = steps.first { return true }
        return false
    }

    public func apply(actionKey: String, state: WidgetState, station: String? = nil) throws -> WidgetState {
        var values = try hydrate(state)
        for step in try availableSteps(actionKey, in: values) {
            switch step {
            case .set(let name, let expression):
                values[name] = try expression.evaluate(values)
            case .reset(let name):
                values[name] = defaults[name]
            case .refresh:
                guard let station, station.utf8.count <= 4096,
                      !station.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw RuntimeError.station
                }
                values["station"] = .string(station)
            }
        }
        try RuntimeLimits.check(values, schema: schema)
        // A write must leave a renderable snapshot, even if it reveals a hidden branch.
        _ = try root(values)
        return values
    }

    private func hydrate(_ state: WidgetState) throws -> WidgetState {
        guard state.count <= defaults.count else { throw RuntimeError.state }
        let values = defaults.merging(state) { _, saved in saved }
        try RuntimeLimits.check(values, schema: schema)
        return values
    }

    private func availableSteps(_ key: String, in state: WidgetState) throws -> [WidgetStep] {
        guard key.utf8.count <= 72, let steps = actions[key], try root(state).allows(key) else {
            throw RuntimeError.unavailable
        }
        return steps
    }

    // Validate against the pinned language parser after bounding all syntax and
    // reference expansion. Its public AST hides expressions needed for replay.
    private static let library = Result {
        try Library(json: """
            {"schema":{"$defs":{
              "Stack":{"properties":{"children":{}}},
              "Text":{"properties":{"value":{}}},
              "Subway":{"properties":{"station":{}}},
              "Metric":{"properties":{"label":{},"value":{}}},
              "Progress":{"properties":{"value":{}}},
              "If":{"properties":{"condition":{},"yes":{},"no":{}}},
              "Button":{"properties":{"label":{},"action":{},"enabled":{}}},
              "Refresh":{"properties":{"label":{}}}
            }}}
            """)
    }

    private func verifyOpenUI(_ source: String, count: Int) throws {
        let parsed = try Self.library.get().parse(LangText(source))
        guard parsed.root != nil, !parsed.meta.incomplete, parsed.meta.statementCount == count,
              parsed.meta.errors.isEmpty, parsed.meta.unresolved.isEmpty, parsed.meta.orphaned.isEmpty,
              parsed.queryStatements.isEmpty, parsed.mutationStatements.isEmpty,
              parsed.stateDeclarations.count == defaults.count else { throw RuntimeError.syntax }
        for (name, value) in defaults {
            guard parsed.stateDeclarations["$" + name] == value.openUIValue else { throw RuntimeError.state }
        }
    }
}

private extension WidgetNode {
    func allows(_ key: String) -> Bool {
        switch self {
        case .stack(let children): return children.contains { $0.allows(key) }
        case .button(_, let actionKey, let enabled): return enabled && key == actionKey
        default: return false
        }
    }
}

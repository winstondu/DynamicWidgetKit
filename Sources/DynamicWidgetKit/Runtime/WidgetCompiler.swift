import Foundation

typealias WidgetRenderer = @Sendable (WidgetState) throws -> WidgetNode

enum WidgetStep: Sendable {
    case set(String, WidgetSyntax)
    case reset(String)
    case refresh
}

struct WidgetCompiler {
    let statements: [String: WidgetSyntax]
    let schema: [String: String]
    var actions = [String: [WidgetStep]]()
    var used = Set<String>()
    var hasRefresh = false
    var nodes = 0
    var steps = 0
    var expressions = 0

    // Charge each occurrence, including repeated references and both If branches.
    // The depth bound also terminates cyclic references.
    mutating func component(_ syntax: WidgetSyntax, depth: Int, name: String? = nil) throws -> WidgetRenderer {
        guard depth <= 24 else { throw RuntimeError.limit }
        if case .name(let ref) = syntax {
            guard !ref.hasPrefix("$"), let definition = statements[ref] else { throw RuntimeError.statement }
            used.insert(ref)
            return try component(definition, depth: depth + 1, name: ref)
        }
        guard case .call(let type, let args) = syntax else { throw RuntimeError.component }
        nodes += 1
        guard nodes <= 96 else { throw RuntimeError.limit }
        switch (type, args.count) {
        case ("Stack", 1):
            guard case .list(let entries) = args[0], !entries.isEmpty else { throw RuntimeError.component }
            let children = try entries.map { try component($0, depth: depth + 1) }
            return { state in .stack(try children.map { try $0(state) }) }
        case ("Text", 1), ("Subway", 1):
            try check(args[0], as: "string")
            return { state in
                let value = try args[0].string(state)
                return type == "Text" ? .text(value) : .subway(value)
            }
        case ("Metric", 2):
            try check(args[0], as: "string")
            try check(args[1], as: "integer")
            return { state in
                guard case .integer(let value) = try args[1].evaluate(state) else { throw RuntimeError.state }
                return .metric(try args[0].string(state), String(value))
            }
        case ("Progress", 1):
            try check(args[0], as: "progress")
            return { state in .progress(try args[0].progress(state)) }
        case ("If", 3):
            try check(args[0], as: "boolean")
            let yes = try component(args[1], depth: depth + 1)
            let no = try component(args[2], depth: depth + 1)
            return { state in try args[0].boolean(state) ? yes(state) : no(state) }
        case ("Button", 2), ("Button", 3), ("Refresh", 1):
            guard let name else { throw RuntimeError.action }
            let key = name + ".action"
            try check(args[0], as: "string")
            let plan: [WidgetStep]
            if type == "Refresh" {
                guard schema["station"] == "string" else { throw RuntimeError.permission }
                hasRefresh = true
                plan = [.refresh]
            } else {
                plan = try action(args[1])
            }
            actions[key] = plan
            steps += plan.count
            guard steps <= 64 else { throw RuntimeError.limit }
            let enabled = args.count == 3 ? args[2] : .literal(.boolean(true))
            try check(enabled, as: "boolean")
            return { state in
                let label = try args[0].string(state)
                guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw RuntimeError.component
                }
                return .button(label: label, key: key, enabled: try enabled.boolean(state))
            }
        default:
            throw RuntimeError.component
        }
    }

    private mutating func action(_ syntax: WidgetSyntax) throws -> [WidgetStep] {
        if case .call("Action", let args) = syntax {
            guard args.count == 1, case .list(let list) = args[0], !list.isEmpty else {
                throw RuntimeError.action
            }
            guard list.count <= 16 else { throw RuntimeError.limit }
            return try list.map { try step($0) }
        }
        return [try step(syntax)]
    }

    private mutating func step(_ syntax: WidgetSyntax) throws -> WidgetStep {
        guard case .call(let operation, let args) = syntax, case .name(let target)? = args.first,
              target.hasPrefix("$") else { throw RuntimeError.action }
        let name = String(target.dropFirst())
        guard let type = schema[name] else { throw RuntimeError.state }
        switch (operation, args.count) {
        case ("@Set", 2):
            try check(args[1], as: type)
            return .set(name, args[1])
        case ("@Reset", 1):
            return .reset(name)
        default:
            throw RuntimeError.action
        }
    }
}

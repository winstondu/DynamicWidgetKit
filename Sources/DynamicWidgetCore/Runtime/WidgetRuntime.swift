import Foundation
import OpenUILang
import Synchronization

public struct WidgetRuntime: Sendable {
    public let program: WidgetProgram
    /// Layout defaults overlaid with `files.state`.
    public let defaults: WidgetState
    /// `program.refresh` plus every `@Execute` function seen when rendering `defaults` in each family.
    public let scriptFunctions: Set<String>
    private let layout: Layout

    /// Validates the manifest and limits, parses the layout, and renders `defaults` in every family.
    public init(program: WidgetProgram) throws {
        try Self.validate(program)
        let layout = try Layout(program.files.layout)
        guard Set(program.files.state.keys).isSubset(of: layout.declared.keys) else { throw WidgetError.invalidState }
        let defaults = layout.declared.merging(program.files.state) { _, saved in saved }
        var functions = Set(program.refresh.map { [$0] } ?? [])
        for family in program.families {
            functions.formUnion(try layout.resolve(defaults, family: family, now: .now).resolver.scriptFunctions)
        }
        self.program = program
        self.layout = layout
        self.defaults = defaults
        self.scriptFunctions = functions
    }

    public func render(state: WidgetState, family: WidgetProgram.Family, now: Date = .now) throws -> WidgetNode {
        try resolve(state, family: family, now: now).node
    }

    /// `defaults` overlaid with `saved`, checked to render in every family. Throws `invalidState` for
    /// undeclared keys or a state over the limit. Used for installs, migrations and script results.
    public func state(adopting saved: WidgetState) throws -> WidgetState {
        let state = defaults.merging(saved) { _, saved in saved }
        guard state.count == defaults.count, JSONValue.object(state).encodedSize <= WidgetProgram.Limit.state else {
            throw WidgetError.invalidState
        }
        for family in program.families { _ = try layout.resolve(state, family: family, now: .now) }
        return state
    }

    /// Runs the button's steps in order. `execute` receives each `@Execute` step and the state so far
    /// and returns the complete next state (the runtime passes it through `state(adopting:)`).
    public func perform(_ actionID: String, state: WidgetState, family: WidgetProgram.Family, now: Date = .now,
                        execute: (ScriptCall, WidgetState) async throws -> WidgetState)
        async throws -> (state: WidgetState, ranScript: Bool) {
        var state = state
        guard let action = try resolve(state, family: family, now: now).resolver.actions[actionID],
              action.isEnabled else { throw WidgetError.unknownAction }
        state = defaults.merging(state) { _, saved in saved }
        var ranScript = false
        for step in action.plan.steps {
            switch step {
            case .set(let target, let expression):
                let value = try layout.evaluate(state, family: family, now: now) {
                    try JSONValue(layout.parsed.evaluate(expression, $0))
                }
                state[String(target.dropFirst())] = value
            case .reset(let targets):
                for target in targets { state[String(target.dropFirst())] = layout.declared[String(target.dropFirst())] }
            case .custom(_, let params):
                ranScript = true
                guard case .string(let function)? = params["function"]?.kind else { throw WidgetError.unknownAction }
                let arguments = try params["args"].map(JSONValue.init) ?? .object([:])
                state = try self.state(adopting: await execute(ScriptCall(function: function.string, arguments: arguments), state))
            default:
                throw WidgetError.unknownAction
            }
        }
        return (try self.state(adopting: state), ranScript)
    }

    private func resolve(_ state: WidgetState, family: WidgetProgram.Family,
                         now: Date) throws -> (node: WidgetNode, resolver: NodeResolver) {
        guard program.families.contains(family) else { throw WidgetError.unsupportedProgram("family \(family.rawValue)") }
        guard Set(state.keys).isSubset(of: defaults.keys) else { throw WidgetError.invalidState }
        return try layout.resolve(defaults.merging(state) { _, saved in saved }, family: family, now: now)
    }

    private static func validate(_ program: WidgetProgram) throws {
        func unique<T: Hashable>(_ values: [T]) -> Bool { Set(values).count == values.count }
        let checks: [(reason: String, passed: () throws -> Bool)] = [
            ("library version", { program.libraryVersion == WidgetProgram.libraryVersion }),
            ("language version", { program.languageVersion == WidgetProgram.languageVersion }),
            ("revision", { program.revision > 0 }),
            ("program key", { !program.programKey.isEmpty }),
            ("families", { !program.families.isEmpty && unique(program.families) }),
            ("permissions", { unique(program.permissions) && program.permissions.allSatisfy(isIdentifier) }),
            ("network", { unique(program.network) && program.network.allSatisfy(isHost) }),
            ("refresh", { program.refresh.map(isIdentifier) ?? true }),
            ("layout size", { program.files.layout.utf8.count <= WidgetProgram.Limit.layout }),
            ("actions size", { program.files.actions.utf8.count <= WidgetProgram.Limit.actions }),
            ("state size", { JSONValue.object(program.files.state).encodedSize <= WidgetProgram.Limit.state }),
            ("bundle size", { try JSONEncoder().encode(program).count <= WidgetProgram.Limit.bundle })
        ]
        if let failed = try checks.first(where: { try !$0.passed() }) {
            throw WidgetError.unsupportedProgram(failed.reason)
        }
    }

    /// A lowercase DNS name.
    private static func isHost(_ host: String) -> Bool {
        host.utf8.count <= 253 && host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
        }
    }
}

/// A parsed layout and its declared state.
private struct Layout: Sendable {
    let parsed: ParseResult
    /// Declared defaults, without the `$` and without the injected `$family` and `$now`.
    let declared: WidgetState

    private static let injected: Set<String> = ["$family", "$now"]

    init(_ source: String) throws {
        let parsed = ComponentLibrary.library.parse(LangText(source))
        let meta = parsed.meta
        guard !meta.incomplete, meta.errors.isEmpty, meta.unresolved.isEmpty, meta.orphaned.isEmpty,
              parsed.queryStatements.isEmpty, parsed.mutationStatements.isEmpty,
              parsed.root != nil || parsed.rootExpression != nil else {
            throw WidgetError.invalidLayout(meta.errors.first?.message
                ?? meta.unresolved.first.map { "unresolved \($0)" }
                ?? meta.orphaned.first.map { "unused \($0)" } ?? "invalid layout")
        }
        var declared = WidgetState()
        for (name, value) in parsed.stateDeclarations.entries {
            if Self.injected.contains(name) {
                guard case .null = value.kind else { throw WidgetError.invalidState }
            } else {
                declared[String(name.dropFirst())] = try JSONValue(value)
            }
        }
        self.parsed = parsed
        self.declared = declared
    }

    /// `state` is complete (defaults included).
    func resolve(_ state: WidgetState, family: WidgetProgram.Family,
                 now: Date) throws -> (node: WidgetNode, resolver: NodeResolver) {
        let root = try evaluate(state, family: family, now: now) { parsed.evaluateRoot($0) }
        guard let root else { throw WidgetError.invalidLayout("no root") }
        var resolver = NodeResolver(writableState: Set(declared.keys.map { "$" + $0 }))
        return (try resolver.resolveRoot(root), resolver)
    }

    /// Runs `body` with `state`, `$family` and `$now`; any reported diagnostic is `invalidLayout`.
    func evaluate<T>(_ state: WidgetState, family: WidgetProgram.Family, now: Date,
                     _ body: (EvaluationContext) throws -> T) throws -> T {
        let firstError = Diagnostics()
        let values = state.map { ("$" + $0.key, $0.value.propValue) }
            + [("$family", .string(family.rawValue)), ("$now", .number(now.timeIntervalSince1970))]
        let result = try body(EvaluationContext(state: PropObject(values), reportError: { firstError.record($0) }))
        if let message = firstError.message { throw WidgetError.invalidLayout(message) }
        return result
    }
}

/// Keeps the first diagnostic an evaluation reports.
private final class Diagnostics: Sendable {
    private let first = Mutex<String?>(nil)
    var message: String? { first.withLock { $0 } }
    func record(_ error: OpenUIError) { first.withLock { $0 = $0 ?? error.message } }
}

extension JSONValue {
    /// State data; an element, action or binding is `invalidState`.
    init(_ value: PropValue) throws {
        switch value.kind {
        case .null: self = .null
        case .bool(let flag): self = .bool(flag)
        case .number(let number): self = .number(number)
        case .string(let text): self = .string(text.string)
        case .array(let items): self = .array(try items.items.map(JSONValue.init))
        case .object(let object):
            self = .object(try Dictionary(uniqueKeysWithValues: object.entries.filter { !$0.value.isAbsent }
                .map { ($0.key, try JSONValue($0.value)) }))
        case .element, .action, .binding: throw WidgetError.invalidState
        }
    }

    var propValue: PropValue {
        switch self {
        case .null: .null
        case .bool(let flag): .bool(flag)
        case .number(let number): .number(number)
        case .string(let text): .string(text)
        case .array(let items): .list(items.map(\.propValue))
        case .object(let object): .record(object.map { ($0.key, $0.value.propValue) })
        }
    }
}

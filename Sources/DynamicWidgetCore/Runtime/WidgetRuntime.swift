import Foundation
@_spi(OpenUIApp) import OpenUILang
import Synchronization

public struct WidgetRuntime: Sendable {
    public let program: WidgetProgram
    /// Layout defaults overlaid with `files.state`.
    public let defaults: WidgetState
    /// `program.refresh` plus every `@Execute` function seen when rendering `defaults` in each family.
    public let scriptFunctions: Set<String>
    let layout: Layout

    /// Validates the manifest and limits, parses the layout, and renders `defaults` in every family.
    public init(program: WidgetProgram, language: WidgetLanguage) throws {
        try Self.validate(program)
        let layout = try Layout(program.files.layout, library: language.library)
        let defaults = try Self.complete(program.files.state, over: layout.declared)
        var functions = Set(program.refresh.map { [$0] } ?? [])
        for family in program.families {
            functions.formUnion(try layout.resolve(defaults, family: family, now: .now).scriptFunctions)
        }
        self.program = program
        self.layout = layout
        self.defaults = defaults
        self.scriptFunctions = functions
    }

    /// Validate a snapshot at the timeline entry's date.
    public func check(state: WidgetState, family: WidgetProgram.Family, now: Date = .now) throws {
        _ = try evaluate(state: state, family: family, now: now)
    }

    public func evaluate(state: WidgetState, family: WidgetProgram.Family, now: Date = .now) throws -> ElementNode {
        guard program.families.contains(family) else { throw WidgetError.unsupportedProgram("family \(family.rawValue)") }
        return try layout.resolve(Self.complete(state, over: defaults), family: family, now: now).root
    }

    /// Raw initial state for the renderer. Its store unwraps field values for evaluation.
    public func openUIState(_ state: WidgetState, family: WidgetProgram.Family, now: Date = .now) -> JSONValue {
        let values = defaults.merging(state) { _, saved in saved }
        return .object(EvaluationState(values, family: family, now: now).raw)
    }

    private static func complete(_ saved: WidgetState, over defaults: WidgetState) throws -> WidgetState {
        let state = defaults.merging(saved) { _, saved in saved }
        guard state.count == defaults.count, JSONValue.object(state).encodedSize <= WidgetProgram.Limit.state else {
            throw WidgetError.invalidState
        }
        return state
    }

    /// Check installs, migrations and script results against every supported family.
    public func state(adopting saved: WidgetState) throws -> WidgetState {
        let state = try Self.complete(saved, over: defaults)
        for family in program.families { _ = try layout.resolve(state, family: family, now: .now) }
        return state
    }

    private static func validate(_ program: WidgetProgram) throws {
        func unique<T: Hashable>(_ values: [T]) -> Bool { Set(values).count == values.count }
        let checks: [(reason: String, passed: () throws -> Bool)] = [
            ("kit version", { program.kitVersion == WidgetProgram.kitVersion }),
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
final class Layout: Sendable {
    // The parser shares a mutable evaluation budget across expressions in a pass.
    private let parsed: Mutex<ParseResult>
    /// Declared defaults, without the `$` and without the injected `$family` and `$now`.
    let declared: WidgetState

    private static let injected: Set<String> = ["$family", "$now"]

    init(_ source: String, library: Library) throws {
        let parsed = library.parse(LangText(source))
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
            } else if parsed.explicitStateKeys.contains(name) {
                declared[String(name.dropFirst())] = try JSONValue(value)
            }
        }
        self.parsed = Mutex(parsed)
        self.declared = declared
    }

    func resolve(_ state: WidgetState, family: WidgetProgram.Family,
                 now: Date) throws -> (root: ElementNode, scriptFunctions: Set<String>) {
        let root = try evaluate(state, family: family, now: now) { $0.evaluateRoot($1) }
        guard let root else { throw WidgetError.invalidLayout("no root") }
        var validation = Validation(layout: self)
        try validation.validate(root)
        return (root, validation.scriptFunctions)
    }

    func evaluate<T>(_ state: WidgetState, family: WidgetProgram.Family, now: Date,
                     _ body: (ParseResult, EvaluationContext) -> T) throws -> T {
        let firstError = Diagnostics()
        let values = EvaluationState(state, family: family, now: now)
        let context = EvaluationContext(state: values.unwrapped, reportError: { firstError.record($0) })
        let result = parsed.withLock { body($0, context) }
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

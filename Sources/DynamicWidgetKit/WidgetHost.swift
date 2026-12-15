import DynamicWidgetCore
import DynamicWidgetScript
import Foundation
import OpenUI
import Synchronization
import WidgetKit

private let registeredHost = Mutex<(@Sendable () throws -> WidgetHost)?>(nil)

/// Ties the runtime, the script and the store together for one widget kind.
public struct WidgetHost: Sendable {
    public let store: WidgetStore
    private let kind: String
    /// Capabilities by name; a program sees only those its manifest lists in `permissions`.
    private let capabilities: [String: ScriptCapability]

    public init(store: WidgetStore, kind: String, capabilities: [String: ScriptCapability] = [:]) {
        self.store = store
        self.kind = kind
        self.capabilities = capabilities
    }

    /// Sets how `current()` makes the host, for intents that run outside the app.
    public static func register(_ makeHost: @escaping @Sendable () throws -> WidgetHost) {
        registeredHost.withLock { $0 = makeHost }
    }

    public static func current() throws -> WidgetHost {
        guard let makeHost = registeredHost.withLock({ $0 }) else {
            throw WidgetError.unsupportedProgram("no host registered")
        }
        return try makeHost()
    }

    /// Validates `program` against this host and installs it, migrating an older revision's state.
    @discardableResult
    public func install(_ program: WidgetProgram, digest: String) async throws -> WidgetDocument {
        let runtime = try WidgetRuntime(program: program, language: .kit())
        if let permission = program.permissions.first(where: { capabilities[$0] == nil }) {
            throw WidgetError.unsupportedProgram("permission \(permission)")
        }
        if !runtime.scriptFunctions.isEmpty {
            let defined = try await ProgramScript.functionNames(in: program.files.actions)
            if let missing = runtime.scriptFunctions.subtracting(defined).sorted().first {
                throw WidgetError.script("missing function \(missing)")
            }
        }
        return try store.install(program, digest: digest, defaults: runtime.defaults) {
            try runtime.state(adopting: $0)
        }
    }

    /// Runs a button's action and saves the result, then reloads this kind's timelines.
    ///
    /// An action without script that loses a save race runs again on the newer state, so quick taps all
    /// count. An action that ran script is not repeated: it throws `conflict`.
    @discardableResult
    public func perform(_ request: WidgetActionRequest) async throws -> WidgetDocument {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        guard request.now.isFinite, let press = try? PressRequest(encoded: request.press) else {
            throw WidgetError.unknownAction
        }
        let now = Date(timeIntervalSince1970: request.now / 1_000)
        var attempt = 1
        while true {
            guard let document = try store.document(id: request.documentID) else { throw WidgetError.missingDocument }
            guard document.program.revision == request.revision else { throw WidgetError.conflict }
            let runtime = try WidgetRuntime(program: document.program, language: .kit())
            let result = try await runtime.perform(press, state: document.state, family: request.family,
                                                   now: now, frameDigest: request.stateDigest) { call, state in
                try await run(call.function, arguments: call.arguments, state: state, program: document.program, now: now)
            }
            do {
                return try store.save(result.state, for: document)
            } catch WidgetError.conflict where !result.ranScript && attempt < 3 {
                attempt += 1
            }
        }
    }

    /// Runs the program's refresh function unless it has none or the document changed within
    /// `minimumInterval`. Does not reload timelines, so a timeline provider can call it.
    @discardableResult
    public func refresh(documentID: String, minimumInterval: Duration = .seconds(300),
                        now: Date = .now) async throws -> WidgetDocument? {
        guard let document = try store.document(id: documentID) else { throw WidgetError.missingDocument }
        guard let function = document.program.refresh,
              now.timeIntervalSince(document.updatedAt) >= minimumInterval / .seconds(1) else { return nil }
        let runtime = try WidgetRuntime(program: document.program, language: .kit())
        let state = try await run(function, state: document.state, program: document.program, now: now)
        return try store.save(runtime.state(adopting: state), for: document)
    }

    private func run(_ function: String, arguments: JSONValue = .object([:]), state: WidgetState,
                     program: WidgetProgram, now: Date = .now) async throws -> WidgetState {
        var granted = capabilities.filter { program.permissions.contains($0.key) }
        granted[ProgramNetwork.capabilityName] = ProgramNetwork.capability(allowing: program.network)
        return try await ProgramScript.run(function, in: program.files.actions, arguments: arguments, state: state,
                                           now: now, capabilities: granted, prelude: ProgramNetwork.prelude)
    }
}

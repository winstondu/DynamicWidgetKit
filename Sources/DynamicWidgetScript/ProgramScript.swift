import DynamicWidgetCore
import Foundation
import JavaScriptCore
import Synchronization

/// A host function that scripts call as `await name(argument)`.
public typealias ScriptCapability = @Sendable (JSONValue) async throws -> JSONValue

public enum ProgramScript {
    /// The top-level functions that `source` defines.
    public static func functionNames(in source: String, timeout: Duration = .seconds(2)) async throws -> Set<String> {
        try await withSession(timeout: timeout) { session in try await session.functionNames(in: source) }
    }

    /// Evaluates `source` in a fresh context and calls `function({state, args, now})` (`now` in
    /// milliseconds). Each capability is a global async function taking one JSON argument. `prelude` is
    /// JavaScript evaluated before `source` (the host uses it to define `fetch` over a capability).
    /// Returns the function's returned object, or `ctx.state` if it returns nothing.
    public static func run(_ function: String, in source: String, arguments: JSONValue = .object([:]),
                           state: WidgetState, now: Date = .now,
                           capabilities: [String: ScriptCapability] = [:], prelude: String = "",
                           timeout: Duration = .seconds(10)) async throws -> WidgetState {
        try await withSession(timeout: timeout) { session in
            try await session.run(function, in: source, arguments: arguments, state: state, now: now,
                                  capabilities: capabilities, prelude: prelude)
        }
    }

    /// Runs `operation` on a fresh session. The timeout and cancellation resume the caller without
    /// waiting for the session, which stays busy forever if the script never returns.
    private static func withSession<T: Sendable>(
        timeout: Duration, _ operation: @escaping @Sendable (ScriptSession) async throws -> T
    ) async throws -> T {
        let session = try ScriptSession()
        let completion = Completion<T>()
        Task {
            do { completion.finish(.success(try await operation(session))) } catch { completion.finish(.failure(error)) }
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            completion.finish(.failure(WidgetError.scriptTimeout))
        }
        defer {
            timer.cancel()
            Task { await session.close() }
        }
        return try await withTaskCancellationHandler {
            try await completion.wait()
        } onCancel: {
            completion.finish(.failure(CancellationError()))
        }
    }
}

/// A result that the first of several finishers delivers to one waiter.
private final class Completion<Value: Sendable>: Sendable {
    private enum State {
        case idle
        case waiting(CheckedContinuation<Value, any Error>)
        case done(Result<Value, any Error>)
    }

    private let state = Mutex(State.idle)

    func wait() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let ready: Result<Value, any Error>? = state.withLock { current in
                if case .done(let result) = current { return result }
                current = .waiting(continuation)
                return nil
            }
            if let ready { continuation.resume(with: ready) }
        }
    }

    func finish(_ result: Result<Value, any Error>) {
        let waiter: CheckedContinuation<Value, any Error>? = state.withLock { current in
            switch current {
            case .done:
                return nil
            case .idle:
                current = .done(result)
                return nil
            case .waiting(let waiter):
                current = .done(result)
                return waiter
            }
        }
        waiter?.resume(with: result)
    }
}

/// One fresh JavaScript context. JavaScript runs on the session's own queue, never on the cooperative
/// pool, and values cross into and out of JavaScript as JSON text.
private actor ScriptSession {
    private let queue = DispatchSerialQueue(label: "DynamicWidgetScript")
    private let context: JSContext
    private var capabilities: [String: ScriptCapability] = [:]
    /// Capability calls in flight, by the id the JavaScript side gave them.
    private var calls: [Int: Task<Void, Never>] = [:]
    /// `(id, ok, json or message)`: settles the promise of capability call `id`.
    private var settleCall: JSValue?
    private var waiter: CheckedContinuation<WidgetState, any Error>?

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    init() throws {
        guard let context = JSContext() else { throw WidgetError.script("JavaScript is unavailable.") }
        self.context = context
    }

    func functionNames(in source: String) throws -> Set<String> {
        try evaluate(JS.hardening)
        let added = try evaluate(JS.addedFunctions)
        try evaluate(source)
        let names = added.call(withArguments: [])
        try check()
        guard let json = names?.toString(),
              let list = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else {
            throw WidgetError.script("Could not list the script's functions.")
        }
        return Set(list)
    }

    func run(_ function: String, in source: String, arguments: JSONValue, state: WidgetState, now: Date,
             capabilities: [String: ScriptCapability], prelude: String) async throws -> WidgetState {
        let ctx: JSONValue = ["state": .object(state), "args": arguments, "now": .number(now.timeIntervalSince1970 * 1_000)]
        guard let ctxData = try? JSONEncoder().encode(ctx) else { throw WidgetError.invalidState }

        try evaluate(JS.hardening)
        self.capabilities = capabilities
        let start: @convention(block) (String, Int, String) -> Void = { [weak self] name, id, argument in
            self?.assumeIsolated { $0.start(name, id: id, argument: argument) }
        }
        settleCall = try evaluate(JS.capabilities).call(withArguments: [start, Array(capabilities.keys)])
        try check()
        let invoke = try evaluate(JS.invoke)
        try evaluate(prelude)
        try evaluate(source)

        let fulfil: @convention(block) (String) -> Void = { [weak self] json in
            self?.assumeIsolated { $0.finish(Result { try ScriptSession.state(fromJSON: json) }) }
        }
        let reject: @convention(block) (String) -> Void = { [weak self] message in
            self?.assumeIsolated { $0.finish(.failure(WidgetError.script(message))) }
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
            // Promise reactions run when this call returns, so `fulfil` or `reject` may already have run.
            invoke.call(withArguments: [function, String(decoding: ctxData, as: UTF8.self), fulfil, reject])
            failOnException()
        }
    }

    /// Ends the run, if it is still waiting, and cancels capability calls in flight.
    func close() {
        for call in calls.values { call.cancel() }
        calls = [:]
        finish(.failure(CancellationError()))
    }

    private func start(_ name: String, id: Int, argument: String) {
        guard let capability = capabilities[name] else { return }
        calls[id] = Task.detached { [weak self] in
            let result: Result<String, any Error>
            do {
                let input = try JSONDecoder().decode(JSONValue.self, from: Data(argument.utf8))
                let output = try await capability(input)
                result = .success(String(decoding: try JSONEncoder().encode(output), as: UTF8.self))
            } catch {
                result = .failure(error)
            }
            await self?.settle(id, with: result)
        }
    }

    private func settle(_ id: Int, with result: Result<String, any Error>) {
        guard calls.removeValue(forKey: id) != nil else { return }
        switch result {
        case .success(let json):
            settleCall?.call(withArguments: [id, true, json])
        case .failure(let error):
            let code = if case WidgetError.denied = error { "denied" } else { "" }
            settleCall?.call(withArguments: [id, false, error.localizedDescription, code])
        }
        failOnException()
    }

    private func finish(_ result: Result<WidgetState, any Error>) {
        waiter?.resume(with: result)
        waiter = nil
    }

    @discardableResult
    private func evaluate(_ script: String) throws -> JSValue {
        let value = context.evaluateScript(script)
        try check()
        guard let value else { throw WidgetError.script("JavaScript evaluation failed.") }
        return value
    }

    /// JavaScriptCore's default exception handler stores an uncaught exception in `context.exception`.
    private func check() throws {
        guard let exception = context.exception else { return }
        context.exception = nil
        throw WidgetError.script(exception.toString() ?? "JavaScript evaluation failed.")
    }

    private func failOnException() {
        do { try check() } catch { finish(.failure(error)) }
    }

    private static func state(fromJSON json: String) throws -> WidgetState {
        let data = Data(json.utf8)
        guard data.count <= WidgetProgram.Limit.state else { throw WidgetError.script("The result is too large.") }
        guard case .object(let state)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw WidgetError.script("The result is not an object.")
        }
        return state
    }
}

private enum JS {
    static let hardening = """
        globalThis.eval = undefined;
        globalThis.Function = undefined;
        globalThis.console = { log() {} };
        """

    /// Returns a function listing the global functions added since this script ran, as JSON.
    static let addedFunctions = """
        (() => {
          const before = new Set(Object.getOwnPropertyNames(globalThis));
          return () => JSON.stringify(Object.getOwnPropertyNames(globalThis)
            .filter((name) => !before.has(name) && typeof globalThis[name] === "function"));
        })()
        """

    /// Called with the native `start(name, id, json)` and the capability names; defines one global async
    /// function per name and returns `settle(id, ok, json or message)`.
    static let capabilities = """
        ((start, names) => {
          const pending = new Map();
          let next = 0;
          for (const name of names) {
            globalThis[name] = (argument) => new Promise((resolve, reject) => {
              const json = JSON.stringify(argument) ?? "null";
              const id = next++;
              pending.set(id, { resolve, reject });
              start(name, id, json);
            });
          }
          return (id, ok, value, code) => {
            const call = pending.get(id);
            pending.delete(id);
            if (ok) {
              call.resolve(JSON.parse(value));
            } else {
              const error = new Error(value);
              if (code) { error.code = code; }
              call.reject(error);
            }
          };
        })
        """

    /// Calls `name(ctx)`, awaits a thenable result, and reports the resulting state's JSON (the returned
    /// object, else `ctx.state`) to `fulfil`, or a rejection's text to `reject`.
    static let invoke = """
        ((name, ctxJSON, fulfil, reject) => {
          const fn = globalThis[name];
          if (typeof fn !== "function") { throw new TypeError(name + " is not a function"); }
          const ctx = JSON.parse(ctxJSON);
          Promise.resolve(fn(ctx))
            .then((result) => String(JSON.stringify(result !== null && typeof result === "object" ? result : ctx.state)))
            .then(fulfil, (error) => {
              let message = "Error";
              try { message = String(error); } catch {}
              reject(message);
            });
        })
        """
}

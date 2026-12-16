import DynamicWidgetCore
@testable import DynamicWidgetScript
import Foundation
import Testing

struct ScriptTests {
    @Test func eachRunGetsAFreshContext() async throws {
        let source = """
            function count(ctx) {
              globalThis.invocations = (globalThis.invocations || 0) + 1;
              ctx.state.count = globalThis.invocations;
            }
            """
        let first = try await ProgramScript.run("count", in: source, state: [:])
        let second = try await ProgramScript.run("count", in: source, state: [:])
        #expect(first == ["count": 1])
        #expect(second == first)
    }

    @Test func functionNamesListsOnlyAddedGlobalFunctions() async throws {
        let names = try await ProgramScript.functionNames(in: """
            function refresh(ctx) {}
            async function clear(ctx) {}
            var helper = function () {};
            var count = 1;
            const local = () => 1;
            """)
        #expect(names == ["refresh", "clear", "helper"])
        #expect(try await ProgramScript.functionNames(in: "// no functions").isEmpty)
    }

    @Test func capabilityIsAwaitedWithJSON() async throws {
        let fetch: ScriptCapability = { request in
            let url = request["url"]?.stringValue ?? ""
            return ["status": 200, "body": .string(#"{"count":9,"url":"\#(url)"}"#)]
        }
        // How a host defines `fetch` over a capability, keeping the capability itself private.
        let prelude = """
            (() => {
              const call = globalThis.__fetch;
              delete globalThis.__fetch;
              globalThis.fetch = async (url) => {
                const response = await call({ url });
                return {
                  status: response.status,
                  ok: response.status >= 200 && response.status < 300,
                  text: async () => response.body,
                  json: async () => JSON.parse(response.body)
                };
              };
            })();
            """
        let source = """
            async function load(ctx) {
              const response = await fetch(ctx.args.url);
              const data = await response.json();
              return { ok: response.ok, count: data.count, url: data.url, hidden: typeof __fetch };
            }
            """
        let state = try await ProgramScript.run(
            "load", in: source, arguments: ["url": "https://example.com/data"], state: [:],
            capabilities: ["__fetch": fetch], prelude: prelude
        )
        #expect(state == ["ok": true, "count": 9, "url": "https://example.com/data", "hidden": "undefined"])
    }

    @Test func capabilityReceivesNullForNoArgument() async throws {
        let echo: ScriptCapability = { argument in ["received": argument] }
        let state = try await ProgramScript.run(
            "probe", in: "async function probe(ctx) { return await echo(); }", state: [:],
            capabilities: ["echo": echo]
        )
        #expect(state == ["received": nil])
    }

    @Test func rejectingCapabilityIsACatchableError() async throws {
        struct TransientError: LocalizedError {
            var errorDescription: String? { "try again" }
        }
        let denied: ScriptCapability = { _ in throw WidgetError.denied("not allowed") }
        let transient: ScriptCapability = { _ in throw TransientError() }
        let source = """
            async function probe(ctx) {
              try { await denied(1); } catch (error) {
                ctx.state.message = error.message;
                ctx.state.code = error.code ?? "";
              }
              try { await transient(); } catch (error) {
                ctx.state.otherMessage = error.message;
                ctx.state.otherCode = error.code ?? "";
              }
            }
            """
        let state = try await ProgramScript.run(
            "probe", in: source, state: [:], capabilities: ["denied": denied, "transient": transient]
        )
        #expect(state == ["message": "not allowed", "code": "denied", "otherMessage": "try again", "otherCode": ""])
    }

    @Test func mutatedStateIsTheResultWithoutAReturnValue() async throws {
        let state = try await ProgramScript.run(
            "increment", in: "function increment(ctx) { ctx.state.count += ctx.args.by; return 5; }",
            arguments: ["by": 2], state: ["count": 1]
        )
        #expect(state == ["count": 3])
    }

    @Test func nowIsInMilliseconds() async throws {
        let state = try await ProgramScript.run(
            "stamp", in: "function stamp(ctx) { return { now: ctx.now }; }", state: [:],
            now: Date(timeIntervalSince1970: 12)
        )
        #expect(state == ["now": 12_000])
    }

    @Test(arguments: [
        "function f(ctx) { ctx.state = 5; }",
        "function f(ctx) { return [1, 2]; }",
        "function f(ctx) { throw new Error('boom'); }",
        "async function f(ctx) { throw new Error('boom'); }",
        "function f(ctx) { return { big: 'x'.repeat(70000) }; }",
        "function g(ctx) {}",
        "syntax error here"
    ])
    func invalidScriptsFail(source: String) async {
        #expect(await scriptFailure { try await ProgramScript.run("f", in: source, state: [:]) } != nil)
    }

    @Test func thrownErrorMessageIsReported() async {
        let message = await scriptFailure {
            try await ProgramScript.run("f", in: "function f() { throw new Error('boom'); }", state: [:])
        }
        #expect(message?.contains("boom") == true)
    }

    @Test func neverSettlingCapabilityTimesOut() async {
        let hang: ScriptCapability = { _ in
            try await Task.sleep(for: .seconds(60))
            return nil
        }
        await #expect(throws: WidgetError.scriptTimeout) {
            _ = try await ProgramScript.run(
                "wait", in: "async function wait(ctx) { await hang(); }", state: [:],
                capabilities: ["hang": hang], timeout: .milliseconds(200)
            )
        }
    }

    @Test func synchronousInfiniteLoopTimesOut() async {
        await #expect(throws: WidgetError.scriptTimeout) {
            _ = try await ProgramScript.run(
                "spin", in: "function spin(ctx) { while (true) {} }", state: [:], timeout: .milliseconds(200)
            )
        }
        await #expect(throws: WidgetError.scriptTimeout) {
            _ = try await ProgramScript.functionNames(in: "while (true) {}", timeout: .milliseconds(200))
        }
    }

    @Test func cancellationEndsTheRun() async {
        let hang: ScriptCapability = { _ in
            try await Task.sleep(for: .seconds(60))
            return nil
        }
        let task = Task {
            try await ProgramScript.run(
                "wait", in: "async function wait(ctx) { await hang(); }", state: [:], capabilities: ["hang": hang]
            )
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func evalAndFunctionAreUnavailable() async throws {
        let state = try await ProgramScript.run(
            "probe", in: "function probe(ctx) { return { eval: typeof eval, Function: typeof Function }; }", state: [:]
        )
        #expect(state == ["eval": "undefined", "Function": "undefined"])
    }
}

/// The message of the `WidgetError.script` that `operation` throws, or nil.
private func scriptFailure(_ operation: () async throws -> WidgetState) async -> String? {
    do {
        _ = try await operation()
    } catch WidgetError.script(let message) {
        return message
    } catch {}
    return nil
}

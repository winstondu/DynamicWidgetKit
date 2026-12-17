import Foundation
import OpenUI
import Testing
@testable import DynamicWidgetKit

private func temporaryStore(perWidgetState: Bool = false) throws -> WidgetStore {
    try WidgetStore(url: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"),
                    account: "test", perWidgetState: perWidgetState)
}

private func program(_ layout: String, actions: String = "", permissions: [String] = [],
                     refresh: String? = nil) -> WidgetProgram {
    WidgetProgram(programKey: "test", revision: 1, title: "Test", permissions: permissions, refresh: refresh,
                  files: .init(layout: layout, actions: actions))
}

private let counter = """
    $count = 0
    add = Button("Add", @Set($count, $count + 1))
    run = Button("Run", @Execute("increment"))
    root = Widget([Text("" + $count), add, run])
    """

private func request(_ document: WidgetDocument, _ label: String, revision: Int? = nil) throws -> WidgetActionRequest {
    let entry = DynamicWidget(document: document, now: Date(timeIntervalSince1970: 1_750_000_000))
    let runtime = try WidgetRuntime(program: document.program, language: .kit())
    let root = try runtime.evaluate(state: document.state, family: .small, now: entry.now)
    let button = try #require(root.addressedElements().first {
        $0.element.typeName == "Button" && $0.element.props["label"]?.stringValue == label
    })
    let press = PressRequest(address: button.address, kind: .action(
        label: label, plan: [.key("action")], validateForm: true, itemContext: nil, formName: nil
    ))
    return WidgetActionRequest(documentID: entry.documentID, revision: revision ?? entry.revision,
                               press: press.encoded, family: .small, now: entry.now.timeIntervalSince1970 * 1_000,
                               stateDigest: entry.stateDigest)
}

struct HostTests {
    @Test func installRejectsPermissionsTheHostLacks() async throws {
        let host = WidgetHost(store: try temporaryStore(), kind: "test")
        let located = program(#"root = Widget([Text("x")])"#, permissions: ["location"])
        await #expect(throws: WidgetError.unsupportedProgram("permission location")) {
            try await host.install(located, digest: "d")
        }
    }

    @Test func installRejectsMissingScriptFunctions() async throws {
        let host = WidgetHost(store: try temporaryStore(), kind: "test")
        let noRefresh = program(#"root = Widget([Text("x")])"#, actions: "function other(ctx) {}", refresh: "load")
        await #expect(throws: WidgetError.script("missing function load")) {
            try await host.install(noRefresh, digest: "d")
        }
        await #expect(throws: WidgetError.script("missing function increment")) {
            try await host.install(program(counter), digest: "d")
        }
    }

    @Test func performRunsBuiltInAndScriptActionsAndPersists() async throws {
        let store = try temporaryStore()
        let host = WidgetHost(store: store, kind: "test")
        let document = try await host.install(program(counter, actions: "function increment(ctx) { ctx.state.count += 10; }"),
                                              digest: "d")
        let added = try await host.perform(request(document, "Add"))
        #expect(added.state["count"] == 1)
        try await host.perform(request(document, "Run"))
        #expect(try store.document(id: document.id)?.state["count"] == 11)

        WidgetHost.register { host }
        try await WidgetHost.current().perform(request(document, "Add"))
        #expect(try store.document(id: document.id)?.state["count"] == 12)
    }

    @Test func performKeepsEachWidgetCopySeparate() async throws {
        let store = try temporaryStore(perWidgetState: true)
        let host = WidgetHost(store: store, kind: "test")
        let document = try await host.install(program(counter, actions: "function increment(ctx) {}"), digest: "d")
        let first = try #require(try store.document(id: WidgetStore.address(document: document.id, instance: "a")))
        let second = try #require(try store.document(id: WidgetStore.address(document: document.id, instance: "b")))

        let added = try await host.perform(request(first, "Add"))
        #expect(added.id == first.id && added.state["count"] == 1)
        try await host.perform(request(added, "Add"))
        #expect(try store.document(id: first.id)?.state["count"] == 2)
        #expect(try store.document(id: second.id)?.state["count"] == 0)
        #expect(try store.document(id: document.id)?.state["count"] == 0)
    }

    @Test func aNewCopyRefreshesAtOnce() async throws {
        let store = try temporaryStore(perWidgetState: true)
        let host = WidgetHost(store: store, kind: "test")
        let refreshing = program("$count = 0\nroot = Widget([Text(\"\" + $count)])",
                                 actions: "function load(ctx) { ctx.state.count += 1; }", refresh: "load")
        let document = try await host.install(refreshing, digest: "d")
        let copy = WidgetStore.address(document: document.id, instance: "a")
        let refreshed = try await host.refresh(documentID: copy)
        #expect(refreshed?.id == copy && refreshed?.state["count"] == 1)
        #expect(try await host.refresh(documentID: copy) == nil)
        #expect(try await host.refresh(documentID: document.id) == nil)
    }

    @Test func staleRevisionIsAConflict() async throws {
        let host = WidgetHost(store: try temporaryStore(), kind: "test")
        let document = try await host.install(program(counter, actions: "function increment(ctx) {}"), digest: "d")
        let stale = try request(document, "Add", revision: 2)
        await #expect(throws: WidgetError.conflict) { try await host.perform(stale) }
    }

    @Test(.timeLimit(.minutes(1))) func scriptActionDoesNotOverwriteStateSavedWhileItAwaited() async throws {
        let store = try temporaryStore()
        let (entered, enter) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let gate: ScriptCapability = { _ in
            enter.yield()
            for await _ in released { break }
            return nil
        }
        let host = WidgetHost(store: store, kind: "test", capabilities: ["gate": gate])
        let document = try await host.install(program(
            "$count = 0\nrun = Button(\"Run\", @Execute(\"wait\"))\nroot = Widget([Text(\"\" + $count), run])",
            actions: "async function wait(ctx) { await gate(); ctx.state.count += 1; }",
            permissions: ["gate"]
        ), digest: "d")

        let press = try request(document, "Run")
        let action = Task { try await host.perform(press) }
        for await _ in entered { break }
        try store.save(["count": 5], for: document)
        release.yield()

        await #expect(throws: WidgetError.conflict) { try await action.value }
        #expect(try store.document(id: document.id)?.state["count"] == 5)
    }

    @Test func concurrentBuiltInTapsBothCount() async throws {
        let store = try temporaryStore()
        let host = WidgetHost(store: store, kind: "test")
        let document = try await host.install(program(counter, actions: "function increment(ctx) {}"), digest: "d")
        let press = try request(document, "Add")
        async let first = host.perform(press)
        async let second = host.perform(press)
        _ = try await (first, second)
        #expect(try store.document(id: document.id)?.state["count"] == 2)
    }

    @Test func twoQuickTapsFromOneFrameUseCurrentStateAndTheEntryTime() async throws {
        let host = WidgetHost(store: try temporaryStore(), kind: "test")
        let document = try await host.install(program("""
            $now = null
            $count = 0
            root = Widget([Button("Add", @Set($count, $count + ($now == 1750000000000 ? 1 : 0)))])
            """), digest: "d")
        let press = try request(document, "Add")
        let first = try await host.perform(press)
        let second = try await host.perform(press)
        #expect(first.state == ["count": 1])
        #expect(second.state == ["count": 2])
    }

    @Test func scriptSeesOnlyPermittedCapabilitiesAndFetch() async throws {
        let store = try temporaryStore()
        let secret: ScriptCapability = { _ in "secret" }
        let host = WidgetHost(store: store, kind: "test", capabilities: ["secret": secret])
        let document = try await host.install(program(counter, actions: """
            function increment(ctx) {
              const hidden = typeof secret === "undefined" && typeof __fetch === "undefined";
              return { count: hidden && typeof fetch === "function" ? 1 : 2 };
            }
            """), digest: "d")
        let result = try await host.perform(request(document, "Run"))
        #expect(result.state["count"] == 1)
    }

    @Test func refreshHonoursMinimumInterval() async throws {
        let store = try temporaryStore()
        let host = WidgetHost(store: store, kind: "test")
        let refreshing = program("$count = 0\nroot = Widget([Text(\"\" + $count)])",
                                 actions: "function load(ctx) { ctx.state.count += 1; }", refresh: "load")
        let document = try await host.install(refreshing, digest: "d")
        #expect(try await host.refresh(documentID: document.id) == nil)
        let refreshed = try await host.refresh(documentID: document.id, minimumInterval: .zero)
        #expect(refreshed?.state["count"] == 1)
        let later = try await host.refresh(documentID: document.id, now: Date.now + 600)
        #expect(later?.state["count"] == 2)

        let plain = try await host.install(
            WidgetProgram(programKey: "plain", revision: 1, title: "Plain",
                          files: .init(layout: "$count = 0\nroot = Widget([Text(\"\" + $count)])")),
            digest: "d")
        #expect(try await host.refresh(documentID: plain.id, minimumInterval: .zero) == nil)
    }

    @Test(arguments: [
        ["url": "http://allowed.example/data", "method": "GET"],
        ["url": "https://other.example/data", "method": "GET"],
        ["url": "https://allowed.example:8443/data", "method": "GET"],
        ["url": "https://user:password@allowed.example/data", "method": "GET"],
        ["url": "https://allowed.example/data", "method": "POST"],
        ["url": "https://allowed.example/data", "method": "GET", "body": "x"],
        ["url": "https://allowed.example/data", "method": "GET", "headers": ["Host": "other.example"]]
    ] as [JSONValue])
    func networkDeniesRequestsOutsideThePolicy(input: JSONValue) async {
        let fetch = ProgramNetwork.capability(allowing: ["allowed.example"])
        await #expect(throws: WidgetError.denied("request not permitted")) { try await fetch(input) }
    }
}

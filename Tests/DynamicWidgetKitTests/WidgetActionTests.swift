import Foundation
import SwiftUI
import XCTest
@testable import DynamicWidgetKit

final class WidgetActionTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    func testHostPerformRunsBuiltInAndExecuteActions() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try WidgetStore(url: directory.appendingPathComponent("Widgets-v2.sqlite"), account: "local")
        let program = testProgram("""
            $count = 0
            add = Button("Add", @Set($count, $count + 1))
            run = Button("Run", @Execute("increment"))
            root = Widget([add, run])
            """, actions: "function increment(ctx) { ctx.state.count += 10; }")
        let runtime = try WidgetRuntime(program: program)
        let document = try store.install(program: program, digest: "test", defaults: runtime.defaults)
        let host = WidgetHost(store: store, displayKind: "WidgetDisplay")
        let previousResolver = WidgetHost.resolve
        WidgetHost.register { host }
        defer { WidgetHost.resolve = previousResolver }

        try await WidgetHost.perform(WidgetActionRequest(
            documentKey: document.id, revision: 1, actionKey: "add", family: "small"
        ))
        XCTAssertEqual(try store.document(id: document.id)?.state["count"], .number(1))

        try await WidgetHost.perform(WidgetActionRequest(
            documentKey: document.id, revision: 1, actionKey: "run", family: "small"
        ))
        XCTAssertEqual(try store.document(id: document.id)?.state["count"], .number(11))
    }

    @MainActor
    func testButtonRendersWithoutAnActionHandler() throws {
        let program = testProgram("""
            $count = 0
            add = Button("Add", @Set($count, $count + 1), "primary", "plus")
            root = Widget([add])
            """)
        let document = WidgetDocument(
            id: "preview", title: program.title, program: program,
            state: program.initialState, stateVersion: 0, updatedAt: .now
        )
        let view = DynamicWidgetView(
            widget: DynamicWidget(document: document),
            date: .now,
            family: .systemSmall
        )
        .widgetActionHandler(nil)
        .frame(width: 158, height: 158)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1

        XCTAssertNotNil(renderer.cgImage)
    }
}

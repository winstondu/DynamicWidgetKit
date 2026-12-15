import XCTest
import DynamicWidgetKit
@testable import WidgetDemo

final class DemoTests: XCTestCase {
    func testSharedContainer() throws {
        XCTAssertNoThrow(try Demo.store().documents())
    }

    @MainActor
    func testIntentReplayInAppGroup() async throws {
        let group = try XCTUnwrap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Demo.group))
        let db = group.appending(path: UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        func connection() throws -> WidgetStore { try WidgetStore(url: db, account: "tests") }
        WidgetHost.register { WidgetHost(store: try connection(), displayKind: Demo.display) }
        defer { WidgetHost.register(Demo.host) }
        func install(_ key: String) throws -> WidgetDocument {
            let file = try XCTUnwrap(Bundle(for: DemoTests.self).url(forResource: key, withExtension: "json"))
            let program = try JSONDecoder().decode(WidgetProgram.self, from: Data(contentsOf: file))
            let runtime = try WidgetRuntime(program: program)
            return try connection().install(program: program, digest: "fixture", defaults: runtime.defaults)
        }
        let count = try install("counter")
        let travel = try install("travel")
        let button = ExecuteWidgetAction(documentKey: count.id, revision: 1, actionKey: "inc.action")
        _ = try await button.perform()
        XCTAssertEqual(try connection().document(id: count.id)?.state["count"], .integer(42))
        _ = try await button.perform()
        XCTAssertEqual(try connection().document(id: count.id)?.state["count"], .integer(43))
        XCTAssertEqual(try connection().document(id: travel.id), travel)
        _ = try await ExecuteWidgetAction(documentKey: travel.id, revision: 1, actionKey: "papers.action").perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state["passport"], .boolean(true))
        _ = try await ExecuteWidgetAction(documentKey: travel.id, revision: 1, actionKey: "clear.action").perform()
        XCTAssertEqual(try connection().document(id: travel.id)?.state, travel.state)
    }
}

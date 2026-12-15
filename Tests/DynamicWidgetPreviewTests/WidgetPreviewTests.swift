import DynamicWidgetKit
@testable import OpenUI
import XCTest
@testable import DynamicWidgetPreview

@MainActor
final class WidgetPreviewTests: XCTestCase {
    private func program(_ name: String) throws -> WidgetProgram {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Programs/\(name).json")
        return try JSONDecoder().decode(WidgetProgram.self, from: Data(contentsOf: file))
    }

    // Use the pinned renderer's session in tests to press the real typed plans without a window.
    private func load(_ source: String, draft: PreviewDraft? = nil) -> OpenUISession {
        let session = OpenUISession(
            library: PreviewLibrary.library,
            initialState: draft?.state,
            onStateUpdate: { draft?.state = $0 }
        )
        session.update(source: source, isStreaming: false)
        XCTAssertEqual(session.errors, [])
        return session
    }

    private func children(_ session: OpenUISession) throws -> [OpenUIChild] {
        let context = OpenUIComponentContext(node: try XCTUnwrap(session.root), session: session, collector: nil)
        let stack = try XCTUnwrap(PreviewStack.openUIMake(context))
        let children = stack.children.compactMap { entry -> OpenUIChild? in
            guard case .child(let child) = entry else { return nil }
            return child
        }
        XCTAssertEqual(children.count, stack.children.count)
        return children
    }

    func testFixtureDefaultsRoundTripThroughOpenUIJSON() throws {
        for name in ["counter", "travel", "subway"] {
            let fixture = try program(name)
            let session = load(fixture.source)
            XCTAssertFalse(try children(session).isEmpty)
            let values = try session.state.widgetState(schema: fixture.stateSchema)
            XCTAssertEqual(Set(values.keys), Set(fixture.stateSchema.keys))
            let draft = try PreviewDraft(program: fixture, state: values)
            let restored = load(fixture.source, draft: draft)
            XCTAssertEqual(try restored.state.widgetState(schema: fixture.stateSchema), values)
            XCTAssertFalse(draft.canSave)
        }
    }

    func testTypedStateAndInvalidValues() throws {
        let schema = ["i": "integer", "b": "boolean", "s": "string", "n": "null"]
        let values: WidgetState = ["i": .integer(1), "b": .boolean(true), "s": .string("1"), "n": .null]
        let restored = try OpenUIState(widgetState: values)
        XCTAssertEqual(Set(restored.keys), ["$i", "$b", "$s", "$n"])
        XCTAssertEqual(try restored.widgetState(schema: schema), values)
        for json in [#"{"$i":true}"#, #"{"$i":1.5}"#, #"{"i":1}"#, #"{"$i":1,"$x":1}"#] {
            let invalid = try OpenUIState(json: json)
            XCTAssertThrowsError(try invalid.widgetState(schema: ["i": "integer"]))
        }
    }

    func testMissingValuesHydrateFromDeclarations() throws {
        let fixture = try program("travel")
        let draft = try PreviewDraft(program: fixture, state: ["wallet": .boolean(true)])
        let hydrated = try draft.state.widgetState(schema: fixture.stateSchema)
        XCTAssertEqual(hydrated, ["passport": .boolean(false), "charger": .boolean(false), "wallet": .boolean(true)])
        XCTAssertFalse(draft.canSave)
        XCTAssertThrowsError(try PreviewDraft(program: fixture, state: ["bad": .boolean(true)]))
        XCTAssertThrowsError(try PreviewDraft(program: fixture, state: ["passport": .integer(1)]))
    }

    func testMetricSupportsSafeIntegerRange() throws {
        let fixture = try program("counter")
        let limit = 9_007_199_254_740_991
        for value in [-limit, limit] {
            let draft = try PreviewDraft(program: fixture, state: ["count": .integer(value)])
            let session = load(fixture.source, draft: draft)
            let metric = try XCTUnwrap(children(session).first?.component(PreviewMetric.self))
            XCTAssertEqual(metric.value, Double(value))
        }
        XCTAssertThrowsError(try PreviewDraft(program: fixture, state: ["count": .integer(limit + 1)]))
    }

    func testIsolatedCounterSaveRetryAndResetFromPersistedValue() throws {
        let fixture = try program("counter")
        var persisted: WidgetState = ["count": .integer(41)]
        let draft = try PreviewDraft(program: fixture, state: persisted)
        let session = load(fixture.source, draft: draft)
        let buttons = try children(session).compactMap { $0.component(PreviewButton.self) }
        let increment = try XCTUnwrap(buttons.first { $0.label == "Add one" })
        XCTAssertNil(increment.enabled)
        increment.action()
        XCTAssertEqual(draft.state["$count"]?.numberValue, 42)
        XCTAssertEqual(persisted["count"], .integer(41))
        increment.action()
        draft.save { _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertNotNil(draft.errorMessage)
        XCTAssertTrue(draft.canSave)
        draft.save { persisted = $0 }
        XCTAssertNil(draft.errorMessage)
        XCTAssertFalse(draft.canSave)
        XCTAssertEqual(persisted["count"], .integer(43))

        let reopened = try PreviewDraft(program: fixture, state: persisted)
        let next = load(fixture.source, draft: reopened)
        let metric = try XCTUnwrap(children(next).compactMap { $0.component(PreviewMetric.self) }.first)
        XCTAssertEqual(metric.value, 43)
        let reset = try XCTUnwrap(children(next).compactMap { $0.component(PreviewButton.self) }
            .first { $0.label == "Reset" })
        reset.action()
        XCTAssertEqual(reopened.state["$count"]?.numberValue, 41)
        XCTAssertEqual(draft.state["$count"]?.numberValue, 43)
    }

    func testTravelTogglesAndClear() throws {
        let fixture = try program("travel")
        let session = load(fixture.source)
        let defaults = session.state
        let buttons = try children(session).compactMap { $0.component(PreviewButton.self) }
        XCTAssertEqual(buttons.count, 4)
        for button in buttons.dropLast() { button.action() }
        let values = try session.state.widgetState(schema: fixture.stateSchema)
        XCTAssertEqual(values, ["passport": .boolean(true), "charger": .boolean(true), "wallet": .boolean(true)])
        try XCTUnwrap(buttons.last).action()
        XCTAssertEqual(session.state, defaults)
    }

    func testConditionalAndOrderedActionWithEnabledFlag() throws {
        let session = load("""
        $value = 0
        yes = Text("Complete")
        no = Progress(0.5)
        status = If($value == 2, yes, no)
        advance = Button("Advance", Action([@Set($value, 1), @Set($value, $value + 1)]), $value == 0)
        root = Stack([status, advance])
        """)
        let initial = try children(session)
        let condition = try XCTUnwrap(initial.first?.component(PreviewIf.self))
        XCTAssertFalse(condition.condition)
        XCTAssertEqual(condition.elseContent.component(PreviewProgress.self)?.value, 0.5)
        let button = try XCTUnwrap(initial.last?.component(PreviewButton.self))
        XCTAssertEqual(button.enabled, true)
        button.action()
        let updated = try children(session)
        let final = try XCTUnwrap(updated.first?.component(PreviewIf.self))
        XCTAssertTrue(final.condition)
        XCTAssertEqual(final.thenContent.component(PreviewText.self)?.text, "Complete")
        XCTAssertEqual(updated.last?.component(PreviewButton.self)?.enabled, false)
    }

    func testStationRefreshAndSave() async throws {
        let fixture = try program("subway")
        let draft = try PreviewDraft(program: fixture, state: ["station": .string("")])
        let session = load("""
        $station = ""
        stationName = Subway($station)
        locate = Refresh("Refresh")
        root = Stack([stationName, locate])
        """, draft: draft)
        XCTAssertTrue(draft.allowsRefresh)
        XCTAssertEqual(try children(session).last?.component(PreviewRefresh.self)?.label, "Refresh")
        let value = #"{"x":""# + String(repeating: "é", count: 2044) + #""}"#
        XCTAssertEqual(value.utf8.count, 4096)
        await draft.refresh { value + "!" }
        XCTAssertNotNil(draft.errorMessage)
        XCTAssertFalse(draft.canSave)
        await draft.refresh { value }
        XCTAssertNil(draft.errorMessage)
        session.restoreState(draft.state)
        XCTAssertEqual(try children(session).first?.component(PreviewSubway.self)?.station, value)
        var saved: WidgetState?
        draft.save { saved = $0 }
        XCTAssertEqual(saved, ["station": .string(value)])
        await draft.refresh { throw CocoaError(.fileReadNoPermission) }
        XCTAssertNotNil(draft.errorMessage)
        XCTAssertEqual(draft.state["$station"]?.stringValue, value)
    }

    func testCounterCannotRequestLocation() async throws {
        let draft = try PreviewDraft(program: program("counter"), state: ["count": .integer(41)])
        await draft.refresh {
            XCTFail("Unexpected location request")
            return ""
        }
        XCTAssertEqual(draft.state["$count"]?.numberValue, 41)
    }
}

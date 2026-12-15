import XCTest
@testable import DynamicWidgetKit

final class WidgetRuntimeTests: XCTestCase {
    private func fixture(_ name: String) throws -> WidgetRuntime {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("Programs/\(name).json"))
        return try WidgetRuntime(program: JSONDecoder().decode(WidgetProgram.self, from: data))
    }

    private func runtime(
        _ source: String, _ schema: [String: String] = [:], permissions: [String] = [],
        language: String = "1.3", library: Int = 1
    ) throws -> WidgetRuntime {
        try WidgetRuntime(program: WidgetProgram(
            programKey: "test", revision: 1, title: "Test", summary: "", permissions: permissions,
            families: ["small"], libraryVersion: library, languageVersion: language,
            stateSchema: schema, source: source
        ))
    }

    func testCounterReconstructsActionsAgainstLatestState() throws {
        let counter = try fixture("counter")
        XCTAssertEqual(counter.defaults, ["count": .integer(41)])
        XCTAssertFalse(try counter.requiresLocation(actionKey: "inc.action", state: [:]))
        let first = try counter.apply(actionKey: "inc.action", state: [:])
        XCTAssertEqual(try counter.render(state: first), .stack([
            .metric("Count", "42"),
            .button(label: "Add one", key: "inc.action", enabled: true),
            .button(label: "Reset", key: "reset.action", enabled: true)
        ]))
        let second = try fixture("counter").apply(actionKey: "inc.action", state: first)
        XCTAssertEqual(second["count"], .integer(43))
        XCTAssertEqual(try counter.apply(actionKey: "reset.action", state: second), counter.defaults)
        XCTAssertThrowsError(try counter.apply(actionKey: "inc", state: first))
    }

    func testTravelTogglesConditionalLabelsAndClears() throws {
        let travel = try fixture("travel")
        let toggled = try travel.apply(actionKey: "papers.action", state: ["wallet": .boolean(true)])
        guard case .stack(let nodes) = try travel.render(state: toggled) else { return XCTFail() }
        XCTAssertTrue(nodes.contains(.button(label: "✓ Passport", key: "papers.action", enabled: true)))
        XCTAssertTrue(nodes.contains(.button(label: "○ Charger", key: "power.action", enabled: true)))
        XCTAssertEqual(try travel.apply(actionKey: "clear.action", state: toggled), travel.defaults)
    }

    func testSubwayAcceptsEmptyDefaultAndBoundedPayload() throws {
        let subway = try fixture("subway")
        XCTAssertTrue(try subway.requiresLocation(actionKey: "locate.action", state: [:]))
        XCTAssertThrowsError(try subway.apply(actionKey: "locate.action", state: [:]))
        let program = try runtime("""
            $station = ""
            stationName = Subway($station)
            locate = Refresh("Refresh")
            root = Stack([stationName, locate])
            """, ["station": "string"], permissions: ["location"])
        let refresh = WidgetNode.button(label: "Refresh", key: "locate.action", enabled: true)
        XCTAssertEqual(try program.render(state: [:]), .stack([.subway(""), refresh]))
        let payload = #"{"name":""# + String(repeating: "é", count: 2042) + #"x"}"#
        XCTAssertEqual(payload.utf8.count, 4096)
        let state = try program.apply(actionKey: "locate.action", state: [:], station: payload)
        XCTAssertEqual(try program.render(state: state), .stack([.subway(payload), refresh]))
        XCTAssertThrowsError(try program.apply(actionKey: "locate.action", state: [:], station: payload + "x"))
        XCTAssertThrowsError(try program.render(state: ["station": .string(payload + "x")]))
    }

    func testRefreshRequiresExactPermissionsAndStringSchema() throws {
        let source = "$station = \"\"\nroot = Refresh(\"Locate\")"
        XCTAssertThrowsError(try runtime(source, ["station": "string"]))
        XCTAssertThrowsError(try runtime(source, ["station": "string"], permissions: ["location", "other"]))
        XCTAssertThrowsError(try runtime("root = Refresh(\"Locate\")", permissions: ["location"]))
        XCTAssertThrowsError(try runtime("$station = 1\nroot = Refresh(\"Locate\")",
                                         ["station": "integer"], permissions: ["location"]))
        XCTAssertThrowsError(try runtime("root = Text(\"Hello\")", permissions: ["location"]))
    }

    func testVisibilityAndEnabledAreRecheckedBeforeReplay() throws {
        let runtime = try runtime("""
            $show = true
            $ready = false
            complete = Button("Done", @Set($show, false), $ready)
            root = If($show, complete, Progress(0.75))
            """, ["show": "boolean", "ready": "boolean"])
        let key = "complete.action"
        XCTAssertEqual(try runtime.render(state: [:]), .button(label: "Done", key: key, enabled: false))
        XCTAssertThrowsError(try runtime.apply(actionKey: key, state: [:]))
        let done = try runtime.apply(actionKey: key, state: ["ready": .boolean(true)])
        XCTAssertEqual(try runtime.render(state: done), .progress(0.75))
        XCTAssertThrowsError(try runtime.apply(actionKey: key, state: done))
        XCTAssertThrowsError(try runtime.requiresLocation(actionKey: key, state: done))
    }

    func testStepsReadEarlierWritesAndFailAtomically() throws {
        let runtime = try runtime("""
            $a = 1
            $b = 2
            root = Button("Go", Action([
                @Reset($a), @Set($a, $a + 1), @Set($b, $a + $b)
            ]))
            """, ["a": "integer", "b": "integer"])
        XCTAssertEqual(try runtime.apply(actionKey: "root.action", state: ["a": .integer(4)]),
                       ["a": .integer(2), "b": .integer(4)])
        let original: WidgetState = ["a": .integer(7), "b": .integer(9_007_199_254_740_991)]
        XCTAssertThrowsError(try runtime.apply(actionKey: "root.action", state: original))
        XCTAssertEqual(original["a"], .integer(7))
        XCTAssertEqual(runtime.defaults["a"], .integer(1))
    }

    func testValidatesSavedStateAndResultingRender() throws {
        let runtime = try runtime("""
            $x = 1
            $missing = null
            add = Button("Add", @Set($x, $x + 1))
            root = Stack([Progress($x), add])
            """, ["x": "integer", "missing": "null"])
        XCTAssertEqual(runtime.defaults["missing"], .null)
        XCTAssertThrowsError(try runtime.render(state: ["x": .boolean(true)]))
        XCTAssertThrowsError(try runtime.render(state: ["x": .integer(Int.max)]))
        XCTAssertThrowsError(try runtime.render(state: ["unknown": .string("")]))
        XCTAssertThrowsError(try runtime.apply(actionKey: "add.action", state: [:]))
    }

    func testRejectsMalformedOrUnsupportedProgramsEvenInHiddenBranches() {
        let cases = [
            "root = Text(\"ok\"", "root = Text(\"ok\") junk", "bad\nroot = Text(\"ok\")",
            "root = Text(\"ok\")\nroot = Text(\"other\")", "root = Stack([missing])",
            "root = If(false, Query(\"foo\"), Text(\"ok\"))", "root = Text(true)",
            "root = Progress(1.1)", "root = Progress(1e999)", "root = Metric(\"test\", 2.5)",
            "root = Link(\"url\")", "root = Stack([Button(\"Go\", @Reset($x))])",
            "root = Button(\"Go\", @Run(\"tool\"))", "root = Button(\"Go\", Action([]))",
            "root = Button(\"Go\", @Set($x, false))", "root = Button(\"Go\", @Reset($missing))",
            "root = Button(\"Go\", @Reset($x), 1)", "root = Text(true ? \"ok\" : 2)",
            "root = Button(\" \", @Reset($x))", "root = If(true, Text(\"ok\"), Text(1))"
        ]
        for source in cases {
            XCTAssertThrowsError(try runtime("$x = 0\n" + source, ["x": "integer"]), source)
        }
        XCTAssertThrowsError(try runtime("root = Text(\"ok\")", language: "2.0"))
        XCTAssertThrowsError(try runtime("root = Text(\"ok\")", library: 2))
        XCTAssertThrowsError(try runtime("$x = true\nroot = Text(\"ok\")", ["x": "integer"]))
        XCTAssertThrowsError(try runtime("root = Text(\"ok\")", ["x": "integer"]))
    }

    func testExpandedExpressionBudgetCountsRepeatedReferences() throws {
        let terms = Array(repeating: "1", count: 24).joined(separator: " + ")
        let metric = "score = Metric(\"Score\", \(terms))"
        let references = Array(repeating: "score", count: 42).joined(separator: ", ")
        XCTAssertNoThrow(try runtime(metric + "\nroot = Stack([score, score])"))
        XCTAssertThrowsError(try runtime(metric + "\nroot = Stack([\(references)])")) { error in
            XCTAssertEqual(error as? RuntimeError, .limit)
        }
    }

    func testBudgetsBoundSyntaxExpansionActionsAndState() throws {
        XCTAssertThrowsError(try runtime(String(repeating: " ", count: 32_768) + "root = Text(\"ok\")"))
        XCTAssertThrowsError(try runtime("root = If(" + String(repeating: "!", count: 1000)
                                         + "true, Text(\"a\"), Text(\"b\"))"))
        XCTAssertThrowsError(try runtime("root = Stack([root])"))
        let tree = (1...8).map { "n\($0) = Stack([n\($0 - 1), n\($0 - 1)])" }.joined(separator: "\n")
        XCTAssertThrowsError(try runtime("n0 = Text(\"a\")\n" + tree + "\nroot = Stack([n8])"))
        let steps = Array(repeating: "@Reset($x)", count: 17).joined(separator: ",")
        XCTAssertThrowsError(try runtime("$x = 0\nroot = Button(\"Reset\", Action([\(steps)]))",
                                         ["x": "integer"]))
        let schema = ["a": "string", "b": "string", "c": "string", "d": "string"]
        let defaults = schema.keys.map { "$\($0) = \"\"" }.joined(separator: "\n")
        let widget = try runtime(defaults + "\nroot = Text($a)", schema)
        XCTAssertThrowsError(try widget.render(state: schema.mapValues { _ in .string(String(repeating: "a", count: 4096)) }))
    }
}

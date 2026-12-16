import Foundation
import OpenUILang
import Testing
@testable import DynamicWidgetCore

@Suite struct RuntimeTests {
    @Test func familyAndNowAreInjected() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $family = null
            $now = null
            $stamp = 0
            root = Widget([Text($family), Time($now), Button("Save", @Set($stamp, $now))])
            """))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let raw = runtime.openUIState([:], family: .large, now: now)
        #expect(raw == ["$family": "large", "$now": 1_700_000_000_000, "$stamp": 0])
        let children = try runtime.evaluate(state: [:], family: .large, now: now).addressedElements()
        #expect(children[1].element.props["text"] == .string("large"))
        #expect(children[2].element.props["at"] == .number(1_700_000_000_000))
        let result = try await runtime.apply(runtime.press(), now: now)
        #expect(result.state == ["stamp": 1_700_000_000_000])

        var store = Store()
        let initial = PropObject([("$family", PropValue.string("small")), ("$now", .number(1500))])
        store.initialize(defaults: PropObject([("$family", .null), ("$now", .null)]), persisted: initial)
        #expect(store.snapshot == initial)
    }

    @Test func familiesOutsideTheManifestAreRejected() throws {
        let runtime = try testRuntime(program: testProgram(layout: "root = Widget([])", families: [.small]))
        #expect(throws: WidgetError.unsupportedProgram("family medium")) {
            try runtime.check(state: [:], family: .medium)
        }
        #expect(invalidLayoutReason {
            try testRuntime(program: testProgram(layout: """
                root = Widget($family == "large" ? [Button("Missing action")] : [])
                """))
        } != nil)
    }

    @Test func timeOutsideTheDateRangeIsInvalid() throws {
        let runtime = try testRuntime(program: testProgram(layout: "$at = 0\nroot = Widget([Time($at)])"))
        let limit = Date.distantFuture.timeIntervalSince1970 * 1000
        for at in [1e300, -1e300, limit + 1000] {
            #expect(invalidLayoutReason { try runtime.check(state: ["at": .number(at)], family: .small) } == "Time: invalid at")
        }
        try runtime.check(state: ["at": .number(limit)], family: .small)
        try runtime.check(state: ["at": 1500], family: .small)
        #expect(invalidLayoutReason {
            try testRuntime(program: testProgram(layout: "$at = 1e300\nroot = Widget([Time($at)])"))
        } == "Time: invalid at")
    }

    @Test func invalidLayoutsAreRejected() {
        for layout in [
            "root = Col([])", "root = Widget([Text(", "root = Widget([missing])",
            "unused = Text(\"hello\")\nroot = Widget([])",
            "root = Widget([Text(@Format(1))])",
            "q = Query(\"tool\", {})\nroot = Widget([Text(q)])",
            "m = Mutation(\"tool\", {})\nroot = Widget([Text(m)])",
            "root = Widget([Button(\"Missing\")])", "root = Widget([IconButton(\"plus\")])",
            "root = Widget([Pressable([])])", "root = Widget([Checkbox(true, \"Unbound\")])",
            "root = Widget([Checkbox($missing, \"Unknown\")])",
            "root = Widget([RadioGroup($family, [\"small\"])])",
            "root = Widget([SegmentedControl($now, [\"early\"])])"
        ] {
            #expect(invalidLayoutReason { try testRuntime(program: testProgram(layout: layout)) } != nil, "\(layout)")
        }
    }

    @Test func textCannotContainInlineLinks() throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $message = "no link"
            root = Widget([Text($message)])
            """))
        for link in ["[x](https://example.com)", "[x](mailto:user@example.com)", "[x]( widget+app:here)"] {
            #expect(invalidLayoutReason { try runtime.check(state: ["message": .string(link)], family: .small) } != nil)
        }
        try runtime.check(state: ["message": "[plain](text)"], family: .small)
        for name in ["Caption", "Label"] {
            let layout = "root = Widget([\(name)(\"[x](https://example.com)\")])"
            #expect(invalidLayoutReason { try testRuntime(program: testProgram(layout: layout)) } != nil)
        }
    }

    // MARK: State

    @Test func reservedVariablesCannotBeDeclaredOrWritten() {
        #expect(throws: WidgetError.invalidState) {
            try testRuntime(program: testProgram(layout: "$family = \"small\"\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.invalidState) {
            try testRuntime(program: testProgram(layout: "$now = 1\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.unknownAction) {
            try testRuntime(program: testProgram(layout: "root = Widget([Button(\"Go\", @Set($family, \"large\"))])"))
        }
    }

    @Test func defaultsAreTheLayoutDeclarations() throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text(@Upper($name))])
            """))
        #expect(runtime.defaults == ["name": "a", "count": 0])
        let bundle = Data("""
            {"programKey": "test", "revision": 1, "title": "Test", "summary": "", "permissions": [],
             "network": [], "families": ["small"], "kitVersion": \(WidgetProgram.kitVersion),
             "files": {"layout.openui": "root = Widget([])", "actions.js": ""}}
            """.utf8)
        let program = try JSONDecoder().decode(WidgetProgram.self, from: bundle)
        #expect(program.files == WidgetProgram.Files(layout: "root = Widget([])"))
        #expect(try testRuntime(program: program).defaults.isEmpty)
    }

    @Test func adoptingStateMergesAndValidates() throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text(@Upper($name))])
            """))
        #expect(try runtime.state(adopting: ["count": 3]) == ["name": "a", "count": 3])
        #expect(throws: WidgetError.invalidState) { try runtime.state(adopting: ["other": 1]) }
        #expect(throws: WidgetError.invalidState) {
            try runtime.state(adopting: ["name": .string(String(repeating: "x", count: WidgetProgram.Limit.state))])
        }
        #expect(invalidLayoutReason { try runtime.state(adopting: ["name": 5]) } != nil)
        #expect(throws: WidgetError.invalidState) { try runtime.evaluate(state: ["other": 1], family: .small) }
    }

    @Test func evaluationUnwrapsOnlyTopLevelFields() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $pick = {value: 1, label: "a"}
            $rows = [{value: 3}]
            $nested = {value: {value: 4}}
            $count = 0
            root = Widget([Time($pick), Time($rows[0].value), Time($nested.value), Button("Go", @Set($count, $pick + 1))])
            """))
        let children = try runtime.evaluate(state: [:], family: .small).addressedElements()
        #expect(children.compactMap { $0.element.props["at"] } == [.number(1), .number(3), .number(4)])
        let result = try await runtime.apply(runtime.press())
        #expect(result.state["count"] == 2)
        #expect(result.state["pick"] == ["value": 1, "label": "a"])
        #expect(runtime.openUIState([:], family: .small)["$pick"] == result.state["pick"])
    }

    // MARK: Actions

    @Test func stateDigestTracksValuesAndIgnoresKeyOrder() {
        let a: WidgetState = ["name": "a", "nested": ["b": 1, "a": 0]]
        let b: WidgetState = ["nested": ["a": 0, "b": 1], "name": "a"]
        #expect(WidgetRuntime.stateDigest(a) == WidgetRuntime.stateDigest(b))
        #expect(WidgetRuntime.stateDigest(a) != WidgetRuntime.stateDigest(["name": "a"]))
    }

    @Test func setAndResetAndRepeatedTapsOnAFixedSlot() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $count = 41
            add = Button("Add", @Set($count, $count + 1))
            reset = IconButton("rotate-ccw", @Reset($count))
            buttons = Row([add, reset])
            root = Widget([Text("" + $count), $family == "small" ? buttons : Col([add])])
            """))
        let request = try runtime.press()
        #expect(!request.address.isPositional)
        let added = try await runtime.apply(request)
        #expect(added.state == ["count": 42])
        #expect(!added.ranScript)
        let repeated = try await runtime.apply(request, state: added.state)
        #expect(repeated.state == ["count": 43])
        let reset = try await runtime.apply(runtime.press(1), state: repeated.state)
        #expect(reset.state == ["count": 41])
        #expect(runtime.scriptFunctions.isEmpty)
    }

    @Test func stepsAndScriptsRunInOrder() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $count = 0
            $doubled = 0
            $flag = true
            run = Pressable([Text("Run")], Action([@Set($count, $count + 1), @Set($doubled, $count * 2),
                                    @Reset($flag), @Execute("add", {amount: 2}), @Execute("save")]))
            root = Widget([run])
            """))
        #expect(runtime.scriptFunctions == ["add", "save"])
        var calls: [ScriptCall] = []
        let result = try await runtime.perform(runtime.press(), state: ["flag": false], family: .medium, frameDigest: "") { call, state in
            calls.append(call)
            if call.function == "add" {
                #expect(state == ["count": 1, "doubled": 2, "flag": true])
                return ["count": 10]
            }
            #expect(state == ["count": 10, "doubled": 0, "flag": true])
            return state
        }
        #expect(calls == [ScriptCall(function: "add", arguments: ["amount": 2]), ScriptCall(function: "save")])
        #expect(result.ranScript)
        #expect(result.state == ["count": 10, "doubled": 0, "flag": true])
    }

    @Test func invalidScriptResultsAreRejected() async throws {
        let runtime = try testRuntime(program: testProgram(layout: "$count = 0\nroot = Widget([Button(\"Run\", @Execute(\"add\"))])"))
        let oversized = JSONValue.string(String(repeating: "x", count: WidgetProgram.Limit.state))
        for next in [["other": true], ["count": oversized]] as [WidgetState] {
            await #expect(throws: WidgetError.invalidState) {
                try await runtime.perform(runtime.press(), state: [:], family: .small, frameDigest: "") { _, _ in next }
            }
        }
    }

    @Test func unknownAndDisabledActionsThrow() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $visible = true
            hide = Button("Hide", @Set($visible, false), null, null, null, null, $visible == false)
            root = Widget([hide])
            """))
        let request = try runtime.press()
        let hidden = try await runtime.apply(request)
        #expect(hidden.state["visible"] == false)
        await #expect(throws: WidgetError.unknownAction) { try await runtime.apply(request, state: hidden.state) }
        let missing = PressRequest(address: .root, kind: request.kind)
        await #expect(throws: WidgetError.unknownAction) { try await runtime.apply(missing) }
    }

    @Test func unsupportedStepsAreRejected() {
        for step in [
            #"@OpenUrl("https://example.org")"#, #"@Execute("not valid")"#,
            #"Action([@Reset($count), @ToAssistant("hi")])"#,
            #"Action([@Execute("go"), @Set($count, 2)])"#, #"@Set($missing, 1)"#, #"@Reset($now)"#
        ] {
            let layout = "$count = 0\nroot = Widget([Button(\"Go\", \(step))])"
            #expect(throws: WidgetError.unknownAction, "\(layout)") { try testRuntime(program: testProgram(layout: layout)) }
        }
    }

    @Test func buttonsInsideEachSetTheirLoopItemAndRejectStalePositions() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $items = [{"name":"a"},{"name":"b"},{"name":"c"}]
            $selected = ""
            rows = @Each($items, "item", Button(item.name, @Set($selected, item.name)))
            root = Widget([Col(rows), Text($selected)])
            """))
        let request = try runtime.press(1)
        #expect(request.address.isPositional)
        let result = try await runtime.apply(request, state: runtime.defaults)
        #expect(result.state["selected"] == "b")
        await #expect(throws: WidgetError.conflict) {
            try await runtime.apply(request, state: ["items": [["name": "x"], ["name": "y"]]])
        }
        await #expect(throws: WidgetError.unknownAction) {
            try await runtime.apply(request, state: ["items": []])
        }
    }

    @Test func writesBindToDeclaredStateAndStaleTogglesCount() async throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $done = false
            $choice = "a"
            root = Widget([Checkbox($done, "Done"), RadioGroup($choice, ["a", "b"]), SegmentedControl($choice, ["a", "b"])])
            """))
        let tree = try runtime.evaluate(state: runtime.defaults, family: .small).addressedElements()
        func request(_ i: Int, _ prop: String, _ value: String, shown: String? = nil) -> PressRequest {
            PressRequest(address: tree[i].address, kind: .write(prop: prop, key: "field", formName: nil, value: value, shown: shown))
        }
        let toggle = request(1, "checked", "true", shown: "false")
        let first = try await runtime.apply(toggle)
        #expect(first.state["done"] == true)
        let second = try await runtime.apply(toggle, state: first.state)
        #expect(second.state["done"] == false)
        for i in [2, 3] {
            let pick = request(i, "value", "\"b\"", shown: "\"a\"")
            let selected = try await runtime.apply(pick)
            #expect(selected.state["choice"] == "b")
            #expect(try await runtime.apply(pick, state: selected.state).state == selected.state)
        }
        for invalid in [request(1, "label", "false"), request(1, "checked", "bad"), request(1, "checked", "true", shown: "bad")] {
            await #expect(throws: WidgetError.unknownAction) { try await runtime.apply(invalid) }
        }
    }

    // MARK: Script functions

    @Test func scriptFunctionsCoverRefreshAndEveryFamily() throws {
        let runtime = try testRuntime(program: testProgram(layout: """
            $n = 0
            small = Button("S", @Execute("tap"))
            large = Button("L", Action([@Execute("load", {page: 1}), @Execute("tap")]))
            root = Widget($family == "large" ? [large] : [small])
            """, refresh: "update", families: [.small, .large]))
        #expect(runtime.scriptFunctions == ["tap", "load", "update"])
    }

    // MARK: Manifest

    @Test func manifestsOutsideTheContractAreRejected() {
        func program(_ change: (inout WidgetProgram) -> Void) -> WidgetProgram {
            var program = testProgram(layout: "root = Widget([])")
            change(&program)
            return program
        }
        let cases: [(String, WidgetProgram)] = [
            ("kit version", program { $0.kitVersion = 2 }),
            ("kit version", program { $0.kitVersion = 3 }),
            ("kit version", program { $0.kitVersion = 4 }),
            ("kit version", program { $0.kitVersion = 5 }),
            ("kit version", program { $0.kitVersion = WidgetProgram.kitVersion + 1 }),
            ("revision", program { $0.revision = 0 }),
            ("program key", program { $0.programKey = "" }),
            ("families", program { $0.families = [] }),
            ("families", program { $0.families = [.small, .small] }),
            ("permissions", program { $0.permissions = ["location", "location"] }),
            ("permissions", program { $0.permissions = ["not valid"] }),
            ("network", program { $0.network = ["Example.com"] }),
            ("network", program { $0.network = ["example..com"] }),
            ("network", program { $0.network = ["-a.com"] }),
            ("network", program { $0.network = ["a.com", "a.com"] }),
            ("network", program { $0.network = ["https://a.com"] }),
            ("refresh", program { $0.refresh = "1update" }),
            ("layout size", program { $0.files.layout += String(repeating: " ", count: WidgetProgram.Limit.layout) }),
            ("actions size", program { $0.files.actions = String(repeating: " ", count: WidgetProgram.Limit.actions + 1) }),
            ("bundle size", program {
                $0.files.actions = String(repeating: " ", count: WidgetProgram.Limit.actions)
                $0.summary = String(repeating: " ", count: WidgetProgram.Limit.bundle - WidgetProgram.Limit.actions)
            })
        ]
        for (reason, program) in cases {
            #expect(throws: WidgetError.unsupportedProgram(reason), "\(reason)") { try testRuntime(program: program) }
        }
        let valid = program {
            $0.permissions = ["location", "calendar"]
            $0.network = ["api.example.com", "a-1.io"]
            $0.refresh = "update"
            $0.families = [.large]
        }
        #expect(throws: Never.self) { try testRuntime(program: valid) }
    }

    @Test func kitVersionRoundTripsUnderItsOwnKey() throws {
        let program = testProgram(layout: "root = Widget([])")
        let encoded = try JSONEncoder().encode(program)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(WidgetProgram.kitVersion == 6)
        #expect(object["kitVersion"] as? Int == WidgetProgram.kitVersion)
        #expect(object["libraryVersion"] == nil)
        #expect(object["languageVersion"] == nil)
        #expect(try JSONDecoder().decode(WidgetProgram.self, from: encoded) == program)
    }

    /// A bundle stored by a build before the kit version still decodes, so its document lists,
    /// and the runtime rejects it.
    @Test func legacyBundleDecodesAndIsRejected() throws {
        let legacy = Data("""
            {"programKey": "old", "revision": 2, "title": "Old", "summary": "", "permissions": [],
             "network": [], "families": ["small"], "libraryVersion": 2, "languageVersion": "1.2",
             "files": {"layout.openui": "root = Widget([])", "actions.js": "", "state.json": {}}}
            """.utf8)
        let program = try JSONDecoder().decode(WidgetProgram.self, from: legacy)
        #expect(program.kitVersion == 2)
        #expect(program.refresh == nil)
        #expect(program.families == [.small])
        #expect(throws: WidgetError.unsupportedProgram("kit version")) { try testRuntime(program: program) }

        let reencoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(program)) as? [String: Any])
        #expect(reencoded["kitVersion"] as? Int == 2)
        #expect(reencoded["libraryVersion"] == nil)
        // The store's revision-conflict check compares decoded programs, so a legacy program must equal its re-encoding.
        #expect(try JSONDecoder().decode(WidgetProgram.self, from: JSONEncoder().encode(program)) == program)

        // Bundles from earlier version-3 builds carry `libraryVersion: 3`: kit version 3, which this build rejects.
        let three = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2", with: "\"libraryVersion\": 3")
            .replacingOccurrences(of: "\"1.2\"", with: "\"1.3\"").utf8)
        let previous = try JSONDecoder().decode(WidgetProgram.self, from: three)
        #expect(previous.kitVersion == 3)
        #expect(throws: WidgetError.unsupportedProgram("kit version")) { try testRuntime(program: previous) }

        let neither = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2,", with: "").utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WidgetProgram.self, from: neither) }
    }
}

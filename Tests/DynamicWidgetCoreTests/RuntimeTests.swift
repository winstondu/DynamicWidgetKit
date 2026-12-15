import Foundation
import Testing
@testable import DynamicWidgetCore

@Suite struct RuntimeTests {
    // MARK: Components

    @Test func everyComponentResolvesToItsNode() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 7
            button = Button(Icon("plus"), @Set($count, $count + 1), {tint: "tint"}, "Add")
            stack = Stack([Text("Hello"), Time(1800, "timer"), Progress(1.5), button, Spacer(4), Divider()],
                          "horizontal", 8, "baseline")
            root = Widget([stack, Spacer()], 2, "center", {background: "#000000"})
            """))
        let root = try runtime.render(state: [:], family: .small)
        var expectedStyle = WidgetStyle()
        expectedStyle.background = .rgba(red: 0, green: 0, blue: 0, alpha: 1)
        guard case .stack(.vertical, 2, .center, let children) = root.kind else { Issue.record("root"); return }
        #expect(root.style == expectedStyle)
        #expect(children.count == 2)
        #expect(children[1].kind == .spacer(minLength: nil))
        guard case .stack(.horizontal, 8, .baseline, let items) = children[0].kind else { Issue.record("stack"); return }
        var tint = WidgetStyle()
        tint.tint = .tint
        #expect(items == [
            WidgetNode(.text("Hello")),
            WidgetNode(.time(Date(timeIntervalSince1970: 1800), .timer)),
            WidgetNode(.progress(1)),
            WidgetNode(.button(actionID: "button", isEnabled: true, label: "Add", content: WidgetNode(.icon("plus"))),
                       style: tint),
            WidgetNode(.spacer(minLength: 4)),
            WidgetNode(.divider)
        ])
        #expect(runtime.defaults == ["count": 7])
    }

    @Test func defaultsAreLeadingVerticalAndRelative() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "root = Widget([Stack([Time(0)])])"))
        let root = try runtime.render(state: [:], family: .medium)
        #expect(root.kind == .stack(.vertical, spacing: nil, alignment: .leading, children: [
            WidgetNode(.stack(.vertical, spacing: nil, alignment: .leading, children: [
                WidgetNode(.time(Date(timeIntervalSince1970: 0), .relative))
            ]))
        ]))
    }

    @Test func nestedEachAndNullChildrenFlattenInOrder() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $items = [{"t":"a"},{"t":"b"}]
            root = Widget([Text("h"), @Each($items, "i", Text(i.t)), $family == "small" ? Text("s") : null,
                           Stack([Text("x"), @Each($items, "i", @Each($items, "j", Text(i.t + j.t)))])])
            """))
        #expect(try runtime.render(state: [:], family: .small).texts == ["h", "a", "b", "s", "x", "aa", "ab", "ba", "bb"])
        #expect(try runtime.render(state: [:], family: .large).texts == ["h", "a", "b", "x", "aa", "ab", "ba", "bb"])
    }

    @Test func stringConcatenationCoercesNumbers() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $passport = true
            $charger = true
            $wallet = false
            packed = ($passport ? 1 : 0) + ($charger ? 1 : 0) + ($wallet ? 1 : 0)
            root = Widget([Text(packed + " of 3 packed")])
            """))
        #expect(try runtime.render(state: [:], family: .small).texts == ["2 of 3 packed"])
    }

    @Test func familyAndNowAreInjected() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            root = Widget($family == "small" ? [Text("Small")] : [Text("Other"), Time($now)])
            """))
        #expect(runtime.defaults.isEmpty)
        #expect(try runtime.render(state: [:], family: .small).texts == ["Small"])
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let large = try runtime.render(state: [:], family: .large, now: now)
        #expect(large.descendants.contains(WidgetNode(.time(now, .relative))))
    }

    @Test func familiesOutsideTheManifestAreRejected() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "root = Widget([])", families: [.small]))
        #expect(throws: WidgetError.unsupportedProgram("family medium")) {
            try runtime.render(state: [:], family: .medium)
        }
    }

    @Test func timeOutsideTheDateRangeIsInvalid() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$at = 0\nroot = Widget([Time($at)])"))
        for at in [1e300, -1e300, Date.distantFuture.timeIntervalSince1970 + 1] {
            #expect(invalidLayoutReason { try runtime.render(state: ["at": .number(at)], family: .small) } == "Time: invalid at")
        }
        #expect(try runtime.render(state: ["at": .number(Date.distantFuture.timeIntervalSince1970)], family: .small)
            .descendants.contains(WidgetNode(.time(.distantFuture, .relative))))
        #expect(invalidLayoutReason {
            try WidgetRuntime(program: testProgram(layout: "$at = 0\nroot = Widget([Time($at)])", state: ["at": 1e300]))
        } == "Time: invalid at")
    }

    @Test func invalidTreesAreRejected() {
        let layouts = [
            "root = Stack([])": "Stack: not a Widget root",
            "root = Widget([Widget([])])": "Widget: unsupported component",
            "root = Widget([\"text\"])": "Widget: invalid children",
            "$v = 0\nroot = Widget([Progress($v, {width: $v + 1, height: \"x\"})])": "Progress: invalid style.height"
        ]
        for (layout, reason) in layouts {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } == reason, "\(layout)")
        }
        #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: "root = Widget([Text(")) } != nil)
        #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: "root = Widget([missing])")) } != nil)
        // OpenUILang's own schema check catches a mistyped prop.
        for layout in ["root = Widget([Progress(0.5, \"big\")])", "$on = 3\nroot = Widget([Button(\"Go\", @Set($on, 2), {}, \"Go\", $on)])"] {
            #expect(invalidLayoutReason { try WidgetRuntime(program: testProgram(layout: layout)) } != nil, "\(layout)")
        }
    }

    // MARK: Style

    @Test func everyStyleKeyResolves() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            s = {size: 18, weight: "bold", design: "rounded", color: "#FF000080", lines: 2, minScale: 0.5,
                 monoDigits: true, tracking: 1.5, textAlign: "center", padding: 4, paddingX: 6, paddingY: 8,
                 width: "fill", height: 20, minWidth: 10, minHeight: 12, align: "topLeading",
                 background: "secondary", radius: 6, opacity: 0.25, tint: "white", scheme: "dark"}
            root = Widget([Text("x", s)])
            """))
        var expected = WidgetStyle()
        expected.size = 18
        expected.weight = .bold
        expected.design = .rounded
        expected.color = .rgba(red: 1, green: 0, blue: 0, alpha: Double(0x80) / 255)
        expected.lines = 2
        expected.minScale = 0.5
        expected.monoDigits = true
        expected.tracking = 1.5
        expected.textAlign = .center
        expected.padding = 4
        expected.paddingX = 6
        expected.paddingY = 8
        expected.width = .fill
        expected.height = .points(20)
        expected.minWidth = 10
        expected.minHeight = 12
        expected.align = .topLeading
        expected.background = .secondary
        expected.radius = 6
        expected.opacity = 0.25
        expected.tint = .rgba(red: 1, green: 1, blue: 1, alpha: 1)
        expected.scheme = .dark
        let text = try #require(try runtime.render(state: [:], family: .small).descendants.last)
        #expect(text == WidgetNode(.text("x"), style: expected))
    }

    @Test func styleVariablesAndFamilyTernaries() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $accent = "#00FF00"
            title = {size: $family == "small" ? 12 : 18, color: $family == "large" ? $accent : null, width: 40}
            root = Widget([Text("x", title)])
            """))
        func style(_ family: WidgetProgram.Family) throws -> WidgetStyle? {
            try runtime.render(state: [:], family: family).descendants.last?.style
        }
        var small = WidgetStyle()
        small.size = 12
        small.width = .points(40)
        #expect(try style(.small) == small)
        var large = small
        large.size = 18
        large.color = .rgba(red: 0, green: 1, blue: 0, alpha: 1)
        #expect(try style(.large) == large)
    }

    @Test func invalidStylesAreRejected() {
        let styles = [
            "{font: 12}": "Text: unknown style.font",
            "{size: \"big\"}": "Text: invalid style.size",
            "{color: \"#FFF\"}": "Text: invalid style.color",
            "{background: \"red\"}": "Text: invalid style.background",
            "{weight: \"huge\"}": "Text: invalid style.weight",
            "{width: \"half\"}": "Text: invalid style.width",
            "{lines: 1.5}": "Text: invalid style.lines",
            "{monoDigits: 1}": "Text: invalid style.monoDigits"
        ]
        for (style, reason) in styles {
            #expect(invalidLayoutReason {
                try WidgetRuntime(program: testProgram(layout: "root = Widget([Text(\"x\", \(style))])"))
            } == reason, "\(style)")
        }
    }

    // MARK: Host functions

    @Test func formatNumberAndFormatDate() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $value = 1234567.891
            $at = 1700000000
            root = Widget([Text(@FormatNumber($value, 2)), Text(@FormatNumber($value)), Text(@FormatDate($at, "yyyy")),
                           Text(@FormatDate($at, "HH:mm"))])
            """))
        let texts = try runtime.render(state: [:], family: .small).texts
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        let dateFormatter = DateFormatter()
        dateFormatter.locale = .current
        dateFormatter.timeZone = .current
        dateFormatter.dateFormat = "HH:mm"
        #expect(texts[0] == formatter.string(from: 1234567.891))
        #expect(texts[0].filter(\.isNumber) == "123456789")
        #expect(texts[1].filter(\.isNumber) == "1234568")
        #expect(texts[2] == "2023")
        #expect(texts[3] == dateFormatter.string(from: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(invalidLayoutReason {
            try runtime.render(state: ["at": 1e300], family: .small)
        }?.contains("@FormatDate") == true)
    }

    // MARK: State

    @Test func reservedVariablesCannotBeDeclaredOrWritten() {
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "$family = \"small\"\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "$now = 1\nroot = Widget([])"))
        }
        #expect(throws: WidgetError.unknownAction) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([Button(\"Go\", @Set($family, \"large\"))])"))
        }
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([])", state: ["family": "small"]))
        }
    }

    @Test func stateFileOverlaysLayoutDefaults() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text($name)])
            """, state: ["name": "b"]))
        #expect(runtime.defaults == ["name": "b", "count": 0])
        #expect(throws: WidgetError.invalidState) {
            try WidgetRuntime(program: testProgram(layout: "root = Widget([])", state: ["undeclared": 1]))
        }
    }

    @Test func adoptingStateMergesAndValidates() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $name = "a"
            $count = 0
            root = Widget([Text($name)])
            """))
        #expect(try runtime.state(adopting: ["count": 3]) == ["name": "a", "count": 3])
        #expect(throws: WidgetError.invalidState) { try runtime.state(adopting: ["other": 1]) }
        #expect(throws: WidgetError.invalidState) {
            try runtime.state(adopting: ["name": .string(String(repeating: "x", count: WidgetProgram.Limit.state))])
        }
        #expect(invalidLayoutReason { try runtime.state(adopting: ["name": 5]) } != nil)
        #expect(throws: WidgetError.invalidState) { try runtime.render(state: ["other": 1], family: .small) }
    }

    // MARK: Actions

    @Test func setAndResetRunWithoutScript() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 41
            add = Button("Add", @Set($count, $count + 1))
            reset = Button("Reset", @Reset($count))
            root = Widget([add, reset])
            """, actions: "// No script."))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == ["add", "reset"])
        let added = try await runtime.perform("add", state: [:], family: .small) { _, _ in
            Issue.record("No script step")
            return [:]
        }
        #expect(added.state == ["count": 42])
        #expect(!added.ranScript)
        let reset = try await runtime.perform("reset", state: ["count": 50], family: .small) { _, state in state }
        #expect(reset.state == ["count": 41])
        #expect(runtime.scriptFunctions.isEmpty)
    }

    @Test func stepsRunInOrderAroundTheScript() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            $doubled = 0
            $flag = true
            run = Button("Run", Action([@Set($count, $count + 1), @Execute("add", {amount: 2}), @Set($doubled, $count * 2),
                                        @Reset($flag)]))
            root = Widget([run])
            """))
        #expect(runtime.scriptFunctions == ["add"])
        var calls: [ScriptCall] = []
        let result = try await runtime.perform("run", state: ["flag": false], family: .medium) { call, state in
            calls.append(call)
            #expect(state == ["count": 1, "doubled": 0, "flag": false])
            return ["count": 10]
        }
        #expect(calls == [ScriptCall(function: "add", arguments: ["amount": 2])])
        #expect(result.ranScript)
        #expect(result.state == ["count": 10, "doubled": 20, "flag": true])
    }

    @Test func executeWithoutArgumentsPassesAnEmptyObject() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$n = 0\nroot = Widget([Button(\"Go\", @Execute(\"go\"))])"))
        let id = try #require(try runtime.render(state: [:], family: .small).buttons.first?.id)
        var calls: [ScriptCall] = []
        _ = try await runtime.perform(id, state: [:], family: .small) { call, state in
            calls.append(call)
            return state
        }
        #expect(calls == [ScriptCall(function: "go")])
    }

    @Test func scriptResultsWithUndeclaredKeysAreInvalid() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: "$count = 0\nrun = Button(\"Run\", @Execute(\"add\"))\nroot = Widget([run])"))
        await #expect(throws: WidgetError.invalidState) {
            try await runtime.perform("run", state: [:], family: .small) { _, state in
                state.merging(["unknown": true]) { _, new in new }
            }
        }
        await #expect(throws: WidgetError.invalidState) {
            try await runtime.perform("run", state: [:], family: .small) { _, _ in
                ["count": .string(String(repeating: "x", count: WidgetProgram.Limit.state))]
            }
        }
    }

    @Test func unknownAndDisabledActionsThrow() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            $visible = true
            hide = Button("Hide", @Set($visible, false), {}, "Hide", $visible)
            off = Button("Off", @Set($count, 99), {}, "Off", false)
            wide = Button("Wide", @Set($count, 1), {}, "Wide", $family != "small")
            root = Widget([hide, off, wide])
            """))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.isEnabled) == [true, false, false])
        let hidden = try await runtime.perform("hide", state: [:], family: .small) { _, state in state }
        #expect(hidden.state["visible"] == false)
        for (id, state, family) in [("hide", hidden.state, WidgetProgram.Family.small), ("off", [:], .small),
                                    ("wide", [:], .small), ("missing", [:], .small)] {
            await #expect(throws: WidgetError.unknownAction) {
                try await runtime.perform(id, state: state, family: family) { _, state in state }
            }
        }
        #expect(try await runtime.perform("wide", state: [:], family: .medium) { _, state in state }.state["count"] == 1)
    }

    @Test func unsupportedStepsAreRejected() {
        let layouts = [
            "$count = 0\nroot = Widget([Button(\"Go\", @OpenUrl(\"https://example.org\"))])",
            "$count = 0\nroot = Widget([Button(\"Go\", @Execute(\"not valid\"))])",
            "$count = 0\nroot = Widget([Button(\"Go\", Action([@Reset($count), @ToAssistant(\"hi\")]))])"
        ]
        for layout in layouts {
            #expect(throws: WidgetError.unknownAction, "\(layout)") { try WidgetRuntime(program: testProgram(layout: layout)) }
        }
    }

    @Test func buttonContentCanBeAStringOrAnElement() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $n = 0
            root = Widget([Button("Plain", @Set($n, 1)), Button(Stack([Icon("star"), Text("Star")], "horizontal"), @Set($n, 2))])
            """))
        let buttons = try runtime.render(state: [:], family: .small).descendants.compactMap { node -> WidgetNode? in
            if case .button(_, _, _, let content) = node.kind { content } else { nil }
        }
        #expect(buttons.first == WidgetNode(.text("Plain")))
        #expect(buttons.last?.descendants.count == 3)
    }

    // MARK: Action IDs

    @Test func actionIDsUseStatementThenComponentIDs() async throws {
        let layouts: [(String, String)] = [
            ("$count = 0\nrefresh = Button(\"R\", @Set($count, $count + 1))\nroot = Widget([refresh])", "refresh"),
            ("$count = 0\nroot = Widget([Button(\"R\", @Set($count, $count + 1))])", "root.0"),
            ("$count = 0\nb = Button(\"R\", @Set($count, $count + 1))\nc = $family == \"small\" ? b : Text(\"x\")\nroot = Widget([c])", "b"),
            ("$count = 0\nb = Button(\"R\", @Set($count, $count + 1))\nc = $family == \"small\" ? Stack([b]) : Text(\"x\")\nroot = Widget([c])", "b")
        ]
        for (layout, id) in layouts {
            let runtime = try WidgetRuntime(program: testProgram(layout: layout))
            #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == [id], "\(layout)")
            #expect(try await runtime.perform(id, state: [:], family: .small) { _, state in state }.state == ["count": 1])
        }
    }

    @Test func repeatedButtonsGetNumberedIDs() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $count = 0
            b = Button("Run", @Set($count, $count + 1))
            root = Widget($family == "small" ? [b, b] : [Text("x")])
            """))
        #expect(try runtime.render(state: [:], family: .small).buttons.map(\.id) == ["b", "b#1"])
        #expect(try await runtime.perform("b#1", state: [:], family: .small) { _, state in state }.state == ["count": 1])
    }

    @Test func buttonsInsideEachSetTheirLoopItem() async throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
            $items = [{"name":"a"},{"name":"b"},{"name":"c"}]
            $selected = ""
            rows = @Each($items, "item", Button(item.name, @Set($selected, item.name)))
            root = Widget([Stack(rows), Text($selected)])
            """))
        let ids = try runtime.render(state: [:], family: .small).buttons.map(\.id)
        #expect(ids.count == 3)
        #expect(ids.dropFirst() == ["\(ids[0])#1", "\(ids[0])#2"])
        let result = try await runtime.perform("\(ids[0])#1", state: [:], family: .small) { _, state in state }
        #expect(result.state["selected"] == "b")
        #expect(ids[0] == "rows.0")
    }

    // MARK: Script functions

    @Test func scriptFunctionsCoverRefreshAndEveryFamily() throws {
        let runtime = try WidgetRuntime(program: testProgram(layout: """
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
            ("state size", program { $0.files.state = ["x": .string(String(repeating: "x", count: WidgetProgram.Limit.state))] }),
            ("bundle size", program {
                $0.files.actions = String(repeating: " ", count: WidgetProgram.Limit.actions)
                $0.summary = String(repeating: " ", count: WidgetProgram.Limit.bundle - WidgetProgram.Limit.actions)
            })
        ]
        for (reason, program) in cases {
            #expect(throws: WidgetError.unsupportedProgram(reason), "\(reason)") { try WidgetRuntime(program: program) }
        }
        let valid = program {
            $0.permissions = ["location", "calendar"]
            $0.network = ["api.example.com", "a-1.io"]
            $0.refresh = "update"
            $0.families = [.large]
        }
        #expect(throws: Never.self) { try WidgetRuntime(program: valid) }
    }

    @Test func kitVersionRoundTripsUnderItsOwnKey() throws {
        let program = testProgram(layout: "root = Widget([])")
        let encoded = try JSONEncoder().encode(program)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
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
        #expect(throws: WidgetError.unsupportedProgram("kit version")) { try WidgetRuntime(program: program) }

        let reencoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(program)) as? [String: Any])
        #expect(reencoded["kitVersion"] as? Int == 2)
        #expect(reencoded["libraryVersion"] == nil)
        // The store's revision-conflict check compares decoded programs, so a legacy program must equal its re-encoding.
        #expect(try JSONDecoder().decode(WidgetProgram.self, from: JSONEncoder().encode(program)) == program)

        // Bundles from earlier version-3 builds carry `libraryVersion: 3` and run as kit version 3.
        let three = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2", with: "\"libraryVersion\": 3")
            .replacingOccurrences(of: "\"1.2\"", with: "\"1.3\"").utf8)
        let current = try JSONDecoder().decode(WidgetProgram.self, from: three)
        #expect(current.kitVersion == WidgetProgram.kitVersion)
        #expect(throws: Never.self) { try WidgetRuntime(program: current) }

        let neither = Data(String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "\"libraryVersion\": 2,", with: "").utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WidgetProgram.self, from: neither) }
    }
}

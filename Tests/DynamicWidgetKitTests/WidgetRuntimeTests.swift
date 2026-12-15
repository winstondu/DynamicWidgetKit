import Foundation
import OpenUILang
import SwiftUI
import XCTest
@testable import DynamicWidgetKit

final class WidgetRuntimeTests: XCTestCase {
    func testNestedEachChildrenFlattenInOrderAndValidateColors() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $items = [{"t":"a"},{"t":"b"}]
            root = Widget([Text("h"), @Each($items, "i", Text(i.t)), Stack([Text("x"), @Each($items, "i", Badge(i.t, "#FF0000"))])])
            """))
        let tree = try runtime.render(state: [:], family: "small")
        let elements = descendants(of: tree)
        XCTAssertEqual(elements.filter { $0.typeName == "Text" }.compactMap { stringValue($0, "text") },
                       ["h", "a", "b", "x"])
        XCTAssertEqual(elements.filter { $0.typeName == "Badge" }.compactMap { stringValue($0, "text") },
                       ["a", "b"])

        XCTAssertThrowsError(try WidgetRuntime(program: testProgram("""
            $items = [{"t":"a"}]
            root = Widget([Stack([Text("x"), @Each($items, "i", Badge(i.t, "#FFF"))])])
            """)))
    }

    func testCommentOnlyActionsAllowProgramsWithoutExecuteButtons() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 41
            add = Button("Add", @Set($count, $count + 1))
            reset = Button("Reset", @Reset($count))
            root = Widget([add, reset])
            """, actions: "// Counter uses OpenUI's built-in @Set and @Reset."))
        let tree = try runtime.render(state: [:], family: "small")
        XCTAssertEqual(runtime.defaults["count"], .number(41))
        XCTAssertEqual(descendants(of: tree).filter { $0.typeName == "Button" }.count, 2)
    }

    func testStringConcatenationCoercesNumbersForTravelSummary() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $passport = true
            $charger = true
            $wallet = false
            packed = ($passport ? 1 : 0) + ($charger ? 1 : 0) + ($wallet ? 1 : 0)
            summary = packed + " of 3 packed"
            root = Widget([Text(summary)])
            """))
        let tree = try runtime.render(state: [:], family: "small")
        let summary = try XCTUnwrap(descendants(of: tree).first { $0.typeName == "Text" })
        XCTAssertEqual(stringValue(summary, "text"), "2 of 3 packed")
    }

    func testEveryNativeComponentRendersAndFamilyValuesAreInjected() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 7
            text = Text("Hello", "headline", "#AABBCC", "semibold")
            metric = Metric("Count", $count)
            progress = Progress(0.5)
            badge = Badge("N", "#FCCC0A", "#111111")
            countdown = Countdown(1800, "timer")
            icon = Icon("tram.fill", "#FFFFFF")
            button = Button("Add", @Set($count, $count + 1), "primary", "plus")
            spacer = Spacer()
            divider = Divider()
            stack = Stack([text, metric, progress, badge, countdown, icon, button, spacer, divider],
                          "vertical", 8, "leading")
            root = Widget([stack], "#000000", "#FFFFFF")
            """))
        let tree = try runtime.render(state: [:], family: "small", now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(Set(descendants(of: tree).map(\.typeName)),
                       Set(["Widget", "Stack", "Text", "Metric", "Progress", "Badge",
                            "Countdown", "Icon", "Button", "Spacer", "Divider"]))
        XCTAssertEqual(runtime.defaults["count"], .number(7))

        let branches = try WidgetRuntime(program: testProgram("""
            small = Text($family == "small" ? "Small" : "Other")
            large = Text($family == "large" ? "Large" : "Other")
            time = Metric("Entry time", $now)
            root = Widget($family == "small" ? [small] : [large, time])
            """))
        XCTAssertEqual(stringValue(try XCTUnwrap(descendants(of: branches.render(state: [:], family: "small"))
            .first { $0.typeName == "Text" }), "text"), "Small")
        let entryDate = Date(timeIntervalSince1970: 1_700_000_000)
        let largeTree = try branches.render(state: [:], family: "large", now: entryDate)
        XCTAssertEqual(stringValue(try XCTUnwrap(descendants(of: largeTree)
            .first { $0.typeName == "Text" }), "text"), "Large")
        XCTAssertEqual(branches.defaults, [:])
        if case .array(let children)? = largeTree.props["children"]?.kind {
            XCTAssertEqual(children.items.count, 2)
        } else {
            XCTFail("Expected two large-family components.")
        }
        let metric = try XCTUnwrap(descendants(of: largeTree).first { $0.typeName == "Metric" })
        if case .number(let seconds)? = metric.props["value"]?.kind {
            XCTAssertEqual(seconds, entryDate.timeIntervalSince1970)
        } else {
            XCTFail("Expected $now to be injected as a number.")
        }
        XCTAssertThrowsError(try branches.render(state: [:], family: "compact"))
    }

    @MainActor
    func testCompactAndElapsedCountdownsAndGlyphButtonsRender() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let program = testProgram("""
            $count = 0
            $at = 0
            $updated = 0
            $enabled = true
            compact = Countdown($at, "compact", "#FFFFFF")
            elapsed = Countdown($updated, "elapsed", "#B7C0D2")
            refresh = Button("Refresh", @Set($count, $count + 1), "glyph", "arrow.clockwise", false, $enabled)
            root = Widget([compact, elapsed, refresh], "#000000")
            """, state: [
                "count": .number(0),
                "at": .number(now.timeIntervalSince1970 + 16 * 60),
                "updated": .number(now.timeIntervalSince1970 - 1),
                "enabled": .bool(false)
            ])
        let runtime = try WidgetRuntime(program: program)
        let tree = try runtime.render(state: runtime.defaults, family: "medium", now: now)
        let countdowns = descendants(of: tree).filter { $0.typeName == "Countdown" }
        XCTAssertEqual(countdowns.map { stringValue($0, "style") }, ["compact", "elapsed"])
        XCTAssertEqual(stringValue(countdowns[0], "color"), "#FFFFFF")
        XCTAssertEqual(stringValue(countdowns[1], "color"), "#B7C0D2")
        XCTAssertEqual(compactCountdownLabel(remaining: 16 * 60), "16")
        XCTAssertEqual(compactCountdownLabel(remaining: 30), "Now")
        XCTAssertEqual(compactCountdownLabel(remaining: 31), "1")
        XCTAssertEqual(compactCountdownLabel(remaining: -1), "Now")
        XCTAssertNil(compactCountdownLabel(remaining: .infinity))
        XCTAssertNil(compactCountdownLabel(remaining: 1e300))

        let button = try XCTUnwrap(descendants(of: tree).first { $0.typeName == "Button" })
        XCTAssertEqual(stringValue(button, "label"), "Refresh")
        XCTAssertEqual(stringValue(button, "style"), "glyph")
        guard case .bool(false)? = button.props["enabled"]?.kind else {
            return XCTFail("The glyph button should preserve its disabled state.")
        }

        let document = WidgetDocument(
            id: UUID().uuidString, title: "Test", program: program,
            state: runtime.defaults, stateVersion: 0, updatedAt: now
        )
        let renderer = ImageRenderer(
            content: DynamicWidgetView(widget: DynamicWidget(document: document, now: now),
                                       date: now, family: .systemMedium)
                .frame(width: 338, height: 158)
        )
        renderer.scale = 1
        XCTAssertNotNil(renderer.cgImage)
    }

    @MainActor
    func testExtremeCountdownTimestampsRenderWithoutCrashing() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for timestamp in [1e300, -1e300] {
            for style in ["minutes", "timer", "compact", "elapsed"] {
                let program = testProgram("""
                    $at = 0
                    countdown = Countdown($at, "\(style)")
                    root = Widget([countdown])
                    """, state: ["at": .number(timestamp)])
                let runtime = try WidgetRuntime(program: program)
                let document = WidgetDocument(
                    id: UUID().uuidString, title: "Test", program: program,
                    state: runtime.defaults, stateVersion: 0, updatedAt: date
                )
                let widget = DynamicWidget(document: document, now: date)
                XCTAssertNil(widget.failureReason)
                let renderer = ImageRenderer(
                    content: DynamicWidgetView(widget: widget, date: date, family: .systemSmall)
                        .frame(width: 158, height: 158)
                )
                renderer.scale = 1
                XCTAssertNotNil(renderer.cgImage)
            }
        }
    }

    func testTernaryButtonsUseComponentIDsForActionReplay() throws {
        let layouts = [
            """
            $count = 0
            b = Button("Run", @Set($count, $count + 1))
            c = $family == "small" ? b : Text("x")
            root = Widget([c])
            """,
            """
            $count = 0
            b = Button("Run", @Set($count, $count + 1))
            c = $family == "small" ? Stack([b]) : Text("x")
            root = Widget([c])
            """
        ]

        for layout in layouts {
            let runtime = try WidgetRuntime(program: testProgram(layout))
            let tree = try runtime.render(state: [:], family: "small")
            let button = try XCTUnwrap(descendants(of: tree).first { $0.typeName == "Button" })
            XCTAssertNil(button.statementId)
            XCTAssertEqual(button.componentId, "b")
            XCTAssertEqual(button.actionKey, "b")

            let repeatedTree = try runtime.render(state: [:], family: "small")
            let repeatedButton = try XCTUnwrap(descendants(of: repeatedTree).first { $0.typeName == "Button" })
            XCTAssertEqual(repeatedButton.componentId, button.componentId)
            XCTAssertEqual(repeatedButton.actionKey, button.actionKey)

            let result = try runtime.applyBuiltIn(actionKey: try XCTUnwrap(button.actionKey),
                                                  state: [:], family: "small")
            XCTAssertEqual(result["count"], .number(1))
            XCTAssertFalse(descendants(of: try runtime.render(state: [:], family: "medium"))
                .contains { $0.typeName == "Button" })
        }
    }

    func testRootButtonActionKeyRemainsItsStatementID() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 0
            refresh = Button("Refresh", @Set($count, $count + 1))
            root = Widget([refresh])
            """))
        let button = try XCTUnwrap(descendants(of: runtime.render(state: [:], family: "small"))
            .first { $0.typeName == "Button" })
        XCTAssertEqual(button.statementId, "refresh")
        XCTAssertEqual(button.componentId, "refresh")
        XCTAssertEqual(button.actionKey, "refresh")
    }

    func testInlineButtonUsesItsComponentIDAsActionKey() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 0
            root = Widget([Button("Run", @Set($count, $count + 1))])
            """))
        let tree = try runtime.render(state: [:], family: "small")
        let button = try XCTUnwrap(descendants(of: tree).first { $0.typeName == "Button" })
        XCTAssertNil(button.statementId)
        XCTAssertEqual(button.componentId, "root.0")
        XCTAssertEqual(button.actionKey, "root.0")
        let result = try runtime.applyBuiltIn(actionKey: "root.0", state: [:], family: "small")
        XCTAssertEqual(result["count"], .number(1))
    }

    func testDuplicateButtonReferencesInOneTernaryFamilyAreRejected() {
        XCTAssertThrowsError(try WidgetRuntime(program: testProgram("""
            $count = 0
            b = Button("Run", @Set($count, $count + 1))
            root = Widget($family == "small" ? [b, b] : [Text("x")])
            """)))
    }

    func testNamedActionReplaysSetExecuteAndResetInOrder() async throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 0
            $visible = true
            run = Button("Run", Action([@Set($count, $count + 1), @Execute("add", {amount: 2})]))
            reset = Button("Reset", @Reset($count))
            hideButton = Button("Hide", @Set($visible, false), "secondary", "eye.slash", false, $visible)
            disabled = Button("Disabled", @Set($count, 99), "secondary", "minus", false, false)
            root = Widget([run, reset, hideButton, disabled])
            """, actions: "function add(ctx) { ctx.state.count += ctx.args.amount; }"))
        let tree = try runtime.render(state: [:], family: "small")
        let run = try actionKey("Run", in: tree)
        let result = try await runtime.apply(actionKey: run, state: [:]) { name, args, state in
            XCTAssertEqual(name, "add")
            XCTAssertEqual(args, .object(["amount": .number(2)]))
            XCTAssertEqual(state["count"], .number(1))
            var changed = state
            changed["count"] = .number(3)
            return changed
        }
        XCTAssertTrue(result.containsExecute)
        XCTAssertEqual(result.state["count"], .number(3))

        let current = try runtime.render(state: result.state, family: "small")
        let reset = try actionKey("Reset", in: current)
        let resetResult = try await runtime.apply(actionKey: reset, state: result.state) { _, _, _ in
            XCTFail("Reset must not execute JavaScript")
            return [:]
        }
        XCTAssertEqual(resetResult.state["count"], .number(0))

        let toggle = try actionKey("Hide", in: current)
        let hiddenState = try runtime.applyBuiltIn(
            actionKey: toggle,
            state: ["count": .number(0), "visible": .bool(true)],
            family: "small"
        )
        XCTAssertThrowsError(try runtime.action(actionKey: toggle, state: hiddenState, family: "small"))
        XCTAssertThrowsError(try runtime.action(actionKey: "not-visible", state: result.state, family: "small"))
        let disabled = try actionKey("Disabled", in: current)
        XCTAssertThrowsError(try runtime.action(actionKey: disabled, state: result.state, family: "small"))
    }

    func testActionReplayUsesTheRenderedFamily() throws {
        let runtime = try WidgetRuntime(program: testProgram("""
            $count = 0
            run = Button("Run", @Set($count, $count + 1), "primary", "plus", false,
                         $family == "small" ? false : true)
            root = Widget([run])
            """))
        let key = try actionKey("Run", in: runtime.render(state: [:], family: "medium"))
        XCTAssertNoThrow(try runtime.action(actionKey: key, state: [:], family: "medium"))
        XCTAssertThrowsError(try runtime.action(actionKey: key, state: [:], family: "small"))
    }

    func testUnknownJavaScriptStateAndReadOnlyVariablesAreRejected() async throws {
        let runtime = try WidgetRuntime(program: testProgram(
            "$count = 0\nrun = Button(\"Run\", @Execute(\"add\"))\nroot = Widget([run])",
            actions: "function add(ctx) { ctx.state.unknown = true; }"
        ))
        let key = try actionKey("Run", in: runtime.render(state: [:], family: "small"))
        do {
            _ = try await runtime.apply(actionKey: key, state: [:]) { _, _, state in
                state.merging(["unknown": .bool(true)]) { _, value in value }
            }
            XCTFail("Accepted an undeclared state key")
        } catch {}

        XCTAssertThrowsError(try WidgetRuntime(program: testProgram("$family = \"small\"\nroot = Widget([])")))
        XCTAssertThrowsError(try WidgetRuntime(program: testProgram("$now = 1\nroot = Widget([])")))
        XCTAssertThrowsError(try WidgetRuntime(program: testProgram(
            "$count = 0\nrun = Button(\"Run\", @Set($family, \"large\"))\nroot = Widget([run])"
        )))
    }

    func testInstallationRejectsMissingFunctionsBadColorsAndActionsInEach() {
        let invalidLayouts = [
            "$count = 0\nrun = Button(\"Run\", @Execute(\"missing\"))\nroot = Widget([run])",
            "$count = 0\nbadge = Badge(\"X\", \"#FFF\")\nroot = Widget([badge])",
            "$count = 0\nitems = []\nrows = @Each($items, \"item\", Button(\"Run\", @Reset($count)))\nroot = Widget(rows)",
            "$count = 0\nrun = Button(\"Run\", @OpenUrl(\"https://example.org\"))\nroot = Widget([run])"
        ]
        for layout in invalidLayouts {
            XCTAssertThrowsError(try WidgetRuntime(program: testProgram(layout)), layout)
        }
        XCTAssertThrowsError(try WidgetRuntime(program: testProgram("root = Widget([Text(")))
    }
}

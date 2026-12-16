import AppIntents
import Foundation
import OpenUI
import SwiftUI
import Synchronization
import Testing
import WidgetKit
@testable import DynamicWidgetKit

private struct PreviewIntent: AppIntent {
    static let title: LocalizedStringResource = "Preview action"
    func perform() async throws -> some IntentResult { .result() }
}

@MainActor
struct ViewTests {
    static let families: [(WidgetFamily, CGSize)] = [
        (.systemSmall, CGSize(width: 170, height: 170)),
        (.systemMedium, CGSize(width: 364, height: 170)),
        (.systemLarge, CGSize(width: 364, height: 382)),
    ]

    static let buttons = """
        $count = 1
        add = Button("Add", @Set($count, $count + 1), "solid", "primary", "sm", "plus")
        reset = IconButton("rotate-ccw", @Reset($count), "Reset")
        more = Pressable([Text("More")], @Set($count, $count + 10))
        root = Widget([Row([add, reset]), more], 1, "center")
        """

    static let layouts = [
        buttons,
        """
        $now = null
        relative = Time($now, "relative", "xs", "muted")
        timer = Time($now + 60000, "timer", "sm")
        clock = Row([Time($now, "time", "md"), Time($now, "date", "lg")])
        root = Widget([relative, timer, Time($now, "offset"), clock], 0.5, "end", "#112233", "dark")
        """,
        """
        badge = Box([Badge("Done", "success")], "row", 0, 1, "surface", "full")
        content = Col([Row([Label("Count"), Spacer(), badge]), Divider(), Caption("Today")])
        root = Widget([Card([content]), Progress(1.5, "success")], 1, "stretch", "#ffffff", "light")
        """,
        """
        icon = Layers([Icon("star", "lg", "warning"), Text("1", "xs")], "center")
        chart = Chart("bar", [{day: "Mon", value: 3}, {day: "Tue", value: 2}], "day", ["value"], null, false, 60)
        root = Widget([Row([icon, Title("Days", "sm")]), chart], 1, "start")
        """,
        """
        $done = false
        $choice = "A"
        options = ["A", "B"]
        root = Widget([Checkbox($done, "Done", true), RadioGroup($choice, options), SegmentedControl($choice, options)])
        """
    ]

    static func widget(_ layout: String, families: [WidgetProgram.Family] = WidgetProgram.Family.allCases) -> DynamicWidget {
        let program = WidgetProgram(programKey: "t", revision: 1, title: "T", families: families,
                                    files: .init(layout: layout))
        let document = WidgetDocument(id: "d", title: "T", program: program, state: [:], stateVersion: 1,
                                      updatedAt: .now)
        return DynamicWidget(document: document, now: Date(timeIntervalSince1970: 1_000_000))
    }

    static func render(_ view: some View, size: CGSize) -> CGImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        return renderer.cgImage
    }

    @Test func progressKeepsAnInvertibleScaleAtZero() {
        let empty = KitProgress(value: 0).fillScale
        #expect(empty > 0)
        // Even the widest test family at 3x should look empty.
        #expect(empty * 364 * 3 < 0.01)
        #expect(KitProgress(value: -1).fillScale == empty)
        #expect(KitProgress(value: 1.0 / 3).fillScale == 1.0 / 3)
        #expect(KitProgress(value: 1).fillScale == 1)
        #expect(KitProgress(value: 1.5).fillScale == 1)
    }

    @Test func everyComponentRendersInEveryFamily() {
        for layout in Self.layouts {
            let widget = Self.widget(layout)
            #expect(widget.failure == nil)
            #expect(Set(widget.states.keys) == Set(WidgetProgram.Family.allCases))
            for (family, size) in Self.families {
                let view = DynamicWidgetView(widget: widget, family: family, displaySize: size)
                #expect(Self.render(view, size: size) != nil)
            }
        }
    }

    @Test func snapshotsAreReusedOnlyForTheSameEntryAndFamily() {
        let cache = SnapshotCache()
        let widget = Self.widget(Self.buttons)
        func snapshot(source: String, digest: String = "state", family: WidgetProgram.Family = .small,
                      now: Date = .distantPast) -> OpenUISnapshot {
            cache.snapshot(key: .init(source: source, digest: digest, family: family, now: now)) {
                OpenUISnapshot(library: KitLibrary.library, source: source)
            }
        }
        let first = snapshot(source: widget.source)
        #expect(first.hasRoot)
        #expect(first.errors.isEmpty)
        #expect(first === snapshot(source: widget.source))
        let changedState = snapshot(source: widget.source, digest: "changed")
        #expect(first !== changedState)
        let changedFamily = snapshot(source: widget.source, digest: "changed", family: .large)
        #expect(changedState !== changedFamily)
        let changedTime = snapshot(source: widget.source, digest: "changed", family: .large, now: widget.now)
        #expect(changedFamily !== changedTime)
        #expect(changedTime !== snapshot(source: Self.layouts[1], digest: "changed", family: .large, now: widget.now))
    }

    @Test func previewButtonsRenderAndIntentButtonsCarryTheirFrame() throws {
        let widget = Self.widget(Self.buttons)
        let requests = Mutex<[WidgetActionRequest]>([])
        let view = DynamicWidgetView(widget: widget, family: .systemMedium)
        let size = CGSize(width: 364, height: 170)
        #expect(Self.render(view.widgetActionHandler(.perform { _ in }), size: size) != nil)
        let intentView = view.widgetActionHandler(.intent { request in
            requests.withLock { $0.append(request) }
            return PreviewIntent()
        })
        #expect(Self.render(intentView, size: size) != nil)
        let captured = requests.withLock { $0 }
        let request = try #require(captured.first)
        #expect(request.family == .medium)
        #expect(request.documentID == widget.documentID)
        #expect(request.revision == widget.revision)
        #expect(request.now == widget.now.timeIntervalSince1970 * 1_000)
        #expect(request.stateDigest == widget.stateDigest)
        let addresses = try captured.map { try PressRequest(encoded: $0.press).address }
        #expect(Set(addresses.compactMap { $0.steps.last?.type }) == ["Button", "IconButton", "Pressable"])
    }

    @Test func failingProgramShowsErrorCard() {
        let widget = Self.widget(#"root = Widget([Button("Missing action")])"#)
        #expect(widget.failure != nil)
        #expect(widget.states.isEmpty)
        for (family, size) in Self.families {
            #expect(Self.render(DynamicWidgetView(widget: widget, family: family), size: size) != nil)
        }
    }

    @Test func unsupportedFamilyShowsErrorCard() {
        let widget = Self.widget(#"root = Widget([Text("Small only")])"#, families: [.small])
        #expect(widget.failure == nil)
        #expect(widget.states[.large] == nil)
        #expect(Self.render(DynamicWidgetView(widget: widget, family: .systemLarge),
                            size: CGSize(width: 364, height: 382)) != nil)
    }

    @Test func sensitiveFollowsPermissions() {
        let program = WidgetProgram(programKey: "t", revision: 1, title: "T", permissions: ["location"],
                                    files: .init(layout: #"root = Widget([Text("x")])"#))
        let document = WidgetDocument(id: "d", title: "T", program: program, state: [:], stateVersion: 1,
                                      updatedAt: .now)
        #expect(DynamicWidget(document: document).sensitive)
        #expect(!Self.widget(#"root = Widget([Text("x")])"#).sensitive)
    }
}

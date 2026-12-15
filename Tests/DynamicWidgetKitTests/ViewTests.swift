import Foundation
import SwiftUI
import Testing
import WidgetKit
import DynamicWidgetKit

@MainActor
struct ViewTests {
    static let families: [(WidgetFamily, CGSize)] = [
        (.systemSmall, CGSize(width: 170, height: 170)),
        (.systemMedium, CGSize(width: 364, height: 170)),
        (.systemLarge, CGSize(width: 364, height: 382)),
    ]

    static let everyKind = """
        $count = 1
        rich = {size: 14, weight: "semibold", design: "rounded", color: "#FF3B30", lines: 2, minScale: 0.5, monoDigits: true, tracking: 1, textAlign: "center", padding: 4, paddingX: 6, paddingY: 2, width: "fill", height: 40, minWidth: 10, minHeight: 10, align: "topLeading", background: "#00000022", radius: 8, opacity: 0.9, tint: "tint", scheme: "dark"}
        fixed = {width: 40, height: "fill", radius: 4}
        face = Stack([Icon("plus", rich), Text("Add", rich)], "horizontal", 4, "baseline", fixed)
        add = Button(face, @Set($count, $count + 1), rich, "Add one", true)
        reset = Button("Reset", @Reset($count))
        times = Stack([Time($now + 60, "timer", rich), Time($now, "relative"), Time($now, "offset"), Time($now, "time"), Time($now, "date")], "vertical", 2, "trailing")
        items = Stack([Text("Hello " + $count, rich), times, Icon("tram.fill", rich), Progress(0.5, rich), Spacer(4), Divider(rich), add, reset], "vertical", 4, "center", rich)
        layered = Stack([Text("A"), Text("B", {color: "secondary"})], "layered", 0, "trailing", {background: "quaternary", radius: 6})
        row = Stack([Text("x"), Spacer()], "horizontal")
        root = Widget([items, layered, row], 6, "leading", {background: "#112233", tint: "#FFCC00", scheme: "dark", align: "top"})
        """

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

    @Test func everyNodeKindRendersInEveryFamily() {
        let widget = Self.widget(Self.everyKind)
        #expect(widget.failure == nil)
        #expect(Set(widget.layouts.keys) == Set(WidgetProgram.Family.allCases))
        for (family, size) in Self.families {
            #expect(Self.render(DynamicWidgetView(widget: widget, family: family), size: size) != nil)
        }
    }

    @Test func buttonsRenderWithAndWithoutHandler() {
        let widget = Self.widget(Self.everyKind)
        for (family, size) in Self.families {
            #expect(Self.render(DynamicWidgetView(widget: widget, family: family), size: size) != nil)
            let performing = DynamicWidgetView(widget: widget, family: family)
                .widgetActionHandler(.perform { _ in })
            #expect(Self.render(performing, size: size) != nil)
        }
    }

    @Test func failingProgramShowsErrorCard() {
        let widget = Self.widget(#"root = Widget([Text("x", {bogus: 1})])"#)
        #expect(widget.failure != nil)
        #expect(widget.layouts.isEmpty)
        for (family, size) in Self.families {
            #expect(Self.render(DynamicWidgetView(widget: widget, family: family), size: size) != nil)
        }
    }

    @Test func unsupportedFamilyShowsErrorCard() {
        let widget = Self.widget(#"root = Widget([Text("Small only")])"#, families: [.small])
        #expect(widget.failure == nil)
        #expect(widget.layouts[.large] == nil)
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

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

    /// Every component, every style key, every color form and every `Align`, in kit version 4 units:
    /// `gap` and the padding keys count 4-point steps, other lengths are points, times are milliseconds.
    static let everyKind = """
        $count = 1
        rich = {size: 14, weight: "semibold", design: "rounded", color: "#FF3B30", maxLines: 2, minScale: 0.5, tabularNums: true, tracking: 1, textAlign: "center", padding: 1, paddingX: 1.5, paddingY: 0.5, width: "100%", height: 40, minWidth: 10, minHeight: 10, align: "topStart", background: "#00000022", radius: 8, opacity: 0.9, tint: "tint", scheme: "dark"}
        fixed = {width: 40, height: "100%", radius: "full"}
        face = Row([Icon("plus", rich), Text("Add", rich)], 1, "baseline", fixed)
        add = Button(face, @Set($count, $count + 1), rich, "Add one", false)
        reset = Button("Reset", @Reset($count), {}, "Reset", true)
        times = Col([Time($now + 60000, "timer", rich), Time($now, "relative"), Time($now, "offset"), Time($now, "time"), Time($now, "date")], 0.5, "end")
        items = Col([Text("Hello " + $count, rich), times, Icon("tram.fill", rich), Progress(0.5, rich), Spacer(4), Divider(rich), add, reset], 1, "center", rich)
        layered = Layers([Text("A", {color: "ink"}), Text("B", {color: "muted"}), Icon("star", {color: "faint", background: "transparent"})], "end", {background: "surface", radius: 6})
        row = Row([Text("x", {color: "white", background: "black", align: "bottomEnd", width: 20}), Spacer()], 0, "start")
        column = Col([Text("y", {weight: "normal", textAlign: "start"}), Text("z", {weight: "light", textAlign: "end", design: "monospaced"})])
        root = Widget([items, layered, row, column], 1.5, "start", {background: "#112233", tint: "#FFCC00", scheme: "dark", align: "top"})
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

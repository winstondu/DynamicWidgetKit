import DynamicWidgetKit
import Foundation
import SwiftUI
import WidgetKit
import XCTest
@testable import WidgetDemo

final class IconButtonSnapshotTests: XCTestCase {
    @MainActor
    func testIconButtonSnapshot() throws {
        let host = try Demo.host()
        // The round icon button that the example layouts use in the small family.
        let program = WidgetProgram(
            programKey: "icon-snapshot-\(UUID().uuidString.lowercased())",
            revision: 2,
            title: "Icon snapshot",
            files: .init(
                layout: """
                    $count = 0
                    roundIcon = {size: 12, weight: "semibold", width: 29, height: 29, radius: 14.5, color: "primary", background: "quaternary"}
                    refreshButton = Button(Icon("arrow.clockwise", roundIcon), @Set($count, $count + 1), {}, "Refresh")
                    root = Widget([refreshButton])
                    """,
                state: ["count": 0]
            )
        )
        let runtime = try WidgetRuntime(program: program)
        let document = try host.store.install(program, digest: UUID().uuidString, defaults: runtime.defaults) {
            try runtime.state(adopting: $0)
        }
        defer { try? host.store.remove(id: document.id) }

        let widget = DynamicWidget(document: document)
        XCTAssertNil(widget.failure)
        let view = DynamicWidgetView(widget: widget, family: .systemSmall)
            .frame(width: 155, height: 155)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        let data = try XCTUnwrap(image.pngData())
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let path = documents.appending(path: "widget-icon-circle.png")
        try data.write(to: path, options: .atomic)
        print("Widget icon snapshot: \(path.path)")
    }
}

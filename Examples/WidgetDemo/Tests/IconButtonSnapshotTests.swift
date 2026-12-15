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
        let program = WidgetProgram(
            programKey: "icon-snapshot-\(UUID().uuidString.lowercased())",
            revision: 2,
            title: "Icon snapshot",
            summary: "",
            permissions: [],
            families: ["small", "medium", "large"],
            layout: """
                $count = 0
                refreshButton = Button("Refresh", @Set($count, $count + 1), "icon", "arrow.clockwise")
                root = Widget([refreshButton])
                """,
            actions: "",
            initialState: ["count": .number(0)]
        )
        let runtime = try WidgetRuntime(program: program)
        let document = try host.store.install(
            program: program, digest: UUID().uuidString, defaults: runtime.defaults
        )
        defer { try? host.store.remove(id: document.id) }

        let widget = DynamicWidget(document: document)
        let view = DynamicWidgetView(widget: widget, date: .now, family: .systemSmall)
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

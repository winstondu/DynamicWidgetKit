import Foundation
import DynamicWidgetCore

/// What a timeline entry holds: a document's layouts, rendered once for every family it supports.
public struct DynamicWidget: Sendable {
    public let documentID: String
    public let revision: Int
    public let layouts: [WidgetProgram.Family: WidgetNode]
    /// Set when the program cannot render.
    public let failure: String?
    /// The program declares permissions.
    public let sensitive: Bool

    public init(document: WidgetDocument, now: Date = .now) {
        documentID = document.id
        revision = document.program.revision
        sensitive = !document.program.permissions.isEmpty
        do {
            let runtime = try WidgetRuntime(program: document.program)
            var layouts: [WidgetProgram.Family: WidgetNode] = [:]
            for family in document.program.families {
                layouts[family] = try runtime.render(state: document.state, family: family, now: now)
            }
            self.layouts = layouts
            failure = nil
        } catch {
            layouts = [:]
            failure = error.localizedDescription
        }
    }
}
